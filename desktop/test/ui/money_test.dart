import 'dart:async';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/money.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/core/wages.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/money_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/printing/receipt_printer.dart';
import 'package:salon_desk/printing/slip_sheet.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/providers.dart';

import 'helpers.dart';

const _today = '2026-12-04';

/// 2026-12-04 (a Friday), 3 PM local, whatever the time zone of the PC.
FakeClock _clock() => FakeClock(DateTime(2026, 12, 4, 15).toUtc());

/// A money repo that refuses every new expense, as for a closed day.
class _ClosedDayMoney extends MoneyRepo {
  _ClosedDayMoney(super.db, super.clock, super.staff);

  @override
  Future<bool> addExpense({
    required String name,
    required int amount,
    String? note,
    String? date,
  }) async => false;
}

/// The salon of a test: Ahmed (40 percent), Bilal (salary 3,000), a worker
/// (salary 2,000) and the services haircut 170 and beard 40.
class _Salon {
  _Salon(this.h)
    : staff = StaffRepo(h.db, h.clock),
      money = MoneyRepo(h.db, h.clock, StaffRepo(h.db, h.clock)),
      sales = SaleRepo(h.db, h.clock, StaffRepo(h.db, h.clock)),
      catalog = CatalogRepo(h.db, h.clock);

  final AppHarness h;
  final StaffRepo staff;
  final MoneyRepo money;
  final SaleRepo sales;
  final CatalogRepo catalog;
  late String ahmed, bilal, worker;
  final services = <String, String>{};
  var _seq = 0;

  Future<T> run<T>(WidgetTester t, Future<T> Function() f) async =>
      (await t.runAsync(f)) as T;

  Future<void> setUp(WidgetTester tester) => tester.runAsync(() async {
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
    worker = await staff.add(
      kind: 'worker',
      name: 'سعاد',
      role: 'استقبال',
      workHours: 'من 12 إلى 8',
      weeklyOff: 3,
      rule: SalaryRule(200000),
    );
    await catalog.seedDefaults();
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
    String method = 'cash',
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
      method: method,
      given: price,
    );
  }

  Future<String> product(
    String name, {
    int min = 3,
    int buy = 1000,
    int sell = 2000,
    int qty = 0,
  }) async {
    final id = 'prod-${_seq++}';
    await catalog.saveProduct(
      Product(
        id: id,
        tenantId: h.db.tenantId,
        createdAt: h.clock.nowUtc(),
        updatedAt: h.clock.nowUtc(),
        name: name,
        minQty: min,
        buyPrice: buy,
        sellPrice: sell,
        active: true,
      ),
    );
    if (qty > 0) await catalog.addStock(id, qty);
    return id;
  }
}

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _input(String k) =>
    find.descendant(of: _key(k), matching: find.byType(TextField));

String _text(String key) =>
    (find.byKey(ValueKey(key)).evaluate().single.widget as Text).data!;

/// The words inside a red banner (an ErrorBanner holds one Text).
String _banner(String key) =>
    (find
                .descendant(of: _key(key), matching: find.byType(Text))
                .evaluate()
                .single
                .widget
            as Text)
        .data!;

/// Presses a button twice in a row, the second time before anything
/// redraws. The second press may land on a box already closing.
Future<void> _pressTwice(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.tap(f, warnIfMissed: false);
}

String _pounds(int piastres) => S.payPounds(formatPounds(piastres));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(_input(key), text);
  await tester.pump();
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
  await s.setUp(tester);
  return (h, s);
}

/// Opens the الحسابات tab with the right password.
Future<void> _openMoney(WidgetTester tester) async {
  await tester.tap(find.text(S.tabMoney));
  await settleApp(tester);
  await _password(tester, testPassword);
  await pumpUntilFound(tester, _key('today-tab'));
  await settleApp(tester);
}

Future<void> _openTab(WidgetTester tester, String tab) =>
    _tap(tester, _key('money-tab-$tab'));

/// A money repo whose month numbers wait while [gate] is set.
class _GatedMoney extends MoneyRepo {
  _GatedMoney(super.db, super.clock, super.staff);

  Completer<void>? gate;

  @override
  Future<WageLine> wage(String staffId, String month) async {
    await gate?.future;
    return super.wage(staffId, month);
  }
}

/// A catalog whose next stock add fails once.
class _FlakyCatalog extends CatalogRepo {
  _FlakyCatalog(super.db, super.clock);

  bool failNext = false;

  @override
  Future<void> addStock(String productId, int qty) async {
    if (failNext) {
      failNext = false;
      throw StateError('stock add failed');
    }
    return super.addStock(productId, qty);
  }
}

void main() {
  test('a slip draws as a 576 wide picture that is not blank', () async {
    final png = await slipPng(
      const SlipData(
        salonName: S.sampleSalon,
        phone: '01012345678',
        title: S.slipSalary,
        lines: [
          SlipLine(S.slipName, 'أحمد'),
          SlipLine('', ''),
          SlipLine(S.slipAmount, '68 جنيه', bold: true),
        ],
        signLine: S.slipSign,
      ),
    );
    final image = (await (await ui.instantiateImageCodec(
      png,
    )).getNextFrame()).image;
    expect(image.width, 576);
    expect(image.height, greaterThan(150));
    final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final px = raw.buffer.asUint8List();
    var dark = 0;
    for (var i = 0; i < px.length; i += 4) {
      if (px[i] < 100) dark++;
    }
    expect(dark, greaterThan(500));
  });

  testWidgets('opening الحسابات asks the money password; cancelling shows '
      'nothing', (tester) async {
    final (h, _) = await _start(tester);
    await tester.tap(find.text(S.tabMoney));
    await settleApp(tester);
    expect(_key('admin-dialog'), findsOneWidget);
    expect(_key('money-screen'), findsNothing);
    await tester.tap(find.text(S.back));
    await settleApp(tester);
    expect(_key('money-screen'), findsNothing);
    expect(h.lock.isOpen(AdminScope.money), isFalse);

    await tester.tap(find.text(S.tabMoney));
    await settleApp(tester);
    await _password(tester, testPassword);
    expect(_key('money-screen'), findsOneWidget);
    expect(h.lock.isOpen(AdminScope.money), isTrue);

    // Leaving the tab closes the scope: coming back asks again.
    await tester.tap(find.text(S.tabBookings));
    await settleApp(tester);
    expect(h.lock.isOpen(AdminScope.money), isFalse);
  });

  testWidgets("today's numbers equal MoneyRepo.day and drawer", (tester) async {
    final (_, s) = await _start(tester);
    await s.run(tester, () async {
      await s.pay(s.ahmed);
      await s.pay(s.bilal, method: 'card');
      await s.pay(s.ahmed, service: 'قص اللحية', method: 'instapay');
      await s.money.addExpense(name: 'مية', amount: 2000);
      await s.money.addAdvance(s.ahmed, 5000);
    });
    final day = await s.run(tester, () => s.money.day(_today));
    final drawer = await s.run(tester, () => s.money.drawer(_today));
    // The numbers are not trivial: 170 cash, 170 card, 40 instapay.
    expect(day.income, 38000);
    expect(drawer.expected, 60000);

    await _openMoney(tester);
    expect(_text('today-income'), _pounds(day.income));
    for (final m in ['cash', 'card', 'instapay', 'wallet']) {
      expect(
        _text('today-method-$m'),
        _pounds(day.incomeByMethod[m]!),
        reason: m,
      );
    }
    expect(_text('today-expenses'), _pounds(day.expenses));
    for (final b in day.barbers) {
      expect(_text('today-barber-${b.staffId}-count'), '${b.count}');
      expect(_text('today-barber-${b.staffId}-income'), _pounds(b.income));
      expect(_text('today-barber-${b.staffId}-share'), _pounds(b.share));
    }
    expect(_text('drawer-opening'), _pounds(drawer.opening));
    expect(_text('drawer-cash'), _pounds(drawer.cash));
    // What leaves the drawer shows as a minus; a line with nothing in it
    // is not shown.
    expect(_text('drawer-expenses'), _pounds(-drawer.expenses));
    expect(_text('drawer-advances'), _pounds(-drawer.advances));
    expect(drawer.salaries, 0);
    expect(_key('drawer-salaries'), findsNothing);
    expect(_text('drawer-expected'), _pounds(drawer.expected));
    expect(find.text(S.tdClose), findsOneWidget);
    expect(_key('drawer-last-close'), findsNothing);
  });

  testWidgets('"اصرف واطبع" asks first, saves, then prints a slip', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    // The scope is closed again (for example after a long pause): the action
    // itself asks.
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('exp-new'));
    expect(_key('admin-dialog'), findsOneWidget);
    expect(_key('exp-dialog'), findsNothing);
    await _password(tester, 'nope');
    expect(find.textContaining('كلمة السر غلط'), findsOneWidget);
    await tester.tap(find.text(S.back));
    await settleApp(tester);
    expect(_key('exp-dialog'), findsNothing);
    expect(
      await s.run(tester, () => h.db.select(h.db.expenses).get()),
      isEmpty,
    );

    await _tap(tester, _key('exp-new'));
    await _password(tester, testPassword);
    expect(_key('exp-dialog'), findsOneWidget);
    expect(find.text(S.exPay), findsOneWidget);

    // Nothing is saved or printed with an empty box.
    await _tap(tester, _key('exp-confirm'));
    expect(find.text(S.exNeedName), findsOneWidget);
    await _type(tester, 'exp-name', 'كهرباء');
    await _tap(tester, _key('exp-confirm'));
    expect(find.text(S.exNeedAmount), findsOneWidget);
    expect(h.printer.calls, 0);

    await _type(tester, 'exp-amount', '150');
    await _type(tester, 'exp-note', 'فاتورة الشهر');
    await _tap(tester, _key('exp-confirm'));
    await pumpUntilGone(tester, _key('exp-dialog'));
    await settleApp(tester);

    final rows = await s.run(tester, () => h.db.select(h.db.expenses).get());
    expect(rows, hasLength(1));
    expect(rows.single.name, 'كهرباء');
    expect(rows.single.amount, 15000);
    expect(rows.single.note, 'فاتورة الشهر');
    expect(rows.single.date, _today);
    // A slip was drawn and sent to the printer.
    expect(h.slips, hasLength(1));
    expect(h.slips.single.title, S.slipExpense);
    expect(h.slips.single.lines.any((l) => l.value.contains('150')), isTrue);
    expect(h.printer.calls, 1);
    // The list shows it.
    expect(find.text('كهرباء'), findsOneWidget);
    await _flushToast(tester);
  });

  testWidgets('a failed print keeps the expense and says so', (tester) async {
    final (h, s) = await _start(tester);
    h.printer.result = PrintResult.failed;
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    await _tap(tester, _key('exp-new'));
    await _type(tester, 'exp-name', 'صيانة');
    await _type(tester, 'exp-amount', '75.5');
    await _tap(tester, _key('exp-confirm'));
    await pumpUntilGone(tester, _key('exp-dialog'));
    await settleApp(tester);
    final rows = await s.run(tester, () => h.db.select(h.db.expenses).get());
    expect(rows.single.amount, 7550);
    expect(find.text(S.exPrintFailed), findsOneWidget);
    await _flushToast(tester);
  });

  testWidgets('a double press on اصرف واطبع saves one expense', (tester) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    await _tap(tester, _key('exp-new'));
    await _type(tester, 'exp-name', 'شاي');
    await _type(tester, 'exp-amount', '20');
    await _pressTwice(tester, _key('exp-confirm'));
    await pumpUntilGone(tester, _key('exp-dialog'));
    await settleApp(tester);
    final rows = await s.run(tester, () => h.db.select(h.db.expenses).get());
    expect(rows, hasLength(1));
    expect(h.printer.calls, 1);
    await _flushToast(tester);
  });

  testWidgets('a new expense refused for a closed day has its own message', (
    tester,
  ) async {
    final (h, s) = await _start(
      tester,
      overrides: [
        moneyRepoProvider.overrideWith(
          (ref) => _ClosedDayMoney(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
            ref.watch(staffRepoProvider),
          ),
        ),
      ],
    );
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    await _tap(tester, _key('exp-new'));
    await _type(tester, 'exp-name', 'شاي');
    await _type(tester, 'exp-amount', '20');
    await _tap(tester, _key('exp-confirm'));
    expect(find.text(S.exAddClosed), findsOneWidget);
    expect(find.text(S.exClosed), findsNothing);
    expect(_key('exp-dialog'), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.expenses).get()),
      isEmpty,
    );
    expect(h.printer.calls, 0);
  });

  testWidgets('editing an expense on a closed day shows the refusal', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () async {
      await s.money.addExpense(name: 'مية', amount: 2000);
      await s.money.closeDay(0);
    });
    final id = (await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    )).single.id;
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    expect(_key('exp-row-$id'), findsOneWidget);

    await _tap(tester, _key('exp-edit-$id'));
    expect(find.text(S.exEdit), findsOneWidget);
    await _type(tester, 'exp-amount', '99');
    await _tap(tester, _key('exp-confirm'));
    expect(find.text(S.exClosed), findsOneWidget);
    // The box stays open and nothing changed.
    expect(_key('exp-dialog'), findsOneWidget);
    final row = (await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    )).single;
    expect(row.amount, 2000);
    expect(h.printer.calls, 0);
  });

  testWidgets('editing an expense of an open day saves the change', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () => s.money.addExpense(name: 'مية', amount: 2000));
    final id = (await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    )).single.id;
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    await _tap(tester, _key('exp-edit-$id'));
    await _type(tester, 'exp-amount', '35');
    await _tap(tester, _key('exp-confirm'));
    await pumpUntilGone(tester, _key('exp-dialog'));
    final row = (await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    )).single;
    expect(row.amount, 3500);
    expect(find.text(S.ceSaved), findsOneWidget);
    await _flushToast(tester);
  });

  testWidgets('low stock shows "محتاج تشتري", at or below the minimum', (
    tester,
  ) async {
    final (_, s) = await _start(tester);
    late String gel, wax, spray;
    await s.run(tester, () async {
      gel = await s.product('جل', min: 3, qty: 2);
      wax = await s.product('واكس', min: 3, qty: 3);
      spray = await s.product('سبراي', min: 3, qty: 10);
    });
    await _openMoney(tester);
    await _openTab(tester, 'stock');
    expect(_text('stock-qty-$gel'), '2');
    expect(_text('stock-qty-$wax'), '3');
    expect(_text('stock-qty-$spray'), '10');
    expect(_key('stock-low-$gel'), findsOneWidget);
    expect(_key('stock-low-$wax'), findsOneWidget);
    expect(_key('stock-low-$spray'), findsNothing);
    expect(find.text(S.skLow), findsNWidgets(2));
  });

  testWidgets('adding stock raises the count, clears the warning and writes '
      'an expense', (tester) async {
    final (h, s) = await _start(tester);
    late String gel;
    await s.run(tester, () async {
      gel = await s.product('جل', min: 3, buy: 1500, qty: 2);
    });
    await _openMoney(tester);
    await _openTab(tester, 'stock');
    expect(_key('stock-low-$gel'), findsOneWidget);
    final before = (await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    )).length;

    await _tap(tester, _key('stock-edit-$gel'));
    await _type(tester, 'stk-added', '8');
    await _tap(tester, _key('stk-confirm'));
    await pumpUntilGone(tester, _key('stock-dialog'));
    await settleApp(tester);

    expect(_text('stock-qty-$gel'), '10');
    expect(_key('stock-low-$gel'), findsNothing);
    final expenses = await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    );
    expect(expenses.length, before + 1);
    expect(expenses.any((e) => e.amount == 12000), isTrue);
    await _flushToast(tester);
  });

  testWidgets('a new product is saved with its count', (tester) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'stock');
    await _tap(tester, _key('stock-new'));
    await _tap(tester, _key('stk-confirm'));
    expect(find.text(S.skNeedName), findsOneWidget);
    await _type(tester, 'stk-name', 'شامبو');
    await _type(tester, 'stk-qty', '4');
    await _type(tester, 'stk-min', '2');
    await _type(tester, 'stk-buy', '10');
    await _type(tester, 'stk-sell', '20');
    await _tap(tester, _key('stk-confirm'));
    await pumpUntilGone(tester, _key('stock-dialog'));
    await settleApp(tester);

    final rows = await s.run(tester, () => s.catalog.watchProducts().first);
    expect(rows, hasLength(1));
    expect(rows.single.product.name, 'شامبو');
    expect(rows.single.product.minQty, 2);
    expect(rows.single.product.buyPrice, 1000);
    expect(rows.single.product.sellPrice, 2000);
    expect(rows.single.qty, 4);
    expect(_text('stock-qty-${rows.single.product.id}'), '4');
    final expenses = await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    );
    expect(expenses.single.amount, 4000);
    await _flushToast(tester);
  });

  testWidgets('close day shows the expected cash and saves the difference; '
      'it can be closed again after a later sale', (tester) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () async {
      await s.pay(s.ahmed);
      await s.money.addExpense(name: 'مية', amount: 2000);
    });
    // 500 opening + 170 cash - 20 expense.
    await _openMoney(tester);
    expect(_text('drawer-expected'), _pounds(65000));

    await _tap(tester, _key('close-day-button'));
    expect(_key('close-dialog'), findsOneWidget);
    expect(find.text(S.cdInfo('650')), findsOneWidget);
    expect(_text('close-expected'), _pounds(65000));

    // An empty box saves nothing.
    await _tap(tester, _key('close-confirm'));
    expect(find.text(S.cdNeedAmount), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.dayCloses).get()),
      isEmpty,
    );

    // The count is 5 short; a double press saves one row.
    await _type(tester, 'close-counted', '645');
    await _pressTwice(tester, _key('close-confirm'));
    await pumpUntilFound(tester, _key('close-result'));
    await settleApp(tester);
    var closes = await s.run(tester, () => h.db.select(h.db.dayCloses).get());
    expect(closes, hasLength(1));
    expect(closes.single.expected, 65000);
    expect(closes.single.counted, 64500);
    expect(closes.single.difference, -500);
    expect(_text('close-result'), S.cdLess('5'));
    // تم closes the box.
    await _tap(tester, _key('close-done'));
    expect(_key('close-dialog'), findsNothing);
    expect(_key('drawer-last-close'), findsOneWidget);
    expect(find.text(S.tdCloseAgain), findsOneWidget);

    // A sale after closing: the day can be closed again.
    await s.run(tester, () => s.pay(s.ahmed, service: 'قص اللحية'));
    await _tap(tester, _key('close-day-button'));
    expect(find.text(S.cdInfo('690')), findsOneWidget);
    await _type(tester, 'close-counted', '690');
    await _tap(tester, _key('close-confirm'));
    await pumpUntilFound(tester, _key('close-result'));
    expect(_text('close-result'), S.cdBalanced);
    closes = await s.run(
      tester,
      () => (h.db.select(
        h.db.dayCloses,
      )..orderBy([(c) => OrderingTerm.asc(c.at)])).get(),
    );
    expect(closes, hasLength(2));
    expect(closes.last.difference, 0);
    await _tap(tester, _key('close-done'));
    expect(_text('drawer-expected'), _pounds(69000));
  });

  testWidgets('a salary is paid after the password, prints a slip and shows '
      'the new numbers', (tester) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () => s.pay(s.ahmed));
    await _openMoney(tester);
    await _openTab(tester, 'sal');

    final wage = await s.run(tester, () => s.money.wage(s.ahmed, '2026-12'));
    expect(wage.due, 6800);
    expect(_text('sal-share-${s.ahmed}'), _pounds(wage.shares));
    expect(_text('sal-adv-${s.ahmed}'), _pounds(0));
    expect(_text('sal-due-${s.ahmed}'), _pounds(6800));
    expect(_text('sal-base-${s.bilal}'), _pounds(300000));
    expect(_text('sal-due-${s.bilal}'), _pounds(300000));
    expect(_text('sal-due-${s.worker}'), _pounds(200000));
    expect(_text('sal-total-due'), _pounds(6800 + 300000 + 200000));

    h.lock.close(AdminScope.money);
    await _tap(tester, _key('sal-pay-${s.ahmed}'));
    expect(_key('admin-dialog'), findsOneWidget);
    await _password(tester, 'nope');
    await tester.tap(find.text(S.back));
    await settleApp(tester);
    expect(
      await s.run(tester, () => h.db.select(h.db.salaryPayments).get()),
      isEmpty,
    );

    await _tap(tester, _key('sal-pay-${s.ahmed}'));
    await _password(tester, testPassword);
    expect(_key('sal-confirm'), findsOneWidget);
    expect(find.text(S.slAsk('68', 'أحمد')), findsOneWidget);
    await _pressTwice(tester, _key('sal-confirm-yes'));
    await pumpUntilGone(tester, _key('sal-confirm'));
    await settleApp(tester);

    final pays = await s.run(
      tester,
      () => h.db.select(h.db.salaryPayments).get(),
    );
    expect(pays, hasLength(1));
    expect(pays.single.staffId, s.ahmed);
    expect(pays.single.amount, 6800);
    expect(pays.single.month, '2026-12');
    expect(h.slips, hasLength(1));
    expect(h.slips.single.title, S.slipSalary);
    expect(h.slips.single.lines.any((l) => l.value.contains('أحمد')), isTrue);
    expect(h.printer.calls, 1);
    expect(_text('sal-paid-${s.ahmed}'), _pounds(6800));
    expect(_text('sal-due-${s.ahmed}'), _pounds(0));
    await _flushToast(tester);
  });

  testWidgets('nothing to pay, a future month and an earlier month show clear '
      'messages and pay nothing', (tester) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () async {
      await s.pay(s.ahmed);
      await s.money.paySalary(s.ahmed, '2026-12');
    });
    await _openMoney(tester);
    await _openTab(tester, 'sal');
    expect(_text('sal-due-${s.ahmed}'), _pounds(0));
    final payments = (await s.run(
      tester,
      () => h.db.select(h.db.salaryPayments).get(),
    )).length;

    // Nothing left for Ahmed this month.
    await _tap(tester, _key('sal-pay-${s.ahmed}'));
    expect(_banner('sal-message'), S.slNothing('أحمد'));

    // An earlier month than the last paid one is refused.
    await _tap(tester, _key('sal-month-prev'));
    expect(_text('sal-month'), '${S.months[10]} 2026');
    expect(_key('sal-message'), findsNothing);
    await _tap(tester, _key('sal-pay-${s.ahmed}'));
    expect(_banner('sal-message'), S.slRefused);

    // A month that did not come yet is refused, also for someone owed.
    await _tap(tester, _key('sal-month-next'));
    await _tap(tester, _key('sal-month-next'));
    expect(_text('sal-month'), '${S.months[0]} 2027');
    await _tap(tester, _key('sal-pay-${s.bilal}'));
    expect(_key('sal-confirm'), findsOneWidget);
    await _tap(tester, _key('sal-confirm-yes'));
    await pumpUntilGone(tester, _key('sal-confirm'));
    await settleApp(tester);
    expect(_banner('sal-message'), S.slRefused);

    expect(
      (await s.run(
        tester,
        () => h.db.select(h.db.salaryPayments).get(),
      )).length,
      payments,
    );
    expect(h.slips, isEmpty);
    expect(h.printer.calls, 0);
  });

  testWidgets('an advance is saved per person and lowers what is left', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () => s.pay(s.ahmed));
    await _openMoney(tester);
    await _openTab(tester, 'sal');
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('sal-adv-new'));
    await _password(tester, testPassword);
    expect(_key('adv-dialog'), findsOneWidget);
    await _tap(tester, _key('adv-confirm'));
    expect(find.text(S.adNeedAmount), findsOneWidget);
    await _type(tester, 'adv-amount', '50');
    await _tap(tester, _key('adv-confirm'));
    await pumpUntilGone(tester, _key('adv-dialog'));
    await settleApp(tester);

    final adv = await s.run(tester, () => h.db.select(h.db.advances).get());
    expect(adv.single.staffId, s.ahmed);
    expect(adv.single.amount, 5000);
    expect(_text('sal-adv-${s.ahmed}'), _pounds(5000));
    expect(_text('sal-due-${s.ahmed}'), _pounds(1800));

    // The person can be chosen.
    await _tap(tester, _key('sal-adv-new'));
    await tester.tap(_key('adv-person'));
    await settleApp(tester);
    await tester.tap(find.text('بلال').last);
    await settleApp(tester);
    await _type(tester, 'adv-amount', '100');
    await _tap(tester, _key('adv-confirm'));
    await pumpUntilGone(tester, _key('adv-dialog'));
    expect(_text('sal-adv-${s.bilal}'), _pounds(10000));
    expect(_text('sal-due-${s.bilal}'), _pounds(290000));
    await _flushToast(tester);
  });

  // Fix round 1: a box that stood open while the scope closed (idle time)
  // asks the password again at its own confirm button and writes nothing
  // before it.
  Finder adminBack() =>
      find.descendant(of: _key('admin-dialog'), matching: find.text(S.back));

  testWidgets('اصرف واطبع asks the password again when the scope closed; '
      'cancelling writes nothing', (tester) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    await _tap(tester, _key('exp-new'));
    await _type(tester, 'exp-name', 'ورق');
    await _type(tester, 'exp-amount', '30');
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('exp-confirm'));
    expect(_key('admin-dialog'), findsOneWidget);
    // Cancelled: nothing saved or printed, the box stays and can be used.
    await tester.tap(adminBack());
    await settleApp(tester);
    expect(_key('admin-dialog'), findsNothing);
    expect(_key('exp-dialog'), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.expenses).get()),
      isEmpty,
    );
    expect(h.printer.calls, 0);

    await _tap(tester, _key('exp-confirm'));
    expect(
      await s.run(tester, () => h.db.select(h.db.expenses).get()),
      isEmpty,
    );
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('exp-dialog'));
    await settleApp(tester);
    final rows = await s.run(tester, () => h.db.select(h.db.expenses).get());
    expect(rows.single.name, 'ورق');
    expect(rows.single.amount, 3000);
    expect(h.printer.calls, 1);
    await _flushToast(tester);
  });

  testWidgets('editing an expense asks the password again when the scope '
      'closed', (tester) async {
    final (h, s) = await _start(tester);
    await s.run(tester, () => s.money.addExpense(name: 'مية', amount: 2000));
    final id = (await s.run(
      tester,
      () => h.db.select(h.db.expenses).get(),
    )).single.id;
    await _openMoney(tester);
    await _openTab(tester, 'exp');
    await _tap(tester, _key('exp-edit-$id'));
    await _type(tester, 'exp-amount', '35');
    h.lock.close(AdminScope.money);
    await _tap(tester, _key('exp-confirm'));
    expect(_key('admin-dialog'), findsOneWidget);
    expect(
      (await s.run(
        tester,
        () => h.db.select(h.db.expenses).get(),
      )).single.amount,
      2000,
    );
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('exp-dialog'));
    await settleApp(tester);
    expect(
      (await s.run(
        tester,
        () => h.db.select(h.db.expenses).get(),
      )).single.amount,
      3500,
    );
    await _flushToast(tester);
  });

  testWidgets('اقفل asks the password again when the scope closed', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _tap(tester, _key('close-day-button'));
    await _type(tester, 'close-counted', '100');
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('close-confirm'));
    expect(_key('admin-dialog'), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.dayCloses).get()),
      isEmpty,
    );
    await _password(tester, testPassword);
    await pumpUntilFound(tester, _key('close-result'));
    expect(
      await s.run(tester, () => h.db.select(h.db.dayCloses).get()),
      hasLength(1),
    );
    await _tap(tester, _key('close-done'));
  });

  testWidgets('an advance asks the password again when the scope closed', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'sal');
    await _tap(tester, _key('sal-adv-new'));
    await _type(tester, 'adv-amount', '50');
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('adv-confirm'));
    expect(_key('admin-dialog'), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.advances).get()),
      isEmpty,
    );
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('adv-dialog'));
    await settleApp(tester);
    expect(
      (await s.run(
        tester,
        () => h.db.select(h.db.advances).get(),
      )).single.amount,
      5000,
    );
    await _flushToast(tester);
  });

  testWidgets('a salary asks the password again after the yes when the '
      'scope closed', (tester) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'sal');
    await _tap(tester, _key('sal-pay-${s.bilal}'));
    expect(_key('sal-confirm'), findsOneWidget);
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('sal-confirm-yes'));
    expect(_key('admin-dialog'), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.salaryPayments).get()),
      isEmpty,
    );
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('admin-dialog'));
    await settleApp(tester);
    final pays = await s.run(
      tester,
      () => h.db.select(h.db.salaryPayments).get(),
    );
    expect(pays.single.amount, 300000);
    await _flushToast(tester);
  });

  testWidgets('saving a product asks the password again when the scope '
      'closed', (tester) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'stock');
    await _tap(tester, _key('stock-new'));
    await _type(tester, 'stk-name', 'شامبو');
    await _type(tester, 'stk-qty', '4');
    await _type(tester, 'stk-min', '2');
    await _type(tester, 'stk-buy', '10');
    await _type(tester, 'stk-sell', '20');
    h.lock.close(AdminScope.money);

    await _tap(tester, _key('stk-confirm'));
    expect(_key('admin-dialog'), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.products).get()),
      isEmpty,
    );
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('stock-dialog'));
    await settleApp(tester);
    expect(
      await s.run(tester, () => h.db.select(h.db.products).get()),
      hasLength(1),
    );
    await _flushToast(tester);
  });

  testWidgets('a retry after a failed stock add saves one product, not two', (
    tester,
  ) async {
    late _FlakyCatalog flaky;
    final (h, s) = await _start(
      tester,
      overrides: [
        catalogRepoProvider.overrideWith((ref) {
          flaky = _FlakyCatalog(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
          );
          return flaky;
        }),
      ],
    );
    await _openMoney(tester);
    await _openTab(tester, 'stock');
    await _tap(tester, _key('stock-new'));
    await _type(tester, 'stk-name', 'شامبو');
    await _type(tester, 'stk-qty', '4');
    await _type(tester, 'stk-min', '2');
    await _type(tester, 'stk-buy', '10');
    await _type(tester, 'stk-sell', '20');
    flaky.failNext = true;

    await _tap(tester, _key('stk-confirm'));
    expect(_key('stk-error'), findsOneWidget);
    expect(_key('stock-dialog'), findsOneWidget);
    await _tap(tester, _key('stk-confirm'));
    await pumpUntilGone(tester, _key('stock-dialog'));
    await settleApp(tester);

    final products = await s.run(
      tester,
      () => h.db.select(h.db.products).get(),
    );
    expect(products, hasLength(1));
    final rows = await s.run(tester, () => s.catalog.watchProducts().first);
    expect(rows.single.qty, 4);
    await _flushToast(tester);
  });

  testWidgets('pay waits for the month numbers and then asks about the '
      'month on screen', (tester) async {
    late _GatedMoney gated;
    final (h, s) = await _start(
      tester,
      overrides: [
        moneyRepoProvider.overrideWith((ref) {
          gated = _GatedMoney(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
            ref.watch(staffRepoProvider),
          );
          return gated;
        }),
      ],
    );
    // Ahmed earns a share in December only.
    await s.run(tester, () => s.pay(s.ahmed));
    await _openMoney(tester);
    await _openTab(tester, 'sal');
    expect(_text('sal-due-${s.ahmed}'), _pounds(6800));

    // Step to the month before. Until its numbers are in, the December
    // amount still on screen cannot be paid or asked about.
    gated.gate = Completer<void>();
    await tester.tap(_key('sal-month-prev'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_text('sal-month'), '${S.months[10]} 2026');
    expect(_text('sal-due-${s.ahmed}'), _pounds(6800));
    await tester.tap(_key('sal-pay-${s.ahmed}'), warnIfMissed: false);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_key('admin-dialog'), findsNothing);
    expect(_key('sal-confirm'), findsNothing);
    gated.gate!.complete();
    gated.gate = null;
    await settleApp(tester);

    // Loaded: Ahmed has nothing in November. His December amount (68) is
    // never shown in a question or paid for that month.
    expect(_text('sal-due-${s.ahmed}'), _pounds(0));
    await _tap(tester, _key('sal-pay-${s.ahmed}'));
    expect(_key('sal-confirm'), findsNothing);
    expect(_banner('sal-message'), S.slNothing('أحمد'));
    expect(
      await s.run(tester, () => h.db.select(h.db.salaryPayments).get()),
      isEmpty,
    );
    expect(h.slips, isEmpty);
  });

  testWidgets('a stale zero never pays without the box: the amount is read '
      'again at the press', (tester) async {
    final (h, s) = await _start(tester);
    await _openMoney(tester);
    await _openTab(tester, 'sal');
    // Ahmed shows 0 now; a sale makes 68 due behind the screen's back.
    expect(_text('sal-due-${s.ahmed}'), _pounds(0));
    await s.run(tester, () => s.pay(s.ahmed));
    await _tap(tester, _key('sal-pay-${s.ahmed}'));
    expect(_key('sal-confirm'), findsOneWidget);
    expect(find.text(S.slAsk('68', 'أحمد')), findsOneWidget);
    expect(
      await s.run(tester, () => h.db.select(h.db.salaryPayments).get()),
      isEmpty,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
  });

  for (final size in const [Size(1366, 768), Size(1440, 900)]) {
    for (final theme in const ['signboard', 'night']) {
      testWidgets('every money tab fits at ${size.width.toInt()}x'
          '${size.height.toInt()} in $theme', (tester) async {
        final (_, s) = await _start(tester, size: size, theme: theme);
        await s.run(tester, () async {
          await s.pay(s.ahmed);
          await s.pay(s.bilal, method: 'card');
          await s.money.addExpense(name: 'مية', amount: 2000);
          await s.money.addAdvance(s.ahmed, 5000);
          await s.product('جل', qty: 1);
          await s.product('سبراي', qty: 9);
        });
        await _openMoney(tester);
        for (final tab in ['today', 'exp', 'sal', 'stock']) {
          await _openTab(tester, tab);
          expect(tester.takeException(), isNull, reason: tab);
        }
        for (final (tab, button) in [
          ('exp', 'exp-new'),
          ('stock', 'stock-new'),
          ('sal', 'sal-adv-new'),
          ('today', 'close-day-button'),
        ]) {
          await _openTab(tester, tab);
          await _tap(tester, _key(button));
          expect(tester.takeException(), isNull, reason: button);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settleApp(tester);
        }
      });
    }
  }
}
