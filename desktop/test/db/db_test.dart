import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/db/key_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

const _name = 'Mohamed Ali Hassan';
const _arabicName = 'محمد علي حسن';

Uint8List _key([int seed = 1]) =>
    Uint8List.fromList(List.generate(32, (i) => (i * 7 + seed) & 0xff));

String _hex(Uint8List k) =>
    k.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

bool _contains(Uint8List haystack, List<int> needle) {
  outer:
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

Future<void> _addCustomer(AppDb db, String name) =>
    db.into(db.customers).insert(CustomersCompanion.insert(name: name));

Future<int> _count(AppDb db, String table) async {
  final r = await db.customSelect('SELECT count(*) AS c FROM "$table"').get();
  return r.single.read<int>('c');
}

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('salon_db_test');
    file = File('${dir.path}/salon.db');
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      fail('a file stayed locked after close()');
    }
  });

  group('encrypted file', () {
    test('data survives closing and reopening with the same key', () async {
      var db = await AppDb.open(file, _key(), tenantId: 'salon1');
      await _addCustomer(db, _name);
      await db.close();

      db = await AppDb.open(file, _key(), tenantId: 'salon1');
      final rows = await db.select(db.customers).get();
      await db.close();
      expect(rows.map((c) => c.name), [_name]);
    });

    test('a wrong key fails to open and leaves the file untouched', () async {
      final db = await AppDb.open(file, _key(1), tenantId: 'salon1');
      await _addCustomer(db, _name);
      await db.close();
      final before = file.readAsBytesSync();

      await expectLater(
        AppDb.open(file, _key(2), tenantId: 'salon1'),
        throwsA(isA<WrongKey>()),
      );
      expect(file.readAsBytesSync(), before);
      expect(File('${file.path}-wal').existsSync(), isFalse);
    });

    test('a key from one database cannot open another', () async {
      final keys = MemoryKeyStore();
      final a = File('${dir.path}/a.db');
      final b = File('${dir.path}/b.db');
      final keyA = await keys.readOrCreate('a');
      final keyB = await keys.readOrCreate('b');
      expect(keyA, isNot(keyB));
      await (await AppDb.open(a, keyA, tenantId: 't')).close();
      await (await AppDb.open(b, keyB, tenantId: 't')).close();

      await expectLater(
        AppDb.open(b, keyA, tenantId: 't'),
        throwsA(isA<WrongKey>()),
      );
      await (await AppDb.open(b, keyB, tenantId: 't')).close();
    });

    test('the file bytes contain neither "SQLite format 3" nor a saved '
        'customer name', () async {
      final db = await AppDb.open(file, _key(), tenantId: 'salon1');
      await _addCustomer(db, _name);
      await _addCustomer(db, _arabicName);
      await db.close();

      final bytes = file.readAsBytesSync();
      expect(bytes.length, greaterThan(4096));
      expect(_contains(bytes, 'SQLite format 3'.codeUnits), isFalse);
      expect(_contains(bytes, _name.codeUnits), isFalse);
      expect(_contains(bytes, 'Mohamed'.codeUnits), isFalse);
      expect(_contains(bytes, _arabicName.codeUnits), isFalse);
      expect(_contains(bytes, 'customers'.codeUnits), isFalse);
    });

    test('the -wal file holds no customer name in plain text', () async {
      final db = await AppDb.open(file, _key(), tenantId: 'salon1');
      await _addCustomer(db, _name);
      await _addCustomer(db, _arabicName);

      // The database is still open, so the write-ahead log is still there.
      final wal = File('${file.path}-wal');
      expect(wal.existsSync(), isTrue);
      final bytes = wal.readAsBytesSync();
      await db.close();
      expect(bytes.length, greaterThan(4096));
      expect(_contains(bytes, 'Mohamed'.codeUnits), isFalse);
      expect(_contains(bytes, _name.codeUnits), isFalse);
      expect(_contains(bytes, _arabicName.codeUnits), isFalse);
    });

    test('close() releases the files so they can be deleted', () async {
      final db = await AppDb.open(file, _key(), tenantId: 'salon1');
      await _addCustomer(db, _name);
      await db.close();
      file.deleteSync();
      for (final ext in ['-wal', '-shm']) {
        final f = File('${file.path}$ext');
        if (f.existsSync()) f.deleteSync();
      }
    });

    test('the key must be exactly 32 bytes', () async {
      await expectLater(
        AppDb.open(file, Uint8List(31), tenantId: 'salon1'),
        throwsArgumentError,
      );
      await expectLater(
        AppDb.open(file, Uint8List(33), tenantId: 'salon1'),
        throwsArgumentError,
      );
      expect(file.existsSync(), isFalse);
    });

    test('settings are WAL, synchronous FULL, foreign keys on', () async {
      final db = await AppDb.open(file, _key(), tenantId: 'salon1');
      Future<Object?> pragma(String p) async =>
          (await db.customSelect('PRAGMA $p').get()).single.data.values.first;
      expect(await pragma('journal_mode'), 'wal');
      expect(await pragma('synchronous'), 2); // FULL
      expect(await pragma('foreign_keys'), 1);
      expect(await pragma('busy_timeout'), greaterThan(0));
      await db.close();
    });

    test('a failed transaction leaves no rows in an encrypted file', () async {
      final f = await AppDb.open(file, _key(), tenantId: 'salon1');
      await expectLater(
        f.transaction(() async {
          await _addCustomer(f, _name);
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(await _count(f, 'customers'), 0);
      await f.close();
    });

    test(
      'a file made by a newer schema is refused and left untouched',
      () async {
        await (await AppDb.open(file, _key(), tenantId: 'salon1')).close();
        final c = raw.sqlite3.open(file.path);
        c.execute('PRAGMA key = "x\'${_hex(_key())}\'"');
        c.execute('PRAGMA user_version = 99');
        c.close();
        final before = file.readAsBytesSync();

        await expectLater(
          AppDb.open(file, _key(), tenantId: 'salon1'),
          throwsA(isA<NewerSchema>()),
        );
        expect(file.readAsBytesSync(), before);
      },
    );

    test('a file of another tenant is refused', () async {
      await (await AppDb.open(file, _key(), tenantId: 'salon1')).close();
      final before = file.readAsBytesSync();
      await expectLater(
        AppDb.open(file, _key(), tenantId: 'salon2'),
        throwsA(isA<WrongTenant>()),
      );
      expect(file.readAsBytesSync(), before);
      // The right tenant still opens it.
      await (await AppDb.open(file, _key(), tenantId: 'salon1')).close();
    });

    test('an unencrypted build is detected', () {
      expect(
        () => AppDb.requireCipher(const []),
        throwsA(isA<EncryptionUnavailable>()),
      );
      AppDb.requireCipher(const [
        {'cipher': 'chacha20'},
      ]);
    });
  });

  group('rules', () {
    late AppDb db;
    setUp(() => db = AppDb.memory(tenantId: 'salon1'));
    tearDown(() => db.close());

    test('a failed transaction leaves no rows', () async {
      await expectLater(
        db.transaction(() async {
          await _addCustomer(db, _name);
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(await _count(db, 'customers'), 0);
    });

    test('every table has id, tenantId, createdAt, updatedAt', () async {
      final names = db.allTables.map((t) => t.actualTableName).toSet();
      expect(names, {
        'settings', 'staff', 'staffDays', 'payRules', 'services', 'products',
        'stockMoves', 'customers', 'bookings', 'sales', 'saleItems',
        'payments', 'cuts', 'cutHistory', 'receipts', 'expenses', 'advances',
        'salaryPayments', 'dayCloses', 'auditLog', //
      });
      for (final t in db.allTables) {
        final cols =
            (await db
                    .customSelect('PRAGMA table_info("${t.actualTableName}")')
                    .get())
                .map((r) => r.read<String>('name'))
                .toSet();
        expect(
          cols,
          containsAll(['id', 'tenantId', 'createdAt', 'updatedAt']),
          reason: t.actualTableName,
        );
      }
    });

    test(
      'id is a UUID v4, tenantId is filled, times are UTC milliseconds',
      () async {
        final before = DateTime.now().toUtc();
        await _addCustomer(db, _name);
        final after = DateTime.now().toUtc();
        final c = (await db.select(db.customers).get()).single;
        expect(
          c.id,
          matches(
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
            ),
          ),
        );
        expect(c.tenantId, 'salon1');
        expect(c.createdAt.isUtc, isTrue);
        expect(c.updatedAt.isUtc, isTrue);
        expect(
          c.createdAt.isBefore(
            before.subtract(const Duration(milliseconds: 1)),
          ),
          isFalse,
        );
        expect(c.createdAt.isAfter(after), isFalse);
        final r =
            (await db
                    .customSelect(
                      'SELECT createdAt, typeof(createdAt) AS t FROM customers',
                    )
                    .get())
                .single;
        expect(r.read<String>('t'), 'integer');
        expect(r.read<int>('createdAt'), c.createdAt.millisecondsSinceEpoch);
      },
    );

    test(
      'updatedAt moves on every update, unless the caller sets it',
      () async {
        await _addCustomer(db, _name);
        final first = (await db.select(db.customers).get()).single;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await (db.update(db.customers)..where((c) => c.id.equals(first.id)))
            .write(const CustomersCompanion(phone: Value('0100')));
        final second = (await db.select(db.customers).get()).single;
        expect(second.phone, '0100');
        expect(second.updatedAt.isAfter(first.updatedAt), isTrue);
        expect(second.createdAt, first.createdAt);

        final fixed = DateTime.utc(2030, 1, 2, 3, 4, 5, 6);
        await (db.update(
          db.customers,
        )..where((c) => c.id.equals(first.id))).write(
          CustomersCompanion(
            phone: const Value('0111'),
            updatedAt: Value(fixed),
          ),
        );
        final third = (await db.select(db.customers).get()).single;
        expect(third.updatedAt, fixed);
      },
    );

    test('updatedAt strictly increases even inside one millisecond', () async {
      await _addCustomer(db, _name);
      var last = (await db.select(db.customers).get()).single.updatedAt;
      for (var i = 0; i < 5; i++) {
        await db.customUpdate(
          'UPDATE customers SET phone = ?',
          variables: [Variable.withString('0$i')],
        );
        final now = (await db.select(db.customers).get()).single.updatedAt;
        expect(now.isAfter(last), isTrue);
        last = now;
      }
    });

    test(
      'DELETE is refused: every table has the trigger, and it bites',
      () async {
        for (final t in db.allTables) {
          final triggers = await db
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'trigger' "
                'AND tbl_name = ?',
                variables: [Variable.withString(t.actualTableName)],
              )
              .get();
          expect(
            triggers.map((r) => r.read<String>('name')),
            contains('${t.actualTableName}_no_delete'),
            reason: t.actualTableName,
          );
        }
        await _addCustomer(db, _name);
        await expectLater(
          db.customStatement('DELETE FROM customers'),
          throwsA(anything),
        );
        await expectLater((db.delete(db.customers)).go(), throwsA(anything));
        expect(await _count(db, 'customers'), 1);
      },
    );

    test('foreign keys are enforced', () async {
      await expectLater(
        db
            .into(db.sales)
            .insert(
              SalesCompanion.insert(
                customerId: 'nobody',
                date: '2026-12-03',
                at: DateTime.utc(2026, 12, 3),
                discount: const Value(0),
                total: 0,
              ),
            ),
        throwsA(anything),
      );
      expect(await _count(db, 'sales'), 0);
    });

    test('fixed word lists and weeklyOff are checked', () async {
      await expectLater(
        db
            .into(db.staff)
            .insert(
              StaffCompanion.insert(
                kind: 'boss',
                name: 'x',
                role: 'x',
                workHours: 'x',
                weeklyOff: 1,
                hiredMonth: '2026-01',
              ),
            ),
        throwsA(anything),
      );
      await expectLater(
        db
            .into(db.staff)
            .insert(
              StaffCompanion.insert(
                kind: 'barber',
                name: 'x',
                role: 'x',
                workHours: 'x',
                weeklyOff: 7,
                hiredMonth: '2026-01',
              ),
            ),
        throwsA(anything),
      );
      await db
          .into(db.staff)
          .insert(
            StaffCompanion.insert(
              kind: 'barber',
              name: 'x',
              role: 'x',
              workHours: 'x',
              weeklyOff: 0,
              hiredMonth: '2026-01',
            ),
          );
      expect(await _count(db, 'staff'), 1);
    });

    test('unique keys hold per tenant, and a day is marked once', () async {
      await db
          .into(db.settings)
          .insert(SettingsCompanion.insert(key: 'salonName', value: 'a'));
      await expectLater(
        db
            .into(db.settings)
            .insert(SettingsCompanion.insert(key: 'salonName', value: 'b')),
        throwsA(anything),
      );
      // Same key under another tenant is fine (raw insert).
      await db.customStatement(
        "INSERT INTO settings (id, tenantId, createdAt, updatedAt, key, value) "
        "VALUES ('x', 'other', 0, 0, 'salonName', 'c')",
      );

      await db
          .into(db.staff)
          .insert(
            StaffCompanion.insert(
              id: const Value('s1'),
              kind: 'barber',
              name: 'x',
              role: 'x',
              workHours: 'x',
              weeklyOff: 0,
              hiredMonth: '2026-01',
            ),
          );
      await db
          .into(db.staffDays)
          .insert(StaffDaysCompanion.insert(staffId: 's1', date: '2026-12-03'));
      await expectLater(
        db
            .into(db.staffDays)
            .insert(
              StaffDaysCompanion.insert(staffId: 's1', date: '2026-12-03'),
            ),
        throwsA(anything),
      );
      // Unmarking a day is an update, never a delete.
      await (db.update(
        db.staffDays,
      )).write(const StaffDaysCompanion(off: Value(true)));
      expect((await db.select(db.staffDays).get()).single.off, isTrue);
    });

    test('a second tenant cannot open while one is open', () async {
      expect(() => AppDb.memory(tenantId: 'salon2'), throwsStateError);
      await expectLater(
        AppDb.open(file, _key(), tenantId: 'salon2'),
        throwsStateError,
      );
      expect(file.existsSync(), isFalse);
    });

    test('the tenant frees up after close', () async {
      await db.close();
      final other = AppDb.memory(tenantId: 'salon2');
      await _addCustomer(other, _name);
      expect(
        (await other.select(other.customers).get()).single.tenantId,
        'salon2',
      );
      await other.close();
      db = AppDb.memory(tenantId: 'salon1');
    });
  });

  group('DpapiKeyStore', () {
    late DpapiKeyStore store;
    setUp(() => store = DpapiKeyStore(dir));

    test('creates a 32 byte key and returns the same one next time', () async {
      final k = await store.readOrCreate('salon');
      expect(k.length, 32);
      expect(await store.readOrCreate('salon'), k);
      expect(await DpapiKeyStore(dir).readOrCreate('salon'), k);
      expect(k.any((b) => b != 0), isTrue);
    });

    test('different names give different keys', () async {
      expect(
        await store.readOrCreate('a'),
        isNot(await store.readOrCreate('b')),
      );
    });

    test('the file on disk does not contain the key bytes', () async {
      final k = await store.readOrCreate('salon');
      final files = dir.listSync().whereType<File>().toList();
      expect(files, isNotEmpty);
      for (final f in files) {
        expect(_contains(f.readAsBytesSync(), k), isFalse, reason: f.path);
        expect(_contains(f.readAsBytesSync(), _hex(k).codeUnits), isFalse);
      }
    });

    test('write replaces the key, atomically (no temp file left)', () async {
      await store.readOrCreate('salon');
      final k = _key(9);
      await store.write('salon', k);
      expect(await store.readOrCreate('salon'), k);
      expect(
        dir.listSync().map((e) => e.path.split(RegExp(r'[\\/]')).last),
        everyElement(isNot(endsWith('.tmp'))),
      );
    });

    test('write refuses a key that is not 32 bytes', () async {
      await expectLater(
        store.write('salon', Uint8List(16)),
        throwsArgumentError,
      );
    });

    test(
      'mayCreate false with no file throws KeyMissing and creates nothing',
      () async {
        await expectLater(
          store.readOrCreate('salon', mayCreate: false),
          throwsA(isA<KeyMissing>()),
        );
        expect(dir.listSync(), isEmpty);
      },
    );

    test(
      'a corrupted key file throws KeyUnreadable and is never overwritten',
      () async {
        await store.readOrCreate('salon');
        final f = dir.listSync().whereType<File>().single;
        final bytes = f.readAsBytesSync();
        bytes[bytes.length ~/ 2] ^= 0xff;
        f.writeAsBytesSync(bytes);
        final damaged = f.readAsBytesSync();

        await expectLater(
          store.readOrCreate('salon'),
          throwsA(isA<KeyUnreadable>()),
        );
        await expectLater(
          store.readOrCreate('salon', mayCreate: false),
          throwsA(isA<KeyUnreadable>()),
        );
        expect(f.readAsBytesSync(), damaged);
      },
    );

    test('garbage and empty key files throw KeyUnreadable untouched', () async {
      final f = File('${dir.path}/salon.key');
      f.writeAsBytesSync(List.generate(80, (i) => i));
      await expectLater(
        store.readOrCreate('salon'),
        throwsA(isA<KeyUnreadable>()),
      );
      expect(f.readAsBytesSync(), List.generate(80, (i) => i));
      f.writeAsBytesSync(const []);
      await expectLater(
        store.readOrCreate('salon'),
        throwsA(isA<KeyUnreadable>()),
      );
      expect(f.lengthSync(), 0);
    });

    test(
      'a key file of the wrong size throws KeyUnreadable untouched',
      () async {
        final f = File('${dir.path}/salon.key');
        f.writeAsBytesSync(DpapiKeyStore.protect(Uint8List(16)));
        final before = f.readAsBytesSync();
        await expectLater(
          store.readOrCreate('salon'),
          throwsA(isA<KeyUnreadable>()),
        );
        expect(f.readAsBytesSync(), before);
      },
    );

    test('names that are paths are refused', () async {
      await expectLater(store.readOrCreate('../x'), throwsArgumentError);
      await expectLater(store.readOrCreate(r'a\b'), throwsArgumentError);
      await expectLater(store.readOrCreate(''), throwsArgumentError);
    });

    test('a DPAPI key opens a database across a restart', () async {
      final k = await store.readOrCreate('salon');
      await (await AppDb.open(file, k, tenantId: 't')).close();
      final again = await DpapiKeyStore(
        dir,
      ).readOrCreate('salon', mayCreate: false);
      await (await AppDb.open(file, again, tenantId: 't')).close();
    });
  });

  group('MemoryKeyStore', () {
    test('creates, remembers, honours mayCreate', () async {
      final s = MemoryKeyStore();
      await expectLater(
        s.readOrCreate('a', mayCreate: false),
        throwsA(isA<KeyMissing>()),
      );
      final k = await s.readOrCreate('a');
      expect(k.length, 32);
      expect(await s.readOrCreate('a', mayCreate: false), k);
      await s.write('a', _key(3));
      expect(await s.readOrCreate('a'), _key(3));
      await expectLater(s.write('a', Uint8List(5)), throwsArgumentError);
    });
  });
}
