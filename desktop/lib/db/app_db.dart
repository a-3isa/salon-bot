import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqlite3/sqlite3.dart' as raw;

import 'key_store.dart';
import 'tables.dart';

part 'app_db.g.dart';

/// The key does not open this file (or the file is not a database).
class WrongKey implements Exception {
  @override
  String toString() => 'WrongKey';
}

/// The SQLite build in use does not encrypt. Nothing was written.
class EncryptionUnavailable implements Exception {
  @override
  String toString() =>
      'EncryptionUnavailable: this SQLite build cannot '
      'encrypt, refusing to open an unencrypted database';
}

/// The file was made by a newer version of the app.
class NewerSchema implements Exception {
  NewerSchema(this.found, this.known);
  final int found;
  final int known;
  @override
  String toString() => 'NewerSchema(file: $found, app: $known)';
}

/// The file belongs to another salon.
class WrongTenant implements Exception {
  WrongTenant({required this.expected, required this.found});
  final String expected;
  final String? found;
  @override
  String toString() => 'WrongTenant(expected: $expected, found: $found)';
}

/// The settings row that holds the tenant id a file was created for.
const String tenantSettingKey = 'tenantId';

const int _busyTimeoutMs = 5000;

/// The schema number this app writes and knows. Files with a higher one are
/// refused ([NewerSchema]).
const int appSchemaVersion = 1;

/// The one cipher this app writes. Pinned so a library default change can
/// never make a new file unreadable by an old one.
const String _cipherName = 'chacha20';

@DriftDatabase(
  tables: [
    Settings,
    Staff,
    StaffDays,
    PayRules,
    Services,
    Products,
    StockMoves,
    Customers,
    Bookings,
    Sales,
    SaleItems,
    Payments,
    Cuts,
    CutHistory,
    Receipts,
    Expenses,
    Advances,
    SalaryPayments,
    DayCloses,
    AuditLog,
  ],
)
class AppDb extends _$AppDb {
  AppDb._(this.tenantId, QueryExecutor executor, this._encrypted, [this.file])
    : super(executor);

  /// The database file; null for a memory database. The backup service
  /// reads it with its own connection.
  final File? file;

  /// For tests only: not encrypted, lives in memory.
  factory AppDb.memory({String tenantId = 'test'}) {
    _claim(tenantId);
    return AppDb._(
      tenantId,
      NativeDatabase.memory(setup: (db) => _applyPragmas(db, wal: false)),
      false,
    );
  }

  /// Opens (or creates) the encrypted database [file]. Never opens a file
  /// without encryption. Throws [WrongKey], [EncryptionUnavailable],
  /// [NewerSchema] or [WrongTenant] before changing anything.
  static Future<AppDb> open(
    File file,
    Uint8List key, {
    required String tenantId,
  }) async {
    _checkKeyLength(key);
    _claim(tenantId);
    AppDb? db;
    try {
      final path = file.path;
      final keyCopy = Uint8List.fromList(key);
      final existed = file.existsSync() && file.lengthSync() > 0;
      // Off the UI thread: it may wait for a locked file.
      await Isolate.run(() => _preflight(path, keyCopy, tenantId));
      await debugAfterPreflight?.call();
      db = AppDb._(
        tenantId,
        NativeDatabase.createInBackground(
          file,
          setup: (c) {
            // The key must be the first statement on the connection.
            applyKey(c, keyCopy);
            _applyPragmas(c, wal: true);
          },
        ),
        true,
        file,
      );
      // Forces the migration, so every failure shows up here.
      await db.customSelect('SELECT 1').get();
      if (!existed) {
        // Move the first pages out of the log, then look at the real file.
        await db.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
        if (!_headerIsEncrypted(file)) throw EncryptionUnavailable();
      }
      return db;
    } catch (e) {
      if (db != null) {
        await db.close();
      } else {
        _release();
      }
      // Drift sends what the migration throws as text; give back our types.
      if (e is DriftRemoteException) {
        final text = e.toString();
        if (text.startsWith('WrongTenant(')) {
          final found = RegExp(r'found: (.*)\)$').firstMatch(text)?.group(1);
          throw WrongTenant(
            expected: tenantId,
            found: found == null || found == 'null' ? null : found,
          );
        }
        if (text.startsWith('EncryptionUnavailable')) {
          throw EncryptionUnavailable();
        }
      }
      rethrow;
    }
  }

  /// Called with the step name during first setup. Tests use it to stop
  /// the setup half way, as a power cut would.
  @visibleForTesting
  static void Function(String step)? debugCreateStep;

  /// Awaited between the check and the real open. Tests use it to change
  /// the file in that gap.
  @visibleForTesting
  static Future<void> Function()? debugAfterPreflight;

  static bool _headerIsEncrypted(File file) {
    final r = file.openSync();
    try {
      final head = r.readSync(16);
      return head.length == 16 &&
          !isPlainSqliteHeader(Uint8List.fromList(head));
    } finally {
      r.closeSync();
    }
  }

  /// True when [head] starts like an unencrypted SQLite file.
  static bool isPlainSqliteHeader(Uint8List head) {
    const magic = 'SQLite format 3';
    if (head.length < 16) return false;
    for (var i = 0; i < magic.length; i++) {
      if (head[i] != magic.codeUnitAt(i)) return false;
    }
    return head[15] == 0;
  }

  final String tenantId;
  final bool _encrypted;
  bool _released = false;

  @override
  int get schemaVersion => appSchemaVersion;

  // One salon per process.
  static String? _tenant;
  static int _users = 0;

  /// The tenant every new row gets.
  static String get currentTenant =>
      _tenant ?? (throw StateError('no database is open'));

  static void _claim(String tenantId) {
    if (_users > 0 && _tenant != tenantId) {
      throw StateError(
        'a database of tenant "$_tenant" is open, cannot open "$tenantId"',
      );
    }
    _tenant = tenantId;
    _users++;
  }

  static void _release() {
    if (--_users <= 0) {
      _users = 0;
      _tenant = null;
    }
  }

  @override
  Future<void> close() async {
    try {
      await super.close();
    } finally {
      if (!_released) {
        _released = true;
        _release();
      }
    }
  }

  static void _checkKeyLength(Uint8List key) {
    if (key.length != dbKeyLength) {
      throw ArgumentError.value(
        key.length,
        'key.length',
        'must be $dbKeyLength bytes',
      );
    }
  }

  /// Pins the cipher, then sets the raw key (no password stretching). These
  /// are the first statements on a connection. An error never carries the
  /// statement, because SQLite puts the statement text, with the key, in it.
  static void applyKey(raw.Database c, Uint8List key) {
    _checkKeyLength(key);
    final hex = key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    try {
      c.execute("PRAGMA cipher = '$_cipherName'");
      c.execute('PRAGMA key = "x\'$hex\'"');
    } on raw.SqliteException catch (e) {
      throw StateError(
        'could not set the encryption key (SQLite ${e.resultCode})',
      );
    }
  }

  static void _applyPragmas(raw.Database c, {required bool wal}) {
    c.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
    // Without this, INSERT OR REPLACE deletes rows without the delete
    // trigger noticing.
    c.execute('PRAGMA recursive_triggers = ON');
    if (wal) c.execute('PRAGMA journal_mode = WAL');
    c.execute('PRAGMA synchronous = FULL');
    c.execute('PRAGMA foreign_keys = ON');
  }

  /// `PRAGMA cipher` answers only in the encrypting SQLite build. An empty
  /// answer means the key did nothing. Public so a test can show the failure.
  static void requireCipher(Iterable<Object?> pragmaCipherRows) {
    if (pragmaCipherRows.isEmpty) throw EncryptionUnavailable();
    final first = pragmaCipherRows.first;
    final Object? name = switch (first) {
      QueryRow() => first.data.values.first,
      Map() => first.values.first,
      _ => first,
    };
    if (name != _cipherName) throw EncryptionUnavailable();
  }

  /// For a file that does not exist yet: makes a throwaway encrypted file
  /// with a random key and checks that its first bytes are not a plain
  /// SQLite header. The probe is always deleted.
  static void _proveEncryption() {
    final r = Random.secure();
    final probeKey = Uint8List.fromList(
      List.generate(dbKeyLength, (_) => r.nextInt(256)),
    );
    final dir = Directory.systemTemp.createTempSync('salon_cipher_check');
    try {
      final probe = File('${dir.path}${Platform.pathSeparator}probe.db');
      final c = raw.sqlite3.open(probe.path);
      try {
        applyKey(c, probeKey);
        requireCipher(c.select('PRAGMA cipher'));
        c.execute('CREATE TABLE probe (v TEXT)');
        c.execute("INSERT INTO probe VALUES ('SQLite format 3')");
      } finally {
        c.close();
      }
      if (!_headerIsEncrypted(probe)) throw EncryptionUnavailable();
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A leftover probe holds no customer data.
      }
    }
  }

  /// Looks at the file with a throwaway read-only connection (it cannot
  /// merge a left-over -wal into the file), so nothing is changed when the
  /// key, the schema or the tenant is wrong. Runs on its own isolate.
  static void _preflight(String path, Uint8List key, String tenantId) {
    final file = File(path);
    if (!(file.existsSync() && file.lengthSync() > 0)) {
      _proveEncryption();
      return;
    }
    try {
      _check(path, key, tenantId);
    } on raw.SqliteException catch (e) {
      // 776 (read-only, rollback needed): a power cut left a hot -journal,
      // for example while a new file was being switched to WAL mode. A
      // read-only connection must not undo it, so a writable one does that
      // first, then the check runs again.
      if (e.extendedResultCode != 776) rethrow;
      _undoJournal(path, key);
      try {
        _check(path, key, tenantId);
      } on raw.SqliteException catch (e) {
        // With a wrong key the playback cannot finish: SQLite says
        // "malformed" (11) or the journal is still hot (776), not "not a
        // database" (26). The journal stays in place, so the right key
        // still gets the file back.
        if (e.resultCode == 11 || e.extendedResultCode == 776) {
          throw WrongKey();
        }
        rethrow;
      }
    }
  }

  /// Opens the file writable only to let SQLite roll back a hot journal.
  /// Reading page 1 does it. A wrong key changes nothing: the second check
  /// then says so.
  static void _undoJournal(String path, Uint8List key) {
    final c = raw.sqlite3.open(path, mode: raw.OpenMode.readWrite);
    try {
      applyKey(c, key);
      c.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
      try {
        c.select('SELECT count(*) FROM sqlite_master');
      } on raw.SqliteException catch (e) {
        if (e.resultCode != 26 && e.resultCode != 11) rethrow;
      }
    } finally {
      c.close();
    }
  }

  static void _check(String path, Uint8List key, String tenantId) {
    final c = raw.sqlite3.open(path, mode: raw.OpenMode.readOnly);
    try {
      applyKey(c, key);
      c.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
      requireCipher(c.select('PRAGMA cipher'));
      try {
        c.select('SELECT count(*) FROM sqlite_master');
      } on raw.SqliteException catch (e) {
        // 26 is SQLITE_NOTADB: what a wrong key looks like. Anything else
        // (locked, unreadable disk) is not a key problem.
        if (e.resultCode == 26) throw WrongKey();
        rethrow;
      }
      final version =
          c.select('PRAGMA user_version').single.values.first as int;
      if (version > appSchemaVersion) {
        throw NewerSchema(version, appSchemaVersion);
      }
      if (version == 0) {
        // A first setup that never finished. Still refuse another salon's.
        final hasSettings = c
            .select(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'settings'",
            )
            .isNotEmpty;
        if (!hasSettings) return;
      }
      final rows = c.select('SELECT value FROM settings WHERE key = ?', [
        tenantSettingKey,
      ]);
      final found = rows.isEmpty ? null : rows.first['value'] as String?;
      if (found == null && version == 0) return;
      if (found != tenantId) {
        throw WrongTenant(expected: tenantId, found: found);
      }
    } finally {
      c.close();
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      // All or nothing, and every step can be repeated, so a power cut
      // here never leaves a file that cannot be opened.
      await transaction(() async {
        await m.createAll();
        debugCreateStep?.call('tables');
        for (final t in allTables) {
          await _createTriggers(t.actualTableName);
        }
        debugCreateStep?.call('triggers');
        await into(settings).insert(
          SettingsCompanion.insert(key: tenantSettingKey, value: tenantId),
          mode: InsertMode.insertOrIgnore,
        );
        debugCreateStep?.call('tenant');
        await customStatement('PRAGMA user_version = $appSchemaVersion');
      });
    },
    onUpgrade: (m, from, to) async {
      throw StateError('no way to upgrade a database from $from to $to');
    },
    beforeOpen: (details) async {
      if (_encrypted) {
        requireCipher(await customSelect('PRAGMA cipher').get());
      }
      final fk = await customSelect('PRAGMA foreign_keys').getSingle();
      if (fk.data.values.first != 1) {
        throw StateError('foreign keys are not enforced');
      }
      final rt = await customSelect('PRAGMA recursive_triggers').getSingle();
      if (rt.data.values.first != 1) {
        throw StateError('recursive triggers are off');
      }
      // The file may have changed since the first check.
      final row = await (select(
        settings,
      )..where((s) => s.key.equals(tenantSettingKey))).getSingleOrNull();
      if (row == null || row.value != tenantId) {
        throw WrongTenant(expected: tenantId, found: row?.value);
      }
    },
  );

  /// No row is ever deleted, and `updatedAt` moves on every update unless
  /// the caller set it to something else.
  Future<void> _createTriggers(String table) async {
    await customStatement('''
CREATE TRIGGER IF NOT EXISTS "${table}_no_delete" BEFORE DELETE ON "$table"
BEGIN
  SELECT RAISE(ABORT, 'rows are never deleted');
END''');
    await customStatement('''
CREATE TRIGGER IF NOT EXISTS "${table}_touch" AFTER UPDATE ON "$table"
FOR EACH ROW WHEN NEW."updatedAt" = OLD."updatedAt"
BEGIN
  UPDATE "$table" SET "updatedAt" =
    max(OLD."updatedAt" + 1, CAST(unixepoch('subsec') * 1000 AS INTEGER))
  WHERE "id" = NEW."id";
END''');
  }
}
