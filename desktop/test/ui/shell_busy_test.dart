import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/providers.dart';

import 'helpers.dart';

/// A sale repo whose payment waits for [gate] (a slow save).
class _GatedSaleRepo extends SaleRepo {
  _GatedSaleRepo(super.db, super.clock, super.staff);

  Completer<void>? gate;
  int calls = 0;

  /// The payment fails (nothing is saved) once the gate opens.
  bool fail = false;

  @override
  Future<PaidSale> pay({
    required String requestId,
    String? bookingId,
    required String customerName,
    String? phone,
    required List<CartItem> items,
    required int discount,
    required String method,
    required int given,
  }) async {
    calls++;
    await gate?.future;
    if (fail) throw StateError('the disk said no');
    return super.pay(
      requestId: requestId,
      bookingId: bookingId,
      customerName: customerName,
      phone: phone,
      items: items,
      discount: discount,
      method: method,
      given: given,
    );
  }
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

/// The salon of these tests: one barber and one priced service.
Future<(AppHarness, _GatedSaleRepo, String)> _start(WidgetTester tester) async {
  _GatedSaleRepo? made;
  final h = await pumpApp(
    tester,
    clock: FakeClock(DateTime(2026, 12, 4, 15).toUtc()),
    overrides: [
      saleRepoProvider.overrideWith((ref) {
        return made = _GatedSaleRepo(
          ref.watch(dbProvider),
          ref.watch(clockProvider),
          ref.watch(staffRepoProvider),
        );
      }),
    ],
  );
  // Providers are lazy: ask for the repo now so the test can reach it.
  ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
  ).read(saleRepoProvider);
  final repo = made!;
  late String serviceId;
  await tester.runAsync(() async {
    await StaffRepo(h.db, h.clock).add(
      kind: 'barber',
      name: 'أحمد',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 0,
      rule: PercentRule(40),
    );
    await CatalogRepo(h.db, h.clock).seedDefaults();
    final s = (await h.db.select(h.db.services).get()).first;
    serviceId = s.id;
    await (h.db.update(h.db.services)..where((t) => t.id.equals(s.id))).write(
      const ServicesCompanion(price: Value(17000), showInApp: Value(true)),
    );
  });
  return (h, repo, serviceId);
}

/// Opens القصات, then the payment screen of a walk-in with the service in the
/// cart.
Future<void> _openPayScreen(WidgetTester tester, String serviceId) async {
  await tester.tap(find.text(S.tabCuts));
  await settleApp(tester);
  await tester.enterText(_key('admin-password'), testPassword);
  await tester.tap(_key('admin-submit'));
  await tester.pump();
  await pumpUntilGone(tester, _key('admin-dialog'));
  await settleApp(tester);
  await _tap(tester, _key('cuts-new'));
  expect(_key('pay-screen'), findsOneWidget);
  await _tap(tester, _key('pay-add-service'));
  await _tap(tester, _key('pick-$serviceId'));
}

Future<void> _pressPay(WidgetTester tester) async {
  await tester.ensureVisible(find.text(S.payConfirm));
  await tester.tap(find.text(S.payConfirm));
  await tester.pump();
  await settleApp(tester);
}

void main() {
  testWidgets('a tab click while a payment is being saved is ignored, the '
      'receipt window opens, and tabs work again afterwards', (tester) async {
    final (h, repo, serviceId) = await _start(tester);
    await _openPayScreen(tester, serviceId);

    repo.gate = Completer<void>();
    await _pressPay(tester);
    expect(repo.calls, 1);

    // The payment is in flight: a click on another tab (or the settings
    // icon) changes nothing.
    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    await tester.tap(_key('settings-button'));
    await settleApp(tester);
    expect(_key('pay-screen'), findsOneWidget);
    expect(_key('body-team'), findsNothing);
    expect(_key('admin-dialog'), findsNothing);

    // The sale is saved and its receipt window is not lost.
    repo.gate!.complete();
    await pumpUntilFound(tester, _key('receipt-dialog'));
    await settleApp(tester);
    expect(_key('receipt-dialog'), findsOneWidget);
    expect(h.receipts, hasLength(1));
    expect(repo.calls, 1);

    await _tap(tester, _key('receipt-close'));
    await tester.pump(const Duration(seconds: 4));
    expect(_key('pay-screen'), findsNothing);

    // Free again: the tab opens.
    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    expect(_key('body-team'), findsOneWidget);
  });

  testWidgets('a payment that failed frees the tabs again', (tester) async {
    final (_, repo, serviceId) = await _start(tester);
    await _openPayScreen(tester, serviceId);
    repo.gate = Completer<void>();
    repo.fail = true;
    await _pressPay(tester);
    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    expect(_key('body-team'), findsNothing);

    repo.gate!.complete();
    await pumpUntilFound(tester, _key('pay-error'));
    await settleApp(tester);
    expect(_key('pay-error'), findsOneWidget);
    expect(_key('pay-screen'), findsOneWidget);

    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    expect(_key('body-team'), findsOneWidget);
  });

  testWidgets('5 idle minutes close the payment screen too, so it is not '
      'shown again over the lock', (tester) async {
    final (h, _, serviceId) = await _start(tester);
    await _openPayScreen(tester, serviceId);
    expect(_key('pay-screen'), findsOneWidget);

    h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    await settleApp(tester);
    expect(_key('pay-screen'), findsNothing);
    expect(_key('body-bookings'), findsOneWidget);

    // The tabs work as before, and a new sale starts clean.
    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    expect(_key('body-team'), findsOneWidget);
  });

  testWidgets('the idle lock waits for a payment that is being saved, so its '
      'receipt window is not lost', (tester) async {
    final (h, repo, serviceId) = await _start(tester);
    await _openPayScreen(tester, serviceId);
    repo.gate = Completer<void>();
    await _pressPay(tester);

    h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    await settleApp(tester);
    expect(_key('pay-screen'), findsOneWidget);

    repo.gate!.complete();
    await pumpUntilFound(tester, _key('receipt-dialog'));
    await settleApp(tester);
    expect(_key('receipt-dialog'), findsOneWidget);
    await _tap(tester, _key('receipt-close'));
    await tester.pump(const Duration(seconds: 4));
    // The next idle check closes everything that is left.
    h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    await settleApp(tester);
    expect(_key('pay-screen'), findsNothing);
    expect(_key('body-bookings'), findsOneWidget);
  });
}
