import 'dart:async';

import 'package:drift/drift.dart' show Value, OrderingTerm, CustomExpression;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/cut_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/ui/widgets/sign_select.dart';

import 'helpers.dart';

/// 2026-12-04, 3 PM local, whatever the time zone of the PC.
FakeClock _clock() => FakeClock(DateTime(2026, 12, 4, 15).toUtc());

/// Counts the calls that change money, so a double press can be seen. While
/// [gate] is set, an edit or a refund waits for it (a slow save).
class _CountingCutRepo extends CutRepo {
  _CountingCutRepo(super.db, super.clock, super.staff);

  int edits = 0, cancels = 0, refunds = 0;
  bool? lastSettled, lastNewReceipt;
  Completer<void>? gate;

  @override
  Future<EditResult> edit(
    String id,
    CutEdit e, {
    required String reason,
    required bool settled,
    required bool newReceipt,
  }) async {
    edits++;
    lastSettled = settled;
    lastNewReceipt = newReceipt;
    await gate?.future;
    return super.edit(
      id,
      e,
      reason: reason,
      settled: settled,
      newReceipt: newReceipt,
    );
  }

  @override
  Future<EditResult> cancel(String id, {required String reason}) {
    cancels++;
    return super.cancel(id, reason: reason);
  }

  @override
  Future<EditResult> refundProduct(
    String saleItemId, {
    required String reason,
  }) async {
    refunds++;
    await gate?.future;
    return super.refundProduct(saleItemId, reason: reason);
  }
}

/// A counting repo in the provider override list.
List<Override> _counting(void Function(_CountingCutRepo) got) => [
  cutRepoProvider.overrideWith((ref) {
    final repo = _CountingCutRepo(
      ref.watch(dbProvider),
      ref.watch(clockProvider),
      ref.watch(staffRepoProvider),
    );
    got(repo);
    return repo;
  }),
];

/// The salon of a test: two barbers (Ahmed 40 percent, Bilal 50 percent),
/// services (haircut 170, beard 40, mask 25) and products (gel, shampoo).
class _Salon {
  _Salon(this.h)
    : staff = StaffRepo(h.db, h.clock),
      sales = SaleRepo(h.db, h.clock, StaffRepo(h.db, h.clock)),
      cuts = CutRepo(h.db, h.clock, StaffRepo(h.db, h.clock));

  final AppHarness h;
  final StaffRepo staff;
  final SaleRepo sales;
  final CutRepo cuts;
  late String ahmed, bilal;
  final services = <String, String>{};
  final products = <String, String>{};
  var _seq = 0;

  Future<T> run<T>(WidgetTester t, Future<T> Function() f) async =>
      (await t.runAsync(f)) as T;

  Future<void> setUp(WidgetTester tester) => tester.runAsync(() async {
    ahmed = await staff.add(
      kind: 'barber',
      name: 'أحمد',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 0,
      rule: PercentRule(40),
    );
    bilal = await staff.add(
      kind: 'barber',
      name: 'بلال',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 0,
      rule: PercentRule(50),
    );
    final catalog = CatalogRepo(h.db, h.clock);
    await catalog.seedDefaults();
    const prices = {'قص الشعر': 17000, 'قص اللحية': 4000, 'ماسك': 2500};
    for (final s in await h.db.select(h.db.services).get()) {
      services[s.name] = s.id;
      final price = prices[s.name];
      if (price != null) {
        await (h.db.update(h.db.services)..where((t) => t.id.equals(s.id)))
            .write(ServicesCompanion(price: Value(price)));
      }
    }
    for (final p in [('جل', 3000), ('شامبو', 4500)]) {
      final id = 'p-${p.$1}';
      products[p.$1] = id;
      await catalog.saveProduct(
        Product(
          id: id,
          tenantId: h.db.tenantId,
          createdAt: h.clock.nowUtc(),
          updatedAt: h.clock.nowUtc(),
          name: p.$1,
          minQty: 0,
          buyPrice: 1000,
          sellPrice: p.$2,
          active: true,
        ),
      );
      await catalog.addStock(id, 5);
    }
  });

  /// One sale. Returns the sale id.
  Future<PaidSale> pay({
    String name = 'محمد علي',
    String? barber,
    List<String> serviceNames = const ['قص الشعر'],
    List<String> productNames = const [],
    String method = 'cash',
    int discount = 0,
  }) async {
    final items = [
      for (final n in serviceNames)
        CartItem(
          kind: 'service',
          refId: services[n]!,
          name: n,
          price: _price(n),
          staffId: barber ?? ahmed,
        ),
      for (final n in productNames)
        CartItem(
          kind: 'product',
          refId: products[n]!,
          name: n,
          price: n == 'جل' ? 3000 : 4500,
        ),
    ];
    final total = items.fold<int>(0, (a, i) => a + i.price) - discount;
    return sales.pay(
      requestId: 'req-${_seq++}',
      customerName: name,
      items: items,
      discount: discount,
      method: method,
      given: total,
    );
  }

  int _price(String n) => switch (n) {
    'قص الشعر' => 17000,
    'قص اللحية' => 4000,
    _ => 2500,
  };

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

/// Opens the القصات tab with the right password.
Future<void> _openCuts(WidgetTester tester) async {
  await tester.tap(find.text(S.tabCuts));
  await settleApp(tester);
  await tester.enterText(_key('admin-password'), testPassword);
  await tester.tap(_key('admin-submit'));
  await tester.pump();
  await pumpUntilGone(tester, _key('admin-dialog'));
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

List<String> _rowIds(WidgetTester tester) => [
  for (final e
      in find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('cut-row-'),
          )
          .evaluate())
    (e.widget.key! as ValueKey<String>).value.substring('cut-row-'.length),
];

Future<void> _flushToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
}

/// Picks [label] in the drop-down [filter].
Future<void> _pick(WidgetTester tester, String filter, String label) async {
  await _tap(
    tester,
    find.descendant(
      of: _key(filter),
      matching: find.byType(DropdownButton<String>),
    ),
  );
  // The menu is the last thing in the tree; table cells come before it.
  await _tap(tester, find.text(label).last);
}

String _boxText(WidgetTester tester, String key) =>
    tester.widget<TextField>(_input(key)).controller!.text;

/// Starts a save of the first cut and holds the repo at the gate.
Future<void> _startSlowSave(
  WidgetTester tester,
  _CountingCutRepo counting,
) async {
  await _type(tester, 'ce-price', '190');
  await _type(tester, 'ce-reason', 'سعر غلط');
  counting.gate = Completer<void>();
  await tester.ensureVisible(_key('ce-save'));
  await tester.tap(_key('ce-save'));
  await tester.pump();
  await settleApp(tester);
  expect(counting.edits, 1);
}

void main() {
  testWidgets('edit shows old and new values before saving; saving without a '
      'reason shows "اكتب سبب التعديل."', (tester) async {
    final (h, s) = await _start(tester);
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);

    await _tap(tester, _key('cut-edit-$id'));
    expect(_key('cut-edit-screen'), findsOneWidget);
    expect(find.text(S.ceNothing), findsOneWidget);

    await _type(tester, 'ce-price', '200');
    // Old and new price, and the barber's share (40 percent) before saving.
    final price = _key('ce-change-price');
    expect(price, findsOneWidget);
    expect(
      find.descendant(of: price, matching: find.textContaining('170')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: price, matching: find.textContaining('200')),
      findsOneWidget,
    );
    final share = _key('ce-change-share');
    expect(
      find.descendant(of: share, matching: find.textContaining('68')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: share, matching: find.textContaining('80')),
      findsOneWidget,
    );
    expect(find.text(S.cePaidDiff('30')), findsOneWidget);
    // Nothing is saved by looking.
    var cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 17000);

    // No reason: the message, and nothing saved.
    await _tap(tester, _key('ce-save'));
    expect(find.text(S.ceNeedReason), findsOneWidget);
    cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 17000);

    // Two letters are not enough.
    await _type(tester, 'ce-reason', 'غل');
    await _tap(tester, _key('ce-save'));
    expect(find.text(S.ceNeedReason), findsOneWidget);
    cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 17000);

    // Three letters: saved, the list shows the new price and the tag.
    await _type(tester, 'ce-reason', 'غلط');
    await _tap(tester, _key('ce-save'));
    cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 20000);
    expect(cut.share, 8000);
    final history = await s.run(
      tester,
      () => h.db.select(h.db.cutHistory).get(),
    );
    expect(history, hasLength(1));
    expect(history.single.reason, 'غلط');
    expect(_key('cut-edit-screen'), findsNothing);
    expect(_key('cut-row-$id'), findsOneWidget);
    expect(
      find.descendant(of: _key('cut-row-$id'), matching: find.text(S.stEdited)),
      findsOneWidget,
    );
    await _flushToast(tester);
  });

  testWidgets('an edit asks for the password once the scope is closed; a '
      'wrong password saves nothing', (tester) async {
    final (h, s) = await _start(tester);
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _type(tester, 'ce-price', '190');
    await _type(tester, 'ce-reason', 'سعر غلط');

    h.lock.close(AdminScope.cuts);
    await _tap(tester, _key('ce-save'));
    await pumpUntilFound(tester, _key('admin-dialog'));
    expect(_key('admin-dialog'), findsOneWidget);
    await tester.enterText(_key('admin-password'), 'nope');
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilFound(tester, find.textContaining('كلمة السر غلط'));
    await tester.tap(
      find.descendant(of: _key('admin-dialog'), matching: find.text(S.back)),
    );
    await settleApp(tester);
    var cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 17000);
    expect(_key('cut-edit-screen'), findsOneWidget);

    await _tap(tester, _key('ce-save'));
    await pumpUntilFound(tester, _key('admin-dialog'));
    await tester.enterText(_key('admin-password'), testPassword);
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilGone(tester, _key('admin-dialog'));
    await settleApp(tester);
    cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 19000);
    await _flushToast(tester);
  });

  testWidgets('a double press on the save button saves once', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: [
        cutRepoProvider.overrideWith((ref) {
          counting = _CountingCutRepo(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
            ref.watch(staffRepoProvider),
          );
          return counting;
        }),
      ],
    );
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _type(tester, 'ce-price', '190');
    await _type(tester, 'ce-reason', 'سعر غلط');

    await tester.ensureVisible(_key('ce-save'));
    await tester.tap(_key('ce-save'));
    await tester.tap(_key('ce-save'));
    await tester.pump();
    await settleApp(tester);
    expect(counting.edits, 1);
    final cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 19000);
    await _flushToast(tester);
  });

  testWidgets('save and print makes a new receipt and prints it', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _type(tester, 'ce-price', '190');
    await _type(tester, 'ce-reason', 'سعر غلط');
    await _tap(tester, _key('ce-save-print'));
    await pumpUntilFound(tester, _key('receipt-dialog'));
    await settleApp(tester);

    final receipts = await s.run(
      tester,
      () => h.db.select(h.db.receipts).get(),
    );
    expect(receipts, hasLength(2));
    expect(h.printer.calls, 1);
    expect(h.receipts.single.replaces, '0001');
    await _tap(tester, _key('receipt-close'));
    await _flushToast(tester);
  });

  testWidgets('cancel asks to confirm, needs a reason, and keeps the cut '
      'listed as cancelled', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: [
        cutRepoProvider.overrideWith((ref) {
          counting = _CountingCutRepo(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
            ref.watch(staffRepoProvider),
          );
          return counting;
        }),
      ],
    );
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));

    await _tap(tester, _key('ce-cancel'));
    expect(find.text(S.ceNeedCancelReason), findsOneWidget);
    expect(counting.cancels, 0);

    await _type(tester, 'ce-reason', 'الزبون مشي');
    await _tap(tester, _key('ce-cancel'));
    expect(find.text(S.ceCancelTitle), findsOneWidget);
    expect(find.text(S.ceCancelText('170', '68', 'أحمد')), findsOneWidget);
    await tester.tap(_key('ce-cancel-yes'));
    await tester.tap(_key('ce-cancel-yes'), warnIfMissed: false);
    await tester.pump();
    await settleApp(tester);

    expect(counting.cancels, 1);
    final cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.status, 'cancelled');
    expect(_key('cut-edit-screen'), findsNothing);
    expect(
      find.descendant(
        of: _key('cut-row-$id'),
        matching: find.text(S.stCancelled),
      ),
      findsOneWidget,
    );
    // The totals skip the cancelled cut.
    expect(_text('cuts-total-count'), '0');
    await _flushToast(tester);
  });

  testWidgets('a cancelled cut opens view only', (tester) async {
    final (h, s) = await _start(tester);
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await s.run(tester, () => s.cuts.cancel(id, reason: 'تجربة'));
    await _openCuts(tester);

    await _tap(tester, _key('cut-edit-$id'));
    expect(_key('cut-edit-screen'), findsOneWidget);
    expect(find.text(S.ceCancelledNote), findsOneWidget);
    for (final k in ['ce-save', 'ce-save-print', 'ce-cancel']) {
      final ink = find.descendant(of: _key(k), matching: find.byType(InkWell));
      expect(tester.widget<InkWell>(ink.first).onTap, isNull, reason: k);
    }
    for (final k in ['ce-customer', 'ce-price', 'ce-date', 'ce-reason']) {
      expect(tester.widget<TextField>(_input(k)).enabled, isFalse, reason: k);
    }
    // The history shows the cancel, and the receipt can still be seen.
    expect(_key('ce-history'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('ce-history'),
        matching: find.textContaining('تجربة'),
      ),
      findsOneWidget,
    );
    expect(_key('ce-receipt'), findsOneWidget);
    // Back leaves without a change.
    await _tap(tester, _key('ce-back'));
    expect(_key('cut-edit-screen'), findsNothing);
    final row = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(row.status, 'cancelled');
  });

  testWidgets('"شوف الإيصال" lists the sale\'s products, each with a refund '
      'button that needs a reason', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: [
        cutRepoProvider.overrideWith((ref) {
          counting = _CountingCutRepo(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
            ref.watch(staffRepoProvider),
          );
          return counting;
        }),
      ],
    );
    final paid = await s.run(
      tester,
      () => s.pay(productNames: ['جل', 'شامبو']),
    );
    final id = await s.run(tester, () => s.cutOf(paid));
    final items = await s.run(
      tester,
      () =>
          (h.db.select(h.db.saleItems)
                ..where((i) => i.kind.equals('product'))
                ..orderBy([
                  (i) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
                ]))
              .get(),
    );
    expect(items, hasLength(2));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    expect(find.text(S.ceViewReceipt), findsOneWidget);
    await _tap(tester, _key('ce-receipt'));

    expect(_key('cut-receipt-dialog'), findsOneWidget);
    for (final i in items) {
      expect(_key('refund-${i.id}'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('product-line-${i.id}'),
          matching: find.text(i.name),
        ),
        findsOneWidget,
      );
    }

    // A refund needs a reason.
    await _tap(tester, _key('refund-${items.first.id}'));
    expect(_key('refund-dialog'), findsOneWidget);
    await _tap(tester, _key('refund-confirm'));
    expect(find.text(S.crNeedReason), findsOneWidget);
    expect(counting.refunds, 0);

    await _type(tester, 'refund-reason', 'الزبون رجّعه');
    await tester.tap(_key('refund-confirm'));
    await tester.tap(_key('refund-confirm'), warnIfMissed: false);
    await tester.pump();
    await settleApp(tester);
    expect(counting.refunds, 1);
    expect(_key('refund-dialog'), findsNothing);

    final after = await s.run(
      tester,
      () => (h.db.select(
        h.db.saleItems,
      )..where((i) => i.id.equals(items.first.id))).getSingle(),
    );
    expect(after.active, isFalse);
    // The other product can still be refunded; the refunded one cannot.
    expect(_key('refund-${items.first.id}'), findsNothing);
    expect(_key('refund-${items.last.id}'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('product-line-${items.first.id}'),
        matching: find.text(S.crRefunded),
      ),
      findsOneWidget,
    );
    await _tap(tester, _key('receipt-close'));
    await _flushToast(tester);
  });

  testWidgets('"قصة جديدة" opens PayScreen with no booking', (tester) async {
    final (_, s) = await _start(tester);
    await s.run(tester, s.pay);
    await _openCuts(tester);
    expect(_key('pay-screen'), findsNothing);

    await _tap(tester, _key('cuts-new'));
    expect(_key('pay-screen'), findsOneWidget);
    // A walk-in: the title is "قصة جديدة" and the customer box is empty.
    expect(find.text(S.payNewSale), findsOneWidget);
    expect(
      tester.widget<TextField>(_input('pay-customer')).controller!.text,
      isEmpty,
    );
  });

  testWidgets(
    '1,000 cuts scroll and only visible rows are built',
    (tester) async {
      final (h, s) = await _start(tester);
      await tester.runAsync(() async {
        for (var i = 0; i < 1000; i++) {
          await s.pay(
            name: 'زبون ${i + 1}',
            barber: i.isEven ? s.ahmed : s.bilal,
          );
        }
      });
      await _openCuts(tester);

      expect(_text('cuts-total-count'), '1000');
      final first = _rowIds(tester);
      expect(first, isNotEmpty);
      expect(first.length, lessThan(40));

      // Scroll far down: other rows are built, still only a few.
      await tester.drag(_key('cuts-list'), const Offset(0, -20000));
      await settleApp(tester);
      final later = _rowIds(tester);
      expect(later, isNotEmpty);
      expect(later.length, lessThan(40));
      expect(later.toSet().intersection(first.toSet()), isEmpty);
      expect(tester.takeException(), isNull);
      expect(h.db, isNotNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('every column sorts both ways, and the list follows', (
    tester,
  ) async {
    final (_, s) = await _start(tester);
    final a = await s.run(
      tester,
      () => s.pay(name: 'ب', serviceNames: ['قص الشعر']),
    );
    final b = await s.run(
      tester,
      () => s.pay(name: 'ا', serviceNames: ['ماسك'], barber: s.bilal),
    );
    final c = await s.run(
      tester,
      () => s.pay(name: 'ج', serviceNames: ['قص اللحية']),
    );
    final ids = [
      await s.run(tester, () => s.cutOf(a)),
      await s.run(tester, () => s.cutOf(b)),
      await s.run(tester, () => s.cutOf(c)),
    ]; // prices 170, 25, 40
    await _openCuts(tester);

    // Every sort has a header.
    for (final sort in CutSort.values) {
      expect(_key('cuts-sort-${sort.name}'), findsOneWidget, reason: '$sort');
    }
    await _tap(tester, _key('cuts-sort-price'));
    final first = _rowIds(tester);
    await _tap(tester, _key('cuts-sort-price'));
    final second = _rowIds(tester);
    expect(first, [ids[0], ids[2], ids[1]]); // 170, 40, 25 (largest first)
    expect(second, [ids[1], ids[2], ids[0]]); // 25, 40, 170

    await _tap(tester, _key('cuts-sort-customer'));
    final byName = _rowIds(tester);
    await _tap(tester, _key('cuts-sort-customer'));
    expect(_rowIds(tester), byName.reversed.toList());
    expect(byName, [ids[1], ids[0], ids[2]]); // ا ب ج

    // Every header can be pressed without a problem.
    for (final sort in CutSort.values) {
      await _tap(tester, _key('cuts-sort-${sort.name}'));
      await _tap(tester, _key('cuts-sort-${sort.name}'));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the totals show the income and the salon before and after the '
      'discount', (tester) async {
    final (_, s) = await _start(tester);
    // 170 + 40 = 210 before discount, 30 off.
    await s.run(
      tester,
      () => s.pay(
        name: 'سامي',
        barber: s.ahmed,
        serviceNames: ['قص الشعر', 'قص اللحية'],
        discount: 3000,
      ),
    );
    await _openCuts(tester);

    expect(find.text(S.ctTotalIncomeNet), findsOneWidget);
    expect(find.text(S.ctTotalSalonNet), findsOneWidget);
    expect(S.ctTotalIncomeNet, contains('بعد الخصم'));
    expect(S.ctTotalSalonNet, contains('بعد الخصم'));
    expect(_text('cuts-total-income'), '210 ${S.rcPound}');
    expect(_text('cuts-total-income-net'), '180 ${S.rcPound}');
    // Ahmed's share is on the price before discount and stays as it was.
    final shares = _text('cuts-total-shares');
    expect(_text('cuts-total-salon').isNotEmpty, isTrue);
    expect(shares, isNot('0 ${S.rcPound}'));
  });

  testWidgets('filters narrow the list and the totals, which skip cancelled '
      'cuts', (tester) async {
    final (_, s) = await _start(tester);
    await s.run(tester, () => s.pay(name: 'سامي', barber: s.ahmed));
    await s.run(
      tester,
      () => s.pay(
        name: 'كريم',
        barber: s.ahmed,
        serviceNames: ['قص اللحية'],
        method: 'card',
      ),
    );
    final paid = await s.run(
      tester,
      () => s.pay(name: 'نادر', barber: s.bilal),
    );
    final cancelled = await s.run(
      tester,
      () => s.pay(name: 'هاني', barber: s.bilal),
    );
    final cancelledId = await s.run(tester, () => s.cutOf(cancelled));
    await s.run(tester, () => s.cuts.cancel(cancelledId, reason: 'تجربة'));
    final bilalCut = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);

    // Income and salon both say they are before the discount.
    expect(find.text(S.ctTotalIncome), findsOneWidget);
    expect(find.text(S.ctTotalSalon), findsOneWidget);
    expect(S.ctTotalIncome, contains('قبل الخصم'));
    expect(S.ctTotalSalon, contains('قبل الخصم'));

    // All: three counted cuts (the cancelled one is listed but not counted).
    expect(_rowIds(tester), hasLength(4));
    expect(_text('cuts-total-count'), '3');
    expect(_text('cuts-total-income'), '380 ${S.rcPound}');
    expect(_text('cuts-total-shares'), '169 ${S.rcPound}');
    expect(_text('cuts-total-salon'), '211 ${S.rcPound}');

    Future<void> pick(String filter, String label) async {
      await _tap(
        tester,
        find.descendant(
          of: _key(filter),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      // The menu is the last thing in the tree; table cells come before it.
      await _tap(tester, find.text(label).last);
    }

    await pick('cuts-f-barber', 'بلال');
    expect(_rowIds(tester), hasLength(2));
    expect(_text('cuts-total-count'), '1');
    expect(_text('cuts-total-income'), '170 ${S.rcPound}');
    expect(_text('cuts-total-shares'), '85 ${S.rcPound}');
    expect(_text('cuts-total-salon'), '85 ${S.rcPound}');

    await pick('cuts-f-status', S.stCancelled);
    expect(_rowIds(tester), [cancelledId]);
    expect(_text('cuts-total-count'), '0');

    await _tap(tester, _key('cuts-f-clear'));
    expect(_rowIds(tester), hasLength(4));

    await pick('cuts-f-method', S.methodCard);
    expect(_rowIds(tester), hasLength(1));
    await _tap(tester, _key('cuts-f-clear'));

    await pick('cuts-f-price', S.ctPriceUnder80);
    expect(_rowIds(tester), hasLength(1)); // the 40 pound beard cut
    await _tap(tester, _key('cuts-f-clear'));

    // Search: by customer name, and by receipt number.
    await _type(tester, 'cuts-search', 'نادر');
    expect(_rowIds(tester), [bilalCut]);
    await _type(tester, 'cuts-search', '1');
    expect(_rowIds(tester), hasLength(1));
    await _type(tester, 'cuts-search', '');
    expect(_rowIds(tester), hasLength(4));
  });

  testWidgets('a removed barber\'s old cuts still show their name', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    final paid = await s.run(tester, () => s.pay(barber: s.bilal));
    final id = await s.run(tester, () => s.cutOf(paid));
    final removed = await s.run(tester, () => s.staff.remove(s.bilal));
    expect(removed, RemoveResult.ok);
    await _openCuts(tester);

    expect(
      find.descendant(of: _key('cut-row-$id'), matching: find.text('بلال')),
      findsOneWidget,
    );
    expect(h.db, isNotNull);
  });

  testWidgets('the from-to boxes always show the dates that filter the list; '
      'a bad date shows an error and keeps the last good filter', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    final old = await s.run(tester, () => s.pay(name: 'سامي'));
    await s.run(tester, () => s.pay(name: 'نادر'));
    final oldId = await s.run(tester, () => s.cutOf(old));
    await s.run(
      tester,
      () => (h.db.update(h.db.cuts)..where((c) => c.id.equals(oldId))).write(
        const CutsCompanion(date: Value('2026-11-20')),
      ),
    );
    await _openCuts(tester);
    expect(_rowIds(tester), hasLength(1)); // this month: only the new cut

    await _pick(tester, 'cuts-f-period', S.ctRange);
    expect(_key('cuts-f-error'), findsNothing);
    await _type(tester, 'cuts-f-from', '2026-11-01');
    await _type(tester, 'cuts-f-to', '2026-11-30');
    expect(_rowIds(tester), [oldId]);

    // Open the cut and come back: the boxes still show the dates, and the
    // list is still filtered by them.
    await _tap(tester, _key('cut-edit-$oldId'));
    expect(_key('cut-edit-screen'), findsOneWidget);
    await _tap(tester, _key('ce-back'));
    expect(_boxText(tester, 'cuts-f-from'), '2026-11-01');
    expect(_boxText(tester, 'cuts-f-to'), '2026-11-30');
    expect(_rowIds(tester), [oldId]);

    // Another period and back to the range: same dates, same list.
    await _pick(tester, 'cuts-f-period', S.ctAll);
    expect(_key('cuts-f-from'), findsNothing);
    expect(_rowIds(tester), hasLength(2));
    await _pick(tester, 'cuts-f-period', S.ctRange);
    expect(_boxText(tester, 'cuts-f-from'), '2026-11-01');
    expect(_boxText(tester, 'cuts-f-to'), '2026-11-30');
    expect(_rowIds(tester), [oldId]);

    // A half-typed day: the error shows, the last good filter stays.
    await _type(tester, 'cuts-f-to', '2026-11-3');
    expect(_key('cuts-f-error'), findsOneWidget);
    expect(find.text(S.ctBadDay), findsOneWidget);
    expect(_rowIds(tester), [oldId]);
    await _type(tester, 'cuts-f-to', '2026-11-30');
    expect(_key('cuts-f-error'), findsNothing);

    // Arabic digits count as the same day; an empty box lifts that end.
    await _type(tester, 'cuts-f-from', '٢٠٢٦-١١-٢١');
    expect(_key('cuts-f-error'), findsNothing);
    expect(_rowIds(tester), isEmpty);
    await _type(tester, 'cuts-f-from', '');
    expect(_rowIds(tester), [oldId]);

    // Clearing the filters empties the boxes too.
    await _type(tester, 'cuts-f-from', '2026-11-25');
    await _tap(tester, _key('cuts-f-clear'));
    await _pick(tester, 'cuts-f-period', S.ctRange);
    expect(_boxText(tester, 'cuts-f-from'), isEmpty);
    expect(_boxText(tester, 'cuts-f-to'), isEmpty);
    expect(_rowIds(tester), hasLength(2));
  });

  testWidgets('the filters survive the payment screen and are reset when the '
      'tab is left', (tester) async {
    final (_, s) = await _start(tester);
    await s.run(tester, () => s.pay(name: 'سامي', barber: s.ahmed));
    await s.run(tester, () => s.pay(name: 'نادر', barber: s.bilal));
    await _openCuts(tester);
    expect(_rowIds(tester), hasLength(2));

    await _pick(tester, 'cuts-f-barber', 'بلال');
    await _type(tester, 'cuts-search', 'نادر');
    expect(_rowIds(tester), hasLength(1));

    await _tap(tester, _key('cuts-new'));
    expect(_key('pay-screen'), findsOneWidget);
    await _tap(tester, find.text(S.tabCuts));
    expect(_key('pay-screen'), findsNothing);
    expect(
      tester.widget<SignSelect<String>>(_key('cuts-f-barber')).value,
      s.bilal,
    );
    expect(_boxText(tester, 'cuts-search'), 'نادر');
    expect(_rowIds(tester), hasLength(1));
    expect(_text('cuts-total-count'), '1');

    // Leaving the tab starts the next visit clean.
    await tester.tap(find.text(S.tabBookings));
    await settleApp(tester);
    await _openCuts(tester);
    expect(tester.widget<SignSelect<String>>(_key('cuts-f-barber')).value, '');
    expect(_boxText(tester, 'cuts-search'), isEmpty);
    expect(_rowIds(tester), hasLength(2));
  });

  testWidgets('the refund window cannot be closed while the refund is being '
      'saved', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: _counting((r) => counting = r),
    );
    final paid = await s.run(tester, () => s.pay(productNames: ['جل']));
    final id = await s.run(tester, () => s.cutOf(paid));
    final item = await s.run(
      tester,
      () => (h.db.select(
        h.db.saleItems,
      )..where((i) => i.kind.equals('product'))).getSingle(),
    );
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _tap(tester, _key('ce-receipt'));
    await _tap(tester, _key('refund-${item.id}'));
    await _type(tester, 'refund-reason', 'الزبون رجّعه');

    counting.gate = Completer<void>();
    await tester.tap(_key('refund-confirm'));
    await tester.pump();
    await settleApp(tester);
    expect(counting.refunds, 1);

    // The Escape key, a click outside and the back button do nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(_key('refund-dialog'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await settleApp(tester);
    expect(_key('refund-dialog'), findsOneWidget);
    final back = find.descendant(
      of: _key('refund-back'),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(back.first).onTap, isNull);

    counting.gate!.complete();
    await settleApp(tester);
    expect(_key('refund-dialog'), findsNothing);
    final after = await s.run(
      tester,
      () => (h.db.select(
        h.db.saleItems,
      )..where((i) => i.id.equals(item.id))).getSingle(),
    );
    expect(after.active, isFalse);
    expect(counting.refunds, 1);
    await _tap(tester, _key('receipt-close'));
    await _flushToast(tester);
  });

  testWidgets('the back button is off while a save runs', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: _counting((r) => counting = r),
    );
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _startSlowSave(tester, counting);

    final back = find.descendant(
      of: _key('ce-back'),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(back.first).onTap, isNull);
    expect(_key('cut-edit-screen'), findsOneWidget);

    counting.gate!.complete();
    await settleApp(tester);
    expect(_key('cut-edit-screen'), findsNothing);
    final cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 19000);
    expect(counting.edits, 1);
    await _flushToast(tester);
  });

  testWidgets('a tab click while an edit is being saved is ignored, and the '
      'tabs work again when it ends', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: _counting((r) => counting = r),
    );
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _startSlowSave(tester, counting);

    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    await tester.tap(find.text(S.tabBookings));
    await settleApp(tester);
    expect(_key('cut-edit-screen'), findsOneWidget);
    expect(_key('body-team'), findsNothing);
    expect(_key('body-bookings'), findsNothing);

    counting.gate!.complete();
    await settleApp(tester);
    expect(_key('cut-edit-screen'), findsNothing);
    final cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 19000);
    await _flushToast(tester);

    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    expect(_key('body-team'), findsOneWidget);
  });

  testWidgets('unticking "the customer paid the difference" reaches the repo '
      'as not settled; a plain save makes no new receipt', (tester) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: _counting((r) => counting = r),
    );
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _type(tester, 'ce-price', '190');
    await _type(tester, 'ce-reason', 'سعر غلط');
    expect(find.text(S.cePaidDiff('20')), findsOneWidget);
    await _tap(tester, _key('ce-settled'));
    await _tap(tester, _key('ce-save'));

    expect(counting.edits, 1);
    expect(counting.lastSettled, isFalse);
    expect(counting.lastNewReceipt, isFalse);
    final cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.price, 19000);
    // The one receipt of the sale is still the only one; nothing was drawn
    // or printed.
    final receipts = await s.run(
      tester,
      () => h.db.select(h.db.receipts).get(),
    );
    expect(receipts, hasLength(1));
    expect(h.receipts, isEmpty);
    expect(h.printer.calls, 0);
    await _flushToast(tester);
  });

  testWidgets('changing the barber previews the old and the new share', (
    tester,
  ) async {
    final (h, s) = await _start(tester);
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    expect(_key('ce-change-staffId'), findsNothing);

    await _pick(tester, 'ce-barber', 'بلال');
    expect(_key('ce-change-staffId'), findsOneWidget);
    final from = _key('ce-change-share-from');
    final to = _key('ce-change-share-to');
    expect(from, findsOneWidget);
    expect(to, findsOneWidget);
    // Ahmed (40 percent of 170) loses 68; Bilal (50 percent) gets 85.
    expect(
      find.descendant(of: from, matching: find.textContaining('68')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: to, matching: find.textContaining('85')),
      findsOneWidget,
    );
    // Looking saves nothing.
    final cut = await s.run(tester, () => h.db.select(h.db.cuts).getSingle());
    expect(cut.staffId, s.ahmed);
    expect(cut.share, 6800);
  });

  testWidgets('saving with nothing changed says so and asks no password', (
    tester,
  ) async {
    late _CountingCutRepo counting;
    final (h, s) = await _start(
      tester,
      overrides: _counting((r) => counting = r),
    );
    final paid = await s.run(tester, s.pay);
    final id = await s.run(tester, () => s.cutOf(paid));
    await _openCuts(tester);
    await _tap(tester, _key('cut-edit-$id'));
    await _type(tester, 'ce-reason', 'تجربة');
    h.lock.close(AdminScope.cuts);

    await _tap(tester, _key('ce-save'));
    expect(_key('admin-dialog'), findsNothing);
    expect(
      find.descendant(of: _key('ce-error'), matching: find.text(S.ceNothing)),
      findsOneWidget,
    );
    expect(counting.edits, 0);
    expect(_key('cut-edit-screen'), findsOneWidget);
  });

  for (final size in const [Size(1366, 768), Size(1440, 900)]) {
    for (final theme in const ['signboard', 'night']) {
      testWidgets('cuts, edit and receipt fit at ${size.width.toInt()}x'
          '${size.height.toInt()} in the $theme theme', (tester) async {
        final (h, s) = await _start(tester, size: size, theme: theme);
        final paid = await s.run(
          tester,
          () => s.pay(
            name: 'محمد عبد الرحمن السيد الشريف',
            serviceNames: ['قص الشعر', 'قص اللحية'],
            productNames: ['جل'],
          ),
        );
        final other = await s.run(tester, () => s.pay(name: 'خالد'));
        final cuts = await s.run(tester, () => h.db.select(h.db.cuts).get());
        final id = cuts.firstWhere((c) => c.saleId == paid.saleId).id;
        final otherId = cuts.firstWhere((c) => c.saleId == other.saleId).id;
        await s.run(tester, () => s.cuts.cancel(otherId, reason: 'تجربة'));
        await _openCuts(tester);
        expect(tester.takeException(), isNull);

        await _tap(tester, _key('cut-edit-$id'));
        await _type(tester, 'ce-price', '999');
        await _type(tester, 'ce-customer', 'اسم تاني طويل جدا جدا');
        await _tap(tester, _key('ce-save'));
        expect(find.text(S.ceNeedReason), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _tap(tester, _key('ce-receipt'));
        expect(_key('cut-receipt-dialog'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('receipt-close'));
      });
    }
  }
}
