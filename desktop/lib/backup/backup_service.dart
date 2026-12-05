import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqlite3/sqlite3.dart' as raw;

import '../core/app_paths.dart' show isInsideAny;
import '../core/clock.dart';
import '../data/sale_repo.dart' show raiseReceiptCounter, receiptCounterOf;
import '../data/settings_repo.dart';
import '../db/app_db.dart';
import '../db/key_store.dart';

/// The app's version, as the update rule sees it. It must equal `version:` in
/// pubspec.yaml (a test checks that).
const String appVersion = '0.1.0+1';

/// Names of this PC's keys in the key store.
const String dbKeyName = 'db';
const String backupKeyName = 'backup';

/// The Argon2id cost the stored recovery key was made with (see [_costEntry]).
const String backupCostKeyName = 'backupkdf';

/// Settings that belong to this PC and never sync (the `admin` prefix is the
/// rule for those).
const String lastGoodSettingKey = 'adminBackupLastGood';
const String versionSeenSettingKey = 'adminAppVersionSeen';

/// Set when the person pressed "I saved it" for the recovery code in setup.
/// It says only that: the code itself is never stored anywhere readable.
const String recoverySavedSettingKey = 'adminRecoverySaved';

/// How many backup files are kept.
const int keepBackups = 30;

/// 24 letters and 8 digits, no 0, O, 1 or I. 32 symbols: a power of two, so
/// choosing one with `nextInt(32)` has no modulo bias.
const String recoveryAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const int recoveryCodeLength = 20;

/// The name of a backup the app makes: `salon-20261204-103000.sbk`.
final RegExp backupFileName = RegExp(r'^salon-\d{8}-\d{6}\.sbk$');

/// The copy of the live database made before a restore replaces it. It sits
/// beside the database, is encrypted with this PC's own key, and is never
/// rotated away.
final RegExp preRestoreName = RegExp(r'^salon-before-restore-\d{8}-\d{6}\.db$');

/// Brings a typed code to the stored form (capital letters, no spaces or
/// dashes). Null when it cannot be a code of this app.
String? normalizeRecoveryCode(String typed) {
  final c = typed.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
  if (c.length != recoveryCodeLength) return null;
  for (final ch in c.split('')) {
    if (!recoveryAlphabet.contains(ch)) return null;
  }
  return c;
}

/// The Argon2id cost. Written into every backup header, so a file says how to
/// open itself.
class BackupKdf {
  const BackupKdf({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
  });

  /// The same cost as the admin password hash.
  static const production = BackupKdf(
    memoryKiB: 19456,
    iterations: 2,
    parallelism: 1,
  );

  final int memoryKiB, iterations, parallelism;
}

/// A recovery key made from a code but not saved yet (see
/// [BackupService.prepareRecoveryKey]). Holds the salt and root only in
/// memory.
class PendingRecoveryKey {
  const PendingRecoveryKey(this.entry, this.kdf);

  /// Salt (16 bytes) and root (16 bytes).
  final Uint8List entry;

  /// The cost the root was derived with.
  final BackupKdf kdf;
}

/// The key store holds 32 byte entries only, so the cost the recovery key was
/// derived with has its own entry: `SBKC`, memory (4 bytes), rounds, lanes,
/// the first 8 bytes of SHA-256 of the key entry it belongs to, zeros. The
/// fingerprint makes an entry left over from an earlier key count as absent.
Uint8List _costEntry(BackupKdf kdf, Uint8List keyEntry) {
  final out = Uint8List(32);
  out.setAll(0, [0x53, 0x42, 0x4b, 0x43]);
  ByteData.sublistView(out).setUint32(4, kdf.memoryKiB);
  out[8] = kdf.iterations;
  out[9] = kdf.parallelism;
  out.setAll(10, sha256Of(keyEntry).sublist(0, 8));
  return out;
}

BackupKdf? _parseCostEntry(Uint8List c, Uint8List keyEntry) {
  if (c.length != 32) return null;
  if (c[0] != 0x53 || c[1] != 0x42 || c[2] != 0x4b || c[3] != 0x43) {
    return null;
  }
  final fp = sha256Of(keyEntry).sublist(0, 8);
  for (var i = 0; i < 8; i++) {
    if (c[10 + i] != fp[i]) return null;
  }
  final k = BackupKdf(
    memoryKiB: ByteData.sublistView(c).getUint32(4),
    iterations: c[8],
    parallelism: c[9],
  );
  // The same bounds a header is held to.
  if (k.memoryKiB < 8 ||
      k.memoryKiB > 65536 ||
      k.iterations < 1 ||
      k.iterations > 10 ||
      k.parallelism < 1 ||
      k.parallelism > 4) {
    return null;
  }
  return k;
}

/// Why a file is not a backup this app can read.
enum BackupFormatProblem { notABackup, damaged, newer }

class BackupFormatError implements Exception {
  BackupFormatError(this.problem);
  final BackupFormatProblem problem;
  @override
  String toString() => 'BackupFormatError($problem)';
}

Uint8List sha256Of(List<int> bytes) =>
    Uint8List.fromList(Sha256().toSync().hashSync(bytes).bytes);

/// The plain front of a backup file. It holds nothing secret: what the file
/// is, which app schema it holds, how its key is made (cost and salt), when
/// it was made, and how long its encrypted body is with a fingerprint of it
/// (to tell a cut-off or damaged file from a wrong code). The header has its
/// own fingerprint at the end.
///
/// Layout (numbers are big endian): magic 8, format 1, schema 4, memory KiB 4,
/// iterations 1, lanes 1, salt 16, created (seconds, UTC) 8, body length 8,
/// body sha256 32, header sha256 32.
class BackupHeader {
  BackupHeader({
    required this.schema,
    required this.kdf,
    required this.salt,
    required this.createdAtSeconds,
    required this.payloadLength,
    required this.payloadSha256,
  });

  static const String magic = 'SALONSBK';
  static const int formatVersion = 1;
  static const int length = 115;
  static const int _body = 83; // bytes the header fingerprint covers

  final int schema;
  final BackupKdf kdf;
  final Uint8List salt;
  final int createdAtSeconds;
  final int payloadLength;
  final Uint8List payloadSha256;

  BackupHeader copyWith({int? schema}) => BackupHeader(
    schema: schema ?? this.schema,
    kdf: kdf,
    salt: salt,
    createdAtSeconds: createdAtSeconds,
    payloadLength: payloadLength,
    payloadSha256: payloadSha256,
  );

  Uint8List encode() {
    final out = Uint8List(length);
    final d = ByteData.sublistView(out);
    out.setRange(0, 8, magic.codeUnits);
    d.setUint8(8, formatVersion);
    d.setUint32(9, schema);
    d.setUint32(13, kdf.memoryKiB);
    d.setUint8(17, kdf.iterations);
    d.setUint8(18, kdf.parallelism);
    out.setRange(19, 35, salt);
    d.setUint64(35, createdAtSeconds);
    d.setUint64(43, payloadLength);
    out.setRange(51, 83, payloadSha256);
    out.setRange(_body, length, sha256Of(out.sublist(0, _body)));
    return out;
  }

  /// Reads a header from the first bytes of a file. Throws
  /// [BackupFormatError].
  static BackupHeader parse(List<int> bytes) {
    if (bytes.length < 9) {
      throw BackupFormatError(BackupFormatProblem.notABackup);
    }
    for (var i = 0; i < 8; i++) {
      if (bytes[i] != magic.codeUnitAt(i)) {
        throw BackupFormatError(BackupFormatProblem.notABackup);
      }
    }
    // A newer format may be laid out differently: say so before anything.
    if (bytes[8] > formatVersion) {
      throw BackupFormatError(BackupFormatProblem.newer);
    }
    if (bytes[8] != formatVersion || bytes.length < length) {
      throw BackupFormatError(BackupFormatProblem.damaged);
    }
    final b = Uint8List.fromList(bytes.sublist(0, length));
    final want = sha256Of(b.sublist(0, _body));
    for (var i = 0; i < 32; i++) {
      if (b[_body + i] != want[i]) {
        throw BackupFormatError(BackupFormatProblem.damaged);
      }
    }
    final d = ByteData.sublistView(b);
    final kdf = BackupKdf(
      memoryKiB: d.getUint32(13),
      iterations: d.getUint8(17),
      parallelism: d.getUint8(18),
    );
    // A header cannot make this PC use unbounded memory or time.
    if (kdf.memoryKiB < 8 ||
        kdf.memoryKiB > 65536 ||
        kdf.iterations < 1 ||
        kdf.iterations > 10 ||
        kdf.parallelism < 1 ||
        kdf.parallelism > 4) {
      throw BackupFormatError(BackupFormatProblem.damaged);
    }
    final schema = d.getUint32(9);
    final created = d.getUint64(35);
    final payload = d.getUint64(43);
    if (schema < 1 || created < 0 || payload < 0) {
      throw BackupFormatError(BackupFormatProblem.damaged);
    }
    return BackupHeader(
      schema: schema,
      kdf: kdf,
      salt: Uint8List.fromList(b.sublist(19, 35)),
      createdAtSeconds: created,
      payloadLength: payload,
      payloadSha256: Uint8List.fromList(b.sublist(51, 83)),
    );
  }
}

/// Makes the 128 bits that stand for [code]: Argon2id over the code and the
/// file's salt. Runs on its own isolate (it takes a second).
Future<Uint8List> _deriveRoot(String code, Uint8List salt, BackupKdf kdf) =>
    Isolate.run(() => _argon(code, salt, kdf));

Future<Uint8List> _argon(String code, Uint8List salt, BackupKdf kdf) async {
  final algo = Argon2id(
    memory: kdf.memoryKiB,
    parallelism: kdf.parallelism,
    iterations: kdf.iterations,
    hashLength: 16,
  );
  final k = await algo.deriveKeyFromPassword(password: code, nonce: salt);
  return Uint8List.fromList(await k.extractBytes());
}

/// The 32 byte database key of a backup, from the 128 bits [root].
Uint8List _backupKey(Uint8List root) =>
    sha256Of([...'salondesk-backup-key-v1'.codeUnits, ...root]);

/// The database key of a backup made with [code] and the file's [salt]. The
/// code is used as typed (see [normalizeRecoveryCode]).
Future<Uint8List> deriveBackupKey(
  String code,
  Uint8List salt,
  BackupKdf kdf,
) async => _backupKey(await _deriveRoot(code, salt, kdf));

/// What [BackupService.backupNow] did.
enum BackupOutcome {
  ok,

  /// No backup folder was chosen.
  noFolder,

  /// The folder does not exist (removed, or the USB stick is out).
  folderMissing,

  /// The folder is inside the app's own folders (a setting that came with a
  /// restore from another PC): never used, a new one must be chosen.
  folderNotAllowed,
  folderFull,
  folderNotWritable,

  /// This PC has no recovery key (no code was made, or it cannot be read).
  noKey,

  /// A backup or a restore is already running.
  busy,
  failed,
}

class BackupResult {
  const BackupResult(this.outcome, {this.file, this.at});

  final BackupOutcome outcome;

  /// The file made (only when [ok]).
  final File? file;

  /// When it was made (only when [ok]).
  final DateTime? at;

  bool get ok => outcome == BackupOutcome.ok;
}

/// What [BackupService.restore] did. Everything but [ok], [failedRestartNeeded]
/// and a restore that was cut by a crash leaves the live database exactly as
/// it was and still open.
enum RestoreResult {
  /// The data was replaced. The database is closed: the app must be started
  /// again.
  ok,
  wrongCode,
  damaged,
  newerSchema,
  wrongTenant,
  notAFile,

  /// A backup or a restore is already running.
  busy,

  /// The copy of the current data could not be made, so nothing was changed.
  cannotSaveCurrent,

  /// Something failed before anything was replaced. Nothing was changed.
  failed,

  /// The database was already closed when the swap failed. The old data is
  /// back in place; the app must be started again.
  failedRestartNeeded,
}

/// Encrypted backups of the salon's database, and the restore.
///
/// **Key.** The recovery code (20 symbols, 100 bits) goes through Argon2id
/// with a random 16 byte salt made once per install; 128 bits of the result
/// (the "root") stand for the code. A daily backup cannot ask for the code, so
/// this PC keeps `salt + root` (32 bytes) in the key store under
/// [backupKeyName], locked like the database key (Windows DPAPI). The code
/// itself is never saved. One entry holds both halves, so they can never be
/// out of step. The database key of a backup is SHA-256 of a label and the
/// root.
///
/// **File.** `salon-YYYYMMDD-HHMMSS.sbk` is a plain [BackupHeader] (magic,
/// format, schema, the Argon2id cost, the salt, time, body length and
/// fingerprints) followed by the SQLite file, encrypted with ChaCha20 under
/// the backup key. Salt and cost are in the header, so the file and the code
/// are all any PC needs. The header has no secret.
///
/// **Making one.** `VACUUM INTO` a snapshot, on its own connection and
/// isolate. SQLite runs it inside one read transaction of the WAL database, so
/// the snapshot holds every sale that was committed before it, whole, and none
/// of one that was not. The snapshot is re-keyed (`PRAGMA rekey`), opened with
/// the backup key and checked (integrity, schema, tenant), joined to the
/// header in a `.part` file, checked again, and only then renamed into place.
/// Rotation comes last.
///
/// **Drift.** The database runs one statement at a time; a transaction holds
/// the line until it ends. The backup therefore never uses that line to read:
/// the snapshot connection is separate (a reader never blocks the writer in
/// WAL mode, and a writer never blocks it), and the only statement on the app's
/// own connection is one small write of the last good date at the end. `VACUUM`
/// cannot run inside a transaction, and none is open on the snapshot
/// connection, so there is nothing to deadlock on. A sale never waits for the
/// backup. The `.part` and the snapshot are removed on every failure path.
///
/// **Restore.** Everything is checked first (file, header, fingerprints, code,
/// schema, tenant) without changing anything. Then a copy of the live database
/// is saved beside it (`salon-before-restore-*.db`, encrypted with this PC's
/// key, never rotated), the restored data is re-keyed to this PC's own key in
/// a staging file in the app folder, and that file is opened as the app would
/// open it. Only then the live database is closed; the old file is copied to
/// `salon.db.replaced-*` and the staged file is renamed over the live one in
/// one step (so there is never a moment without a database, and a failure
/// before that rename leaves the old file as it was). The service closes the live [AppDb]: after
/// [RestoreResult.ok] the app shows a message and must be started again (no
/// half-open state is possible).
class BackupService {
  BackupService({
    required AppDb db,
    required this._keys,
    required this._clock,
    this._kdf = BackupKdf.production,
    this._version = appVersion,
    this._periodic = Timer.periodic,
    this._forbidden = const [],
  }) : _dbOrNull = db,
       _offlineFile = null,
       _offlineTenant = null;

  /// A service for a database that will NOT open (the key does not fit, or
  /// the file is damaged): it can only [restore]. The file at [liveFile] is
  /// set aside by the restore exactly as an open one is, never deleted.
  /// [tenantId] is the salon's (from the license): a backup of another salon
  /// is refused.
  BackupService.withoutDatabase({
    required File liveFile,
    required String tenantId,
    required this._keys,
    required this._clock,
    this._kdf = BackupKdf.production,
    this._version = appVersion,
    this._periodic = Timer.periodic,
    this._forbidden = const [],
  }) : _dbOrNull = null,
       _offlineFile = liveFile,
       _offlineTenant = tenantId;

  final AppDb? _dbOrNull;
  final File? _offlineFile;
  final String? _offlineTenant;

  /// The open database. Only code that runs when there is one uses it.
  AppDb get _db => _dbOrNull ?? (throw StateError('the database is not open'));
  final KeyStore _keys;
  final Clock _clock;
  final BackupKdf _kdf;
  final String _version;
  final Timer Function(Duration, void Function(Timer)) _periodic;

  /// Folders a backup must never be written in. A folder setting that a
  /// restore brought from another PC may point into one: it is refused, never
  /// used (see [BackupOutcome.folderNotAllowed]).
  final List<String> _forbidden;

  /// Tests set it: called with the name of each step ("start", "snapshotted",
  /// "rekeyed", "composed", "renaming", "renamed" (after it a failure cannot
  /// undo the file), "rotated"; for a restore "validated", "presaved",
  /// "staged", "swapping", "swapped"). It may throw, to play a failure.
  @visibleForTesting
  void Function(String step)? debugStep;

  DateTime? _lastGood;
  BackupOutcome? _lastOutcome;
  bool _busy = false;
  bool _restoring = false;
  bool _dbClosed = false;
  bool _stopped = false;
  Timer? _timer;
  Future<void>? _check;

  void _step(String name) => debugStep?.call(name);

  /// A new recovery code: 20 symbols of [recoveryAlphabet] from a secure
  /// random source.
  String newRecoveryCode() => generateRecoveryCode();

  static String generateRecoveryCode() {
    final r = Random.secure();
    return String.fromCharCodes([
      for (var i = 0; i < recoveryCodeLength; i++)
        recoveryAlphabet.codeUnitAt(r.nextInt(recoveryAlphabet.length)),
    ]);
  }

  /// Makes [code] this PC's recovery code: derives the key with a new random
  /// salt and saves salt, root and the cost in the key store (replacing an
  /// earlier one; the key store keeps a copy of that). The code is not kept.
  Future<void> enableWithCode(String code) async =>
      commitRecoveryKey(await prepareRecoveryKey(code));

  /// Derives the key of [code] (new random salt) WITHOUT saving anything. The
  /// key replaces the stored one only when [commitRecoveryKey] is called, so
  /// a code that was shown and never confirmed changes nothing.
  Future<PendingRecoveryKey> prepareRecoveryKey(String code) async {
    final c = normalizeRecoveryCode(code);
    if (c == null) throw ArgumentError.value('code', 'code', 'not a code');
    final r = Random.secure();
    final salt = Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
    final root = await _deriveRoot(c, salt, _kdf);
    return PendingRecoveryKey(Uint8List.fromList([...salt, ...root]), _kdf);
  }

  /// Saves a prepared key as this PC's recovery key.
  Future<void> commitRecoveryKey(PendingRecoveryKey p) =>
      _writeKeyEntry(p.entry, p.kdf);

  /// Saves the key entry (salt and root) and, beside it, the cost it was
  /// derived with. Reads the entry back: a backup key that cannot be read is
  /// worse than none.
  Future<void> _writeKeyEntry(Uint8List entry, BackupKdf kdf) async {
    await _keys.write(backupKeyName, entry);
    final back = await _keys.readOrCreate(backupKeyName, mayCreate: false);
    if (back.length != entry.length) throw StateError('key not saved');
    for (var i = 0; i < entry.length; i++) {
      if (back[i] != entry[i]) throw StateError('key not saved');
    }
    await _keys.write(backupCostKeyName, _costEntry(kdf, entry));
  }

  /// The cost the stored [entry] was derived with. Entries from before the
  /// cost was saved (and a cost entry that does not belong to [entry]) mean
  /// the production cost.
  Future<BackupKdf> _costOf(Uint8List entry) async {
    try {
      final c = await _keys.readOrCreate(backupCostKeyName, mayCreate: false);
      final k = _parseCostEntry(c, entry);
      if (k != null) return k;
    } on KeyMissing {
      // An old entry.
    } on KeyUnreadable {
      // Treated like an old entry.
    }
    return BackupKdf.production;
  }

  /// True when this PC has a recovery key it can read.
  Future<bool> hasRecoveryKey() async {
    try {
      await _keys.readOrCreate(backupKeyName, mayCreate: false);
      return true;
    } on KeyMissing {
      return false;
    } on KeyUnreadable {
      return false;
    }
  }

  /// True while a restore runs. The idle lock leaves the restore box on the
  /// screen then: the restart message must still be shown at its end.
  bool get restoring => _restoring;

  /// True once a restore closed the database (after [RestoreResult.ok] or
  /// [RestoreResult.failedRestartNeeded]). The app can only be closed then.
  bool get dbClosed => _dbClosed;

  /// What the last attempt of this run came to (null: none yet). A refused
  /// "busy" attempt does not count. The warning strip of the shell reads it.
  BackupOutcome? get lastOutcome => _lastOutcome;

  /// When the last good backup was made (null: none yet). Call [refresh] once
  /// after the service is made; it is kept up to date after that.
  DateTime? get lastGood => _lastGood;

  /// Reads the last good date from the settings.
  Future<void> refresh() async {
    if (_dbOrNull == null) return;
    try {
      final v = await readSetting(_db, lastGoodSettingKey);
      final at = v == null ? null : DateTime.tryParse(v);
      if (at != null) _lastGood = at.toUtc();
    } catch (_) {
      // Keeps what it knew.
    }
  }

  // ---- backup ------------------------------------------------------------

  /// Makes one backup now. Never throws: the result says what happened. A
  /// missing, read-only or full folder, or any other failure, leaves no temp
  /// file and the last good date as it was, and never touches the app's own
  /// work (no statement of the app's connection is used before the end).
  Future<BackupResult> backupNow() async {
    if (_busy || _dbClosed) return const BackupResult(BackupOutcome.busy);
    _busy = true;
    try {
      final r = await _backup();
      _lastOutcome = r.outcome;
      return r;
    } finally {
      _busy = false;
    }
  }

  Directory _workDirOf(File live) =>
      Directory('${live.parent.path}${Platform.pathSeparator}backup-work');

  void _resetWork(Directory dir) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Removed file by file below.
    }
    dir.createSync(recursive: true);
    for (final e in dir.listSync()) {
      try {
        e.deleteSync(recursive: true);
      } on FileSystemException {
        throw const FileSystemException('cannot clean the work folder');
      }
    }
  }

  void _dropWork(Directory? dir) {
    if (dir == null) return;
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException {
      // What is left is a file of ours in a folder of ours; the next backup
      // cleans it.
    }
  }

  Future<BackupResult> _backup() async {
    if (_dbOrNull == null) return const BackupResult(BackupOutcome.failed);
    final live = _db.file;
    if (live == null) return const BackupResult(BackupOutcome.failed);
    Directory? work;
    File? part;
    try {
      _step('start');
      final Uint8List dbKey;
      final Uint8List entry;
      try {
        dbKey = await _keys.readOrCreate(dbKeyName, mayCreate: false);
      } on KeyMissing {
        return const BackupResult(BackupOutcome.failed);
      } on KeyUnreadable {
        return const BackupResult(BackupOutcome.failed);
      }
      try {
        entry = await _keys.readOrCreate(backupKeyName, mayCreate: false);
      } on KeyMissing {
        return const BackupResult(BackupOutcome.noKey);
      } on KeyUnreadable {
        return const BackupResult(BackupOutcome.noKey);
      }
      final path = live.path;
      final folderText = await _runReadFolder(path, dbKey);
      if (folderText.isEmpty) {
        return const BackupResult(BackupOutcome.noFolder);
      }
      if (isInsideAny(folderText, _forbidden)) {
        return const BackupResult(BackupOutcome.folderNotAllowed);
      }
      final folder = Directory(folderText);
      if (!folder.existsSync()) {
        return const BackupResult(BackupOutcome.folderMissing);
      }

      work = _workDirOf(live);
      _resetWork(work);
      final snap = '${work.path}${Platform.pathSeparator}snapshot.db';
      final now = _clock.nowUtc();

      await _runSnapshot(path, dbKey, snap);
      _step('snapshotted');
      final salt = entry.sublist(0, 16);
      final key = _backupKey(entry.sublist(16));
      // The header must say what the stored root was made with, not what this
      // service would use today: a new PC derives the key from the header.
      final kdf = await _costOf(entry);
      final tenant = _db.tenantId;
      await _runRekeyAndVerify(snap, dbKey, key, tenant, appSchemaVersion);
      _step('rekeyed');

      final name = _freeName(folder, now);
      part = File('${folder.path}${Platform.pathSeparator}$name.part');
      await _runCompose(
        snap,
        part.path,
        appSchemaVersion,
        kdf.memoryKiB,
        kdf.iterations,
        kdf.parallelism,
        salt,
        now.millisecondsSinceEpoch ~/ 1000,
      );
      _step('composed');
      final out = File('${folder.path}${Platform.pathSeparator}$name');
      _step('renaming');
      part.renameSync(out.path);
      part = null;
      _step('renamed');

      // The backup is in place and checked. Rotation never removes it (it is
      // passed by name); a failing rotation only leaves old files.
      try {
        await _runRotate(folder.path, keepBackups, name);
        _step('rotated');
      } catch (_) {
        // Old files stay one more day. The new backup is good.
      }
      // Success is only reported for a file that is there.
      if (!out.existsSync()) return const BackupResult(BackupOutcome.failed);
      _lastGood = now;
      try {
        await writeSetting(
          _db,
          lastGoodSettingKey,
          now.toUtc().toIso8601String(),
        );
      } catch (_) {
        // The date is kept in memory; the next start asks again.
      }
      return BackupResult(BackupOutcome.ok, file: out, at: now);
    } catch (e) {
      return BackupResult(_classify(e));
    } finally {
      final p = part;
      if (p != null) {
        try {
          if (p.existsSync()) p.deleteSync();
        } on FileSystemException {
          // A `.part` the next backup of that name replaces.
        }
      }
      _dropWork(work);
    }
  }

  /// A name no backup or `.part` has yet. The local time of [now], one second
  /// later each time it is taken.
  String _freeName(Directory folder, DateTime now) {
    var t = now.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    for (var i = 0; i < 3600; i++) {
      final n =
          'salon-${t.year.toString().padLeft(4, '0')}${two(t.month)}${two(t.day)}'
          '-${two(t.hour)}${two(t.minute)}${two(t.second)}.sbk';
      final sep = Platform.pathSeparator;
      if (!File('${folder.path}$sep$n').existsSync() &&
          !File('${folder.path}$sep$n.part').existsSync() &&
          !Directory('${folder.path}$sep$n').existsSync()) {
        return n;
      }
      t = t.add(const Duration(seconds: 1));
    }
    throw StateError('no free backup name');
  }

  // ---- every work day -----------------------------------------------------

  /// Starts the daily rule: a check now, and again every [every] (the clock
  /// and timer are injected, so tests never wait). The check makes a backup
  /// when the stored app version is not this one (before anything else, so the
  /// data from before the update is kept) and when no good backup exists for
  /// the current work day (the day changes at the saved day start, 6 AM).
  /// Call [stop] when the app closes.
  void startDaily({Duration every = const Duration(minutes: 30)}) {
    if (_timer != null) return;
    _stopped = false;
    _timer = _periodic(every, (_) {
      if (!_stopped) unawaited(runDailyCheck());
    });
    unawaited(runDailyCheck());
  }

  /// One round of the daily rule. A round that is already running is joined.
  /// Never throws.
  Future<void> runDailyCheck() =>
      _check ??= _round().whenComplete(() => _check = null);

  Future<void> _round() async {
    if (_busy || _dbClosed || _dbOrNull == null) return;
    try {
      await refresh();
      final seen = await readSetting(_db, versionSeenSettingKey);
      if (seen == null) {
        // First start of a version that knows backups: note it, no backup
        // is owed to an update that did not happen.
        await writeSetting(_db, versionSeenSettingKey, _version);
      } else if (seen != _version) {
        final r = await backupNow();
        if (r.ok) await writeSetting(_db, versionSeenSettingKey, _version);
      }
      final start =
          int.tryParse(await readSetting(_db, 'dayStartMinute') ?? '') ?? 360;
      final today = businessDate(
        _clock.nowUtc().toLocal(),
        dayStartMinute: start,
      );
      final last = _lastGood;
      final day = last == null
          ? null
          : businessDate(last.toLocal(), dayStartMinute: start);
      if (day != today) await backupNow();
    } catch (_) {
      // The next round tries again.
    }
  }

  /// Stops the timer and waits for a round that is running.
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    final c = _check;
    if (c != null) await c;
  }

  // ---- restore ------------------------------------------------------------

  /// When the backup [f] was made, from its header alone (the code is not
  /// needed; nothing is opened or changed). Null when [f] is not a readable
  /// backup. The restore box shows it before anything is replaced.
  Future<DateTime?> backupDate(File f) async {
    try {
      final h = await Isolate.run(() {
        final raf = f.openSync();
        try {
          return BackupHeader.parse(
            Uint8List.fromList(raf.readSync(BackupHeader.length)),
          );
        } finally {
          raf.closeSync();
        }
      });
      return DateTime.fromMillisecondsSinceEpoch(
        h.createdAtSeconds * 1000,
        isUtc: true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Replaces this PC's data with the backup [f], opened with [code]. See the
  /// class comment for the steps. Every refusal happens before anything is
  /// changed. After [RestoreResult.ok] the database is closed and the app must
  /// be started again.
  Future<RestoreResult> restore(File f, String code) async {
    if (_busy || _dbClosed) return RestoreResult.busy;
    _busy = true;
    _restoring = true;
    Directory? work;
    try {
      final live = _dbOrNull?.file ?? _offlineFile;
      if (live == null) return RestoreResult.failed;
      work = _workDirOf(live);
      return await _restore(f, code, live, work);
    } catch (_) {
      return RestoreResult.failed;
    } finally {
      _dropWork(work);
      _busy = false;
      _restoring = false;
    }
  }

  Future<RestoreResult> _restore(
    File f,
    String typedCode,
    File live,
    Directory work,
  ) async {
    if (FileSystemEntity.typeSync(f.path) != FileSystemEntityType.file) {
      return RestoreResult.notAFile;
    }
    final c = normalizeRecoveryCode(typedCode);
    final sep = Platform.pathSeparator;
    _resetWork(work);
    final extracted = '${work.path}${sep}restored.db';

    // 1. The file: header, newer schema, length, fingerprint.
    final BackupHeader header;
    try {
      header = await _runExtract(f.path, extracted, appSchemaVersion);
    } on BackupFormatError catch (e) {
      return e.problem == BackupFormatProblem.newer
          ? RestoreResult.newerSchema
          : RestoreResult.damaged;
    } on FileSystemException {
      return RestoreResult.damaged;
    }
    if (c == null) return RestoreResult.wrongCode;

    // 2. The code opens it, and it is this salon's.
    final root = await _deriveRoot(c, header.salt, header.kdf);
    final backupKey = _backupKey(root);
    final tenant = _dbOrNull?.tenantId ?? _offlineTenant!;
    final check = await _runOpenCheck(
      extracted,
      backupKey,
      header.schema,
      tenant,
    );
    switch (check) {
      case 'wrongKey':
        return RestoreResult.wrongCode;
      case 'wrongTenant':
        return RestoreResult.wrongTenant;
      case 'damaged':
        return RestoreResult.damaged;
      case 'ok':
        break;
      default:
        return RestoreResult.damaged;
    }
    _step('validated');

    // 3. Nothing is replaced before a copy of the current data exists.
    final open = _dbOrNull;
    // Only without a database: the key this PC could not read or has not got,
    // made new. It is saved after the old file was copied aside, never
    // before (see the swap).
    Uint8List? freshKey;
    Uint8List? readKey;
    try {
      readKey = await _keys.readOrCreate(dbKeyName, mayCreate: false);
    } on KeyMissing {
      if (open != null) return RestoreResult.failed;
      freshKey = _randomDbKey();
    } on KeyUnreadable {
      if (open != null) return RestoreResult.failed;
      freshKey = _randomDbKey();
    }
    final restoredKey = (freshKey ?? readKey)!;
    // A name no earlier copy has (a second attempt in the same second).
    var when = _clock.nowUtc().toLocal();
    var stamp = _stamp(when);
    while (File(
      '${live.parent.path}${sep}salon-before-restore-$stamp.db',
    ).existsSync()) {
      when = when.add(const Duration(seconds: 1));
      stamp = _stamp(when);
    }
    final copy = File(
      '${live.parent.path}${sep}salon-before-restore-$stamp.db',
    );
    // With a database that opens, a checked snapshot of it is saved first.
    // Without one there is nothing to read: the file itself is copied aside
    // at the swap.
    if (open != null) {
      try {
        await _runSnapshot(live.path, restoredKey, copy.path);
        final copyCheck = await _runOpenCheck(
          copy.path,
          restoredKey,
          appSchemaVersion,
          tenant,
        );
        if (copyCheck != 'ok') throw StateError('the copy does not open');
      } catch (_) {
        try {
          if (copy.existsSync()) copy.deleteSync();
        } on FileSystemException {
          // Nothing depends on it.
        }
        return RestoreResult.cannotSaveCurrent;
      }
    }
    _step('presaved');

    // 4. The restored data, locked with this PC's own key, in a staging file;
    //    opened the way the app opens its database.
    await _runRekey(extracted, backupKey, restoredKey);
    final staged = File(extracted);
    // The receipt counter of the live data, read before anything is
    // replaced: an older backup must never take it back, or a number that
    // was already printed would be issued again.
    final liveCounter = open == null ? 0 : await receiptCounterOf(open);
    // A second AppDb next to the live one is meant here (it is closed at
    // once): drift's debug warning about that would only confuse.
    final warned = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    try {
      final probe = await AppDb.open(staged, restoredKey, tenantId: tenant);
      try {
        await raiseReceiptCounter(probe, liveCounter);
      } finally {
        await probe.close();
      }
    } finally {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = warned;
    }
    for (final suffix in ['-wal', '-shm']) {
      final extra = File('${staged.path}$suffix');
      if (extra.existsSync()) {
        if (suffix == '-wal' && extra.lengthSync() > 0) {
          throw StateError('the staged database kept a log');
        }
        extra.deleteSync();
      }
    }
    _step('staged');

    // 5. The swap. The live database is closed first; nothing writes to it
    //    after this, and the app must be started again.
    try {
      await open?.close();
    } catch (_) {
      _dbClosed = true;
      return RestoreResult.failedRestartNeeded;
    }
    _dbClosed = true;
    _step('closed');
    final replaced = '${live.path}.replaced-$stamp';
    try {
      // The old file is kept: first a copy under another name (the live file
      // is not touched yet), then ONE rename that puts the restored file in
      // the live file's place in a single step. There is no moment without a
      // live database, and a failure before the rename changes nothing.
      final hadLive = live.existsSync();
      if (hadLive) {
        live.copySync(replaced);
        if (File(replaced).lengthSync() != live.lengthSync()) {
          throw StateError('the copy of the old database is short');
        }
      }
      // A key that is new on this PC replaces the old one only now, when the
      // old file is safe in its copy: never a key replaced while the only
      // copy of its database is the live file. The key store keeps the old
      // key file as a .bak.
      if (freshKey != null) await _keys.write(dbKeyName, freshKey);
      // A log of the old file (a closed database leaves none) belongs to the
      // old file only: keep it with the copy, never beside the new file.
      final logs = <String>[];
      for (final suffix in ['-wal', '-shm']) {
        final log = File('${live.path}$suffix');
        if (log.existsSync()) {
          log.copySync('$replaced$suffix');
          logs.add(suffix);
        }
      }
      _step('swapping');
      try {
        // Inside this try: whatever fails from the first delete on puts the
        // old logs back (a half-done delete must not lose the other log).
        for (final suffix in logs) {
          _step('deleting$suffix');
          File('${live.path}$suffix').deleteSync();
        }
        _step('replacing');
        staged.renameSync(live.path);
      } catch (_) {
        for (final suffix in logs) {
          final log = File('${live.path}$suffix');
          if (!log.existsSync()) File('$replaced$suffix').copySync(log.path);
        }
        rethrow;
      }
    } catch (_) {
      // The old database is the live one. The restored data is not in place.
      return RestoreResult.failedRestartNeeded;
    }
    _step('swapped');

    // 6. This PC now backs up with the code that was just typed.
    try {
      await _writeKeyEntry(
        Uint8List.fromList([...header.salt, ...root]),
        header.kdf,
      );
    } catch (_) {
      // The next backup says "no key"; the restore itself is done.
    }
    return RestoreResult.ok;
  }

  /// A new random database key (for a PC that has none it can read).
  Uint8List _randomDbKey() {
    final r = Random.secure();
    return Uint8List.fromList(
      List.generate(dbKeyLength, (_) => r.nextInt(256)),
    );
  }

  String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year.toString().padLeft(4, '0')}${two(t.month)}${two(t.day)}'
        '-${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}

// ---- error classes ---------------------------------------------------------

BackupOutcome _classify(Object e) {
  if (e is raw.SqliteException) {
    // 13 database or disk full, 8 read only, 14 cannot open.
    if (e.resultCode == 13) return BackupOutcome.folderFull;
    if (e.resultCode == 8 || e.resultCode == 14) {
      return BackupOutcome.folderNotWritable;
    }
    return BackupOutcome.failed;
  }
  final code = _errno(e);
  switch (code) {
    case 112 || 39: // disk full
      return BackupOutcome.folderFull;
    case 5 || 19 || 32: // access denied, write protected, in use
      return BackupOutcome.folderNotWritable;
    case 2 || 3 || 53 || 67: // file or path or network name not found
      return BackupOutcome.folderMissing;
  }
  return BackupOutcome.failed;
}

/// The Windows error number inside [e] (a file error, or the text of one
/// that crossed an isolate).
int? _errno(Object e) {
  if (e is FileSystemException) return e.osError?.errorCode;
  if (e is RemoteError) {
    final m = RegExp(r'errno = (\d+)').firstMatch(e.toString());
    if (m != null) return int.tryParse(m.group(1)!);
  }
  return null;
}

// ---- work done on isolates -------------------------------------------------
//
// Each one is a top-level function that passes plain values only.

Future<String> _runReadFolder(String path, Uint8List key) =>
    Isolate.run(() => _readFolder(path, key));

String _readFolder(String path, Uint8List key) {
  final c = raw.sqlite3.open(path, mode: raw.OpenMode.readOnly);
  try {
    AppDb.applyKey(c, key);
    c.execute('PRAGMA busy_timeout = 5000');
    final rows = c.select('SELECT value FROM settings WHERE key = ?', [
      'backupFolder',
    ]);
    return rows.isEmpty ? '' : ((rows.first['value'] as String?) ?? '').trim();
  } finally {
    c.close();
  }
}

Future<void> _runSnapshot(String path, Uint8List key, String dest) =>
    Isolate.run(() => _snapshot(path, key, dest));

/// A consistent copy of the database [path] (in the same [key]) at [dest],
/// which must not exist. The copy made before a schema update uses it.
Future<void> snapshotDatabaseTo(String path, Uint8List key, String dest) =>
    _runSnapshot(path, key, dest);

/// A consistent copy of the live database, in the live key. Its own read
/// connection: it waits for no transaction of the app and the app waits for
/// none of its.
void _snapshot(String path, Uint8List key, String dest) {
  final c = raw.sqlite3.open(path, mode: raw.OpenMode.readOnly);
  try {
    AppDb.applyKey(c, key);
    c.execute('PRAGMA busy_timeout = 5000');
    c.execute('VACUUM INTO ?', [dest]);
  } finally {
    c.close();
  }
  if (!File(dest).existsSync()) throw StateError('no snapshot was made');
}

Future<void> _runRekey(String path, Uint8List from, Uint8List to) =>
    Isolate.run(() => _rekey(path, from, to));

void _rekey(String path, Uint8List from, Uint8List to) {
  final c = raw.sqlite3.open(path);
  try {
    AppDb.applyKey(c, from);
    c.select('SELECT count(*) FROM sqlite_master');
    final hex = to.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    try {
      c.execute('PRAGMA rekey = "x\'$hex\'"');
    } on raw.SqliteException catch (e) {
      // The statement text holds the key: never let it out.
      throw StateError('could not change the key (SQLite ${e.resultCode})');
    }
  } finally {
    c.close();
  }
}

Future<void> _runRekeyAndVerify(
  String path,
  Uint8List from,
  Uint8List to,
  String tenant,
  int schema,
) => Isolate.run(() {
  _rekey(path, from, to);
  final r = _openCheck(path, to, schema, tenant);
  if (r != 'ok') throw StateError('the backup does not check out ($r)');
  final head = File(path).openSync();
  try {
    final bytes = Uint8List.fromList(head.readSync(16));
    if (AppDb.isPlainSqliteHeader(bytes)) {
      throw StateError('the backup is not encrypted');
    }
  } finally {
    head.closeSync();
  }
});

Future<String> _runOpenCheck(
  String path,
  Uint8List key,
  int schema,
  String tenant,
) => Isolate.run(() => _openCheck(path, key, schema, tenant));

/// Opens [path] with [key] and checks it: 'ok', 'wrongKey', 'wrongTenant' or
/// 'damaged'.
String _openCheck(String path, Uint8List key, int schema, String tenant) {
  final c = raw.sqlite3.open(path, mode: raw.OpenMode.readOnly);
  try {
    AppDb.applyKey(c, key);
    try {
      c.select('SELECT count(*) FROM sqlite_master');
    } on raw.SqliteException catch (e) {
      return e.resultCode == 26 ? 'wrongKey' : 'damaged';
    }
    final integrity = c.select('PRAGMA integrity_check');
    if (integrity.length != 1 || integrity.first.values.first != 'ok') {
      return 'damaged';
    }
    final version = c.select('PRAGMA user_version').first.values.first;
    if (version != schema) return 'damaged';
    final rows = c.select('SELECT value FROM settings WHERE key = ?', [
      tenantSettingKey,
    ]);
    final found = rows.isEmpty ? null : rows.first['value'] as String?;
    return found == tenant ? 'ok' : 'wrongTenant';
  } on raw.SqliteException {
    return 'damaged';
  } finally {
    c.close();
  }
}

Future<void> _runCompose(
  String snap,
  String partPath,
  int schema,
  int memoryKiB,
  int iterations,
  int parallelism,
  Uint8List salt,
  int createdAtSeconds,
) => Isolate.run(
  () => _compose(
    snap,
    partPath,
    schema,
    BackupKdf(
      memoryKiB: memoryKiB,
      iterations: iterations,
      parallelism: parallelism,
    ),
    salt,
    createdAtSeconds,
  ),
);

/// Writes header and body into [partPath], then reads the file back and
/// checks it end to end.
void _compose(
  String snap,
  String partPath,
  int schema,
  BackupKdf kdf,
  Uint8List salt,
  int createdAtSeconds,
) {
  final src = File(snap);
  final length = src.lengthSync();
  final header = BackupHeader(
    schema: schema,
    kdf: kdf,
    salt: salt,
    createdAtSeconds: createdAtSeconds,
    payloadLength: length,
    payloadSha256: _hashOfFile(snap, 0, length),
  );
  final out = File(partPath).openSync(mode: FileMode.write);
  try {
    out.writeFromSync(header.encode());
    final input = src.openSync();
    try {
      for (;;) {
        final chunk = input.readSync(1 << 20);
        if (chunk.isEmpty) break;
        out.writeFromSync(chunk);
      }
    } finally {
      input.closeSync();
    }
    out.flushSync();
  } finally {
    out.closeSync();
  }
  // Read it back.
  final back = File(partPath);
  if (back.lengthSync() != BackupHeader.length + length) {
    throw StateError('the backup file has the wrong size');
  }
  final r = back.openSync();
  Uint8List head;
  try {
    head = Uint8List.fromList(r.readSync(BackupHeader.length));
  } finally {
    r.closeSync();
  }
  final h = BackupHeader.parse(head);
  final again = _hashOfFile(partPath, BackupHeader.length, length);
  for (var i = 0; i < 32; i++) {
    if (again[i] != h.payloadSha256[i]) {
      throw StateError('the backup file does not match its fingerprint');
    }
  }
}

Uint8List _hashOfFile(String path, int offset, int length) {
  final sink = Sha256().toSync().newHashSink();
  final f = File(path).openSync();
  try {
    f.setPositionSync(offset);
    var left = length;
    while (left > 0) {
      final chunk = f.readSync(left < (1 << 20) ? left : (1 << 20));
      if (chunk.isEmpty) break;
      sink.add(chunk);
      left -= chunk.length;
    }
    if (left != 0) throw BackupFormatError(BackupFormatProblem.damaged);
  } finally {
    f.closeSync();
  }
  sink.close();
  return Uint8List.fromList(sink.hashSync().bytes);
}

Future<BackupHeader> _runExtract(String src, String dest, int maxSchema) =>
    Isolate.run(() => _extract(src, dest, maxSchema));

/// Reads the header of [src], refuses a newer schema, and copies the body to
/// [dest] while checking its length and fingerprint.
BackupHeader _extract(String src, String dest, int maxSchema) {
  final f = File(src).openSync();
  try {
    final head = Uint8List.fromList(f.readSync(BackupHeader.length));
    final h = BackupHeader.parse(head);
    if (h.schema > maxSchema) {
      throw BackupFormatError(BackupFormatProblem.newer);
    }
    if (f.lengthSync() != BackupHeader.length + h.payloadLength) {
      throw BackupFormatError(BackupFormatProblem.damaged);
    }
    final sink = Sha256().toSync().newHashSink();
    final out = File(dest).openSync(mode: FileMode.write);
    try {
      var left = h.payloadLength;
      while (left > 0) {
        final chunk = f.readSync(left < (1 << 20) ? left : (1 << 20));
        if (chunk.isEmpty) {
          throw BackupFormatError(BackupFormatProblem.damaged);
        }
        sink.add(chunk);
        out.writeFromSync(chunk);
        left -= chunk.length;
      }
      out.flushSync();
    } finally {
      out.closeSync();
    }
    sink.close();
    final got = sink.hashSync().bytes;
    for (var i = 0; i < 32; i++) {
      if (got[i] != h.payloadSha256[i]) {
        throw BackupFormatError(BackupFormatProblem.damaged);
      }
    }
    return h;
  } finally {
    f.closeSync();
  }
}

Future<int> _runRotate(String folder, int keep, String keepName) =>
    Isolate.run(() => _rotate(folder, keep, keepName));

/// Keeps the newest [keep] backups of the app in [folder] and deletes the
/// older ones. A file counts as the app's only with BOTH a name like
/// `salon-20261204-103000.sbk` and a valid backup header. Anything else is
/// never looked at again, never deleted. Oldest by the date in the header,
/// then by name.
int _rotate(String folder, int keep, String keepName) {
  final mine = <(int, String, File)>[];
  for (final e in Directory(folder).listSync(followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (!backupFileName.hasMatch(name)) continue;
    final BackupHeader h;
    try {
      final r = e.openSync();
      try {
        h = BackupHeader.parse(r.readSync(BackupHeader.length));
      } finally {
        r.closeSync();
      }
    } on BackupFormatError {
      continue;
    } on FileSystemException {
      continue;
    }
    mine.add((h.createdAtSeconds, name, e));
  }
  mine.sort((a, b) {
    final c = a.$1.compareTo(b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  // The file just made is counted but never removed, whatever date its
  // header has (a PC clock set back would make it the "oldest").
  var count = mine.length;
  var removed = 0;
  for (final f in mine) {
    if (count <= keep) break;
    if (f.$2 == keepName) continue;
    try {
      f.$3.deleteSync();
      count--;
      removed++;
    } on FileSystemException {
      // Stays; the next backup tries again.
    }
  }
  return removed;
}
