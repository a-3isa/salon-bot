import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart' as raw;

import '../backup/backup_service.dart' show snapshotDatabaseTo;
import 'app_db.dart';

/// Opens an [AppDb] (what [AppDb.open] is).
typedef DbOpener =
    Future<AppDb> Function(
      File file,
      Uint8List key, {
      required String tenantId,
    });

/// The schema number stored in [file] (`PRAGMA user_version`), read with a
/// throwaway read-only connection that migrates and changes nothing. Null
/// when there is no database yet, or [key] does not open it (the open that
/// follows says so in its own words).
Future<int?> storedSchemaVersion(File file, Uint8List key) async {
  if (!(file.existsSync() && file.lengthSync() > 0)) return null;
  final path = file.path;
  final keyCopy = Uint8List.fromList(key);
  return Isolate.run(() {
    final c = raw.sqlite3.open(path, mode: raw.OpenMode.readOnly);
    try {
      AppDb.applyKey(c, keyCopy);
      c.execute('PRAGMA busy_timeout = 5000');
      try {
        c.select('SELECT count(*) FROM sqlite_master');
      } on raw.SqliteException catch (e) {
        // 26: not a database with this key (also a wrong key).
        if (e.resultCode == 26) return null;
        rethrow;
      }
      return c.select('PRAGMA user_version').single.values.first as int;
    } finally {
      c.close();
    }
  });
}

/// Opens the salon's database the way the app does, with one more rule: a
/// file from an OLDER schema than [appSchema] is first copied aside (named
/// `salon-before-update-vA-to-vB-TIME.db`, in the same folder, in the same
/// key, never rotated or removed by the app), and only then opened, because
/// opening is what migrates it. When the copy cannot be made nothing is
/// opened: no copy, no migration.
///
/// [appSchema], [now], [opener] and [copier] are for tests.
Future<AppDb> openSalonDb(
  File file,
  Uint8List key, {
  required String tenantId,
  int appSchema = appSchemaVersion,
  DateTime? now,
  DbOpener opener = AppDb.open,
  Future<void> Function(File live, Uint8List key, File dest)? copier,
}) async {
  final stored = await storedSchemaVersion(file, key);
  // 0 is a first setup that never finished: nothing of value to keep.
  if (stored != null && stored > 0 && stored < appSchema) {
    final dest = _freeCopyName(file, stored, appSchema, now ?? DateTime.now());
    final copy = copier ?? _snapshotCopy;
    try {
      await copy(file, key, dest);
    } catch (_) {
      // A half copy is no copy.
      try {
        if (dest.existsSync()) dest.deleteSync();
      } on FileSystemException {
        // Nothing depends on it.
      }
      rethrow;
    }
  }
  return opener(file, key, tenantId: tenantId);
}

Future<void> _snapshotCopy(File live, Uint8List key, File dest) async {
  await snapshotDatabaseTo(live.path, key, dest.path);
  // Looked at again before the real file is touched.
  final back = await storedSchemaVersion(dest, key);
  if (back == null) {
    throw StateError('the copy before the update is unreadable');
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// A name no earlier copy has.
File _freeCopyName(File live, int from, int to, DateTime now) {
  final t = now.toUtc();
  final stamp =
      '${t.year.toString().padLeft(4, '0')}${_two(t.month)}${_two(t.day)}'
      '-${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';
  final base =
      '${live.parent.path}${Platform.pathSeparator}'
      'salon-before-update-v$from-to-v$to-$stamp';
  for (var i = 0; ; i++) {
    final f = File('$base${i == 0 ? '' : '-$i'}.db');
    if (!f.existsSync() && !Directory(f.path).existsSync()) return f;
  }
}
