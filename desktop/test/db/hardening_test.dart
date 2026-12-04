import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/db/key_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import 'helpers.dart';

/// Rows that reach every table, so rules can be tried on real data.
class Seed {
  Seed(this.db);
  final AppDb db;

  Future<void> run() async {
    await db
        .into(db.customers)
        .insert(CustomersCompanion.insert(id: const Value('c1'), name: ali));
    await db
        .into(db.staff)
        .insert(
          StaffCompanion.insert(
            id: const Value('st1'),
            kind: 'barber',
            name: 'x',
            role: 'x',
            workHours: 'x',
            weeklyOff: 0,
            hiredMonth: '2026-01',
          ),
        );
    await db
        .into(db.services)
        .insert(ServicesCompanion.insert(id: const Value('sv1'), name: 'cut'));
    await db
        .into(db.bookings)
        .insert(
          BookingsCompanion.insert(
            id: const Value('b1'),
            ref: 'R1',
            customerId: 'c1',
            staffId: 'st1',
            date: '2026-12-03',
            window: 1,
            serviceIds: '[]',
            source: 'desk',
          ),
        );
    await db
        .into(db.sales)
        .insert(
          SalesCompanion.insert(
            id: const Value('sa1'),
            customerId: 'c1',
            bookingId: const Value('b1'),
            date: '2026-12-03',
            at: DateTime.utc(2026, 12, 3),
            total: 100,
          ),
        );
    await db
        .into(db.saleItems)
        .insert(
          SaleItemsCompanion.insert(
            id: const Value('si1'),
            saleId: 'sa1',
            kind: 'service',
            refId: 'sv1',
            name: 'cut',
            price: 100,
          ),
        );
    await db
        .into(db.cuts)
        .insert(
          CutsCompanion.insert(
            id: const Value('cu1'),
            saleId: 'sa1',
            saleItemId: 'si1',
            customerId: 'c1',
            staffId: 'st1',
            serviceId: 'sv1',
            price: 100,
            share: 40,
            ruleJson: '{}',
            date: '2026-12-03',
            at: DateTime.utc(2026, 12, 3),
          ),
        );
    await db
        .into(db.payments)
        .insert(
          PaymentsCompanion.insert(
            id: const Value('p1'),
            saleId: 'sa1',
            date: '2026-12-03',
            method: 'cash',
            amount: 50000,
          ),
        );
    await db
        .into(db.receipts)
        .insert(
          ReceiptsCompanion.insert(
            id: const Value('r1'),
            number: 'N1',
            saleId: 'sa1',
          ),
        );
    await db
        .into(db.staffDays)
        .insert(StaffDaysCompanion.insert(staffId: 'st1', date: '2026-12-03'));
    await db
        .into(db.payRules)
        .insert(
          PayRulesCompanion.insert(
            staffId: 'st1',
            fromDate: '2026-12-01',
            json: '{}',
          ),
        );
    await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            id: const Value('pr1'),
            name: 'gel',
            buyPrice: 10,
            sellPrice: 20,
          ),
        );
    await db
        .into(db.stockMoves)
        .insert(
          StockMovesCompanion.insert(
            productId: 'pr1',
            qty: 5,
            reason: 'buy',
            date: '2026-12-03',
          ),
        );
    await db
        .into(db.cutHistory)
        .insert(
          CutHistoryCompanion.insert(
            cutId: 'cu1',
            at: DateTime.utc(2026, 12, 3),
            reason: 'fix',
            oldJson: '{}',
            newJson: '{}',
          ),
        );
    await db
        .into(db.expenses)
        .insert(
          ExpensesCompanion.insert(date: '2026-12-03', name: 'soap', amount: 5),
        );
    await db
        .into(db.advances)
        .insert(
          AdvancesCompanion.insert(
            staffId: 'st1',
            date: '2026-12-03',
            amount: 5,
          ),
        );
    await db
        .into(db.salaryPayments)
        .insert(
          SalaryPaymentsCompanion.insert(
            staffId: 'st1',
            month: '2026-12',
            date: '2026-12-03',
            amount: 5,
          ),
        );
    await db
        .into(db.dayCloses)
        .insert(
          DayClosesCompanion.insert(
            date: '2026-12-03',
            at: DateTime.utc(2026, 12, 3),
            expected: 1,
            counted: 1,
            difference: 0,
          ),
        );
    await db
        .into(db.auditLog)
        .insert(
          AuditLogCompanion.insert(
            at: DateTime.utc(2026, 12, 3),
            action: 'x',
            ok: true,
          ),
        );
  }
}

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('salon_hard_test');
    file = File('${dir.path}/salon.db');
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      fail('a file stayed locked after close()');
    }
  });

  group('rules on real rows (memory)', () {
    late AppDb db;
    setUp(() async {
      db = AppDb.memory(tenantId: 'salon1');
      await Seed(db).run();
    });
    tearDown(() => db.close());

    test('INSERT OR REPLACE cannot delete a payment', () async {
      await expectLater(
        db.customStatement(
          "INSERT OR REPLACE INTO payments (id, tenantId, createdAt, "
          "updatedAt, saleId, date, method, amount, given) VALUES "
          "('p1', 'salon1', 0, 0, 'sa1', '2026-12-03', 'cash', 1, 0)",
        ),
        failsWith('rows are never deleted'),
      );
      final r = await db.customSelect('SELECT amount FROM payments').get();
      expect(r.single.read<int>('amount'), 50000);
    });

    test(
      'INSERT OR REPLACE cannot replace a receipt of the same number',
      () async {
        await expectLater(
          db.customStatement(
            "INSERT OR REPLACE INTO receipts (id, tenantId, createdAt, "
            "updatedAt, number, saleId) VALUES "
            "('r2', 'salon1', 0, 0, 'N1', 'sa1')",
          ),
          failsWith('rows are never deleted'),
        );
        final r = await db.customSelect('SELECT id FROM receipts').get();
        expect(r.map((e) => e.read<String>('id')), ['r1']);
      },
    );

    test(
      'updates still work and the updatedAt trigger does not loop',
      () async {
        final before = (await db.select(db.payments).get()).single;
        await Future<void>.delayed(const Duration(milliseconds: 3));
        await (db.update(
          db.payments,
        )).write(const PaymentsCompanion(amount: Value(70000)));
        final after = (await db.select(db.payments).get()).single;
        expect(after.amount, 70000);
        expect(after.updatedAt.isAfter(before.updatedAt), isTrue);
      },
    );

    test(
      'a sale item can be recorded once per cut, a booking once per sale',
      () async {
        await expectLater(
          db
              .into(db.cuts)
              .insert(
                CutsCompanion.insert(
                  saleId: 'sa1',
                  saleItemId: 'si1',
                  customerId: 'c1',
                  staffId: 'st1',
                  serviceId: 'sv1',
                  price: 1,
                  share: 1,
                  ruleJson: '{}',
                  date: '2026-12-03',
                  at: DateTime.utc(2026),
                ),
              ),
          failsWith('UNIQUE constraint failed: cuts.saleItemId'),
        );
        await expectLater(
          db
              .into(db.sales)
              .insert(
                SalesCompanion.insert(
                  customerId: 'c1',
                  bookingId: const Value('b1'),
                  date: '2026-12-03',
                  at: DateTime.utc(2026),
                  total: 1,
                ),
              ),
          failsWith('UNIQUE constraint failed: sales.bookingId'),
        );
        await expectLater(
          db
              .into(db.receipts)
              .insert(ReceiptsCompanion.insert(number: 'N1', saleId: 'sa1')),
          failsWith('UNIQUE constraint failed: receipts.tenantId'),
        );
        await expectLater(
          db
              .into(db.bookings)
              .insert(
                BookingsCompanion.insert(
                  ref: 'R1',
                  customerId: 'c1',
                  staffId: 'st1',
                  date: '2026-12-03',
                  window: 2,
                  serviceIds: '[]',
                  source: 'bot',
                ),
              ),
          failsWith('UNIQUE constraint failed: bookings.tenantId'),
        );
        // Sales without a booking are many.
        for (var i = 0; i < 2; i++) {
          await db
              .into(db.sales)
              .insert(
                SalesCompanion.insert(
                  customerId: 'c1',
                  date: '2026-12-03',
                  at: DateTime.utc(2026),
                  total: 1,
                ),
              );
        }
      },
    );

    test('word lists are checked on every table that has one', () async {
      await expectLater(
        db
            .into(db.payments)
            .insert(
              PaymentsCompanion.insert(
                saleId: 'sa1',
                date: '2026-12-03',
                method: 'gold',
                amount: 1,
              ),
            ),
        failsWith('CHECK constraint failed'),
      );
      await expectLater(
        db
            .into(db.bookings)
            .insert(
              BookingsCompanion.insert(
                ref: 'R9',
                customerId: 'c1',
                staffId: 'st1',
                date: '2026-12-03',
                window: 2,
                serviceIds: '[]',
                source: 'bot',
                status: const Value('lost'),
              ),
            ),
        failsWith('CHECK constraint failed'),
      );
      await expectLater(
        db
            .into(db.bookings)
            .insert(
              BookingsCompanion.insert(
                ref: 'R9',
                customerId: 'c1',
                staffId: 'st1',
                date: '2026-12-03',
                window: 2,
                serviceIds: '[]',
                source: 'phone',
              ),
            ),
        failsWith('CHECK constraint failed'),
      );
      await expectLater(
        db
            .into(db.saleItems)
            .insert(
              SaleItemsCompanion.insert(
                saleId: 'sa1',
                kind: 'gift',
                refId: 'x',
                name: 'x',
                price: 1,
              ),
            ),
        failsWith('CHECK constraint failed'),
      );
      await expectLater(
        db
            .into(db.cuts)
            .insert(
              CutsCompanion.insert(
                saleId: 'sa1',
                saleItemId: 'si1',
                customerId: 'c1',
                staffId: 'st1',
                serviceId: 'sv1',
                price: 1,
                share: 1,
                ruleJson: '{}',
                date: '2026-12-03',
                at: DateTime.utc(2026),
                status: const Value('lost'),
              ),
            ),
        failsWith('CHECK constraint failed'),
      );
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
        failsWith('CHECK constraint failed'),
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
                weeklyOff: -1,
                hiredMonth: '2026-01',
              ),
            ),
        failsWith('CHECK constraint failed'),
      );
    });

    test('foreign keys are enforced on payments, items and cuts', () async {
      await expectLater(
        db
            .into(db.payments)
            .insert(
              PaymentsCompanion.insert(
                saleId: 'nope',
                date: '2026-12-03',
                method: 'cash',
                amount: 1,
              ),
            ),
        failsWith('FOREIGN KEY constraint failed'),
      );
      await expectLater(
        db
            .into(db.saleItems)
            .insert(
              SaleItemsCompanion.insert(
                saleId: 'nope',
                kind: 'service',
                refId: 'x',
                name: 'x',
                price: 1,
              ),
            ),
        failsWith('FOREIGN KEY constraint failed'),
      );
      await expectLater(
        db
            .into(db.cuts)
            .insert(
              CutsCompanion.insert(
                saleId: 'sa1',
                saleItemId: 'nope',
                customerId: 'c1',
                staffId: 'st1',
                serviceId: 'sv1',
                price: 1,
                share: 1,
                ruleJson: '{}',
                date: '2026-12-03',
                at: DateTime.utc(2026),
              ),
            ),
        failsWith('FOREIGN KEY constraint failed'),
      );
    });

    test(
      'DELETE is refused on every table, and every table has a row',
      () async {
        // The tables come from the schema, so a new table cannot be forgotten.
        expect(db.allTables.length, greaterThanOrEqualTo(20));
        for (final t in db.allTables) {
          final name = t.actualTableName;
          final n = await rowCount(db, name);
          expect(n, greaterThan(0), reason: 'the seed has no row in $name');
          await expectLater(
            db.customStatement('DELETE FROM "$name"'),
            failsWith('rows are never deleted'),
            reason: name,
          );
          expect(await rowCount(db, name), n, reason: name);
        }
      },
    );
  });

  group('plain control', () {
    test('a plain SQLite file does show the name and the header', () {
      final f = File('${dir.path}/plain.db');
      final c = raw.sqlite3.openInMemory();
      c.close();
      final p = raw.sqlite3.open(f.path);
      p.execute('CREATE TABLE t (a TEXT)');
      p.execute("INSERT INTO t VALUES ('$ali')");
      p.close();
      final bytes = f.readAsBytesSync();
      expect(containsBytes(bytes, utf8Of(ali)), isTrue);
      expect(containsBytes(bytes, 'SQLite format 3'.codeUnits), isTrue);
    });
  });

  group('open: errors and untouched files', () {
    test('a locked file is not reported as a wrong key, and the app stays '
        'responsive meanwhile', () async {
      await (await AppDb.open(file, testKey(), tenantId: 'salon1')).close();
      final handle = file.openSync(mode: FileMode.append);
      handle.lockSync(FileLock.exclusive);
      var ticks = 0;
      final timer = Timer.periodic(
        const Duration(milliseconds: 5),
        (_) => ticks++,
      );
      try {
        await expectLater(
          AppDb.open(file, testKey(), tenantId: 'salon1'),
          throwsA(
            predicate(
              (Object e) => e is! WrongKey && e is! WrongTenant,
              'a lock error, not WrongKey or WrongTenant',
            ),
          ),
        );
      } finally {
        timer.cancel();
        handle.unlockSync();
        handle.closeSync();
      }
      expect(ticks, greaterThan(20), reason: 'the UI isolate was blocked');
    });

    test('a read error while checking the tenant is not turned into '
        'WrongTenant', () async {
      await (await AppDb.open(file, testKey(), tenantId: 'salon1')).close();
      final c = raw.sqlite3.open(file.path);
      AppDb.applyKey(c, testKey());
      c.execute('DROP TRIGGER settings_touch');
      c.execute('DROP TRIGGER settings_no_delete');
      c.execute('ALTER TABLE settings RENAME TO settings_old');
      c.close();
      await expectLater(
        AppDb.open(file, testKey(), tenantId: 'salon1'),
        throwsA(
          predicate(
            (Object e) =>
                e is! WrongTenant && e.toString().contains('settings'),
            'the real SQLite error',
          ),
        ),
      );
    });

    test(
      'a version 0 file with the tenant row of another salon is refused',
      () async {
        final c = raw.sqlite3.open(file.path);
        AppDb.applyKey(c, testKey());
        c.execute('CREATE TABLE settings (key TEXT, value TEXT)');
        c.execute("INSERT INTO settings VALUES ('$tenantSettingKey', 'other')");
        c.close();
        await expectLater(
          AppDb.open(file, testKey(), tenantId: 'salon1'),
          throwsA(isA<WrongTenant>()),
        );
      },
    );

    for (final step in ['tables', 'triggers', 'tenant']) {
      test(
        'first setup stopped after "$step" can be opened afterwards',
        () async {
          AppDb.debugCreateStep = (s) {
            if (s == step) throw StateError('power cut at $s');
          };
          try {
            await expectLater(
              AppDb.open(file, testKey(), tenantId: 'salon1'),
              failsWith('power cut'),
            );
          } finally {
            AppDb.debugCreateStep = null;
          }
          final db = await AppDb.open(file, testKey(), tenantId: 'salon1');
          await addCustomer(db, ali);
          final t = await db
              .customSelect(
                "SELECT count(*) AS c FROM settings WHERE key = '$tenantSettingKey'",
              )
              .getSingle();
          expect(t.read<int>('c'), 1);
          expect(await rowCount(db, 'customers'), 1);
          await db.close();
          // And it keeps its rules.
          final again = await AppDb.open(file, testKey(), tenantId: 'salon1');
          await expectLater(
            again.customStatement('DELETE FROM customers'),
            failsWith('rows are never deleted'),
          );
          await again.close();
        },
      );
    }

    for (final kind in ['newer schema', 'wrong tenant']) {
      test(
        'a refused file with a left-over -wal is not changed ($kind)',
        () async {
          final db = await AppDb.open(file, testKey(), tenantId: 'salon1');
          await addCustomer(db, ali);
          if (kind == 'newer schema') {
            await db.customStatement('PRAGMA user_version = 99');
          }
          // Copy while open: the copy has a -wal that was never merged.
          final copy = File('${dir.path}/copy.db');
          file.copySync(copy.path);
          File('${file.path}-wal').copySync('${copy.path}-wal');
          await db.close();
          final main = copy.readAsBytesSync();
          final wal = File('${copy.path}-wal').readAsBytesSync();
          expect(wal.length, greaterThan(4096));

          await expectLater(
            AppDb.open(
              copy,
              testKey(),
              tenantId: kind == 'newer schema' ? 'salon1' : 'salon2',
            ),
            throwsA(
              kind == 'newer schema' ? isA<NewerSchema>() : isA<WrongTenant>(),
            ),
          );
          expect(copy.readAsBytesSync(), main);
          final walAfter = File('${copy.path}-wal');
          expect(walAfter.existsSync(), isTrue);
          expect(walAfter.readAsBytesSync(), wal);
        },
      );
    }

    test('the key is checked again when the file is opened', () async {
      await (await AppDb.open(file, testKey(), tenantId: 'salon1')).close();
      AppDb.debugAfterPreflight = () async {
        final c = raw.sqlite3.open(file.path);
        AppDb.applyKey(c, testKey());
        c.execute(
          "UPDATE settings SET value = 'salon2' WHERE key = '$tenantSettingKey'",
        );
        c.close();
      };
      try {
        await expectLater(
          AppDb.open(file, testKey(), tenantId: 'salon1'),
          throwsA(isA<WrongTenant>()),
        );
      } finally {
        AppDb.debugAfterPreflight = null;
      }
    });
  });

  group('hot journal', () {
    /// An encrypted file in rollback-journal mode with a hot -journal, as a
    /// power cut during the first setup leaves it.
    File hotFile(Uint8List key) {
      final src = File('${dir.path}/src.db');
      final c = raw.sqlite3.open(src.path);
      AppDb.applyKey(c, key);
      c.execute('CREATE TABLE t (v TEXT)');
      c.execute("INSERT INTO t VALUES ('committed')");
      c.execute('PRAGMA cache_size = 1');
      c.execute('BEGIN');
      for (var i = 0; i < 300; i++) {
        c.execute('INSERT INTO t VALUES (?)', ['x' * 1000]);
      }
      final hot = File('${dir.path}/hot.db');
      src.copySync(hot.path);
      File('${src.path}-journal').copySync('${hot.path}-journal');
      c.execute('ROLLBACK');
      c.close();
      return hot;
    }

    int committedRows(File f, Uint8List key) {
      final c = raw.sqlite3.open(f.path);
      AppDb.applyKey(c, key);
      final n = c.select('SELECT count(*) AS n FROM t').single['n'] as int;
      c.close();
      return n;
    }

    test('the state is real: a read-only look at it fails with 776', () {
      final hot = hotFile(testKey());
      expect(File('${hot.path}-journal').lengthSync(), greaterThan(0));
      final c = raw.sqlite3.open(hot.path, mode: raw.OpenMode.readOnly);
      AppDb.applyKey(c, testKey());
      expect(
        () => c.select('SELECT count(*) FROM sqlite_master'),
        throwsA(
          isA<raw.SqliteException>().having(
            (e) => e.extendedResultCode,
            'code',
            776,
          ),
        ),
      );
      c.close();
    });

    test(
      'a file with a hot -journal opens: the journal is undone first',
      () async {
        final hot = hotFile(testKey());
        final db = await AppDb.open(hot, testKey(), tenantId: 'salon1');
        await addCustomer(db, ali);
        await db.close();
        expect(committedRows(hot, testKey()), 1);
      },
    );

    test('a hot -journal with a wrong key is refused and the file still '
        'opens with the right key', () async {
      final hot = hotFile(testKey(1));
      await expectLater(
        AppDb.open(hot, testKey(2), tenantId: 'salon1'),
        throwsA(isA<WrongKey>()),
      );
      final db = await AppDb.open(hot, testKey(1), tenantId: 'salon1');
      await db.close();
      expect(committedRows(hot, testKey(1)), 1);
    });
  });

  group('cipher and secrets', () {
    test('the schema number is one shared constant', () async {
      final db = AppDb.memory();
      expect(db.schemaVersion, appSchemaVersion);
      await db.close();
      await (await AppDb.open(file, testKey(), tenantId: 't')).close();
      final c = raw.sqlite3.open(file.path);
      AppDb.applyKey(c, testKey());
      c.execute('PRAGMA user_version = ${appSchemaVersion + 1}');
      c.close();
      await expectLater(
        AppDb.open(file, testKey(), tenantId: 't'),
        throwsA(isA<NewerSchema>()),
      );
    });

    test('an error from setting the key never contains the key', () {
      final c = raw.sqlite3.openInMemory(); // Keys are refused in memory.
      Object? caught;
      try {
        AppDb.applyKey(c, testKey());
      } catch (e) {
        caught = e;
      }
      c.close();
      expect(caught, isNotNull);
      expect(caught.toString(), isNot(contains(hexOf(testKey()))));
      expect(caught.toString(), isNot(contains('PRAGMA key')));
    });

    test('opening with a wrong key shows no key in the error', () async {
      await (await AppDb.open(file, testKey(1), tenantId: 't')).close();
      Object? caught;
      try {
        await AppDb.open(file, testKey(2), tenantId: 't');
      } catch (e) {
        caught = e;
      }
      expect(caught.toString(), isNot(contains(hexOf(testKey(2)))));
    });

    test('applyKey pins the cipher even when the connection default is '
        'another one', () async {
      final c = raw.sqlite3.open(file.path);
      // This connection would write aes256cbc without the pin.
      c.select("SELECT sqlite3mc_config('cipher', 'aes256cbc')");
      AppDb.applyKey(c, testKey());
      c.execute('CREATE TABLE t (v TEXT)');
      c.execute("INSERT INTO t VALUES ('x')");
      c.close();
      final r = raw.sqlite3.open(file.path);
      r.execute("PRAGMA cipher = 'chacha20'");
      r.execute('PRAGMA key = "x\'${hexOf(testKey())}\'"');
      expect(r.select('SELECT v FROM t').single['v'], 'x');
      r.close();
    });

    test('a file made with the library default cipher still opens', () async {
      final c = raw.sqlite3.open(file.path);
      c.execute('PRAGMA key = "x\'${hexOf(testKey())}\'"');
      c.execute('CREATE TABLE old (v TEXT)');
      c.execute("INSERT INTO old VALUES ('x')");
      c.close();
      final r = raw.sqlite3.open(file.path);
      AppDb.applyKey(r, testKey());
      expect(r.select('SELECT v FROM old').single['v'], 'x');
      r.close();
    });

    test('a plain SQLite header is recognised', () {
      final plain = Uint8List.fromList([
        ...'SQLite format 3'.codeUnits,
        0,
        ...List.filled(16, 1),
      ]);
      expect(AppDb.isPlainSqliteHeader(plain), isTrue);
      expect(AppDb.isPlainSqliteHeader(testKey()), isFalse);
      expect(AppDb.isPlainSqliteHeader(Uint8List(3)), isFalse);
    });

    test('a created database starts with no SQLite header on disk', () async {
      await (await AppDb.open(file, testKey(), tenantId: 't')).close();
      final head = file.readAsBytesSync().sublist(0, 16);
      expect(AppDb.isPlainSqliteHeader(Uint8List.fromList(head)), isFalse);
    });
  });

  group('DpapiKeyStore creation and replacement', () {
    late Directory keys;
    setUp(() => keys = Directory('${dir.path}/keys'));

    test('a creator that lost the race returns the winner key and replaces '
        'nothing', () async {
      final won = testKey(5);
      final loser = DpapiKeyStore(
        keys,
        afterMissingCheck: () {
          // Another app window creates the key right now.
          keys.createSync(recursive: true);
          File(
            '${keys.path}/salon.key',
          ).writeAsBytesSync(DpapiKeyStore.protect(won));
        },
      );
      final got = await loser.readOrCreate('salon');
      expect(got, won);
      expect(await DpapiKeyStore(keys).readOrCreate('salon'), won);
      expect(keys.listSync().whereType<File>().length, 1);
    });

    test('writes at the same moment never lose a key', () async {
      final first = await DpapiKeyStore(keys).readOrCreate('salon');
      final path = keys.path;
      final results = await Future.wait(
        List.generate(
          8,
          (i) => Isolate.run(() async {
            final store = DpapiKeyStore(Directory(path));
            final done = <Uint8List>[];
            for (var j = 0; j < 8; j++) {
              final k = Uint8List.fromList(List.filled(32, i * 8 + j + 1));
              await store.write('salon', k);
              done.add(k);
            }
            return done;
          }),
        ),
      );
      final found = <String>{};
      for (final f in keys.listSync().whereType<File>()) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        if (n == 'salon.key' || n.contains('.bak')) {
          found.add(hexOf(DpapiKeyStore.unprotect(f.readAsBytesSync())));
        }
      }
      expect(found, contains(hexOf(first)));
      for (final done in results) {
        expect(done.length, 8);
        for (final k in done) {
          expect(found, contains(hexOf(k)), reason: 'a written key is gone');
        }
      }
      // No temp files left behind.
      expect(
        keys.listSync().map((e) => e.path).where((p) => p.endsWith('.tmp')),
        isEmpty,
      );
    });

    test(
      'a failed write removes its temp file and keeps the first error',
      () async {
        final store = DpapiKeyStore(keys);
        await store.readOrCreate('salon');
        // A directory where the key file should be makes the write fail.
        File('${keys.path}/salon.key').deleteSync();
        Directory('${keys.path}/salon.key').createSync();
        await expectLater(
          store.write('salon', testKey(3)),
          throwsA(isA<KeyUnreadable>()),
        );
        expect(
          keys.listSync().map((e) => e.path).where((p) => p.endsWith('.tmp')),
          isEmpty,
        );
      },
    );

    test('six isolates creating at once all end with one key', () async {
      final path = keys.path;
      final results = await Future.wait(
        List.generate(
          6,
          (_) => Isolate.run(
            () => DpapiKeyStore(Directory(path)).readOrCreate('salon'),
          ),
        ),
      );
      for (final r in results) {
        expect(r, results.first);
      }
      expect(await DpapiKeyStore(keys).readOrCreate('salon'), results.first);
      expect(keys.listSync().map((e) => e.path.split(RegExp(r'[\\/]')).last), [
        'salon.key',
      ]);
    });

    test('a temp file left by a crash does not block creation', () async {
      keys.createSync(recursive: true);
      File('${keys.path}/salon.key.123.tmp').writeAsBytesSync([1, 2, 3]);
      final k = await DpapiKeyStore(keys).readOrCreate('salon');
      expect(k.length, 32);
      expect(await DpapiKeyStore(keys).readOrCreate('salon'), k);
    });

    test('write keeps a dated copy of a good key first', () async {
      final store = DpapiKeyStore(keys);
      final old = await store.readOrCreate('salon');
      final oldBytes = File('${keys.path}/salon.key').readAsBytesSync();
      await store.write('salon', testKey(9));
      expect(await store.readOrCreate('salon'), testKey(9));
      final copies = keys
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.bak'))
          .toList();
      expect(copies.length, 1);
      expect(copies.single.readAsBytesSync(), oldBytes);
      expect(DpapiKeyStore.unprotect(copies.single.readAsBytesSync()), old);
    });

    test('write keeps a copy of an unreadable key file too', () async {
      keys.createSync(recursive: true);
      final junk = Uint8List.fromList(List.generate(70, (i) => i));
      File('${keys.path}/salon.key').writeAsBytesSync(junk);
      await DpapiKeyStore(keys).write('salon', testKey(4));
      final copies = keys
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.bak'))
          .toList();
      expect(copies.single.readAsBytesSync(), junk);
      expect(await DpapiKeyStore(keys).readOrCreate('salon'), testKey(4));
    });

    test('two writes in one second keep both copies', () async {
      final store = DpapiKeyStore(keys);
      await store.write('salon', testKey(1));
      await store.write('salon', testKey(2));
      await store.write('salon', testKey(3));
      final copies = keys.listSync().whereType<File>().where(
        (f) => f.path.contains('.bak'),
      );
      expect(copies.length, 2);
    });
  });
}
