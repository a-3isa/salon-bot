import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/main.dart'
    show claimSingleInstance, otherProcessWindow;
import 'package:salon_desk/ui/shell.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/security/admin_lock.dart' show AdminScope;
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/theme.dart';
import 'package:salon_desk/ui/widgets/data_grid.dart';
import 'package:salon_desk/ui/widgets/toast.dart';

import 'helpers.dart';

const _themes = ['signboard', 'mint', 'rose', 'night'];

final _dialog = find.byKey(const ValueKey('admin-dialog'));
final _password = find.byKey(const ValueKey('admin-password'));
final _submit = find.byKey(const ValueKey('admin-submit'));
Finder _body(String name) => find.byKey(ValueKey('body-$name'));

Future<void> _openCutsDialog(WidgetTester tester) async {
  await tester.tap(find.text(S.tabCuts));
  await settleApp(tester);
}

Future<void> _typeAndSubmit(WidgetTester tester, String text) async {
  await tester.enterText(_password, text);
  await tester.tap(_submit);
  await tester.pump();
}

double _luminance(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final x = _luminance(a), y = _luminance(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  test('SignTheme has 17 named colors and 4 themes', () {
    for (final name in _themes) {
      expect(SignTheme.of(name).colors, hasLength(17), reason: name);
    }
    expect(SignTheme.of('unknown').name, 'signboard');
    expect(SignTheme.names, _themes);
    expect(SignTheme.of('night').brightness, Brightness.dark);
  });

  test('text pairs in every theme have contrast of at least 4.5', () {
    for (final name in _themes) {
      final t = SignTheme.of(name);
      final pairs = <String, List<Color>>{
        'ink on page background': [t.ink, t.gd],
        'ink on panel': [t.ink, t.pa],
        'ink on soft': [t.ink, t.soft],
        'header text on header': [t.ht, t.head],
        'block text on block 1': [t.bt, t.b1],
        'block text on block 2': [t.bt, t.b2],
        'alert text on alert': [t.at, t.act],
        'badge text on badge': [t.bdt, t.bd],
        'button text on button': [t.btt, t.btn],
        'tag on panel': [t.tag, t.pa],
        'tag on soft': [t.tag, t.soft],
        'tag on page background': [t.tag, t.gd],
      };
      pairs.forEach((label, c) {
        expect(
          _contrast(c[0], c[1]),
          greaterThanOrEqualTo(4.5),
          reason: '$name: $label',
        );
      });
    }
  });

  for (final size in const [Size(1366, 768), Size(1440, 900)]) {
    for (final theme in _themes) {
      testWidgets(
        'shell has no overflow at ${size.width.toInt()}x${size.height.toInt()} '
        'in the $theme theme',
        (tester) async {
          await pumpApp(tester, size: size, theme: theme);
          expect(_body('bookings'), findsOneWidget);
          expect(find.text('صالون النخبة'), findsOneWidget);
          expect(tester.takeException(), isNull);
          // The other open tabs and the password dialog too.
          await tester.tap(find.text(S.tabTeam));
          await settleApp(tester);
          expect(_body('team'), findsOneWidget);
          // الحسابات asks the money password like القصات.
          await tester.tap(find.text(S.tabMoney));
          await settleApp(tester);
          expect(_dialog, findsOneWidget);
          expect(_body('money'), findsNothing);
          await _typeAndSubmit(tester, testPassword);
          await pumpUntilGone(tester, _dialog);
          await settleApp(tester);
          expect(_body('money'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await _openCutsDialog(tester);
          expect(_dialog, findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('القصات asks for the password; Esc closes the dialog and the '
      'tab does not open', (tester) async {
    final h = await pumpApp(tester);
    await _openCutsDialog(tester);
    expect(_dialog, findsOneWidget);
    expect(_body('bookings'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(_dialog, findsNothing);
    expect(h.lock.isOpen(AdminScope.cuts), isFalse);
    expect(_body('cuts'), findsNothing);
    expect(_body('bookings'), findsOneWidget);

    // The back button does the same.
    await _openCutsDialog(tester);
    await tester.tap(find.text(S.back));
    await settleApp(tester);
    expect(_dialog, findsNothing);
    expect(_body('bookings'), findsOneWidget);
  });

  testWidgets('wrong password shows tries left; the right one opens the tab', (
    tester,
  ) async {
    await pumpApp(tester);
    await _openCutsDialog(tester);

    await _typeAndSubmit(tester, 'nope');
    // The dialog shows progress while the hash runs off the UI thread.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await pumpUntilFound(tester, find.text(S.adminWrong(4)));
    expect(find.text(S.adminWrong(4)), findsOneWidget);
    expect(_dialog, findsOneWidget);

    await _typeAndSubmit(tester, testPassword);
    await pumpUntilGone(tester, _dialog);
    expect(_dialog, findsNothing);
    expect(_body('cuts'), findsOneWidget);
  });

  testWidgets('a locked-out salon sees the minutes left', (tester) async {
    final h = await pumpApp(tester);
    await tester.runAsync(() async {
      for (var i = 0; i < 5; i++) {
        await h.lock.unlock('nope', action: 'test');
      }
    });
    await _openCutsDialog(tester);
    await _typeAndSubmit(tester, testPassword);
    await pumpUntilFound(tester, find.text(S.adminLocked(10)));
    expect(find.text(S.adminLocked(10)), findsOneWidget);
    expect(_body('cuts'), findsNothing);
  });

  Future<AppHarness> openCuts(WidgetTester tester) async {
    final h = await pumpApp(tester);
    await _openCutsDialog(tester);
    await _typeAndSubmit(tester, testPassword);
    await pumpUntilGone(tester, _dialog);
    expect(_body('cuts'), findsOneWidget);
    return h;
  }

  testWidgets('leaving القصات and coming back asks again', (tester) async {
    final h = await openCuts(tester);
    await tester.tap(find.text(S.tabBookings));
    await settleApp(tester);
    expect(_body('bookings'), findsOneWidget);
    expect(h.lock.isOpen(AdminScope.cuts), isFalse);

    await _openCutsDialog(tester);
    expect(_dialog, findsOneWidget);
    expect(_body('cuts'), findsNothing);
  });

  testWidgets('5 idle minutes returns to الحجوزات and closes the scopes', (
    tester,
  ) async {
    final h = await openCuts(tester);
    expect(h.lock.isOpen(AdminScope.cuts), isTrue);

    h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    await settleApp(tester);
    expect(_body('bookings'), findsOneWidget);
    expect(_body('cuts'), findsNothing);
    expect(h.lock.isOpen(AdminScope.cuts), isFalse);
  });

  testWidgets('using the app keeps القصات open', (tester) async {
    final h = await openCuts(tester);
    for (var i = 0; i < 3; i++) {
      h.clock.now = h.clock.now.add(const Duration(minutes: 4));
      await tester.pump(const Duration(seconds: 6));
      // A click anywhere counts as use.
      await tester.tap(find.text('صالون النخبة'));
      await tester.pump();
    }
    expect(_body('cuts'), findsOneWidget);
    expect(h.lock.isOpen(AdminScope.cuts), isTrue);
  });

  testWidgets('the settings icon sits beside the salon name and asks too', (
    tester,
  ) async {
    await pumpApp(tester);
    final icon = find.byKey(const ValueKey('settings-button'));
    expect(icon, findsOneWidget);
    final iconBox = tester.getRect(icon);
    final nameBox = tester.getRect(find.text('صالون النخبة'));
    expect((iconBox.center.dy - nameBox.center.dy).abs(), lessThan(30));
    expect((iconBox.center.dx - nameBox.center.dx).abs(), lessThan(400));

    await tester.tap(icon);
    await settleApp(tester);
    expect(_dialog, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(_body('settings'), findsNothing);
  });

  for (final edition in ['offline', 'online']) {
    testWidgets('no WhatsApp tab in the $edition edition (project 3)', (
      tester,
    ) async {
      await pumpApp(tester, edition: edition);
      expect(find.textContaining('واتساب'), findsNothing);
      expect(find.textContaining('المحادثات'), findsNothing);
      final tabs = [S.tabBookings, S.tabCuts, S.tabTeam, S.tabMoney];
      for (final t in tabs) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
    });
  }

  test(
    'a second app window is not opened (named Windows mutex)',
    () {
      final name =
          'Local\\SalonDeskTest${DateTime.now().microsecondsSinceEpoch}';
      expect(claimSingleInstance(name), isTrue);
      expect(claimSingleInstance(name), isFalse);
      expect(claimSingleInstance('${name}Other'), isTrue);
    },
    skip: !Platform.isWindows,
  );

  testWidgets('DataGrid sorts when a header is tapped', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: DataGrid<int>(
              columns: [
                GridColumn<int>(
                  label: 'رقم',
                  cell: (n) => Text('v$n'),
                  sortKey: (n) => n,
                ),
              ],
              rows: const [2, 3, 1],
            ),
          ),
        ),
      ),
    );
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('v2') < y('v3'), isTrue);
    await tester.tap(find.text('رقم'));
    await tester.pump();
    expect(y('v1') < y('v2') && y('v2') < y('v3'), isTrue);
    await tester.tap(find.text('رقم'));
    await tester.pump();
    expect(y('v3') < y('v2') && y('v2') < y('v1'), isTrue);
  });

  testWidgets('showToast shows the text and removes it', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const Scaffold();
          },
        ),
      ),
    );
    showToast(ctx, 'اتحفظ');
    await tester.pump();
    expect(find.text('اتحفظ'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('اتحفظ'), findsNothing);
  });

  test('the second copy never picks its own window', () {
    const mine = 100;
    expect(otherProcessWindow([(11, 100), (12, 55)], mine), 12);
    expect(otherProcessWindow([(12, 55), (11, 100)], mine), 12);
    expect(otherProcessWindow([(11, 100)], mine), isNull);
    expect(otherProcessWindow([], mine), isNull);
    // pid 0 means the window is gone.
    expect(otherProcessWindow([(13, 0), (12, 55)], mine), 12);
    expect(otherProcessWindow([(13, 0)], mine), isNull);
  });

  for (final theme in _themes) {
    testWidgets('the focused tab is visibly marked in the $theme theme', (
      tester,
    ) async {
      await pumpApp(tester, theme: theme);
      final ring = find.byKey(const ValueKey('nav-focus-ring'));
      final t = SignTheme.of(theme);
      // Tab until an UNSELECTED tab (ring on the header) has focus.
      bool onHeader() =>
          ring.evaluate().isNotEmpty &&
          ((tester.widget<Container>(ring).decoration! as BoxDecoration).border!
                      as Border)
                  .top
                  .color ==
              t.ht;
      for (var i = 0; i < 12 && !onHeader(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(ring, findsOneWidget);
      final box = tester.widget<Container>(ring);
      final border = (box.decoration! as BoxDecoration).border! as Border;
      expect(border.top.width, greaterThanOrEqualTo(3));
      // The first focused tab is unselected: its ring sits on the header.
      expect(border.top.color, t.ht);
      expect(_contrast(border.top.color, t.head), greaterThanOrEqualTo(3));
      // The selected tab (page color) must show its ring too.
      expect(_contrast(t.ink, t.gd), greaterThanOrEqualTo(3));
    });
  }

  testWidgets('saveSettings changes the theme at once', (tester) async {
    final h = await pumpApp(tester);
    Color bg() =>
        Theme.of(tester.element(find.byType(AppShell))).scaffoldBackgroundColor;
    expect(bg(), SignTheme.of('signboard').gd);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    await tester.runAsync(() async {
      final s = await SettingsRepo(h.db).load();
      s.theme = 'night';
      await saveSettings(container, s);
    });
    await settleApp(tester);
    expect(bg(), SignTheme.of('night').gd);
  });

  for (final theme in _themes) {
    testWidgets('header and tabs fit with large text in the $theme theme', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, size: const Size(1440, 900), theme: theme);
      expect(find.text(S.tabMoney), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
