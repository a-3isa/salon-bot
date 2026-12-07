import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/money_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/printing/receipt_printer.dart';
import 'package:salon_desk/printing/record_sheet.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/providers.dart';

import 'helpers.dart';

const _today = '2026-12-04';

/// Counts the removals, can hold one at [gate] (a slow save), and can fail
/// every rule read.
class _SpyStaffRepo extends StaffRepo {
  _SpyStaffRepo(super.db, super.clock);

  int removes = 0;
  Completer<void>? gate;
  bool failRules = false;

  @override
  Future<RemoveResult> remove(String id) async {
    removes++;
    await gate?.future;
    return super.remove(id);
  }

  @override
  Future<PayRule> ruleOn(String id, String date) async {
    if (failRules) throw StateError('no rule');
    return super.ruleOn(id, date);
  }
}

List<Override> _spying(void Function(_SpyStaffRepo) got) => [
  staffRepoProvider.overrideWith((ref) {
    final repo = _SpyStaffRepo(ref.watch(dbProvider), ref.watch(clockProvider));
    got(repo);
    return repo;
  }),
];

/// 2026-12-04 (a Friday), 3 PM local, whatever the time zone of the PC.
FakeClock _clock() => FakeClock(DateTime(2026, 12, 4, 15).toUtc());

/// The salon of a test: Ahmed (40 percent), Bilal (salary 3,000), a worker
/// (salary 2,000) and the services haircut 170 and beard 40.
class _Salon {
  _Salon(this.h)
    : staff = StaffRepo(h.db, h.clock),
      money = MoneyRepo(h.db, h.clock, StaffRepo(h.db, h.clock)),
      sales = SaleRepo(h.db, h.clock, StaffRepo(h.db, h.clock));

  final AppHarness h;
  final StaffRepo staff;
  final MoneyRepo money;
  final SaleRepo sales;
  late String ahmed, bilal, worker;
  final services = <String, String>{};
  var _seq = 0;

  Future<T> run<T>(WidgetTester t, Future<T> Function() f) async =>
      (await t.runAsync(f)) as T;

  Future<void> setUp(WidgetTester tester, {bool worker_ = true}) =>
      tester.runAsync(() async {
        ahmed = await staff.add(
          kind: 'barber',
          name: 'أحمد',
          role: 'حلاق',
          workHours: '',
          weeklyOff: 1,
          rule: PercentRule(40),
        );
        bilal = await staff.add(
          kind: 'barber',
          name: 'بلال',
          role: 'حلاق',
          workHours: '',
          weeklyOff: 2,
          rule: SalaryRule(300000),
        );
        if (worker_) {
          worker = await staff.add(
            kind: 'worker',
            name: 'سعاد',
            role: 'استقبال',
            workHours: 'من 12 إلى 8',
            weeklyOff: 3,
            rule: SalaryRule(200000),
          );
        }
        await CatalogRepo(h.db, h.clock).seedDefaults();
        const prices = {'قص الشعر': 17000, 'قص اللحية': 4000};
        for (final s in await h.db.select(h.db.services).get()) {
          services[s.name] = s.id;
          final price = prices[s.name];
          if (price != null) {
            await (h.db.update(h.db.services)..where((t) => t.id.equals(s.id)))
                .write(ServicesCompanion(price: Value(price)));
          }
        }
      });

  Future<PaidSale> pay(
    String barber, {
    String name = 'محمد علي',
    String service = 'قص الشعر',
  }) {
    final price = service == 'قص الشعر' ? 17000 : 4000;
    return sales.pay(
      requestId: 'req-${_seq++}',
      customerName: name,
      items: [
        CartItem(
          kind: 'service',
          refId: services[service]!,
          name: service,
          price: price,
          staffId: barber,
        ),
      ],
      discount: 0,
      method: 'cash',
      given: price,
    );
  }

  Future<String> cutOf(PaidSale p) async => (await (h.db.select(
    h.db.cuts,
  )..where((c) => c.saleId.equals(p.saleId))).getSingle()).id;
}

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _input(String k) =>
    find.descendant(of: _key(k), matching: find.byType(TextField));

String _text(String key) =>
    (find.byKey(ValueKey(key)).evaluate().single.widget as Text).data!;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(_input(key), text);
  await settleApp(tester);
}

Future<void> _flushToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
}

/// Types the password into the open password dialog.
Future<void> _password(WidgetTester tester, String text) async {
  await pumpUntilFound(tester, _key('admin-dialog'));
  await tester.enterText(_key('admin-password'), text);
  await tester.tap(_key('admin-submit'));
  await tester.pump();
  await pumpUntilFound(tester, find.byType(CircularProgressIndicator));
  await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
  await settleApp(tester);
}

Future<(AppHarness, _Salon)> _start(
  WidgetTester tester, {
  Size size = const Size(1366, 768),
  String theme = 'signboard',
  bool worker = true,
  List<Override> overrides = const [],
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    theme: theme,
    clock: _clock(),
    overrides: overrides,
  );
  final s = _Salon(h);
  await s.setUp(tester, worker_: worker);
  return (h, s);
}

Future<void> _openTeam(WidgetTester tester) async {
  await tester.tap(find.text(S.tabTeam));
  await settleApp(tester);
}

/// Unlocks the staff numbers with the right password.
Future<void> _unlock(WidgetTester tester) async {
  await _tap(tester, _key('staff-unlock'));
  await _password(tester, testPassword);
}

void main() {
  testWidgets('staff screen without the password shows no count, share or '
      'salary for anyone', (tester) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () => s.pay(s.ahmed));
    await s.run(tester, () => s.pay(s.ahmed, service: 'قص اللحية'));
    await s.run(tester, () => s.pay(s.bilal));
    await _openTeam(tester);

    expect(_key('staff-screen'), findsOneWidget);
    for (final id in [s.ahmed, s.bilal]) {
      expect(_key('staff-card-$id'), findsOneWidget);
      expect(_key('staff-count-$id'), findsNothing);
      expect(_key('staff-share-$id'), findsNothing);
      expect(_key('staff-salary-$id'), findsNothing);
    }
    for (final word in ['قصات الشهر', 'نصيبه:', 'المرتب']) {
      expect(find.textContaining(word), findsNothing, reason: word);
    }
    // No money number at all: not the share (84), nor the salaries.
    for (final n in ['84', '3,000', '2,000']) {
      expect(find.textContaining(n), findsNothing, reason: n);
    }
    // Workers are in their own tab, also without numbers.
    await _tap(tester, _key('staff-tab-worker'));
    expect(_key('staff-card-${s.worker}'), findsOneWidget);
    expect(_key('staff-salary-${s.worker}'), findsNothing);
    expect(find.textContaining('2,000'), findsNothing);
    await _tap(tester, _key('staff-tab-barber'));

    // A wrong password and a cancel keep the numbers hidden.
    await _tap(tester, _key('staff-unlock'));
    await _password(tester, 'nope');
    expect(find.textContaining('كلمة السر غلط'), findsOneWidget);
    await tester.tap(find.text(S.back));
    await settleApp(tester);
    expect(_key('staff-count-${s.ahmed}'), findsNothing);
    expect(h.lock.isOpen(AdminScope.staff), isFalse);

    // The right one shows them.
    await _unlock(tester);
    expect(_text('staff-count-${s.ahmed}'), S.stCountMonth(2));
    expect(_text('staff-share-${s.ahmed}'), S.stShareMonth('84'));
    expect(_text('staff-count-${s.bilal}'), S.stCountMonth(1));
    expect(_text('staff-salary-${s.bilal}'), S.stSalary('3,000'));
    expect(_key('staff-share-${s.bilal}'), findsNothing);
    await _tap(tester, _key('staff-tab-worker'));
    expect(_text('staff-salary-${s.worker}'), S.stSalary('2,000'));
  });

  testWidgets('leaving the tab closes the password scope', (tester) async {
    final (h, _) = await _start(tester);
    await _openTeam(tester);
    await _unlock(tester);
    expect(h.lock.isOpen(AdminScope.staff), isTrue);
    await tester.tap(find.text(S.tabBookings));
    await settleApp(tester);
    expect(h.lock.isOpen(AdminScope.staff), isFalse);
  });

  testWidgets('marking off today needs no password and warns about open '
      'bookings', (tester) async {
    final (h, s) = await _start(tester);
    final booked = await s.run(
      tester,
      () => BookingRepo(h.db, h.clock, s.staff).book(
        customerName: 'عميل',
        staffId: s.ahmed,
        date: _today,
        window: 1,
        serviceIds: [s.services['قص الشعر']!],
        walkIn: false,
      ),
    );
    expect(booked, isA<Booked>());
    await _openTeam(tester);

    await _tap(tester, _key('staff-off-${s.ahmed}'));
    // No password dialog, a warning, and the day is saved as off.
    expect(_key('admin-dialog'), findsNothing);
    expect(find.text(S.stOffWarn(1)), findsOneWidget);
    Future<bool> isOff(String id) => s.run(
      tester,
      () async => s.staff.isOff(
        await (h.db.select(
          h.db.staff,
        )..where((t) => t.id.equals(id))).getSingle(),
        _today,
      ),
    );
    var off = await isOff(s.ahmed);
    expect(off, isTrue);
    expect(find.text(S.stBackToWork), findsOneWidget);
    await _flushToast(tester);

    // Back to work.
    await _tap(tester, _key('staff-off-${s.ahmed}'));
    off = await isOff(s.ahmed);
    expect(off, isFalse);
    expect(find.text(S.stOffToday), findsWidgets);

    // A barber with no booking: just the note.
    await _tap(tester, _key('staff-off-${s.bilal}'));
    expect(find.text(S.stOffMarked), findsOneWidget);
    await _flushToast(tester);
  });

  testWidgets('a new barber can be put on a fixed salary instead of a '
      'percentage', (tester) async {
    final (h, s) = await _start(tester);
    await _openTeam(tester);

    await _tap(tester, _key('staff-new'));
    await _password(tester, testPassword);
    // Percentage is the default: its box is there, the salary box is not.
    expect(_key('sf-pct'), findsOneWidget);
    expect(_key('sf-salary'), findsNothing);
    await _type(tester, 'sf-name', 'كريم');
    await _tap(
      tester,
      find.descendant(
        of: _key('sf-paykind'),
        matching: find.byType(DropdownButton<bool>),
      ),
    );
    await _tap(tester, find.text(S.psSalary).last);
    expect(_key('sf-pct'), findsNothing);
    expect(_key('sf-salary'), findsOneWidget);
    await _type(tester, 'sf-salary', '-5');
    await _tap(tester, _key('sf-save'));
    expect(find.text(S.sfBadSalary), findsOneWidget);
    await _type(tester, 'sf-salary', '4000');
    await _tap(tester, _key('sf-save'));
    expect(_key('staff-form'), findsNothing);
    final karim = await s.run(
      tester,
      () => (h.db.select(
        h.db.staff,
      )..where((t) => t.name.equals('كريم'))).getSingle(),
    );
    expect(karim.kind, 'barber');
    expect(
      await s.run(tester, () => s.staff.ruleOn(karim.id, _today)),
      SalaryRule(400000),
    );
    await _flushToast(tester);
  });

  testWidgets('add, edit and remove ask for the password and say why a '
      'removal is refused', (tester) async {
    final (h, s) = await _start(tester);
    await _openTeam(tester);

    // Add a barber: the password first.
    await _tap(tester, _key('staff-new'));
    await _password(tester, testPassword);
    expect(_key('staff-form'), findsOneWidget);
    await _type(tester, 'sf-name', 'ع');
    await _type(tester, 'sf-pct', '35');
    await _tap(tester, _key('sf-save'));
    expect(find.text(S.sfNeedName), findsOneWidget);
    await _type(tester, 'sf-name', 'عمر');
    await _type(tester, 'sf-pct', '120');
    await _tap(tester, _key('sf-save'));
    expect(find.text(S.sfBadPct), findsOneWidget);
    await _type(tester, 'sf-pct', '35');
    await _tap(tester, _key('sf-save'));
    expect(_key('staff-form'), findsNothing);
    final omar = await s.run(
      tester,
      () => (h.db.select(
        h.db.staff,
      )..where((t) => t.name.equals('عمر'))).getSingle(),
    );
    expect(omar.kind, 'barber');
    expect(
      await s.run(tester, () => s.staff.ruleOn(omar.id, _today)),
      PercentRule(35),
    );
    expect(_key('staff-card-${omar.id}'), findsOneWidget);
    await _flushToast(tester);

    // Add a worker with a salary.
    await _tap(tester, _key('staff-tab-worker'));
    await _tap(tester, _key('staff-new'));
    await _type(tester, 'sf-name', 'منى');
    await _type(tester, 'sf-role', 'استقبال');
    await _type(tester, 'sf-hours', 'من 12 إلى 8');
    await _type(tester, 'sf-salary', '-5');
    await _tap(tester, _key('sf-save'));
    expect(find.text(S.sfBadSalary), findsOneWidget);
    await _type(tester, 'sf-salary', '2500');
    await _tap(tester, _key('sf-save'));
    final mona = await s.run(
      tester,
      () => (h.db.select(
        h.db.staff,
      )..where((t) => t.name.equals('منى'))).getSingle(),
    );
    expect(mona.kind, 'worker');
    expect(
      await s.run(tester, () => s.staff.ruleOn(mona.id, _today)),
      SalaryRule(250000),
    );
    await _flushToast(tester);

    // Edit: the name changes, the worker's salary becomes a new rule.
    await _tap(tester, _key('staff-edit-${mona.id}'));
    expect(tester.widget<TextField>(_input('sf-name')).controller!.text, 'منى');
    await _type(tester, 'sf-name', 'منى حسن');
    await _type(tester, 'sf-salary', '2700');
    await _tap(tester, _key('sf-save'));
    final edited = await s.run(
      tester,
      () => (h.db.select(
        h.db.staff,
      )..where((t) => t.id.equals(mona.id))).getSingle(),
    );
    expect(edited.name, 'منى حسن');
    expect(
      await s.run(tester, () => s.staff.ruleOn(mona.id, _today)),
      SalaryRule(270000),
    );
    await _flushToast(tester);

    // Remove the worker: gone from the list, kept in the database.
    await _tap(tester, _key('staff-edit-${mona.id}'));
    await _tap(tester, _key('sf-remove'));
    expect(_key('staff-card-${mona.id}'), findsNothing);
    final gone = await s.run(
      tester,
      () => (h.db.select(
        h.db.staff,
      )..where((t) => t.id.equals(mona.id))).getSingle(),
    );
    expect(gone.active, isFalse);
    await _flushToast(tester);

    // A barber with a booking from today on cannot be removed.
    await tester.runAsync(
      () => BookingRepo(h.db, h.clock, s.staff).book(
        customerName: 'عميل',
        staffId: s.bilal,
        date: _today,
        window: 1,
        serviceIds: [s.services['قص الشعر']!],
        walkIn: false,
      ),
    );
    await _tap(tester, _key('staff-tab-barber'));
    await _tap(tester, _key('staff-edit-${s.bilal}'));
    await _tap(tester, _key('sf-remove'));
    expect(find.text(S.sfHasBookings), findsOneWidget);
    expect(_key('staff-form'), findsOneWidget);
    await _tap(tester, _key('sf-close'));

    // The last barber cannot be removed either, booking or not.
    await s.run(tester, () => s.staff.remove(omar.id));
    await s.run(tester, () => s.staff.remove(s.ahmed));
    await _tap(tester, _key('staff-tab-worker'));
    await _tap(tester, _key('staff-tab-barber'));
    await _tap(tester, _key('staff-edit-${s.bilal}'));
    await _tap(tester, _key('sf-remove'));
    expect(find.text(S.sfLastBarber), findsOneWidget);
  });

  testWidgets('a double press on remove asks the repo once', (tester) async {
    late _SpyStaffRepo spy;
    final (h, s) = await _start(
      tester,
      worker: false,
      overrides: _spying((r) => spy = r),
    );
    await _openTeam(tester);
    await _tap(tester, _key('staff-edit-${s.bilal}'));
    await _password(tester, testPassword);
    // A slow removal, so the second press arrives while the first is on.
    spy.gate = Completer<void>();
    await tester.ensureVisible(_key('sf-remove'));
    await tester.tap(_key('sf-remove'));
    await tester.tap(_key('sf-remove'), warnIfMissed: false);
    await tester.pump();
    await settleApp(tester);
    expect(spy.removes, 1);
    spy.gate!.complete();
    await settleApp(tester);
    expect(spy.removes, 1);
    final row = await s.run(
      tester,
      () => (h.db.select(
        h.db.staff,
      )..where((t) => t.id.equals(s.bilal))).getSingle(),
    );
    expect(row.active, isFalse);
    await _flushToast(tester);
  });

  testWidgets('the staff form cannot be closed while a removal is being '
      'saved', (tester) async {
    late _SpyStaffRepo spy;
    final (_, s) = await _start(
      tester,
      worker: false,
      overrides: _spying((r) => spy = r),
    );
    await _openTeam(tester);
    await _tap(tester, _key('staff-edit-${s.bilal}'));
    await _password(tester, testPassword);
    spy.gate = Completer<void>();
    await tester.ensureVisible(_key('sf-remove'));
    await tester.tap(_key('sf-remove'));
    await tester.pump();
    await settleApp(tester);
    expect(spy.removes, 1);

    // The Escape key, a click outside and the back button do nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(_key('staff-form'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await settleApp(tester);
    expect(_key('staff-form'), findsOneWidget);
    final close = find.descendant(
      of: _key('sf-close'),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(close.first).onTap, isNull);

    spy.gate!.complete();
    await settleApp(tester);
    expect(_key('staff-form'), findsNothing);
    expect(_key('staff-card-${s.bilal}'), findsNothing);
    await _flushToast(tester);
  });

  testWidgets('pay setup that cannot read the saved rule says so and cannot '
      'be saved', (tester) async {
    late _SpyStaffRepo spy;
    final (_, s) = await _start(tester, overrides: _spying((r) => spy = r));
    await _openTeam(tester);
    spy.failRules = true;
    await _tap(tester, _key('staff-pay-${s.ahmed}'));
    await _password(tester, testPassword);

    expect(_key('pay-setup-screen'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('ps-error'),
        matching: find.text(S.psLoadFailed),
      ),
      findsOneWidget,
    );
    final save = find.descendant(
      of: _key('ps-save'),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(save.first).onTap, isNull);
    // Nothing was written.
    spy.failRules = false;
    expect(
      await s.run(tester, () => s.staff.ruleOn(s.ahmed, _today)),
      PercentRule(40),
    );
  });

  testWidgets('record lists cut, customer, service, price, share, receipt, '
      'advances and what is owed, and prints', (tester) async {
    final (h, s) = await _start(tester);
    final p1 = await s.run(tester, () => s.pay(s.ahmed, name: 'محمد علي'));
    final p2 = await s.run(
      tester,
      () => s.pay(s.ahmed, name: 'سامي', service: 'قص اللحية'),
    );
    final c1 = await s.run(tester, () => s.cutOf(p1));
    final c2 = await s.run(tester, () => s.cutOf(p2));
    await s.run(tester, () => s.money.addAdvance(s.ahmed, 5000));
    await _openTeam(tester);

    await _tap(tester, _key('staff-record-${s.ahmed}'));
    await _password(tester, testPassword);
    expect(_key('record-screen'), findsOneWidget);
    for (final (id, customer, service, price, share, receipt) in [
      (c1, 'محمد علي', 'قص الشعر', '170', '68', '0001'),
      (c2, 'سامي', 'قص اللحية', '40', '16', '0002'),
    ]) {
      final row = _key('record-row-$id');
      expect(row, findsOneWidget);
      for (final t in [customer, service, price, share, receipt]) {
        expect(
          find.descendant(of: row, matching: find.text(t)),
          findsOneWidget,
          reason: '$customer $t',
        );
      }
    }
    expect(_text('record-count'), '2');
    expect(_text('record-advances'), '50 ${S.rcPound}');
    expect(_text('record-shares'), '84 ${S.rcPound}');
    // Owed: 84 of shares minus the 50 advance.
    expect(_text('record-due'), '34 ${S.rcPound}');

    // Print: one picture goes to the (fake) printer.
    await _tap(tester, _key('record-print'));
    expect(h.printer.calls, 1);
    expect(h.records, hasLength(1));
    final data = h.records.single;
    expect(data.staffName, 'أحمد');
    expect(data.rows, hasLength(2));
    expect(data.advances, 5000);
    expect(data.due, 3400);
    expect(find.text(S.printOk), findsOneWidget);

    // A failed print says so and the record stays.
    h.printer.result = PrintResult.failed;
    await _tap(tester, _key('record-print'));
    expect(find.text(S.recPrintFailed), findsOneWidget);
    expect(_key('record-screen'), findsOneWidget);

    // Back to the list.
    await _tap(tester, _key('record-back'));
    expect(_key('record-screen'), findsNothing);
    expect(_key('staff-screen'), findsOneWidget);
  });

  testWidgets("a salaried barber's record shows cut count and salary, with "
      'share 0 for each cut', (tester) async {
    final (_, s) = await _start(tester);
    final c1 = await s.cutOf(await s.run(tester, () => s.pay(s.bilal)));
    final c2 = await s.cutOf(
      await s.run(tester, () => s.pay(s.bilal, service: 'قص اللحية')),
    );
    await _openTeam(tester);
    await _tap(tester, _key('staff-record-${s.bilal}'));
    await _password(tester, testPassword);

    expect(_text('record-count'), '2');
    expect(_text('record-base'), '3,000 ${S.rcPound}');
    expect(_text('record-shares'), '0 ${S.rcPound}');
    expect(_text('record-due'), '3,000 ${S.rcPound}');
    for (final id in [c1, c2]) {
      final row = _key('record-row-$id');
      expect(row, findsOneWidget);
      expect(_text('record-share-$id'), '0');
    }
  });

  testWidgets('pay setup saves a percentage or a salary; percent over 100 '
      'and a negative salary are refused', (tester) async {
    final (_, s) = await _start(tester);
    await _openTeam(tester);
    await _tap(tester, _key('staff-pay-${s.ahmed}'));
    await _password(tester, testPassword);
    expect(_key('pay-setup-screen'), findsOneWidget);
    // Only two kinds exist.
    expect(_key('ps-type-percent'), findsOneWidget);
    expect(_key('ps-type-salary'), findsOneWidget);
    expect(find.byKey(const ValueKey('ps-type-fixed')), findsNothing);
    // The saved rule (40 percent) is shown.
    expect(
      tester.widget<TextField>(_input('ps-percent')).controller!.text,
      '40',
    );

    await _type(tester, 'ps-percent', '150');
    await _tap(tester, _key('ps-save'));
    expect(find.text(S.psBadPct), findsOneWidget);
    expect(
      await s.run(tester, () => s.staff.ruleOn(s.ahmed, _today)),
      PercentRule(40),
    );

    await _type(tester, 'ps-percent', '-5');
    await _tap(tester, _key('ps-save'));
    expect(find.text(S.psBadPct), findsOneWidget);

    await _type(tester, 'ps-percent', '55');
    await _tap(tester, _key('ps-save'));
    expect(_key('pay-setup-screen'), findsNothing);
    expect(
      await s.run(tester, () => s.staff.ruleOn(s.ahmed, _today)),
      PercentRule(55),
    );
    await _flushToast(tester);

    // A salary: negative is refused, a good one is saved.
    await _tap(tester, _key('staff-pay-${s.ahmed}'));
    await _tap(tester, _key('ps-type-salary'));
    await _type(tester, 'ps-salary', '-100');
    await _tap(tester, _key('ps-save'));
    expect(find.text(S.psBadSalary), findsOneWidget);
    expect(
      await s.run(tester, () => s.staff.ruleOn(s.ahmed, _today)),
      PercentRule(55),
    );
    await _type(tester, 'ps-salary', 'abc');
    await _tap(tester, _key('ps-save'));
    expect(find.text(S.psBadSalary), findsOneWidget);
    await _type(tester, 'ps-salary', '2500');
    await _tap(tester, _key('ps-save'));
    expect(
      await s.run(tester, () => s.staff.ruleOn(s.ahmed, _today)),
      SalaryRule(250000),
    );
    await _flushToast(tester);
  });

  test('a record sheet draws as a picture', () async {
    final png = await recordPng(
      RecordData(
        salonName: 'صالون النخبة',
        phone: '0100',
        staffName: 'أحمد',
        periodLabel: 'الشهر',
        rows: const [
          RecordRow(
            date: '4 ديسمبر',
            customer: 'محمد علي',
            service: 'قص الشعر',
            price: 17000,
            share: 6800,
            receipt: '0001',
          ),
        ],
        cutCount: 1,
        shares: 6800,
        base: 0,
        advances: 5000,
        paid: 0,
        due: 1800,
      ),
    );
    // A PNG starts with these bytes.
    expect(png.take(4).toList(), [0x89, 0x50, 0x4E, 0x47]);
  });

  for (final size in const [Size(1366, 768), Size(1440, 900)]) {
    for (final theme in const ['signboard', 'night']) {
      testWidgets('team, record, pay setup and form fit at '
          '${size.width.toInt()}x${size.height.toInt()} in the $theme theme', (
        tester,
      ) async {
        final (_, s) = await _start(tester, size: size, theme: theme);
        for (var i = 0; i < 12; i++) {
          await s.run(
            tester,
            () => s.pay(s.ahmed, name: 'عميل بإسم طويل جدا رقم $i'),
          );
        }
        await _openTeam(tester);
        expect(tester.takeException(), isNull);
        await _unlock(tester);
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('staff-tab-worker'));
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('staff-tab-barber'));

        await _tap(tester, _key('staff-edit-${s.ahmed}'));
        expect(_key('staff-form'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('sf-close'));

        await _tap(tester, _key('staff-record-${s.ahmed}'));
        expect(_key('record-screen'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('record-back'));

        await _tap(tester, _key('staff-pay-${s.ahmed}'));
        expect(_key('pay-setup-screen'), findsOneWidget);
        await _type(tester, 'ps-percent', '150');
        await _tap(tester, _key('ps-save'));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
