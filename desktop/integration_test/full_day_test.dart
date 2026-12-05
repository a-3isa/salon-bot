// One whole working day, start to end, on a real encrypted database file in a
// temporary folder, with the real repositories and the real backup service.
//
// Every expected number below was worked out by hand, in whole piastres
// (100 = 1 pound), and is written next to its arithmetic. No expected value is
// ever read back from the code under test. If a check fails, do not change the
// number to match the code: redo the arithmetic against the spec first.
//
// What is real: AppDb (encrypted file), SettingsRepo, CatalogRepo, StaffRepo,
// BookingRepo, SaleRepo, CutRepo, MoneyRepo, AdminLock and BackupService (its
// recovery code and restore). What is cheap on purpose: the backup key cost
// (BackupKdf with 64 KiB, one round, instead of the production cost; the real
// cost is covered in test/backup) and an in-memory key store instead of the
// Windows DPAPI one. The test does not print and does not open a file picker:
// the backup service takes a File and the receipts are read as data
// (ReceiptData), so no printer or dialog is involved and nothing can wait for
// a person.
//
// THE DAY (work day 2026-12-07, a Monday; the work day changes at 6 AM)
//
// Settings: opening cash 100000 (1000 pounds), fixed.
// Prices:   haircut H = 15000, beard B = 8000, steam S = 5000.
// Barbers:  A 40 percent, K 50 percent, M a fixed salary of 50000 a month
//           (a salary earns a share of 0 per cut, but his cuts still count).
//
// Sales (all on the 7th unless said):
//   1  A haircut 15000, no discount, cash, hands over 20000.     total 15000
//   2  K haircut 15000 + beard 8000 = 23000, discount 3000, card. total 20000
//   3  M haircut 15000 + steam 5000 = 20000, instapay.            total 20000
//   4  A haircut 15000, walk-in, cash, at 01:30 on the 8th (still the 7th).
//   5  M haircut 15000, wallet, at 06:00 on the 8th (the new work day).
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show CustomExpression, OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:salon_desk/backup/backup_service.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/cut_repo.dart';
import 'package:salon_desk/data/money_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/setup_state.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/db/key_store.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';

const day1 = '2026-12-07';
const day2 = '2026-12-08';
const month = '2026-12';
const tenant = 'full-day-salon';
const password = '4321';
const recoveryCode = 'ABCDEFGHJKLMNPQRSTUV';
const otherCode = 'ABCDEFGHJKLMNPQRSTUW';

/// Cheap on purpose (see the top of the file).
const fastKdf = BackupKdf(memoryKiB: 64, iterations: 1, parallelism: 1);

/// A local time on December [d] 2026. Local on purpose: the work day is
/// worked out from local time, so the test must not depend on the time zone.
DateTime at(int d, int h, int m) => DateTime(2026, 12, d, h, m);

/// The repositories of one open database.
class Repos {
  Repos(this.db, Clock clock)
    : staff = StaffRepo(db, clock),
      catalog = CatalogRepo(db, clock) {
    bookings = BookingRepo(db, clock, staff);
    sales = SaleRepo(db, clock, staff);
    cuts = CutRepo(db, clock, staff);
    money = MoneyRepo(db, clock, staff);
  }

  final AppDb db;
  final StaffRepo staff;
  final CatalogRepo catalog;
  late final BookingRepo bookings;
  late final SaleRepo sales;
  late final CutRepo cuts;
  late final MoneyRepo money;
}

Future<int> countOf(Future<List<Object?>> rows) async => (await rows).length;

/// Every payment row, oldest first, as `date method amount`.
Future<List<String>> paymentRows(AppDb db) async {
  final rows =
      await (db.select(db.payments)..orderBy([
            (p) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
          ]))
          .get();
  return [for (final p in rows) '${p.date} ${p.method} ${p.amount}'];
}

/// What one barber did on a day: cuts that count, price sum, share sum.
typedef BarberFigures = (int count, int income, int share);

Future<void> expectDay(
  Repos r,
  String date,
  String why, {
  required int cash,
  required int card,
  required int instapay,
  required int wallet,
  required int expenses,
  required Map<String, BarberFigures> barbers,
}) async {
  final d = await r.money.day(date);
  expect(d.incomeByMethod['cash'], cash, reason: '$why: cash on $date');
  expect(d.incomeByMethod['card'], card, reason: '$why: card on $date');
  expect(
    d.incomeByMethod['instapay'],
    instapay,
    reason: '$why: instapay on $date',
  );
  expect(d.incomeByMethod['wallet'], wallet, reason: '$why: wallet on $date');
  expect(
    d.income,
    cash + card + instapay + wallet,
    reason: '$why: money in on $date',
  );
  expect(d.expenses, expenses, reason: '$why: expenses on $date');
  expect(d.barbers.length, barbers.length, reason: '$why: barbers on $date');
  for (final b in d.barbers) {
    final want = barbers[b.staffId];
    expect(want, isNotNull, reason: '$why: unexpected barber on $date');
    expect(b.count, want!.$1, reason: '$why: cuts of ${b.staffId} on $date');
    expect(b.income, want.$2, reason: '$why: income of ${b.staffId} on $date');
    expect(b.share, want.$3, reason: '$why: share of ${b.staffId} on $date');
  }
}

Future<void> expectDrawer(
  Repos r,
  String date,
  String why, {
  required int cash,
  required int expenses,
  required int advances,
  required int salaries,
  required int expected,
}) async {
  final d = await r.money.drawer(date);
  expect(d.opening, 100000, reason: '$why: opening cash is the fixed setting');
  expect(d.cash, cash, reason: '$why: cash in the drawer on $date');
  expect(d.expenses, expenses, reason: '$why: expenses on $date');
  expect(d.advances, advances, reason: '$why: advances on $date');
  expect(d.salaries, salaries, reason: '$why: salaries on $date');
  expect(d.expected, expected, reason: '$why: expected in the drawer on $date');
}

Future<void> expectTotals(
  Repos r,
  String why, {
  String? from,
  String? to,
  required int count,
  required int income,
  required int shares,
  required int salon,
}) async {
  final t = await r.cuts.totals(CutFilter(fromDate: from, toDate: to));
  expect(t.count, count, reason: '$why: cuts counted');
  expect(t.income, income, reason: '$why: income before discount');
  expect(t.shares, shares, reason: '$why: barber shares');
  expect(t.salon, salon, reason: '$why: salon part');
}

Future<void> expectWage(
  Repos r,
  String staffId,
  String why, {
  required int base,
  required int shares,
  required int advances,
  required int paid,
  required int due,
}) async {
  final w = await r.money.wage(staffId, month);
  expect(w.carry, 0, reason: '$why: carry');
  expect(w.base, base, reason: '$why: base');
  expect(w.shares, shares, reason: '$why: shares');
  expect(w.advances, advances, reason: '$why: advances');
  expect(w.paid, paid, reason: '$why: paid');
  expect(w.due, due, reason: '$why: due');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late MemoryKeyStore keys;
  late FakeClock clock;
  late File dbFile;
  late Uint8List dbKey;
  AppDb? db;

  setUp(() {
    root = Directory.systemTemp.createTempSync('salon_full_day');
    keys = MemoryKeyStore();
    clock = FakeClock(at(7, 12, 0));
    dbFile = File('${root.path}${Platform.pathSeparator}salon.db');
    dbKey = Uint8List.fromList(List.generate(32, (i) => (i * 7 + 3) & 0xff));
  });

  tearDown(() async {
    try {
      await db?.close();
    } catch (_) {}
    db = null;
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      fail('a file stayed locked after close()');
    }
  });

  test('a whole day: setup, book, pay, edit, cancel, expense, advance, '
      'salaries, close, back up, restore', () async {
    await keys.write(dbKeyName, dbKey);
    db = await AppDb.open(dbFile, dbKey, tenantId: tenant);
    var r = Repos(db!, clock);

    // ---- 1. setup ----------------------------------------------------
    final backupDir = Directory('${root.path}${Platform.pathSeparator}backups')
      ..createSync();
    final settings = await SettingsRepo(db!).load();
    settings.name = 'صالون الاختبار';
    settings.openingCash = 100000;
    settings.backupFolder = backupDir.path;
    await SettingsRepo(db!).save(settings);

    final a = await r.staff.add(
      kind: 'barber',
      name: 'أحمد',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 5,
      rule: PercentRule(40),
    );
    final k = await r.staff.add(
      kind: 'barber',
      name: 'كريم',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 5,
      rule: PercentRule(50),
    );
    final m = await r.staff.add(
      kind: 'barber',
      name: 'سامي',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 5,
      rule: SalaryRule(50000),
    );

    await r.catalog.seedDefaults();
    final listed = await (db!.select(
      db!.services,
    )..orderBy([(s) => OrderingTerm.asc(s.sort)])).get();
    // Looked up by NAME, so a change of the seed order can never price the
    // wrong service.
    Future<String> price(String name, int piastres) async {
      final s = listed.singleWhere((x) => x.name == name);
      await r.catalog.saveService(
        s.copyWith(price: Value(piastres), showInApp: true),
      );
      return s.id;
    }

    final haircut = await price(S.defaultServices[0], 15000);
    final beard = await price(S.defaultServices[1], 8000);
    final steam = await price(S.defaultServices[3], 5000);
    // The names are what the test thinks they are.
    expect(S.defaultServices[0], 'قص الشعر');
    expect(S.defaultServices[1], 'قص اللحية');
    expect(S.defaultServices[3], 'بخار');

    final lock = AdminLock(db!, clock);
    await lock.setPassword(password);
    final backups = BackupService(
      db: db!,
      keys: keys,
      clock: clock,
      kdf: fastKdf,
    );
    await backups.enableWithCode(recoveryCode);
    for (final step in SetupStep.values) {
      await writeSetupStep(db!, step);
    }
    await markSetupDone(db!);

    expect((await readSetupState(db!)).done, isTrue, reason: 'setup is done');
    expect(
      await lock.unlock(password, action: 'full-day test'),
      isA<Unlocked>(),
      reason: 'the password set in setup opens the lock',
    );
    expect(await backups.hasRecoveryKey(), isTrue);
    // Nothing has happened yet: the drawer holds the opening cash only.
    await expectDrawer(
      r,
      day1,
      'setup',
      cash: 0,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 100000, // 100000 opening
    );
    // M's base for December is his salary (the rule in force today): 50000.
    await expectWage(
      r,
      m,
      'setup, M',
      base: 50000,
      shares: 0,
      advances: 0,
      paid: 0,
      due: 50000, // 50000 base
    );

    // ---- 2. book three ------------------------------------------------
    clock.now = at(7, 14, 30);
    // 14:30 is minute 870 of the day. The windows are 780-900, 900-1020 and
    // so on (open 780, 120 minutes each), so 870 is window 0.
    Future<Booking> book(
      String name,
      String barber,
      List<String> services,
    ) async {
      final res = await r.bookings.book(
        customerName: name,
        staffId: barber,
        serviceIds: services,
        walkIn: false,
      );
      expect(res, isA<Booked>(), reason: 'booking of $name');
      return (res as Booked).booking;
    }

    final b1 = await book('مصطفى', a, [haircut]);
    final b2 = await book('يوسف', k, [haircut, beard]);
    final b3 = await book('عمر', m, [haircut, steam]);
    for (final b in [b1, b2, b3]) {
      expect(b.date, day1);
      expect(b.window, 0);
      expect(b.status, 'open');
    }
    for (final barber in [a, k, m]) {
      expect(await r.bookings.count(barber, day1, 0), 1);
    }
    expect(await countOf(db!.select(db!.bookings).get()), 3);
    // Booking takes no money.
    await expectDrawer(
      r,
      day1,
      'booked',
      cash: 0,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 100000, // 100000 opening
    );
    expect(await paymentRows(db!), isEmpty);

    // ---- 3. pay three, three methods, one discount ----------------------
    CartItem item(String id, String name, int piastres, String barber) =>
        CartItem(
          kind: 'service',
          refId: id,
          name: name,
          price: piastres,
          staffId: barber,
        );

    // Sale 1: A, haircut 15000, cash, hands over 20000.
    clock.now = at(7, 15, 0);
    final p1 = await r.sales.pay(
      requestId: 'full-day-1',
      bookingId: b1.id,
      customerName: 'مصطفى',
      items: [item(haircut, 'قص الشعر', 15000, a)],
      discount: 0,
      method: 'cash',
      given: 20000,
    );
    // Sale 2: K, haircut 15000 + beard 8000 = 23000, discount 3000, card.
    // Total 23000 - 3000 = 20000, taken exactly.
    clock.now = at(7, 15, 10);
    final p2 = await r.sales.pay(
      requestId: 'full-day-2',
      bookingId: b2.id,
      customerName: 'يوسف',
      items: [
        item(haircut, 'قص الشعر', 15000, k),
        item(beard, 'قص اللحية', 8000, k),
      ],
      discount: 3000,
      method: 'card',
      given: 20000,
    );
    // Sale 3: M, haircut 15000 + steam 5000 = 20000, instapay, exact.
    clock.now = at(7, 15, 20);
    final p3 = await r.sales.pay(
      requestId: 'full-day-3',
      bookingId: b3.id,
      customerName: 'عمر',
      items: [
        item(haircut, 'قص الشعر', 15000, m),
        item(steam, 'بخار', 5000, m),
      ],
      discount: 0,
      method: 'instapay',
      given: 20000,
    );
    expect(
      [p1.receiptNumber, p2.receiptNumber, p3.receiptNumber],
      ['0001', '0002', '0003'],
    );
    // The bookings are done.
    for (final b in await db!.select(db!.bookings).get()) {
      expect(b.status, 'done');
    }
    // Payments, oldest first: each takes the sale total, not the cash handed.
    expect(await paymentRows(db!), [
      '$day1 cash 15000',
      '$day1 card 20000', // 23000 - 3000 discount
      '$day1 instapay 20000', // 15000 + 5000
    ]);
    // Receipts: sale 1 gives 20000 for 15000, so 5000 change.
    final rc1 = await r.sales.receipt(p1.receiptId);
    expect(rc1.total, 15000);
    expect(rc1.given, 20000);
    expect(rc1.change, 5000); // 20000 - 15000
    expect(rc1.owed, 0);
    final rc2 = await r.sales.receipt(p2.receiptId);
    expect(rc2.lines.length, 2);
    expect(rc2.discount, 3000);
    expect(rc2.total, 20000); // 23000 - 3000
    expect(rc2.change, 0);

    // Money by method: cash 15000, card 20000, instapay 20000, wallet 0.
    // Shares are taken on the price BEFORE the discount:
    //   A: 40 percent of 15000 = 6000.
    //   K: 50 percent of 15000 = 7500, plus 50 percent of 8000 = 4000,
    //      so 11500 (on the discounted 20000 it would be 10000: wrong).
    //   M: salary, so 0 for both cuts (2 cuts, 20000 income).
    await expectDay(
      r,
      day1,
      'after paying three',
      cash: 15000,
      card: 20000,
      instapay: 20000,
      wallet: 0,
      expenses: 0,
      barbers: {
        a: (1, 15000, 6000),
        k: (2, 23000, 11500), // 15000 + 8000 ; 7500 + 4000
        m: (2, 20000, 0), // 15000 + 5000
      },
    );
    // Drawer: only cash counts: 100000 opening + 15000 cash = 115000.
    await expectDrawer(
      r,
      day1,
      'after paying three',
      cash: 15000,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 115000,
    );
    // Totals count the price before the discount:
    //   5 cuts; income 15000 + 23000 + 20000 = 58000;
    //   shares 6000 + 11500 + 0 = 17500; salon 58000 - 17500 = 40500.
    await expectTotals(
      r,
      'after paying three',
      from: day1,
      to: day1,
      count: 5,
      income: 58000,
      shares: 17500,
      salon: 40500,
    );

    // ---- 4. edit one cut: A's haircut 15000 becomes 17000, same cash ----
    final cutRows = await r.cuts.list(const CutFilter(), CutSort.date);
    expect(cutRows.length, 5);
    CutRow cutOf(String barber, String service) => cutRows.singleWhere(
      (c) => c.staffId == barber && c.serviceId == service,
    );
    final aCut = cutOf(a, haircut);
    final edit = CutEdit(
      customerName: aCut.customerName,
      staffId: a,
      serviceId: haircut,
      date: day1,
      method: 'cash',
      price: 17000,
      minuteOfDay: 900, // sale 1 was made at 15:00 = 15 * 60
    );
    clock.now = at(7, 15, 40);
    final preview = await r.cuts.preview(aCut.id, edit);
    expect(preview.totalDiff, 2000); // new total 17000 - old total 15000
    // New share 40 percent of 17000 = 6800, old share 6000.
    expect(preview.shareDiff, 800);
    final edited = await r.cuts.edit(
      aCut.id,
      edit,
      reason: 'تصحيح السعر',
      settled: true,
      newReceipt: true,
    );
    expect(edited, isA<Edited>());
    expect((edited as Edited).newReceiptNumber, '0004');
    // The old payment row stays; one row is added: +2000 cash (17000 - 15000).
    expect(await paymentRows(db!), [
      '$day1 cash 15000',
      '$day1 card 20000',
      '$day1 instapay 20000',
      '$day1 cash 2000',
    ]);
    final rc4 = await r.sales.receipt(edited.newReceiptId!);
    expect(rc4.number, '0004');
    expect(rc4.replaces, '0001');
    expect(rc4.total, 17000);
    expect(rc4.given, 17000); // 15000 + 2000 paid in all
    expect(rc4.change, 0);
    expect(rc4.owed, 0);
    expect((await r.cuts.history(aCut.id)).length, 1);

    // Cash 15000 + 2000 = 17000. A: 1 cut, income 17000, share 6800.
    await expectDay(
      r,
      day1,
      'after the edit',
      cash: 17000,
      card: 20000,
      instapay: 20000,
      wallet: 0,
      expenses: 0,
      barbers: {
        a: (1, 17000, 6800), // 40 percent of 17000 = 6800
        k: (2, 23000, 11500),
        m: (2, 20000, 0),
      },
    );
    // Drawer: 100000 + 17000 = 117000.
    await expectDrawer(
      r,
      day1,
      'after the edit',
      cash: 17000,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 117000,
    );
    // Income 17000 + 23000 + 20000 = 60000; shares 6800 + 11500 + 0 = 18300;
    // salon 60000 - 18300 = 41700.
    await expectTotals(
      r,
      'after the edit',
      from: day1,
      to: day1,
      count: 5,
      income: 60000,
      shares: 18300,
      salon: 41700,
    );

    // ---- 5. cancel one: K's beard 8000, inside the discounted sale 2 -----
    // The whole discount of 3000 stays on the one line left (owner decision):
    // lines left 15000 - 3000 = 12000. The sale went from 20000 to 12000, so
    // 20000 - 12000 = 8000 is paid back by card (the method of the sale).
    final kBeard = cutOf(k, beard);
    clock.now = at(7, 15, 45);
    final cancelled = await r.cuts.cancel(kBeard.id, reason: 'الزبون غير راض');
    expect(cancelled, isA<Edited>());
    expect(await paymentRows(db!), [
      '$day1 cash 15000',
      '$day1 card 20000',
      '$day1 instapay 20000',
      '$day1 cash 2000',
      '$day1 card -8000',
    ]);
    final rc2b = await r.sales.receipt(p2.receiptId);
    expect(rc2b.lines.length, 1);
    expect(rc2b.discount, 3000);
    expect(rc2b.total, 12000); // 15000 - 3000
    expect(rc2b.given, 12000); // 20000 - 8000 held
    expect(rc2b.owed, 0);
    expect((await r.cuts.history(kBeard.id)).length, 1);
    final stillThere = await r.cuts.list(
      const CutFilter(status: 'cancelled'),
      CutSort.date,
    );
    expect(stillThere.map((c) => c.id), [kBeard.id], reason: 'row is kept');

    // Card 20000 - 8000 = 12000. K: 1 cut left (haircut): income 15000,
    // share 50 percent of 15000 = 7500.
    await expectDay(
      r,
      day1,
      'after the cancel',
      cash: 17000,
      card: 12000,
      instapay: 20000,
      wallet: 0,
      expenses: 0,
      barbers: {a: (1, 17000, 6800), k: (1, 15000, 7500), m: (2, 20000, 0)},
    );
    // The drawer holds cash only and no cash moved: still 117000.
    await expectDrawer(
      r,
      day1,
      'after the cancel',
      cash: 17000,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 117000,
    );
    // 4 cuts count (the cancelled one does not). Income 17000 + 15000 +
    // 20000 = 52000; shares 6800 + 7500 + 0 = 14300; salon 52000 - 14300 =
    // 37700.
    await expectTotals(
      r,
      'after the cancel',
      from: day1,
      to: day1,
      count: 4,
      income: 52000,
      shares: 14300,
      salon: 37700,
    );

    // ---- 6. an expense and an advance ----------------------------------
    clock.now = at(7, 16, 0);
    expect(
      await r.money.addExpense(name: 'مناديل ومنظفات', amount: 4500),
      true,
    );
    // Drawer: 100000 + 17000 - 4500 = 112500.
    await expectDrawer(
      r,
      day1,
      'after the expense',
      cash: 17000,
      expenses: 4500,
      advances: 0,
      salaries: 0,
      expected: 112500,
    );
    await r.money.addAdvance(k, 20000);
    // Drawer: 112500 - 20000 advance = 92500.
    await expectDrawer(
      r,
      day1,
      'after the advance',
      cash: 17000,
      expenses: 4500,
      advances: 20000,
      salaries: 0,
      expected: 92500,
    );
    // Wages for December (nothing paid yet):
    //   A: shares 6800, due 6800.
    //   K: shares 7500, advance 20000, due 7500 - 20000 = -12500 (took more
    //      than earned so far).
    //   M: base 50000, shares 0, due 50000.
    await expectWage(
      r,
      a,
      'A before pay',
      base: 0,
      shares: 6800,
      advances: 0,
      paid: 0,
      due: 6800,
    );
    await expectWage(
      r,
      k,
      'K before pay',
      base: 0,
      shares: 7500,
      advances: 20000,
      paid: 0,
      due: -12500,
    );
    await expectWage(
      r,
      m,
      'M before pay',
      base: 50000,
      shares: 0,
      advances: 0,
      paid: 0,
      due: 50000,
    );

    // ---- 7. pay salaries -----------------------------------------------
    clock.now = at(7, 16, 10);
    final slipM = await r.money.paySalary(m, month);
    expect(slipM.amount, 50000); // base 50000 + shares 0
    expect(slipM.base, 50000);
    expect(slipM.shares, 0);
    expect(slipM.paidBefore, 0);
    // Drawer: 92500 - 50000 = 42500.
    await expectDrawer(
      r,
      day1,
      'after M salary',
      cash: 17000,
      expenses: 4500,
      advances: 20000,
      salaries: 50000,
      expected: 42500,
    );
    final slipA = await r.money.paySalary(a, month);
    expect(slipA.amount, 6800); // his share
    expect(slipA.shares, 6800);
    // Drawer: 42500 - 6800 = 35700. Salaries 50000 + 6800 = 56800.
    await expectDrawer(
      r,
      day1,
      'after A pay',
      cash: 17000,
      expenses: 4500,
      advances: 20000,
      salaries: 56800,
      expected: 35700,
    );
    // K is owed nothing (he is 12500 over): nothing is paid, nothing moves.
    await expectLater(
      r.money.paySalary(k, month),
      throwsA(isA<NothingToPay>().having((e) => e.due, 'due', -12500)),
    );
    await expectDrawer(
      r,
      day1,
      'after the refused pay',
      cash: 17000,
      expenses: 4500,
      advances: 20000,
      salaries: 56800,
      expected: 35700,
    );
    await expectWage(
      r,
      m,
      'M after pay',
      base: 50000,
      shares: 0,
      advances: 0,
      paid: 50000,
      due: 0,
    );
    await expectWage(
      r,
      a,
      'A after pay',
      base: 0,
      shares: 6800,
      advances: 0,
      paid: 6800,
      due: 0,
    );

    // ---- 8. a late sale at 01:30 on the 8th: still the work day of the 7th
    // 01:30 is minute 90, before 6:00 (360), so the sale belongs to the 7th.
    // Sale 4: A, haircut 15000, walk-in, cash, hands over 20000 (change 5000).
    clock.now = at(8, 1, 30);
    final p4 = await r.sales.pay(
      requestId: 'full-day-4',
      customerName: '',
      items: [item(haircut, 'قص الشعر', 15000, a)],
      discount: 0,
      method: 'cash',
      given: 20000,
    );
    expect(p4.receiptNumber, '0005');
    expect((await r.sales.receipt(p4.receiptId)).customer, S.rcWalkIn);
    // Cash 17000 + 15000 = 32000. A: 2 cuts, income 17000 + 15000 = 32000,
    // share 6800 + 40 percent of 15000 (6000) = 12800.
    await expectDay(
      r,
      day1,
      'after the late sale',
      cash: 32000,
      card: 12000,
      instapay: 20000,
      wallet: 0,
      expenses: 4500,
      barbers: {a: (2, 32000, 12800), k: (1, 15000, 7500), m: (2, 20000, 0)},
    );
    // Drawer: 100000 + 32000 - 4500 - 20000 - 56800 = 50700.
    await expectDrawer(
      r,
      day1,
      'after the late sale',
      cash: 32000,
      expenses: 4500,
      advances: 20000,
      salaries: 56800,
      expected: 50700,
    );
    // A earned 12800 in all and was paid 6800, so 6000 is due.
    await expectWage(
      r,
      a,
      'A after the late sale',
      base: 0,
      shares: 12800,
      advances: 0,
      paid: 6800,
      due: 6000,
    );

    // ---- 9. close the day with 200 short in the drawer -------------------
    clock.now = at(8, 1, 40);
    final close = await r.money.closeDay(50500);
    expect(close.date, day1, reason: '01:40 is still the work day of the 7th');
    expect(close.expected, 50700);
    expect(close.counted, 50500);
    expect(close.difference, -200); // 50500 - 50700
    // Closing writes a row and changes no money: the drawer and the totals of
    // the 7th are exactly what they were a moment before.
    await expectDrawer(
      r,
      day1,
      'after closing',
      cash: 32000,
      expenses: 4500,
      advances: 20000,
      salaries: 56800,
      expected: 50700,
    );
    // 5 cuts (A 2, K 1, M 2); income 32000 + 15000 + 20000 = 67000;
    // shares 12800 + 7500 + 0 = 20300; salon 67000 - 20300 = 46700.
    await expectTotals(
      r,
      'after closing',
      from: day1,
      to: day1,
      count: 5,
      income: 67000,
      shares: 20300,
      salon: 46700,
    );

    // ---- 10. the next work day starts at 6:00 sharp ----------------------
    // Sale 5: M, haircut 15000, wallet, exact, at 06:00 on the 8th.
    clock.now = at(8, 6, 0);
    final p5 = await r.sales.pay(
      requestId: 'full-day-5',
      customerName: 'هاني',
      items: [item(haircut, 'قص الشعر', 15000, m)],
      discount: 0,
      method: 'wallet',
      given: 15000,
    );
    expect(p5.receiptNumber, '0006');
    // The 8th: wallet 15000, nothing else. M: 1 cut, 15000, share 0.
    await expectDay(
      r,
      day2,
      'the new work day',
      cash: 0,
      card: 0,
      instapay: 0,
      wallet: 15000,
      expenses: 0,
      barbers: {m: (1, 15000, 0)},
    );
    // Drawer of the 8th: 100000 opening + 0 cash = 100000.
    await expectDrawer(
      r,
      day2,
      'the new work day',
      cash: 0,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 100000,
    );

    // Everything about the 7th is exactly as closed, and the whole month is
    // right (see the helper below).
    Future<void> expectWholeDay(Repos x, String why) async {
      await expectDay(
        x,
        day1,
        why,
        cash: 32000, // 15000 + 2000 + 15000
        card: 12000, // 20000 - 8000
        instapay: 20000,
        wallet: 0,
        expenses: 4500,
        barbers: {
          a: (2, 32000, 12800), // 17000 + 15000 ; 6800 + 6000
          k: (1, 15000, 7500),
          m: (2, 20000, 0),
        },
      );
      await expectDrawer(
        x,
        day1,
        why,
        cash: 32000,
        expenses: 4500,
        advances: 20000,
        salaries: 56800,
        expected: 50700, // 100000 + 32000 - 4500 - 20000 - 56800
      );
      await expectDay(
        x,
        day2,
        why,
        cash: 0,
        card: 0,
        instapay: 0,
        wallet: 15000,
        expenses: 0,
        barbers: {m: (1, 15000, 0)},
      );
      await expectDrawer(
        x,
        day2,
        why,
        cash: 0,
        expenses: 0,
        advances: 0,
        salaries: 0,
        expected: 100000,
      );
      // Both days: 6 cuts; income 32000 + 15000 + 20000 + 15000 = 82000;
      // shares 12800 + 7500 + 0 + 0 = 20300; salon 82000 - 20300 = 61700.
      await expectTotals(
        x,
        why,
        count: 6,
        income: 82000,
        shares: 20300,
        salon: 61700,
      );
      // Wages for December: A 12800 earned, 6800 paid, 6000 due. K 7500
      // earned, 20000 advance, -12500. M 50000 base, 50000 paid, 0 due.
      await expectWage(
        x,
        a,
        why,
        base: 0,
        shares: 12800,
        advances: 0,
        paid: 6800,
        due: 6000,
      );
      await expectWage(
        x,
        k,
        why,
        base: 0,
        shares: 7500,
        advances: 20000,
        paid: 0,
        due: -12500,
      );
      await expectWage(
        x,
        m,
        why,
        base: 50000,
        shares: 0,
        advances: 0,
        paid: 50000,
        due: 0,
      );
      // Money in over all days: 15000 + 20000 + 20000 + 2000 - 8000 + 15000
      // + 15000 = 79000, in 7 payment rows, none ever removed.
      final rows = await x.db.select(x.db.payments).get();
      expect(rows.length, 7, reason: '$why: payment rows');
      expect(
        rows.fold<int>(0, (s, p) => s + p.amount),
        79000,
        reason: '$why: money in',
      );
      expect(await countOf(x.db.select(x.db.sales).get()), 5, reason: why);
      expect(await countOf(x.db.select(x.db.saleItems).get()), 7, reason: why);
      expect(await countOf(x.db.select(x.db.cuts).get()), 7, reason: why);
      expect(await countOf(x.db.select(x.db.receipts).get()), 6, reason: why);
      expect(await countOf(x.db.select(x.db.cutHistory).get()), 2, reason: why);
      expect(await countOf(x.db.select(x.db.expenses).get()), 1, reason: why);
      expect(await countOf(x.db.select(x.db.advances).get()), 1, reason: why);
      expect(
        await countOf(x.db.select(x.db.salaryPayments).get()),
        2,
        reason: why,
      );
      expect(await countOf(x.db.select(x.db.dayCloses).get()), 1, reason: why);
      // The stored close: counted 50500 against expected 50700 is 200 short.
      final closes = await x.db.select(x.db.dayCloses).get();
      expect(closes.single.date, day1, reason: why);
      expect(closes.single.expected, 50700, reason: why);
      expect(closes.single.counted, 50500, reason: why);
      expect(closes.single.difference, -200, reason: why); // 50500 - 50700
      expect(await countOf(x.db.select(x.db.bookings).get()), 3, reason: why);
      expect(await paymentRows(x.db), [
        '$day1 cash 15000',
        '$day1 card 20000',
        '$day1 instapay 20000',
        '$day1 cash 2000',
        '$day1 card -8000',
        '$day1 cash 15000',
        '$day2 wallet 15000',
      ], reason: why);
    }

    await expectWholeDay(r, 'before the backup');

    // ---- 11. back up ----------------------------------------------------
    clock.now = at(8, 6, 10);
    final made = await backups.backupNow();
    expect(made.outcome, BackupOutcome.ok);
    final backupFile = made.file!;
    expect(backupFile.existsSync(), isTrue);
    expect(backupFile.path.endsWith('.sbk'), isTrue);
    expect(backupFile.parent.path, backupDir.path);
    // Header (115 bytes) plus an encrypted database.
    expect(backupFile.lengthSync(), greaterThan(BackupHeader.length));
    expect(backups.lastGood, isNotNull);

    // ---- 12. more work after the backup: sale 6 (K, haircut 15000, cash) ---
    clock.now = at(8, 6, 30);
    final p6 = await r.sales.pay(
      requestId: 'full-day-6',
      customerName: 'سعيد',
      items: [item(haircut, 'قص الشعر', 15000, k)],
      discount: 0,
      method: 'cash',
      given: 15000,
    );
    expect(p6.receiptNumber, '0007');
    // The 8th: cash 15000; drawer 100000 + 15000 = 115000.
    await expectDrawer(
      r,
      day2,
      'sale after the backup',
      cash: 15000,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 115000,
    );
    expect(await countOf(db!.select(db!.sales).get()), 6);

    // ---- 13. restore with a wrong code: refused, nothing changes ----------
    expect(
      await backups.restore(backupFile, otherCode),
      RestoreResult.wrongCode,
    );
    expect(await countOf(db!.select(db!.sales).get()), 6);

    // ---- 14. restore with the right code ----------------------------------
    expect(await backups.restore(backupFile, recoveryCode), RestoreResult.ok);
    // The service closed the live database. The app starts again: open the
    // same file with this PC's own key.
    db = await AppDb.open(dbFile, dbKey, tenantId: tenant);
    r = Repos(db!, clock);

    // Sale 6 is gone; every number of the day is back as at the backup.
    await expectWholeDay(r, 'after the restore');
    final back = await SettingsRepo(db!).load();
    expect(back.name, 'صالون الاختبار');
    expect(back.openingCash, 100000);
    expect((await readSetupState(db!)).done, isTrue);
    expect(
      await AdminLock(db!, clock).unlock(password, action: 'after restore'),
      isA<Unlocked>(),
      reason: 'the password came back with the data',
    );
    final again = BackupService(
      db: db!,
      keys: keys,
      clock: clock,
      kdf: fastKdf,
    );
    expect(await again.hasRecoveryKey(), isTrue);

    // Work goes on: the next receipt is 0007 again (sale 6 never happened).
    clock.now = at(8, 7, 0);
    final p7 = await r.sales.pay(
      requestId: 'full-day-7',
      customerName: 'سعيد',
      items: [item(haircut, 'قص الشعر', 15000, k)],
      discount: 0,
      method: 'cash',
      given: 15000,
    );
    expect(p7.receiptNumber, '0007');
    await expectDrawer(
      r,
      day2,
      'work after the restore',
      cash: 15000,
      expenses: 0,
      advances: 0,
      salaries: 0,
      expected: 115000, // 100000 + 15000
    );
    await again.stop();
  });
}
