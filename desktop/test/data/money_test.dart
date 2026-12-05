import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/cut_repo.dart';
import 'package:salon_desk/data/money_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;

void main() {
  late AppDb db;
  late FakeClock clock;
  late StaffRepo staff;
  late SaleRepo sales;
  late CutRepo cuts;
  late MoneyRepo money;
  late String barber;
  late String barber2;
  late String service;

  Future<String> addBarber(PayRule rule, String name) => staff.add(
    kind: 'barber',
    name: name,
    role: 'barber',
    workHours: '9-5',
    weeklyOff: 5,
    rule: rule,
  );

  var seq = 0;
  Future<PaidSale> pay(int price, {String method = 'cash', String? by}) =>
      sales.pay(
        requestId: 'req-${seq++}',
        customerName: 'Ali',
        items: [
          CartItem(
            kind: 'service',
            refId: service,
            name: 'svc',
            price: price,
            staffId: by ?? barber,
          ),
        ],
        discount: 0,
        method: method,
        given: price,
      );

  Future<String> cutIdOf(PaidSale p) async => (await (db.select(
    db.cuts,
  )..where((c) => c.saleId.equals(p.saleId))).getSingle()).id;

  setUp(() async {
    db = AppDb.memory();
    clock = FakeClock(DateTime(2026, 5, 10, 14));
    staff = StaffRepo(db, clock);
    sales = SaleRepo(db, clock, staff);
    cuts = CutRepo(db, clock, staff);
    money = MoneyRepo(db, clock, staff);
    barber = await addBarber(PercentRule(40), 'Barber A');
    barber2 = await addBarber(PercentRule(50), 'Barber B');
    service =
        (await db
                .into(db.services)
                .insertReturning(ServicesCompanion.insert(name: 'cut')))
            .id;
  });

  tearDown(() => db.close());

  test('drawer = 50000 + cash - expenses - advances - salaries; card, '
      'InstaPay and wallet are not in it', () async {
    await pay(15000);
    await pay(8000, method: 'card', by: barber2);
    await pay(7000, method: 'instapay', by: barber2);
    await pay(6000, method: 'wallet', by: barber2);
    expect(await money.addExpense(name: 'soap', amount: 2000), isTrue);
    await money.addAdvance(barber2, 3000);
    final slip = await money.paySalary(barber, '2026-05');
    expect(slip.amount, 6000);

    final d = await money.drawer('2026-05-10');
    expect(d.opening, 50000);
    expect(d.cash, 15000);
    expect(d.expenses, 2000);
    expect(d.advances, 3000);
    expect(d.salaries, 6000);
    expect(d.expected, 50000 + 15000 - 2000 - 3000 - 6000);

    final day = await money.day('2026-05-10');
    expect(day.incomeByMethod, {
      'cash': 15000,
      'card': 8000,
      'instapay': 7000,
      'wallet': 6000,
    });
    expect(day.expenses, 2000);
    final a = day.barbers.firstWhere((b) => b.staffId == barber);
    expect([a.count, a.income, a.share], [1, 15000, 6000]);
    final b = day.barbers.firstWhere((b) => b.staffId == barber2);
    expect([b.count, b.income, b.share], [3, 21000, 10500]);
  });

  test('closing with a wrong count saves the difference', () async {
    await pay(15000);
    final c = await money.closeDay(64000);
    expect(c.date, '2026-05-10');
    expect(c.expected, 65000);
    expect(c.counted, 64000);
    expect(c.difference, -1000);
    final rows = await db.select(db.dayCloses).get();
    expect(rows, hasLength(1));
  });

  test('editExpense on a closed day returns false and changes nothing; '
      'a backdated expense on a closed day is refused', () async {
    await money.addExpense(name: 'soap', amount: 2000);
    final id = (await db.select(db.expenses).getSingle()).id;
    expect(await money.editExpense(id, name: 'soap2', amount: 2500), isTrue);
    expect((await db.select(db.expenses).getSingle()).amount, 2500);

    await money.closeDay(50000);
    expect(await money.editExpense(id, name: 'x', amount: 9999), isFalse);
    final row = await db.select(db.expenses).getSingle();
    expect([row.name, row.amount], ['soap2', 2500]);

    // Dated today after closing is allowed (the day can be closed again).
    expect(await money.addExpense(name: 'late', amount: 100), isTrue);
    // Backdated to an earlier closed day is refused.
    clock.now = DateTime(2026, 5, 11, 14);
    expect(
      await money.addExpense(name: 'old', amount: 100, date: '2026-05-10'),
      isFalse,
    );
    expect(await db.select(db.expenses).get(), hasLength(2));
    // An open day still takes expenses.
    expect(
      await money.addExpense(name: 'ok', amount: 100, date: '2026-05-09'),
      isTrue,
    );
  });

  test("an old cut edited after its day closed changes today's drawer and "
      "not that day's", () async {
    final p = await pay(15000);
    await money.closeDay(65000);
    final before = await money.drawer('2026-05-10');
    expect(before.expected, 65000);

    clock.now = DateTime(2026, 5, 11, 14);
    final res = await cuts.edit(
      await cutIdOf(p),
      CutEdit(
        customerName: 'Ali',
        staffId: barber,
        serviceId: service,
        date: '2026-05-10',
        method: 'cash',
        price: 20000,
        minuteOfDay: 840,
      ),
      reason: 'wrong price',
      settled: true,
      newReceipt: false,
    );
    expect(res, isA<Edited>());

    expect((await money.drawer('2026-05-10')).expected, 65000);
    expect((await money.drawer('2026-05-11')).expected, 50000 + 5000);
  });

  test('after paySalary the due is 0; cancelling an already paid cut '
      'makes the due negative by its share', () async {
    final p = await pay(15000);
    var w = await money.wage(barber, '2026-05');
    expect(w.due, 6000);
    final slip = await money.paySalary(barber, '2026-05');
    expect(slip.amount, 6000);
    expect(slip.staffId, barber);
    expect(slip.month, '2026-05');
    w = await money.wage(barber, '2026-05');
    expect(w.due, 0);
    expect(w.paid, 6000);

    final res = await cuts.cancel(await cutIdOf(p), reason: 'wrong one');
    expect(res, isA<Edited>());
    w = await money.wage(barber, '2026-05');
    expect(w.due, -6000);
  });

  test('paying when due is 0 or less is refused and writes nothing', () async {
    await expectLater(
      money.paySalary(barber, '2026-05'),
      throwsA(isA<NothingToPay>()),
    );
    final p = await pay(15000);
    await money.paySalary(barber, '2026-05');
    await expectLater(
      money.paySalary(barber, '2026-05'),
      throwsA(isA<NothingToPay>()),
    );
    await cuts.cancel(await cutIdOf(p), reason: 'wrong one');
    await expectLater(
      money.paySalary(barber, '2026-05'),
      throwsA(isA<NothingToPay>()),
    );
    expect(await db.select(db.salaryPayments).get(), hasLength(1));
  });

  test('advances and salary count in the running balance', () async {
    final s = await addBarber(SalaryRule(300000), 'Worker');
    await money.addAdvance(s, 50000);
    var w = await money.wage(s, '2026-05');
    expect([w.base, w.advances, w.due], [300000, 50000, 250000]);
    final slip = await money.paySalary(s, '2026-05');
    expect(slip.amount, 250000);
    expect((await money.wage(s, '2026-05')).due, 0);
    expect(() => money.addAdvance(s, 0), throwsArgumentError);
    expect(() => money.addAdvance(s, -5), throwsArgumentError);
  });

  test(
    'a sale after closing is allowed and the day can be closed again',
    () async {
      await pay(15000);
      final first = await money.closeDay(65000);
      expect(first.difference, 0);
      await pay(5000);
      final second = await money.closeDay(70000);
      expect(second.expected, 70000);
      expect(second.difference, 0);
      final rows = await db.select(db.dayCloses).get();
      expect(rows, hasLength(2));
      expect(rows.map((r) => r.date).toSet(), {'2026-05-10'});
      // The first close row is untouched.
      expect(rows.firstWhere((r) => r.id == first.id).expected, 65000);
    },
  );

  test('closing at 12:40 AM closes the day before', () async {
    await pay(15000);
    clock.now = DateTime(2026, 5, 11, 0, 40);
    final c = await money.closeDay(65000);
    expect(c.date, '2026-05-10');
    expect(c.expected, 65000);
  });

  group('fix round 1', () {
    test('pay later month then earlier month is refused; one row', () async {
      await pay(15000);
      clock.now = DateTime(2026, 6, 2, 14);
      await money.paySalary(barber, '2026-06');
      await expectLater(
        money.paySalary(barber, '2026-05'),
        throwsA(isA<SalaryRefused>()),
      );
      expect(await db.select(db.salaryPayments).get(), hasLength(1));
    });

    test('future and malformed months are refused', () async {
      await pay(15000);
      for (final m in ['2026-06', '2026-5', 'abc', '2026-13', '']) {
        await expectLater(
          money.paySalary(barber, m),
          throwsA(isA<SalaryRefused>()),
          reason: m,
        );
      }
      expect(await db.select(db.salaryPayments).get(), isEmpty);
    });

    test('paying the current month twice is NothingToPay', () async {
      await pay(15000);
      await money.paySalary(barber, '2026-05');
      await expectLater(
        money.paySalary(barber, '2026-05'),
        throwsA(isA<NothingToPay>()),
      );
    });

    test('unknown staff is refused', () async {
      await expectLater(money.addAdvance('nope', 100), throwsArgumentError);
      await expectLater(
        money.paySalary('nope', '2026-05'),
        throwsArgumentError,
      );
      expect(await db.select(db.advances).get(), isEmpty);
    });

    test('barbers are sorted by name', () async {
      await pay(8000, by: barber2);
      await pay(15000);
      final names = [
        for (final b in (await money.day('2026-05-10')).barbers) b.staffId,
      ];
      expect(names, [barber, barber2]);
    });

    test('slip fields are exact', () async {
      final s = await addBarber(SalaryRule(300000), 'Worker');
      await money.addAdvance(s, 50000);
      final slip = await money.paySalary(s, '2026-05');
      expect(
        [
          slip.staffName,
          slip.base,
          slip.shares,
          slip.carry,
          slip.advances,
          slip.paidBefore,
          slip.date,
          slip.month,
        ],
        ['Worker', 300000, 0, 0, 50000, 0, '2026-05-10', '2026-05'],
      );
    });

    test('a changed opening setting moves the drawer', () async {
      await writeSetting(db, 'openingCash', '10000');
      expect((await money.drawer('2026-05-10')).expected, 10000);
    });

    test('cash refund and method move in the drawer', () async {
      final p = await pay(15000);
      final id = await cutIdOf(p);
      clock.now = DateTime(2026, 5, 11, 14);
      await cuts.edit(
        id,
        CutEdit(
          customerName: 'Ali',
          staffId: barber,
          serviceId: service,
          date: '2026-05-10',
          method: 'card',
          price: 15000,
          minuteOfDay: 840,
        ),
        reason: 'wrong method',
        settled: true,
        newReceipt: false,
      );
      final d = await money.drawer('2026-05-11');
      expect(d.cash, -15000);
      expect((await money.day('2026-05-11')).incomeByMethod['card'], 15000);
    });

    test('a cut at 2 AM on the 1st belongs to the previous month', () async {
      clock.now = DateTime(2026, 6, 1, 2);
      await pay(15000);
      expect((await money.wage(barber, '2026-05')).shares, 6000);
      expect((await money.wage(barber, '2026-06')).shares, 0);
    });

    test('a barber who started mid-month and one who left', () async {
      final s = await addBarber(SalaryRule(100000), 'Mid');
      expect((await money.wage(s, '2026-05')).base, 100000);
      expect((await money.wage(s, '2026-04')).base, 0);
      clock.now = DateTime(2026, 7, 1, 14);
      expect((await money.wage(s, '2026-07')).carry, 200000);
    });

    test('wage for a month with no base is 0 base', () async {
      final w = await money.wage(barber, '2026-02');
      expect([w.base, w.due], [0, 0]);
    });

    test('day() leaves out a cancelled cut', () async {
      final p = await pay(15000);
      await cuts.cancel(await cutIdOf(p), reason: 'wrong one');
      final b = (await money.day('2026-05-10')).barbers;
      expect(b, isEmpty);
    });
  });
}
