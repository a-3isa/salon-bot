import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/setup_state.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/printing/receipt_data.dart';
import 'package:salon_desk/printing/receipt_printer.dart';
import 'package:salon_desk/printing/record_sheet.dart';
import 'package:salon_desk/printing/slip_sheet.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/ui/app.dart';

/// The password every test salon uses.
const testPassword = '1234';

/// A printer that never reaches a real one. It answers [result] and counts
/// the jobs. [pumpApp] puts one in every app it builds.
class FakeReceiptPrinter implements ReceiptPrinter {
  FakeReceiptPrinter([this.result = PrintResult.ok]);

  PrintResult result;
  int calls = 0;

  @override
  Future<List<String>> printers() async => ['P1'];

  @override
  Future<PrintResult> printPng(Uint8List png, String printer) async {
    calls++;
    return result;
  }
}

/// What [pumpApp] built, so a test can reach the database, clock and lock.
/// [printer] is the fake printer, [receipts], [records] and [slips] are what
/// the fake renderers were asked to draw.
class AppHarness {
  AppHarness(
    this.db,
    this.clock,
    this.lock, {
    FakeReceiptPrinter? printer,
    List<ReceiptData>? receipts,
    List<RecordData>? records,
    List<SlipData>? slips,
  }) : printer = printer ?? FakeReceiptPrinter(),
       receipts = receipts ?? [],
       records = records ?? [],
       slips = slips ?? [];

  final AppDb db;
  final FakeClock clock;
  final AdminLock lock;
  final FakeReceiptPrinter printer;
  final List<ReceiptData> receipts;
  final List<RecordData> records;
  final List<SlipData> slips;
}

/// Runs the whole app on a memory database with sample data: a salon name,
/// the chosen [theme] and [edition], and the admin password [testPassword].
Future<AppHarness> pumpApp(
  WidgetTester tester, {
  Size size = const Size(1366, 768),
  String theme = 'signboard',
  String edition = 'offline',
  FakeClock? clock,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final fake = clock ?? FakeClock(DateTime.utc(2026, 12, 4, 10));
  final db = AppDb.memory();
  addTearDown(() => tester.runAsync(db.close));
  final lock = AdminLock(db, fake);
  final printer = FakeReceiptPrinter();
  final receipts = <ReceiptData>[];
  final records = <RecordData>[];
  final slips = <SlipData>[];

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
    // The sample salon has finished first-run setup.
    await markSetupDone(db);
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(fake),
        adminLockProvider.overrideWithValue(lock),
        // Nothing in a test may reach the real printer.
        receiptPrinterProvider.overrideWithValue(printer),
        receiptRendererProvider.overrideWithValue((d) async {
          receipts.add(d);
          return Uint8List.fromList([1, 2, 3]);
        }),
        recordRendererProvider.overrideWithValue((d) async {
          records.add(d);
          return Uint8List.fromList([1, 2, 3]);
        }),
        slipRendererProvider.overrideWithValue((d) async {
          slips.add(d);
          return Uint8List.fromList([1, 2, 3]);
        }),
        ...overrides,
      ],
      child: const SalonApp(),
    ),
  );
  await settleApp(tester);
  return AppHarness(
    db,
    fake,
    lock,
    printer: printer,
    receipts: receipts,
    records: records,
    slips: slips,
  );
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
