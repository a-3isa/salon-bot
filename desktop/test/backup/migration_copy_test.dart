import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/db/open_db.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import '../db/helpers.dart';

/// A copy of the data must exist BEFORE a database from an older schema is
/// opened (opening is what migrates it).
void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late Directory dir;
  late File file;
  late Uint8List key;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('salon_migr');
    file = File('${dir.path}/salon.db');
    key = testKey(3);
    final db = await AppDb.open(file, key, tenantId: 'salon-1');
    await writeSetting(db, 'name', 'صالون قبل التحديث');
    await db.close();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  List<String> copies() =>
      dir.listSync().map((e) => p.basename(e.path)).toList()
        ..removeWhere((n) => !n.startsWith('salon-before-update'));

  String nameIn(File f) {
    final c = raw.sqlite3.open(f.path, mode: raw.OpenMode.readOnly);
    try {
      AppDb.applyKey(c, key);
      return c
              .select("SELECT value FROM settings WHERE key = 'name'")
              .first['value']
          as String;
    } finally {
      c.close();
    }
  }

  test('a file of the same schema gets no copy', () async {
    var opened = 0;
    final db = await openSalonDb(
      file,
      key,
      tenantId: 'salon-1',
      opener: (f, k, {required tenantId}) async {
        opened++;
        return AppDb.open(f, k, tenantId: tenantId);
      },
    );
    await db.close();
    expect(opened, 1);
    expect(copies(), isEmpty);
  });

  test('an older schema is copied BEFORE the database is opened', () async {
    var copiesWhenOpened = -1;
    final db = await openSalonDb(
      file,
      key,
      tenantId: 'salon-1',
      // Pretends the app is already at schema 2 (the file is at 1).
      appSchema: 2,
      now: DateTime.utc(2026, 12, 4, 10, 30, 15),
      opener: (f, k, {required tenantId}) async {
        copiesWhenOpened = copies().length;
        return AppDb.open(f, k, tenantId: tenantId);
      },
    );
    await db.close();
    // The copy was there at the moment the open (the migration) started.
    expect(copiesWhenOpened, 1);
    final name = copies().single;
    expect(name, contains('v1'));
    expect(name, contains('v2'));
    expect(name, contains('20261204'));
    // It is a real, readable copy in the same key, with the data.
    expect(nameIn(File('${dir.path}/$name')), 'صالون قبل التحديث');
  });

  test('a second update never replaces the first copy', () async {
    for (var i = 0; i < 2; i++) {
      final db = await openSalonDb(
        file,
        key,
        tenantId: 'salon-1',
        appSchema: 2,
        now: DateTime.utc(2026, 12, 4, 10, 30, 15),
        opener: (f, k, {required tenantId}) =>
            AppDb.open(f, k, tenantId: tenantId),
      );
      await db.close();
    }
    expect(copies(), hasLength(2));
  });

  test('when the copy cannot be made the database is not opened', () async {
    var opened = 0;
    await expectLater(
      openSalonDb(
        file,
        key,
        tenantId: 'salon-1',
        appSchema: 2,
        now: DateTime.utc(2026, 12, 4, 10, 30, 15),
        copier: (_, _, _) async => throw const FileSystemException('disk full'),
        opener: (f, k, {required tenantId}) async {
          opened++;
          return AppDb.open(f, k, tenantId: tenantId);
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(opened, 0);
  });

  test('a wrong key is left to the open to report and makes no copy', () async {
    await expectLater(
      openSalonDb(
        file,
        testKey(9),
        tenantId: 'salon-1',
        appSchema: 2,
        opener: (f, k, {required tenantId}) =>
            AppDb.open(f, k, tenantId: tenantId),
      ),
      throwsA(isA<WrongKey>()),
    );
    expect(copies(), isEmpty);
  });

  test('a new folder with no database makes no copy', () async {
    final fresh = File('${dir.path}/new/salon.db')..parent.createSync();
    final db = await openSalonDb(
      fresh,
      key,
      tenantId: 'salon-1',
      appSchema: 2,
      opener: (f, k, {required tenantId}) =>
          AppDb.open(f, k, tenantId: tenantId),
    );
    await db.close();
    expect(copies(), isEmpty);
    expect(
      fresh.parent
          .listSync()
          .map((e) => e.path)
          .where((p) => p.contains('before-update')),
      isEmpty,
    );
  });
}
