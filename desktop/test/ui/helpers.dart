import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/ui/app.dart';

/// The password every test salon uses.
const testPassword = '1234';

/// What [pumpApp] built, so a test can reach the database, clock and lock.
class AppHarness {
  AppHarness(this.db, this.clock, this.lock);

  final AppDb db;
  final FakeClock clock;
  final AdminLock lock;
}

/// Runs the whole app on a memory database with sample data: a salon name,
/// the chosen [theme] and [edition], and the admin password [testPassword].
Future<AppHarness> pumpApp(
  WidgetTester tester, {
  Size size = const Size(1366, 768),
  String theme = 'signboard',
  String edition = 'offline',
  FakeClock? clock,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final fake = clock ?? FakeClock(DateTime.utc(2026, 12, 4, 10));
  final db = AppDb.memory();
  addTearDown(() => tester.runAsync(db.close));
  final lock = AdminLock(db, fake);

  // Real isolates and database work need real time, not the test clock.
  await tester.runAsync(() async {
    await SettingsRepo(db).save(
      SalonSettings(
        tenantId: db.tenantId,
        name: 'صالون النخبة',
        theme: theme,
        edition: edition,
      ),
    );
    await lock.setPassword(testPassword);
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(fake),
        adminLockProvider.overrideWithValue(lock),
      ],
      child: const SalonApp(),
    ),
  );
  await settleApp(tester);
  return AppHarness(db, fake, lock);
}

/// Lets database streams and microtasks deliver, then draws.
Future<void> settleApp(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  // Dialog and route animations.
  await tester.pump(const Duration(milliseconds: 500));
}

/// Waits (in real time) until [finder] finds nothing, up to ~10 seconds.
Future<void> pumpUntilGone(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 50 && finder.evaluate().isNotEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Waits (in real time) until [finder] finds something, up to ~10 seconds.
Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 50 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
