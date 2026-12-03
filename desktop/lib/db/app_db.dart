import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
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
  AppDb._(this.tenantId, QueryExecutor executor, this._encrypted)
    : super(executor);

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
      _preflight(file, key, tenantId);
      final hex = _keyPragma(key);
      db = AppDb._(
        tenantId,
        NativeDatabase.createInBackground(
          file,
          setup: (c) {
            // The key must be the first statement on the connection.
            c.execute(hex);
            _applyPragmas(c, wal: true);
          },
        ),
        true,
      );
      // Forces the migration, so every failure shows up here.
      await db.customSelect('SELECT 1').get();
      return db;
    } catch (_) {
      if (db != null) {
        await db.close();
      } else {
        _release();
      }
      rethrow;
    }
  }

  final String tenantId;
  final bool _encrypted;
  bool _released = false;

  @override
  int get schemaVersion => 1;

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

  /// A raw key (no password stretching): 64 hex digits.
  static String _keyPragma(Uint8List key) {
    final hex = key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'PRAGMA key = "x\'$hex\'"';
  }

  static void _applyPragmas(raw.Database c, {required bool wal}) {
    c.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
    if (wal) c.execute('PRAGMA journal_mode = WAL');
    c.execute('PRAGMA synchronous = FULL');
    c.execute('PRAGMA foreign_keys = ON');
  }

  /// `PRAGMA cipher` answers only in the encrypting SQLite build. An empty
  /// answer means the key above did nothing.
  // Public so a test can show the failure.
  static void requireCipher(Iterable<Object?> pragmaCipherRows) {
    if (pragmaCipherRows.isEmpty) throw EncryptionUnavailable();
  }

  /// For a file that does not exist yet: makes a throwaway encrypted file and
  /// checks that its first bytes are not a plain SQLite header.
  static void _proveEncryption(Uint8List key) {
    final dir = Directory.systemTemp.createTempSync('salon_cipher_check');
    try {
      final probe = File('${dir.path}${Platform.pathSeparator}probe.db');
      final c = raw.sqlite3.open(probe.path);
      try {
        c.execute(_keyPragma(key));
        requireCipher(c.select('PRAGMA cipher'));
        c.execute('CREATE TABLE probe (v TEXT)');
        c.execute("INSERT INTO probe VALUES ('SQLite format 3')");
      } finally {
        c.close();
      }
      final head = probe.readAsBytesSync();
      if (head.length < 16 ||
          String.fromCharCodes(head.take(15)) == 'SQLite format 3') {
        throw EncryptionUnavailable();
      }
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A leftover probe holds no data; the system cleans the temp folder.
      }
    }
  }

  /// Looks at the file with a throwaway connection, so nothing is written
  /// when the key, the schema or the tenant is wrong.
  static void _preflight(File file, Uint8List key, String tenantId) {
    final exists = file.existsSync() && file.lengthSync() > 0;
    if (!exists) {
      _proveEncryption(key);
      return;
    }
    final c = raw.sqlite3.open(file.path, mode: raw.OpenMode.readWrite);
    try {
      c.execute(_keyPragma(key));
      requireCipher(c.select('PRAGMA cipher'));
      try {
        c.select('SELECT count(*) FROM sqlite_master');
      } on raw.SqliteException {
        throw WrongKey();
      }
      final version =
          c.select('PRAGMA user_version').single.values.first as int;
      if (version > 1) throw NewerSchema(version, 1);
      if (version == 0) return; // Made but never set up: a new database.
      String? found;
      try {
        final rows = c.select('SELECT value FROM settings WHERE key = ?', [
          tenantSettingKey,
        ]);
        if (rows.isNotEmpty) found = rows.first['value'] as String?;
      } on raw.SqliteException {
        found = null;
      }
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
      await m.createAll();
      for (final t in allTables) {
        await _createTriggers(t.actualTableName);
      }
      await into(settings).insert(
        SettingsCompanion.insert(key: tenantSettingKey, value: tenantId),
      );
    },
    onUpgrade: (m, from, to) async {
      // Version 1 is the first: nothing to upgrade from. Anything else
      // is a file this app does not know.
      throw NewerSchema(from, to);
    },
    beforeOpen: (details) async {
      if (_encrypted) {
        requireCipher(await customSelect('PRAGMA cipher').get());
      }
      final fk = await customSelect('PRAGMA foreign_keys').getSingle();
      if (fk.data.values.first != 1) {
        throw StateError('foreign keys are not enforced');
      }
    },
  );

  /// No row is ever deleted, and `updatedAt` moves on every update unless
  /// the caller set it to something else.
  Future<void> _createTriggers(String table) async {
    await customStatement('''
CREATE TRIGGER "${table}_no_delete" BEFORE DELETE ON "$table"
BEGIN
  SELECT RAISE(ABORT, 'rows are never deleted');
END''');
    await customStatement('''
CREATE TRIGGER "${table}_touch" AFTER UPDATE ON "$table"
FOR EACH ROW WHEN NEW."updatedAt" = OLD."updatedAt"
BEGIN
  UPDATE "$table" SET "updatedAt" =
    max(OLD."updatedAt" + 1, CAST(unixepoch('subsec') * 1000 AS INTEGER))
  WHERE "id" = NEW."id";
END''');
  }
}
