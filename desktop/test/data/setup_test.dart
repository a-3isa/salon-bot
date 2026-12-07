import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/strings.dart';

void main() {
  late AppDb db;
  late FakeClock clock;
  late SettingsRepo settings;
  late CatalogRepo catalog;
  late StaffRepo staff;

  setUp(() {
    db = AppDb.memory();
    clock = FakeClock(DateTime.utc(2026, 5, 10, 12));
    settings = SettingsRepo(db);
    catalog = CatalogRepo(db, clock);
    staff = StaffRepo(db, clock);
  });

  tearDown(() => db.close());

  Future<String> addBarber(String name, {PayRule? rule, String? hiredMonth}) =>
      staff.add(
        kind: 'barber',
        name: name,
        role: 'barber',
        workHours: '9-5',
        weeklyOff: 5,
        rule: rule ?? PercentRule(40),
        hiredMonth: hiredMonth,
      );

  Future<void> addBooking(
    String staffId,
    String date, {
    String status = 'open',
  }) async {
    final c = await db
        .into(db.customers)
        .insertReturning(CustomersCompanion.insert(name: 'c'));
    await db
        .into(db.bookings)
        .insert(
          BookingsCompanion.insert(
            ref: 'R$date$status$staffId',
            customerId: c.id,
            staffId: staffId,
            date: date,
            window: 0,
            serviceIds: '[]',
            source: 'desk',
            status: Value(status),
          ),
        );
  }

  group('settings', () {
    test('defaults: capacity 3, 780 to 1500, 120 minutes, 7 days ahead, '
        'day starts 360, opening cash 50000', () async {
      final s = await settings.load();
      expect(s.capacity, 3);
      expect(s.openMinute, 780);
      expect(s.closeMinute, 1500);
      expect(s.windowLength, 120);
      expect(s.daysAhead, 7);
      expect(s.dayStartMinute, 360);
      expect(s.openingCash, 50000);
      expect(s.theme, 'signboard');
      expect(s.edition, 'offline');
      expect(s.printer, '');
      expect(s.logo, isNull);
      expect(s.tenantId, 'test');
    });

    test(
      'save then load returns the saved values and keeps the tenant',
      () async {
        final s = await settings.load();
        s.capacity = 5;
        s.name = 'X';
        s.logo = Uint8List.fromList([1, 2, 3]);
        s.tenantId = 'other';
        await settings.save(s);
        final back = await settings.load();
        expect(back.capacity, 5);
        expect(back.name, 'X');
        expect(back.logo, [1, 2, 3]);
        expect(back.tenantId, 'test');
        expect((await settings.watch().first).capacity, 5);
      },
    );
  });

  group('catalog', () {
    test('a new database has the 8 default services from spec section 10, '
        'in that order, all with no price and both switches off', () async {
      final list = await catalog.watchServices().first;
      expect(list.map((s) => s.name).toList(), S.defaultServices);
      expect(list.length, 8);
      expect(list.every((s) => s.price == null), isTrue);
      expect(list.every((s) => !s.showInApp && !s.showInBot), isTrue);
    });

    test(
      'seeding runs once: an added service stays, nothing is re-seeded',
      () async {
        await catalog.watchServices().first;
        final other = CatalogRepo(db, clock);
        final list = await other.watchServices().first;
        expect(list.length, 8);
      },
    );

    test('a service with no price cannot have showInApp or showInBot on '
        '(needsPrice)', () async {
      final s = (await catalog.watchServices().first).first;
      expect(
        await catalog.saveService(s.copyWith(showInApp: true)),
        SaveServiceResult.needsPrice,
      );
      expect(
        await catalog.saveService(s.copyWith(showInBot: true)),
        SaveServiceResult.needsPrice,
      );
      expect(
        await catalog.saveService(s.copyWith(name: '  ')),
        SaveServiceResult.noName,
      );
      expect(
        await catalog.saveService(
          s.copyWith(price: const Value(5000), showInApp: true),
        ),
        SaveServiceResult.ok,
      );
      final first = (await catalog.watchServices().first).first;
      expect(first.price, 5000);
      expect(first.showInApp, isTrue);
    });

    test('watchServices(shownInApp: true) skips hidden services; '
        'watchServices() lists all', () async {
      final all = await catalog.watchServices().first;
      await catalog.saveService(
        all[1].copyWith(price: const Value(3000), showInApp: true),
      );
      final shown = await catalog.watchServices(shownInApp: true).first;
      expect(shown.map((s) => s.id), [all[1].id]);
      expect((await catalog.watchServices().first).length, 8);
    });

    test('addStock(10) raises qty by 10 and adds one expense', () async {
      final p = Product(
        id: 'p1',
        tenantId: db.tenantId,
        createdAt: clock.nowUtc(),
        updatedAt: clock.nowUtc(),
        name: 'Gel',
        minQty: 2,
        buyPrice: 1500,
        sellPrice: 2500,
        active: true,
      );
      await catalog.saveProduct(p);
      expect((await catalog.watchProducts().first).single.qty, 0);
      await catalog.addStock('p1', 10);
      final row = (await catalog.watchProducts().first).single;
      expect(row.qty, 10);
      expect(row.product.name, 'Gel');
      final ex = await db.select(db.expenses).get();
      expect(ex.length, 1);
      expect(ex.single.amount, 15000);
      expect(ex.single.date, '2026-05-10');
    });
  });

  group('staff', () {
    test(
      'removing a barber with a future open booking returns hasBookings',
      () async {
        final a = await addBarber('a');
        await addBarber('b');
        await addBooking(a, '2026-05-12');
        expect(await staff.remove(a), RemoveResult.hasBookings);
        expect(
          (await db.select(db.staff).get()).every((s) => s.active),
          isTrue,
        );
      },
    );

    test('a past, done or cancelled booking does not block removal', () async {
      final a = await addBarber('a');
      await addBarber('b');
      await addBooking(a, '2026-05-01');
      await addBooking(a, '2026-05-12', status: 'cancelled');
      await addBooking(a, '2026-05-13', status: 'done');
      expect(await staff.remove(a), RemoveResult.ok);
      final row = await (db.select(
        db.staff,
      )..where((s) => s.id.equals(a))).getSingle();
      expect(row.active, isFalse);
      expect(row.leftMonth, '2026-05');
    });

    test('removing the only barber returns lastBarber', () async {
      final a = await addBarber('a');
      expect(await staff.remove(a), RemoveResult.lastBarber);
    });

    test(
      'a new pay rule applies from today and old dates keep the old rule',
      () async {
        final a = await addBarber('a', rule: PercentRule(40));
        await staff.setPayRule(a, SalaryRule(300000));
        expect(await staff.ruleOn(a, '2026-05-10'), SalaryRule(300000));
        expect(await staff.ruleOn(a, '2026-05-09'), PercentRule(40));
        expect(await staff.ruleOn(a, '2026-01-01'), PercentRule(40));
        expect((await db.select(db.payRules).get()).length, 2);
      },
    );

    test(
      'baseByMonth is 0 for a PercentRule barber; a barber changed from '
      'salary to percentage during a month has base 0 for that month',
      () async {
        final p = await addBarber(
          'p',
          rule: PercentRule(40),
          hiredMonth: '2026-04',
        );
        expect(await staff.baseByMonth(p), {'2026-04': 0, '2026-05': 0});

        final s = await addBarber(
          's',
          rule: SalaryRule(300000),
          hiredMonth: '2026-05',
        );
        expect(await staff.baseByMonth(s), {'2026-05': 300000});
        await staff.setPayRule(s, PercentRule(30));
        expect(await staff.baseByMonth(s), {'2026-05': 0});
      },
    );

    test('baseByMonth keeps the old salary for past months after a change, '
        'and starts at hiredMonth', () async {
      final a = await addBarber(
        'a',
        rule: SalaryRule(300000),
        hiredMonth: '2026-02',
      );
      clock.now = DateTime.utc(2026, 4, 15, 12);
      await staff.setPayRule(a, SalaryRule(400000));
      clock.now = DateTime.utc(2026, 5, 10, 12);
      expect(await staff.baseByMonth(a), {
        '2026-02': 300000,
        '2026-03': 300000,
        '2026-04': 400000,
        '2026-05': 400000,
      });
    });

    test('baseByMonth stops at leftMonth', () async {
      final a = await addBarber(
        'a',
        rule: SalaryRule(100),
        hiredMonth: '2026-03',
      );
      await addBarber('b');
      clock.now = DateTime.utc(2026, 4, 20, 12);
      expect(await staff.remove(a), RemoveResult.ok);
      clock.now = DateTime.utc(2026, 5, 10, 12);
      expect(await staff.baseByMonth(a), {'2026-03': 100, '2026-04': 100});
    });

    test('monthKeys spans year ends', () {
      expect(monthKeys('2025-11', '2026-02'), [
        '2025-11',
        '2025-12',
        '2026-01',
        '2026-02',
      ]);
    });

    test('days off: weekly day, explicit mark, and explicit unmark', () async {
      final a = await addBarber('a'); // weeklyOff 5 = Friday
      final row = await (db.select(
        db.staff,
      )..where((s) => s.id.equals(a))).getSingle();
      // 2026-05-08 is a Friday, 2026-05-09 a Saturday.
      expect(await staff.isOff(row, '2026-05-08'), isTrue);
      expect(await staff.isOff(row, '2026-05-09'), isFalse);
      await staff.setOff(a, '2026-05-09', true);
      expect(await staff.isOff(row, '2026-05-09'), isTrue);
      await staff.setOff(a, '2026-05-09', false);
      expect(await staff.isOff(row, '2026-05-09'), isFalse);
      await staff.setOff(a, '2026-05-08', false);
      expect(await staff.isOff(row, '2026-05-08'), isFalse);
      expect((await db.select(db.staffDays).get()).length, 2);
    });

    test('watch(kind) lists only that kind and hides removed staff', () async {
      await addBarber('a');
      final b = await addBarber('b');
      await staff.add(
        kind: 'worker',
        name: 'w',
        role: 'cleaner',
        workHours: '9-5',
        weeklyOff: 5,
        rule: SalaryRule(100000),
      );
      expect((await staff.watch('barber').first).length, 2);
      expect((await staff.watch('worker').first).length, 1);
      await staff.remove(b);
      expect((await staff.watch('barber').first).length, 1);
    });
  });
}
