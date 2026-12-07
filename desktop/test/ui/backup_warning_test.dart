import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/strings.dart';

import 'helpers.dart';

Finder _strip() => find.byKey(const ValueKey('backup-warning'));

/// A warning strip shows without any password when the daily backup fails or
/// the last good one is too old. It never blocks work.
void main() {
  /// 2026-12-04, 10:00 UTC. [last] and [outcome] are set before the shell
  /// reads them (the fake service answers at once).
  Future<AppHarness> start(
    WidgetTester tester, {
    DateTime? last,
    BackupOutcome? outcome,
  }) async {
    final clock = FakeClock(DateTime.utc(2026, 12, 4, 10));
    final h = await pumpApp(tester, clock: clock);
    h.backup.last = last;
    h.backup.lastOutcome = outcome;
    // The strip is judged again every few seconds.
    await tester.pump(const Duration(seconds: 6));
    await settleApp(tester);
    return h;
  }

  testWidgets('no strip when all is well', (tester) async {
    await start(tester, last: DateTime.utc(2026, 12, 4, 9));
    expect(_strip(), findsNothing);
  });

  testWidgets('no strip before the first backup was even tried', (
    tester,
  ) async {
    await start(tester);
    expect(_strip(), findsNothing);
  });

  testWidgets('a failed last attempt shows the strip, without a password', (
    tester,
  ) async {
    await start(
      tester,
      last: DateTime.utc(2026, 12, 4, 9),
      outcome: BackupOutcome.folderMissing,
    );
    expect(_strip(), findsOneWidget);
    expect(find.text(S.bkWarnFailed), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-dialog')), findsNothing);
  });

  testWidgets('a last good backup older than 2 work days shows the strip', (
    tester,
  ) async {
    await start(tester, last: DateTime.utc(2026, 12, 1, 9));
    expect(find.text(S.bkWarnOld), findsOneWidget);
  });

  testWidgets('2 work days old is still fine', (tester) async {
    await start(tester, last: DateTime.utc(2026, 12, 2, 9));
    expect(_strip(), findsNothing);
  });

  testWidgets('the strip never blocks work and stays on every tab', (
    tester,
  ) async {
    await start(tester, outcome: BackupOutcome.noFolder);
    expect(_strip(), findsOneWidget);
    await tester.tap(find.text(S.tabTeam));
    await settleApp(tester);
    expect(find.byKey(const ValueKey('body-team')), findsOneWidget);
    expect(_strip(), findsOneWidget);
    await tester.tap(find.text(S.tabBookings));
    await settleApp(tester);
    expect(find.byKey(const ValueKey('body-bookings')), findsOneWidget);
  });

  testWidgets('the strip goes away after a good backup', (tester) async {
    final h = await start(tester, outcome: BackupOutcome.folderFull);
    expect(_strip(), findsOneWidget);
    h.backup.lastOutcome = BackupOutcome.ok;
    h.backup.last = h.clock.now;
    await tester.pump(const Duration(seconds: 6));
    expect(_strip(), findsNothing);
  });

  testWidgets('the work day change uses the injected clock', (tester) async {
    final h = await start(tester, last: DateTime.utc(2026, 12, 4, 9));
    expect(_strip(), findsNothing);
    h.clock.now = h.clock.now.add(const Duration(days: 4));
    await tester.pump(const Duration(seconds: 6));
    expect(_strip(), findsOneWidget);
    // Any use keeps the idle lock away; nothing else changed.
    expect(find.text(S.bkWarnOld), findsOneWidget);
  });
}
