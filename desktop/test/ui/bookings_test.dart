import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/bookings/bookings_screen.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/ui/theme.dart';

import 'helpers.dart';

/// 2026-12-04 is a Friday. 3 PM local is the window "من 3 إلى 5" (index 1).
const _today = '2026-12-04';
const _shown = 'الجمعة 4 ديسمبر';

FakeClock _clockAt(int h, [int m = 0, int day = 4]) =>
    FakeClock(DateTime(2026, 12, day, h, m).toUtc());

class _H {
  _H(this.db, this.clock, this.repo, this.barbers, this.services, this.paid);

  final AppDb db;
  final FakeClock clock;
  final BookingRepo repo;
  final List<String> barbers;
  final Map<String, String> services; // name to id
  final List<Booking> paid;

  /// Runs real database work.
  Future<T> run<T>(WidgetTester tester, Future<T> Function() f) async {
    final r = (await tester.runAsync(f)) as T;
    return r;
  }
}

Future<_H> _pump(
  WidgetTester tester, {
  Size size = const Size(1366, 768),
  String theme = 'signboard',
  FakeClock? clock,
  List<String> barberNames = const ['أحمد', 'بلال'],
  List<String> visible = const ['قص الشعر', 'قص اللحية'],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final fake = clock ?? _clockAt(15);
  final db = AppDb.memory();
  addTearDown(() => tester.runAsync(db.close));
  final staff = StaffRepo(db, fake);
  final repo = BookingRepo(db, fake, staff);
  final catalog = CatalogRepo(db, fake);
  final ids = <String>[];
  final services = <String, String>{};
  await tester.runAsync(() async {
    await SettingsRepo(
      db,
    ).save(SalonSettings(tenantId: db.tenantId, name: 'صالون', theme: theme));
    for (final n in barberNames) {
      ids.add(
        await staff.add(
          kind: 'barber',
          name: n,
          role: 'حلاق',
          workHours: '1-1',
          weeklyOff: 0,
          rule: PercentRule(40),
        ),
      );
    }
    await catalog.seedDefaults();
    for (final s in await db.select(db.services).get()) {
      services[s.name] = s.id;
      if (visible.contains(s.name)) {
        await (db.update(db.services)..where((t) => t.id.equals(s.id))).write(
          const ServicesCompanion(price: Value(5000), showInApp: Value(true)),
        );
      }
    }
  });
  // staff.add orders by name in the screen, so keep ids by sorted name.
  final paid = <Booking>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(fake),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: SignTheme.of(theme).toThemeData(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(body: BookingsScreen(onPay: paid.add)),
      ),
    ),
  );
  await settleApp(tester);
  return _H(db, fake, repo, ids, services, paid);
}

Future<String> _book(
  WidgetTester tester,
  _H h, {
  required String name,
  required int barber,
  int window = 1,
  String date = _today,
  List<String> services = const ['قص الشعر'],
  bool extra = false,
}) async {
  final r = await h.run(
    tester,
    () => h.repo.book(
      customerName: name,
      staffId: h.barbers[barber],
      date: date,
      window: window,
      serviceIds: [for (final s in services) h.services[s]!],
      walkIn: false,
      allowExtra: extra,
    ),
  );
  expect(r, isA<Booked>(), reason: 'seed booking $name');
  // The screen re-reads every 5 seconds.
  await tester.pump(const Duration(seconds: 5));
  await settleApp(tester);
  return (r as Booked).booking.id;
}

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _input(String k) =>
    find.descendant(of: _key(k), matching: find.byType(TextField));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

Future<void> _openNew(WidgetTester tester) => _tap(tester, _key('new-booking'));

Future<void> _fill(WidgetTester tester, String name) async {
  await tester.enterText(_input('bk-name'), name);
  await tester.pump();
}

Future<int> _count(WidgetTester tester, _H h, int barber, int window) =>
    h.run(tester, () => h.repo.count(h.barbers[barber], _today, window));

void main() {
  testWidgets('a full window shows the warning then "احجز برضه" saves it', (
    tester,
  ) async {
    final h = await _pump(tester);
    for (final n in ['أ', 'ب', 'ج']) {
      await _book(tester, h, name: 'زبون $n', barber: 0);
    }
    await _openNew(tester);
    await _fill(tester, 'زبون جديد');
    await _tap(tester, _key('svc-${h.services['قص الشعر']}'));

    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookFullWarn), findsOneWidget);
    expect(find.text(S.bookAnyway), findsOneWidget);
    expect(await _count(tester, h, 0, 1), 3, reason: 'nothing saved yet');

    // The warning stays on screen long enough to be read.
    h.clock.now = h.clock.now.add(const Duration(seconds: 1));
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookFullWarn), findsNothing);
    expect(_key('bk-save'), findsNothing, reason: 'window closed');
    expect(await _count(tester, h, 0, 1), 4);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a clash shows the red strip "حجز زيادة" with "4 من 3"', (
    tester,
  ) async {
    final h = await _pump(tester);
    expect(_key('clash-strip'), findsNothing);
    for (final n in ['أ', 'ب', 'ج', 'د']) {
      await _book(tester, h, name: 'زبون $n', barber: 0, extra: n == 'د');
    }
    expect(_key('clash-strip'), findsOneWidget);
    expect(find.text(S.bookOver), findsOneWidget);
    expect(find.textContaining('4 من 3'), findsWidgets);
    expect(
      find.descendant(
        of: _key('clash-strip'),
        matching: find.textContaining('4 من 3'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('cancel asks first; after it the place is free', (tester) async {
    final h = await _pump(tester);
    final id = await _book(tester, h, name: 'سعيد', barber: 0);
    await _book(tester, h, name: 'منى', barber: 0);
    await _book(tester, h, name: 'علي', barber: 0);
    // No free place for barber 0, three for barber 1.
    expect(find.text(S.bookFree), findsNWidgets(3));

    await _tap(tester, _key('booking-$id'));
    await _tap(tester, _key('details-cancel'));
    expect(find.text(S.bookCancelTitle('سعيد')), findsOneWidget);
    expect(find.text(S.bookCancelText), findsOneWidget);
    expect(await _count(tester, h, 0, 1), 3, reason: 'asked, not yet done');

    // Going back keeps the booking.
    await _tap(tester, _key('ask-no'));
    expect(await _count(tester, h, 0, 1), 3);

    await _tap(tester, _key('details-cancel'));
    await _tap(tester, _key('ask-yes'));
    expect(await _count(tester, h, 0, 1), 2);
    expect(_key('booking-$id'), findsNothing);
    expect(find.text(S.bookFree), findsNWidgets(1 + 3));
    expect(find.text(S.bookCancelled), findsOneWidget, reason: 'toast');
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('at 12:30 AM the screen shows yesterday and window من 11 إلى 1', (
    tester,
  ) async {
    final h = await _pump(tester, clock: _clockAt(0, 30, 5));
    expect(find.textContaining(_shown), findsOneWidget);
    expect(find.textContaining('2026-12-05'), findsNothing);
    expect(find.textContaining('5 ديسمبر'), findsNothing);
    // The last window is the one on show.
    expect(
      find.descendant(
        of: _key('barber-${h.barbers[0]}'),
        matching: find.text('من 11 إلى 1'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining(S.todayComma), findsOneWidget);
  });

  testWidgets(
    'a service with showInApp off is not offered; an old booking keeps its name',
    (tester) async {
      final h = await _pump(tester);
      final id = await _book(
        tester,
        h,
        name: 'سعيد',
        barber: 0,
        services: ['قص الشعر', 'بخار'],
      );
      await _openNew(tester);
      expect(_key('svc-${h.services['قص الشعر']}'), findsOneWidget);
      expect(_key('svc-${h.services['قص اللحية']}'), findsOneWidget);
      expect(_key('svc-${h.services['بخار']}'), findsNothing);
      expect(find.text('بخار'), findsNothing);
      await _tap(tester, _key('bk-close'));

      // The card and the details still show the hidden service by name.
      expect(find.textContaining('بخار'), findsOneWidget);
      await _tap(tester, _key('booking-$id'));
      expect(find.textContaining('قص الشعر + بخار'), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.textContaining('قص الشعر + بخار'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('with no visible service the window says ضيف خدمة من الإعدادات', (
    tester,
  ) async {
    await _pump(tester, visible: const []);
    final button = tester.widget<InkWell>(
      find.descendant(of: _key('new-booking'), matching: find.byType(InkWell)),
    );
    expect(button.onTap, isNotNull, reason: 'booking is never blocked');
    await _openNew(tester);
    expect(find.text(S.bookNoServices), findsOneWidget);
    // Saving still answers in words, never silence.
    await _fill(tester, 'سعيد');
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookNeedService), findsOneWidget);
  });

  testWidgets('Invalid message shows; Enter saves; Esc closes', (tester) async {
    final h = await _pump(tester);
    await _openNew(tester);
    await tester.tap(_input('bk-name'));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(find.text(S.bookNeedName), findsOneWidget);

    await _fill(tester, 'سعيد');
    await _tap(tester, _key('svc-${h.services['قص الشعر']}'));
    await tester.tap(_input('bk-name'));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(_key('bk-save'), findsNothing);
    expect(await _count(tester, h, 0, 1), 1);
    expect(find.text(S.bookSaved), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    await _openNew(tester);
    expect(_key('bk-save'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(_key('bk-save'), findsNothing);
  });

  testWidgets('a barber on a day off is refused with words', (tester) async {
    // 2026-12-06 is a Sunday: the barbers' weekly day off.
    final h = await _pump(tester);
    await _openNew(tester);
    await _fill(tester, 'سعيد');
    await _tap(tester, _key('svc-${h.services['قص الشعر']}'));
    await _tap(tester, _key('bk-date'));
    await _tap(tester, find.text('الأحد 6 ديسمبر').last);
    expect(find.text(S.bookBarberOffNote), findsOneWidget);
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookBarberOff), findsOneWidget);
  });

  testWidgets('pay button calls onPay for an open booking', (tester) async {
    final h = await _pump(tester);
    final id = await _book(tester, h, name: 'سعيد', barber: 0);
    await _tap(tester, _key('pay-$id'));
    expect(h.paid.single.id, id);
    await _tap(tester, _key('booking-$id'));
    await _tap(tester, _key('details-pay'));
    expect(h.paid.length, 2);
    expect(_key('details-pay'), findsNothing);
  });

  testWidgets('move changes the window of a booking', (tester) async {
    final h = await _pump(tester);
    final id = await _book(tester, h, name: 'سعيد', barber: 0);
    await _tap(tester, _key('booking-$id'));
    await _tap(tester, _key('details-move'));
    await _tap(tester, _key('bk-window'));
    await _tap(tester, find.text('من 5 إلى 7').last);
    await _tap(tester, _key('bk-save'));
    expect(await _count(tester, h, 0, 1), 0);
    expect(await _count(tester, h, 0, 2), 1);
    expect(find.text(S.bookMoved), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('day bar goes to the next day and back to today', (tester) async {
    await _pump(tester);
    expect(_key('day-today'), findsNothing);
    await _tap(tester, _key('day-next'));
    expect(find.textContaining('السبت 5 ديسمبر'), findsOneWidget);
    expect(_key('day-today'), findsOneWidget);
    await _tap(tester, _key('day-prev'));
    await _tap(tester, _key('day-prev'));
    expect(find.textContaining('الخميس 3 ديسمبر'), findsOneWidget);
    await _tap(tester, _key('day-today'));
    expect(find.textContaining(_shown), findsOneWidget);
    for (var i = 0; i < 9; i++) {
      await _tap(tester, _key('day-next'));
    }
    // 7 days ahead is the last one.
    expect(find.textContaining('الجمعة 11 ديسمبر'), findsOneWidget);
  });

  Future<void> laterBy(WidgetTester tester, _H h) async {
    h.clock.now = h.clock.now.add(const Duration(seconds: 1));
  }

  testWidgets('two quick taps at a full window do not confirm the extra', (
    tester,
  ) async {
    final h = await _pump(tester);
    for (final n in ['أ', 'ب', 'ج']) {
      await _book(tester, h, name: 'زبون $n', barber: 0);
    }
    await _openNew(tester);
    await _fill(tester, 'زبون جديد');
    await _tap(tester, _key('svc-${h.services['قص الشعر']}'));
    await _tap(tester, _key('bk-save'));
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookFullWarn), findsOneWidget);
    expect(await _count(tester, h, 0, 1), 3, reason: 'double click ignored');
    await laterBy(tester, h);
    await _tap(tester, _key('bk-save'));
    expect(await _count(tester, h, 0, 1), 4);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('moving into a full window warns, then "احجز برضه" moves it', (
    tester,
  ) async {
    final h = await _pump(tester);
    final id = await _book(tester, h, name: 'سعيد', barber: 0);
    for (final n in ['أ', 'ب', 'ج']) {
      await _book(tester, h, name: 'زبون $n', barber: 0, window: 2);
    }
    await _tap(tester, _key('booking-$id'));
    await _tap(tester, _key('details-move'));
    await _tap(tester, _key('bk-window'));
    await _tap(tester, find.text('من 5 إلى 7').last);
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookFullWarn), findsOneWidget);
    expect(await _count(tester, h, 0, 2), 3);
    await laterBy(tester, h);
    await _tap(tester, _key('bk-save'));
    expect(await _count(tester, h, 0, 2), 4);
    expect(await _count(tester, h, 0, 1), 0);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('moving to a barber day off is refused with words', (
    tester,
  ) async {
    final h = await _pump(tester);
    final id = await _book(tester, h, name: 'سعيد', barber: 0);
    await _tap(tester, _key('booking-$id'));
    await _tap(tester, _key('details-move'));
    await _tap(tester, _key('bk-date'));
    await _tap(tester, find.text('الأحد 6 ديسمبر').last);
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookBarberOff), findsOneWidget);
    expect(await _count(tester, h, 0, 1), 1);
  });

  testWidgets('cancelling a booking closed elsewhere says so, no success', (
    tester,
  ) async {
    final h = await _pump(tester);
    final id = await _book(tester, h, name: 'سعيد', barber: 0);
    await _tap(tester, _key('booking-$id'));
    await h.run(tester, () => h.repo.cancel(id));
    await _tap(tester, _key('details-cancel'));
    await _tap(tester, _key('ask-yes'));
    expect(find.text(S.bookNotOpen), findsOneWidget);
    expect(find.text(S.bookCancelled), findsNothing);
  });

  testWidgets('a database error keeps the window open with a message', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _openNew(tester);
    await _fill(tester, 'سعيد');
    await _tap(tester, _key('svc-${h.services['قص الشعر']}'));
    await h.run(tester, h.db.close);
    await _tap(tester, _key('bk-save'));
    expect(find.text(S.bookSaveFailed), findsOneWidget);
    expect(_key('bk-save'), findsOneWidget);
  });

  testWidgets('leaving the screen during a reload throws nothing', (
    tester,
  ) async {
    await _pump(tester);
    await tester.pump(const Duration(seconds: 5)); // a reload starts
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Esc right after a field change throws nothing', (tester) async {
    await _pump(tester);
    await _openNew(tester);
    await tester.enterText(_input('bk-name'), 'س');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a free place on a past day books that day', (tester) async {
    final h = await _pump(tester);
    await _tap(tester, _key('day-prev'));
    await _tap(tester, _key('free-${h.barbers[0]}-0'));
    expect(
      find.descendant(
        of: _key('bk-date'),
        matching: find.text('الخميس 3 ديسمبر'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('closing the window with Back reads the day again', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _openNew(tester);
    await h.run(
      tester,
      () => h.repo.book(
        customerName: 'من بره',
        staffId: h.barbers[0],
        date: _today,
        window: 1,
        serviceIds: [h.services['قص الشعر']!],
        walkIn: false,
      ),
    );
    await _tap(tester, _key('bk-close'));
    expect(find.text('من بره'), findsOneWidget);
  });

  testWidgets('settings that fail to load show a message and retry', (
    tester,
  ) async {
    var tries = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith((ref) {
            tries++;
            throw StateError('boom');
          }),
        ],
        child: MaterialApp(
          theme: SignTheme.of('signboard').toThemeData(),
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: Scaffold(body: BookingsScreen(onPay: (_) {})),
        ),
      ),
    );
    await settleApp(tester);
    expect(find.text(S.settingsLoadFailed), findsOneWidget);
    final before = tries;
    await _tap(tester, _key('settings-retry'));
    expect(tries, greaterThan(before));
  });

  const sizes = [Size(1366, 768), Size(1440, 900)];
  for (final size in sizes) {
    for (final theme in ['signboard', 'night']) {
      testWidgets('40-letter names and 6 barbers do not overflow at '
          '${size.width.toInt()}x${size.height.toInt()} in $theme', (
        tester,
      ) async {
        // Six different 40-letter barber names, no spaces.
        final names = [
          for (var i = 0; i < 6; i++)
            String.fromCharCodes(List.filled(39, 0x0645)) +
                String.fromCharCode(0x0627 + i),
        ];
        final h = await _pump(
          tester,
          size: size,
          theme: theme,
          barberNames: names,
        );
        final longName = String.fromCharCodes(List.filled(40, 0x0633));
        final ids = <String>[];
        for (var b = 0; b < 6; b++) {
          ids.add(
            await _book(
              tester,
              h,
              name: longName,
              barber: b,
              services: ['قص الشعر', 'قص اللحية'],
            ),
          );
        }
        // One window past its places, and the others with a long name.
        for (var i = 0; i < 3; i++) {
          await _book(tester, h, name: longName, barber: 0, extra: true);
        }
        expect(tester.takeException(), isNull);
        expect(_key('clash-strip'), findsOneWidget);

        await _openNew(tester);
        expect(tester.takeException(), isNull);
        await _fill(tester, longName);
        await _tap(tester, _key('svc-${h.services['قص الشعر']}'));
        await _tap(tester, _key('bk-save'));
        expect(tester.takeException(), isNull);
        expect(find.text(S.bookFullWarn), findsOneWidget);
        await _tap(tester, _key('bk-close'));

        await _tap(tester, _key('booking-${ids[0]}'));
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('details-move'));
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('bk-close'));
        await _tap(tester, _key('booking-${ids[0]}'));
        await _tap(tester, _key('details-cancel'));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
