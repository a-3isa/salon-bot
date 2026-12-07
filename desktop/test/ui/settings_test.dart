import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart' show appVersion;
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/format.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/ui/theme.dart';
import 'package:salon_desk/ui/widgets/sign_select.dart';

import 'helpers.dart';

/// A 1x1 picture, so the logo box has real image bytes to show.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

FakeClock _clock() => FakeClock(DateTime(2026, 12, 4, 15).toUtc());

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _input(String k) =>
    find.descendant(of: _key(k), matching: find.byType(TextField));

Future<void> _settle(WidgetTester tester) => settleApp(tester);

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(_input(key));
  await tester.enterText(_input(key), text);
  await tester.pump();
}

Future<void> _flushToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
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

/// Opens the settings page with the right password.
Future<AppHarness> _open(
  WidgetTester tester, {
  String edition = 'offline',
  String theme = 'signboard',
  Size size = const Size(1366, 768),
  List<Override> overrides = const [],
}) async {
  final h = await pumpApp(
    tester,
    edition: edition,
    theme: theme,
    size: size,
    clock: _clock(),
    overrides: overrides,
  );
  await tester.runAsync(() => CatalogRepo(h.db, h.clock).seedDefaults());
  await tester.tap(_key('settings-button'));
  await settleApp(tester);
  await _password(tester, testPassword);
  expect(_key('settings-screen'), findsOneWidget);
  return h;
}

Future<SalonSettings> _saved(WidgetTester tester, AppHarness h) async =>
    (await tester.runAsync(() => SettingsRepo(h.db).load()))!;

Future<List<Service>> _services(WidgetTester tester, AppHarness h) async =>
    (await tester.runAsync(
      () => (h.db.select(
        h.db.services,
      )..orderBy([(s) => OrderingTerm.asc(s.sort)])).get(),
    ))!;

Switch _switch(WidgetTester tester, String key) => tester.widget<Switch>(
  find.descendant(of: _key(key), matching: find.byType(Switch)),
);

SignTheme _theme(WidgetTester tester) =>
    tester.element(_key('settings-screen')).sign;

/// A booking repo whose clash read always fails.
class _NoClashRepo extends BookingRepo {
  _NoClashRepo(super.db, super.clock, super.staff);

  @override
  Future<List<Clash>> clashes(String fromDate) async =>
      throw StateError('clash read failed');
}

void main() {
  testWidgets('settings change name, logo, phone, theme, prices, hours, '
      'places, printer and password; the password log is listed', (
    tester,
  ) async {
    final h = await _open(
      tester,
      overrides: [logoPickerProvider.overrideWithValue(() async => _png)],
    );

    // Theme: changes at once, before any save.
    expect(_theme(tester).name, 'signboard');
    await _tap(tester, _key('set-theme-rose'));
    expect(_theme(tester).name, 'rose');
    expect((await _saved(tester, h)).theme, 'rose');

    await _type(tester, 'set-name', 'صالون الأمل');
    await _type(tester, 'set-phone', '01001234567');
    await _type(tester, 'set-capacity', '2');
    await _type(tester, 'set-open', '14:00');
    await _type(tester, 'set-close', '2:00');
    await _type(tester, 'set-length', '60');
    await _type(tester, 'set-days', '10');
    await _type(tester, 'set-cash', '700');
    expect(_key('set-windows-count'), findsOneWidget);
    expect(find.text(S.seWindowsCount(12)), findsOneWidget);

    // Logo from the fake picker.
    expect(_key('set-logo-preview'), findsNothing);
    await _tap(tester, _key('set-logo-pick'));
    expect(_key('set-logo-preview'), findsOneWidget);

    // Printer: one of the printers Windows knows.
    await _tap(tester, _key('set-printer'));
    await _tap(tester, find.text('P1').last);

    // The receipt number: printed by default, turned off here.
    expect(
      tester.widget<SignSelect<bool>>(_key('set-receipt-number')).value,
      isTrue,
    );
    await _tap(tester, _key('set-receipt-number'));
    await _tap(tester, find.text(S.seReceiptNumberOff).last);

    // Price of a service.
    final first = (await _services(tester, h)).first;
    await _tap(tester, _key('sv-edit-${first.id}'));
    expect(_key('service-dialog'), findsOneWidget);
    await _type(tester, 'svd-price', '85.5');
    await _tap(tester, _key('svd-save'));
    expect((await _services(tester, h)).first.price, 8550);
    expect(find.text(S.payPounds('85.50')), findsOneWidget);

    await _tap(tester, _key('set-save'));
    final s = await _saved(tester, h);
    expect(s.name, 'صالون الأمل');
    expect(s.phone, '01001234567');
    expect(s.theme, 'rose');
    expect(s.capacity, 2);
    expect(s.openMinute, 840);
    expect(s.closeMinute, 1560);
    expect(s.windowLength, 60);
    expect(s.daysAhead, 10);
    expect(s.openingCash, 70000);
    expect(s.printer, 'P1');
    expect(s.printReceiptNumber, isFalse);
    expect(s.logo, _png);
    // Untouched on purpose.
    expect(s.dayStartMinute, 360);
    expect(s.edition, 'offline');
    // The header shows the new name at once.
    expect(find.text('صالون الأمل'), findsWidgets);
    await _flushToast(tester);

    // The logo can be removed again.
    await _tap(tester, _key('set-logo-remove'));
    await _tap(tester, _key('set-save'));
    expect((await _saved(tester, h)).logo, isNull);
    await _flushToast(tester);

    // Password: the old one is required, a wrong one counts as a try.
    await _type(tester, 'pw-old', 'nope');
    await _type(tester, 'pw-new', 'abcd');
    await _type(tester, 'pw-confirm', 'abcd');
    await _tap(tester, _key('pw-save'));
    await pumpUntilFound(tester, _key('pw-error'));
    expect(find.text(S.adminWrong(4)), findsOneWidget);
    expect(
      await tester.runAsync(() => h.lock.unlock(testPassword, action: 'check')),
      isA<Unlocked>(),
    );

    // A short or mismatched new password never asks the old one.
    final tries = (await tester.runAsync(
      () => h.db.select(h.db.auditLog).get(),
    ))!.length;
    await _type(tester, 'pw-old', testPassword);
    await _type(tester, 'pw-new', 'abc');
    await _type(tester, 'pw-confirm', 'abc');
    await _tap(tester, _key('pw-save'));
    expect(find.text(S.pwShort), findsOneWidget);
    await _type(tester, 'pw-new', 'abcd');
    await _type(tester, 'pw-confirm', 'abce');
    await _tap(tester, _key('pw-save'));
    expect(find.text(S.pwMismatch), findsOneWidget);
    expect(
      (await tester.runAsync(() => h.db.select(h.db.auditLog).get()))!.length,
      tries,
    );

    await _type(tester, 'pw-confirm', 'abcd');
    await _tap(tester, _key('pw-save'));
    await pumpUntilFound(tester, find.text(S.pwChanged));
    expect(find.text(S.pwChanged), findsOneWidget);
    expect(
      await tester.runAsync(() => h.lock.unlock('abcd', action: 'check')),
      isA<Unlocked>(),
    );
    expect(
      await tester.runAsync(() => h.lock.unlock(testPassword, action: 'check')),
      isA<WrongPassword>(),
    );
    await _flushToast(tester);

    // The log lists what happened: action, ok or not.
    expect(_key('audit-list'), findsOneWidget);
    final rows = (await tester.runAsync(
      () => (h.db.select(
        h.db.auditLog,
      )..orderBy([(a) => OrderingTerm.desc(a.at)])).get(),
    ))!;
    expect(rows.any((r) => !r.ok), isTrue);
    expect(find.text(S.actionOpenSettings), findsWidgets);
    expect(find.text(S.actionChangePassword), findsWidgets);
    expect(find.text(S.auFail), findsWidgets);
    expect(find.text(S.auOk), findsWidgets);
  });

  testWidgets('turning on a service with no price opens a price dialog; '
      'cancelling it leaves the service off; saving it turns the service on', (
    tester,
  ) async {
    final h = await _open(tester);
    final svc = (await _services(tester, h)).first;
    expect(svc.price, isNull);
    expect(_switch(tester, 'sv-app-${svc.id}').value, isFalse);

    await _tap(tester, _key('sv-app-${svc.id}'));
    expect(_key('price-dialog'), findsOneWidget);
    await _tap(tester, _key('price-cancel'));
    expect(_key('price-dialog'), findsNothing);
    expect(_switch(tester, 'sv-app-${svc.id}').value, isFalse);
    var row = (await _services(tester, h)).first;
    expect([row.showInApp, row.price], [false, null]);

    // A bad price is refused and the box stays.
    await _tap(tester, _key('sv-app-${svc.id}'));
    await _tap(tester, _key('price-save'));
    expect(find.text(S.svBadPrice), findsOneWidget);
    await _type(tester, 'price-field', 'abc');
    await _tap(tester, _key('price-save'));
    expect(_key('price-dialog'), findsOneWidget);

    await _type(tester, 'price-field', '85');
    await _tap(tester, _key('price-save'));
    expect(_key('price-dialog'), findsNothing);
    expect(_switch(tester, 'sv-app-${svc.id}').value, isTrue);
    row = (await _services(tester, h)).first;
    expect([row.showInApp, row.price], [true, 8500]);

    // With a price it turns off and on again without asking.
    await _tap(tester, _key('sv-app-${svc.id}'));
    expect(_key('price-dialog'), findsNothing);
    expect((await _services(tester, h)).first.showInApp, isFalse);
    await _tap(tester, _key('sv-app-${svc.id}'));
    expect(_key('price-dialog'), findsNothing);
    expect((await _services(tester, h)).first.showInApp, isTrue);
    await _flushToast(tester);
  });

  testWidgets('admin adds a service with a name and price, and turns '
      '"يظهر في الحجز" on and off', (tester) async {
    final h = await _open(tester);
    final before = (await _services(tester, h)).length;

    await _tap(tester, _key('sv-new'));
    expect(_key('service-dialog'), findsOneWidget);
    // Both a name and a price are needed.
    await _tap(tester, _key('svd-save'));
    expect(find.text(S.svNeedName), findsOneWidget);
    await _type(tester, 'svd-name', 'ماسك ذهبي');
    await _tap(tester, _key('svd-save'));
    expect(find.text(S.svBadPrice), findsOneWidget);
    await _type(tester, 'svd-price', '120');
    await tester.tap(_key('svd-save'));
    await tester.tap(_key('svd-save'), warnIfMissed: false);
    await pumpUntilGone(tester, _key('service-dialog'));
    await _settle(tester);

    final all = await _services(tester, h);
    expect(all.length, before + 1);
    final added = all.last;
    expect(added.name, 'ماسك ذهبي');
    expect(added.price, 12000);
    expect(added.showInApp, isFalse);
    expect(_key('sv-row-${added.id}'), findsOneWidget);

    await _tap(tester, _key('sv-app-${added.id}'));
    expect(_switch(tester, 'sv-app-${added.id}').value, isTrue);
    expect((await _services(tester, h)).last.showInApp, isTrue);
    await _tap(tester, _key('sv-app-${added.id}'));
    expect(_switch(tester, 'sv-app-${added.id}').value, isFalse);
    expect((await _services(tester, h)).last.showInApp, isFalse);
    await _flushToast(tester);
  });

  testWidgets('"يظهر في البوت" shows only in the Online edition', (
    tester,
  ) async {
    final off = await _open(tester, edition: 'offline');
    final id = (await _services(tester, off)).first.id;
    expect(_key('sv-app-$id'), findsOneWidget);
    expect(_key('sv-bot-$id'), findsNothing);
    expect(find.text(S.svShowBot), findsNothing);
  });

  testWidgets('"يظهر في البوت" works in the Online edition and asks a price '
      'too', (tester) async {
    final h = await _open(tester, edition: 'online');
    final svc = (await _services(tester, h)).first;
    expect(_key('sv-bot-${svc.id}'), findsOneWidget);
    expect(find.text(S.svShowBot), findsWidgets);

    await _tap(tester, _key('sv-bot-${svc.id}'));
    expect(_key('price-dialog'), findsOneWidget);
    await _type(tester, 'price-field', '60');
    await _tap(tester, _key('price-save'));
    var row = (await _services(tester, h)).first;
    expect([row.showInBot, row.showInApp, row.price], [true, false, 6000]);
    expect(_switch(tester, 'sv-bot-${svc.id}').value, isTrue);
    await _tap(tester, _key('sv-bot-${svc.id}'));
    row = (await _services(tester, h)).first;
    expect(row.showInBot, isFalse);
    await _flushToast(tester);
  });

  testWidgets('lowering places below existing bookings is allowed and shows '
      'the clash strip', (tester) async {
    final h = await pumpApp(tester, clock: _clock());
    final staff = StaffRepo(h.db, h.clock);
    final ahmed = (await tester.runAsync(
      () => staff.add(
        kind: 'barber',
        name: 'أحمد',
        role: 'حلاق',
        workHours: '',
        weeklyOff: 1,
        rule: PercentRule(40),
      ),
    ))!;
    await tester.runAsync(() => CatalogRepo(h.db, h.clock).seedDefaults());
    final service = (await _services(tester, h)).first.id;
    final repo = BookingRepo(h.db, h.clock, staff);
    for (var i = 0; i < 3; i++) {
      final r = await tester.runAsync(
        () => repo.book(
          customerName: 'عميل $i',
          staffId: ahmed,
          date: '2026-12-05',
          window: 0,
          serviceIds: [service],
          walkIn: false,
        ),
      );
      expect(r, isA<Booked>());
    }

    await tester.tap(_key('settings-button'));
    await settleApp(tester);
    await _password(tester, testPassword);
    expect(_key('set-clash-strip'), findsNothing);

    await _type(tester, 'set-capacity', '2');
    await _tap(tester, _key('set-save'));
    expect((await _saved(tester, h)).capacity, 2);
    expect(_key('set-clash-strip'), findsOneWidget);
    final strip = find.descendant(
      of: _key('set-clash-strip'),
      matching: find.textContaining('أحمد'),
    );
    expect(strip, findsOneWidget);
    expect((tester.widget(strip) as Text).data, contains('3 من 2'));
    await _flushToast(tester);

    // Raising it again hides the strip.
    await _type(tester, 'set-capacity', '3');
    await _tap(tester, _key('set-save'));
    expect(_key('set-clash-strip'), findsNothing);
    await _flushToast(tester);
  });

  // Fix round 1: bookings keep only a window number, so new hours or a new
  // window length would move them. Refused while any is still to come.
  Future<String> addBarber(WidgetTester tester, AppHarness h) async {
    final staff = StaffRepo(h.db, h.clock);
    final id = (await tester.runAsync(
      () => staff.add(
        kind: 'barber',
        name: 'أحمد',
        role: 'حلاق',
        workHours: '',
        weeklyOff: 1,
        rule: PercentRule(40),
      ),
    ))!;
    return id;
  }

  Future<String> bookOn(
    WidgetTester tester,
    AppHarness h,
    String barber,
    String date,
  ) async {
    final service = (await _services(tester, h)).first.id;
    final repo = BookingRepo(h.db, h.clock, StaffRepo(h.db, h.clock));
    final r = await tester.runAsync(
      () => repo.book(
        customerName: 'عميل',
        staffId: barber,
        date: date,
        window: 0,
        serviceIds: [service],
        walkIn: false,
      ),
    );
    expect(r, isA<Booked>());
    return (r as Booked).booking.id;
  }

  testWidgets('a future booking blocks changing open time, close time or '
      'window length; nothing is saved', (tester) async {
    final h = await _open(tester);
    final barber = await addBarber(tester, h);
    await bookOn(tester, h, barber, '2026-12-05');
    final before = await _saved(tester, h);

    for (final (key, value) in const [
      ('set-open', '14:00'),
      ('set-close', '2:00'),
      ('set-length', '60'),
    ]) {
      await _type(tester, 'set-name', 'اسم جديد');
      await _type(tester, key, value);
      await _tap(tester, _key('set-save'));
      expect(_key('set-error'), findsOneWidget, reason: key);
      expect(find.text(S.seHoursLocked(1)), findsOneWidget, reason: key);
      final after = await _saved(tester, h);
      expect(after.name, before.name, reason: key);
      expect(after.openMinute, before.openMinute, reason: key);
      expect(after.closeMinute, before.closeMinute, reason: key);
      expect(after.windowLength, before.windowLength, reason: key);
      // Put the typed hours back for the next round.
      await _type(tester, key, switch (key) {
        'set-open' => '12:00',
        'set-close' => '2:00',
        _ => '120',
      });
    }
  });

  testWidgets('with only cancelled or past bookings the hours save', (
    tester,
  ) async {
    final h = await _open(tester);
    final barber = await addBarber(tester, h);
    final cancelled = await bookOn(tester, h, barber, '2026-12-06');
    final repo = BookingRepo(h.db, h.clock, StaffRepo(h.db, h.clock));
    await tester.runAsync(() => repo.cancel(cancelled));
    await bookOn(tester, h, barber, '2026-12-03');

    await _type(tester, 'set-open', '13:00');
    await _type(tester, 'set-close', '15:00');
    await _tap(tester, _key('set-save'));
    expect(_key('set-error'), findsNothing);
    final ok = await _saved(tester, h);
    expect([ok.openMinute, ok.closeMinute], [780, 900]);
    await _flushToast(tester);
  });

  testWidgets('name and places still save with a future booking; the count '
      'in the message is the bookings still to come', (tester) async {
    final h = await _open(tester);
    final barber = await addBarber(tester, h);
    await bookOn(tester, h, barber, '2026-12-05');
    await bookOn(tester, h, barber, '2026-12-06');

    await _type(tester, 'set-name', 'صالون جديد');
    await _type(tester, 'set-capacity', '4');
    await _tap(tester, _key('set-save'));
    expect(_key('set-error'), findsNothing);
    final ok = await _saved(tester, h);
    expect(ok.name, 'صالون جديد');
    expect(ok.capacity, 4);
    await _flushToast(tester);

    await _type(tester, 'set-length', '60');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seHoursLocked(2)), findsOneWidget);
  });

  testWidgets('a failed clash read after a good save never says the save '
      'failed', (tester) async {
    final h = await _open(
      tester,
      overrides: [
        bookingRepoProvider.overrideWith(
          (ref) => _NoClashRepo(
            ref.watch(dbProvider),
            ref.watch(clockProvider),
            ref.watch(staffRepoProvider),
          ),
        ),
      ],
    );
    await _type(tester, 'set-name', 'صالون الفجر');
    await _tap(tester, _key('set-save'));
    expect(_key('set-error'), findsNothing);
    expect(find.text(S.seFailed), findsNothing);
    expect(find.text(S.seSaved), findsOneWidget);
    expect((await _saved(tester, h)).name, 'صالون الفجر');
    await _flushToast(tester);
  });

  testWidgets('hours that make less than 1 window are refused', (tester) async {
    final h = await _open(tester);
    final before = await _saved(tester, h);

    // Same open and close time.
    await _type(tester, 'set-open', '14:00');
    await _type(tester, 'set-close', '14:00');
    expect(find.text(S.seWindowsCount(0)), findsOneWidget);
    await _tap(tester, _key('set-save'));
    expect(_key('set-error'), findsOneWidget);
    expect(find.text(S.seNoWindow), findsOneWidget);

    // One hour is shorter than one window of two hours.
    await _type(tester, 'set-open', '13:00');
    await _type(tester, 'set-close', '14:00');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seNoWindow), findsOneWidget);

    // A closing time past the start of the next work day (6:00).
    await _type(tester, 'set-open', '12:00');
    await _type(tester, 'set-close', '7:00');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seHoursTooLate('6:00')), findsOneWidget);
    await _type(tester, 'set-open', '12:00');
    await _type(tester, 'set-close', '2:00');

    // Bad text.
    await _type(tester, 'set-open', 'abc');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seBadHours), findsOneWidget);

    final after = await _saved(tester, h);
    expect(after.openMinute, before.openMinute);
    expect(after.closeMinute, before.closeMinute);
    expect(after.windowLength, before.windowLength);

    // A fitting one saves.
    await _type(tester, 'set-open', '13:00');
    await _type(tester, 'set-close', '15:00');
    await _tap(tester, _key('set-save'));
    expect(_key('set-error'), findsNothing);
    final ok = await _saved(tester, h);
    expect([ok.openMinute, ok.closeMinute], [780, 900]);
    await _flushToast(tester);
  });

  test('a closing time up to the day start is allowed, past it is not', () {
    bool late(String close) => hoursPastNextDay(
      typedHours('12:00', close, '120', dayStart: 360)!,
      360,
    );
    expect(late('6:00'), isFalse);
    expect(late('6:01'), isTrue);
    expect(late('23:00'), isFalse);
    expect(late('2:00'), isFalse);
  });

  testWidgets('a missing name, places or days are refused', (tester) async {
    final h = await _open(tester);
    await _type(tester, 'set-name', '  ');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seNeedName), findsOneWidget);
    await _type(tester, 'set-name', 'صالون');
    await _type(tester, 'set-capacity', '0');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seBadCapacity), findsOneWidget);
    await _type(tester, 'set-capacity', '3');
    await _type(tester, 'set-days', '0');
    await _tap(tester, _key('set-save'));
    expect(find.text(S.seBadDays), findsOneWidget);
    expect((await _saved(tester, h)).name, 'صالون النخبة');
  });

  for (final size in const [Size(1366, 768), Size(1440, 900)]) {
    for (final theme in const ['signboard', 'night']) {
      testWidgets('the settings page fits at ${size.width.toInt()}x'
          '${size.height.toInt()} in $theme', (tester) async {
        final h = await _open(
          tester,
          edition: 'online',
          theme: theme,
          size: size,
        );
        expect(tester.takeException(), isNull);
        // Dialogs fit too.
        final id = (await _services(tester, h)).first.id;
        await _tap(tester, _key('sv-app-$id'));
        expect(_key('price-dialog'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settleApp(tester);
        await _tap(tester, _key('sv-new'));
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settleApp(tester);
        await _tap(tester, _key('pw-save'));
        expect(tester.takeException(), isNull);
        await _flushToast(tester);
      });
    }
  }

  group('the about box at the bottom of the settings', () {
    // Only fake contact details here: this repo is public.
    const fake = ['Ahmed 0100 000 0000', 'test@example.com'];

    testWidgets('shows the product name, the version and the contact lines '
        'as plain selectable text', (tester) async {
      await _open(
        tester,
        overrides: [ownerContactProvider.overrideWithValue(fake)],
      );
      final box = _key('about-section');
      await tester.ensureVisible(box);
      await tester.pump();
      expect(box, findsOneWidget);
      expect(find.text(S.aboutTitle), findsOneWidget);
      expect(find.text(S.aboutVersion(S.appName, appVersion)), findsOneWidget);
      expect(find.text(S.aboutContact), findsOneWidget);
      expect(find.text('Ahmed 0100 000 0000'), findsOneWidget);
      expect(find.text('test@example.com'), findsOneWidget);
      expect(
        find.descendant(of: box, matching: find.byType(SelectableText)),
        findsNWidgets(2),
      );
      // It is the last box of the page.
      expect(
        tester.getTopLeft(box).dy,
        greaterThan(tester.getTopLeft(_key('password-section')).dy),
      );
    });

    testWidgets('a default build (no define) shows the name and version but '
        'no contact label', (tester) async {
      await _open(tester);
      await tester.ensureVisible(_key('about-section'));
      await tester.pump();
      expect(find.text(S.aboutTitle), findsOneWidget);
      expect(find.text(S.aboutVersion(S.appName, appVersion)), findsOneWidget);
      expect(_key('about-logo'), findsOneWidget);
      expect(find.text(S.aboutContact), findsNothing);
      expect(_key('about-contact-label'), findsNothing);
      expect(
        find.descendant(
          of: _key('about-section'),
          matching: find.byType(SelectableText),
        ),
        findsNothing,
      );
    });

    for (final theme in SignTheme.names) {
      testWidgets('four long lines fit at 1440 by 900 in the $theme theme', (
        tester,
      ) async {
        await _open(
          tester,
          theme: theme,
          size: const Size(1440, 900),
          overrides: [
            ownerContactProvider.overrideWithValue([
              for (var i = 0; i < 4; i++) 'ا${'م' * 199}',
            ]),
          ],
        );
        await tester.ensureVisible(_key('about-section'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text(S.aboutContact), findsOneWidget);
        const screen = Rect.fromLTWH(0, 0, 1440, 900);
        final r = tester.getRect(_key('about-section'));
        expect(screen.contains(r.topLeft), isTrue, reason: theme);
        expect(r.right <= 1440, isTrue, reason: theme);
        // The settings boxes above it are still there.
        expect(_key('salon-section'), findsOneWidget);
        expect(_key('password-section'), findsOneWidget);
      });
    }
  });
}
