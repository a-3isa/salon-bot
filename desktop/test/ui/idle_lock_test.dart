import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/money.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';

import 'helpers.dart';

/// The idle lock closes every box that is open over the shell, so no amount
/// stays on the screen and nothing can be saved after the lock.

Finder _key(String k) => find.byKey(ValueKey(k));

FakeClock _clock() => FakeClock(DateTime(2026, 12, 4, 15).toUtc());

Finder _adminBack() =>
    find.descendant(of: _key('admin-dialog'), matching: find.text(S.back));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

Future<void> _password(WidgetTester tester, String text) async {
  await pumpUntilFound(tester, _key('admin-dialog'));
  await tester.enterText(_key('admin-password'), text);
  await tester.tap(_key('admin-submit'));
  await tester.pump();
  await pumpUntilFound(tester, find.byType(CircularProgressIndicator));
  await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
  await settleApp(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(
    find.descendant(of: _key(key), matching: find.byType(TextField)),
    text,
  );
  await tester.pump();
}

/// Five minutes and a second of no use, then the idle check runs.
Future<void> _idle(WidgetTester tester, AppHarness h) async {
  h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
  await tester.pump(const Duration(seconds: 6));
  await settleApp(tester);
}

Future<(AppHarness, String)> _start(WidgetTester tester) async {
  final h = await pumpApp(tester, clock: _clock());
  late String bilal;
  await tester.runAsync(() async {
    final staff = StaffRepo(h.db, h.clock);
    await staff.add(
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
    await CatalogRepo(h.db, h.clock).seedDefaults();
  });
  return (h, bilal);
}

void main() {
  testWidgets('the idle lock closes the salary confirm box', (tester) async {
    final (h, bilal) = await _start(tester);
    await _tap(tester, find.text(S.tabMoney));
    await _password(tester, testPassword);
    await pumpUntilFound(tester, _key('today-tab'));
    await _tap(tester, _key('money-tab-sal'));
    await _tap(tester, _key('sal-pay-$bilal'));
    expect(_key('sal-confirm'), findsOneWidget);
    expect(find.textContaining(formatPounds(300000)), findsWidgets);

    await _idle(tester, h);

    expect(_key('sal-confirm'), findsNothing);
    expect(find.textContaining(formatPounds(300000)), findsNothing);
    expect(h.lock.isOpen(AdminScope.money), isFalse);
    expect(
      await tester.runAsync(() => h.db.select(h.db.salaryPayments).get()),
      isEmpty,
    );
  });

  testWidgets('the idle lock closes the close-day box', (tester) async {
    final (h, _) = await _start(tester);
    await _tap(tester, find.text(S.tabMoney));
    await _password(tester, testPassword);
    await pumpUntilFound(tester, _key('today-tab'));
    await _tap(tester, _key('close-day-button'));
    expect(_key('close-dialog'), findsOneWidget);
    // 500 opening cash is the expected amount.
    expect(find.text(S.cdInfo('500')), findsOneWidget);

    await _idle(tester, h);

    expect(_key('close-dialog'), findsNothing);
    expect(find.text(S.cdInfo('500')), findsNothing);
    expect(
      await tester.runAsync(() => h.db.select(h.db.dayCloses).get()),
      isEmpty,
    );
  });

  testWidgets('the idle lock closes the service box', (tester) async {
    final (h, _) = await _start(tester);
    await _tap(tester, _key('settings-button'));
    await _password(tester, testPassword);
    final services = await tester.runAsync(
      () => h.db.select(h.db.services).get(),
    );
    await _tap(tester, _key('sv-edit-${services!.first.id}'));
    expect(_key('service-dialog'), findsOneWidget);
    await _type(tester, 'svd-price', '99');

    await _idle(tester, h);

    expect(_key('service-dialog'), findsNothing);
    final after = await tester.runAsync(() => h.db.select(h.db.services).get());
    expect(
      after!.firstWhere((s) => s.id == services.first.id).price,
      services.first.price,
    );
  });

  testWidgets('the idle lock closes the staff form', (tester) async {
    final (h, bilal) = await _start(tester);
    await _tap(tester, find.text(S.tabTeam));
    await _tap(tester, _key('staff-edit-$bilal'));
    await _password(tester, testPassword);
    expect(_key('staff-form'), findsOneWidget);
    await _type(tester, 'sf-name', 'اسم جديد');

    await _idle(tester, h);

    expect(_key('staff-form'), findsNothing);
    expect(h.lock.isOpen(AdminScope.staff), isFalse);
    final row = await tester.runAsync(
      () => (h.db.select(h.db.staff)..where((t) => t.id.equals(bilal))).get(),
    );
    expect(row!.single.name, 'بلال');
  });

  testWidgets('the service box asks the password again when the scope '
      'closed and saves nothing when refused', (tester) async {
    final (h, _) = await _start(tester);
    await _tap(tester, _key('settings-button'));
    await _password(tester, testPassword);
    final services = (await tester.runAsync(
      () => h.db.select(h.db.services).get(),
    ))!;
    await _tap(tester, _key('sv-edit-${services.first.id}'));
    await _type(tester, 'svd-price', '99');
    h.lock.close(AdminScope.settings);

    await _tap(tester, _key('svd-save'));
    expect(_key('admin-dialog'), findsOneWidget);
    // رجوع: nothing is written.
    await _tap(tester, _adminBack());
    expect(_key('admin-dialog'), findsNothing);
    var now = (await tester.runAsync(() => h.db.select(h.db.services).get()))!;
    expect(
      now.firstWhere((s) => s.id == services.first.id).price,
      services.first.price,
    );

    // The right password saves it.
    await _tap(tester, _key('svd-save'));
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('service-dialog'));
    now = (await tester.runAsync(() => h.db.select(h.db.services).get()))!;
    expect(now.firstWhere((s) => s.id == services.first.id).price, 9900);
  });

  testWidgets('the staff form asks the password again when the scope closed '
      'and saves nothing when refused', (tester) async {
    final (h, bilal) = await _start(tester);
    await _tap(tester, find.text(S.tabTeam));
    await _tap(tester, _key('staff-edit-$bilal'));
    await _password(tester, testPassword);
    await _type(tester, 'sf-name', 'اسم جديد');
    h.lock.close(AdminScope.staff);

    await _tap(tester, _key('sf-save'));
    expect(_key('admin-dialog'), findsOneWidget);
    await _tap(tester, _adminBack());
    expect(_key('admin-dialog'), findsNothing);
    var row = (await tester.runAsync(
      () => (h.db.select(h.db.staff)..where((t) => t.id.equals(bilal))).get(),
    ))!;
    expect(row.single.name, 'بلال');

    await _tap(tester, _key('sf-save'));
    await _password(tester, testPassword);
    await pumpUntilGone(tester, _key('staff-form'));
    row = (await tester.runAsync(
      () => (h.db.select(h.db.staff)..where((t) => t.id.equals(bilal))).get(),
    ))!;
    expect(row.single.name, 'اسم جديد');
    await tester.pump(const Duration(seconds: 4));
  });
}
