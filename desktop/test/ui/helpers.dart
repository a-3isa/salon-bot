import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/setup_state.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/db/key_store.dart';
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

/// A backup service that does nothing real: it counts the calls and answers
/// what the test set. [pumpApp] puts one in every app it builds, so no test
/// reaches a real backup folder, key or restore.
class FakeBackupService implements BackupService {
  FakeBackupService({this.last});

  DateTime? last;

  @override
  DateTime? get lastGood => last;

  @override
  BackupOutcome? lastOutcome;

  /// Answers of [backupNow], one per call (the last one repeats).
  List<BackupResult> answers = [];
  int backups = 0;
  int dailyStarts = 0;
  int stops = 0;
  int enabled = 0;
  String? enabledWith;
  bool hasKey = false;

  /// When set, [enableWithCode] throws it.
  Object? enableError;
  int restores = 0;
  int exits = 0;
  File? restoredFile;
  String? restoredCode;
  RestoreResult restoreAnswer = RestoreResult.ok;

  /// While set, a backup or a restore waits for it.
  Completer<void>? gate;

  @override
  Future<void> refresh() async {}

  @override
  Future<BackupResult> backupNow() async {
    backups++;
    await gate?.future;
    final i = backups - 1 < answers.length ? backups - 1 : answers.length - 1;
    final r = answers.isEmpty ? BackupResult(BackupOutcome.ok) : answers[i];
    if (r.outcome != BackupOutcome.busy) lastOutcome = r.outcome;
    if (r.ok) last = r.at ?? DateTime.now().toUtc();
    return r;
  }

  @override
  bool restoring = false;

  /// Set once a restore closed the database (ok, or failed after the swap).
  @override
  bool dbClosed = false;

  /// What [backupDate] answers (null: the file is not a backup).
  DateTime? dateAnswer = DateTime.utc(2026, 12, 1, 10, 30);

  @override
  Future<DateTime?> backupDate(File f) async => dateAnswer;

  @override
  Future<RestoreResult> restore(File f, String code) async {
    restores++;
    restoredFile = f;
    restoredCode = code;
    restoring = true;
    try {
      await gate?.future;
    } finally {
      restoring = false;
    }
    if (restoreAnswer == RestoreResult.ok ||
        restoreAnswer == RestoreResult.failedRestartNeeded) {
      dbClosed = true;
    }
    return restoreAnswer;
  }

  @override
  void startDaily({Duration every = const Duration(minutes: 30)}) {
    dailyStarts++;
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  /// Codes made so far; each call gives a different one.
  int made = 0;

  @override
  String newRecoveryCode() => 'ABCDEFGHJKLMNPQRST2${(made++ % 8) + 2}';

  @override
  Future<void> enableWithCode(String code) async {
    if (enableError != null) throw enableError!;
    enabled++;
    enabledWith = code;
    hasKey = true;
  }

  @override
  Future<bool> hasRecoveryKey() async => hasKey;

  /// Keys prepared and committed through the new-code action.
  int prepared = 0;
  int committed = 0;
  String? preparedFor;

  /// When set, [prepareRecoveryKey] and [commitRecoveryKey] throw it.
  Object? prepareError;
  Object? commitError;

  @override
  Future<PendingRecoveryKey> prepareRecoveryKey(String code) async {
    if (prepareError != null) throw prepareError!;
    prepared++;
    preparedFor = code;
    return PendingRecoveryKey(Uint8List(32), BackupKdf.production);
  }

  @override
  Future<void> commitRecoveryKey(PendingRecoveryKey p) async {
    if (commitError != null) throw commitError!;
    committed++;
    hasKey = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} of the fake');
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
    FakeBackupService? backup,
  }) : printer = printer ?? FakeReceiptPrinter(),
       backup = backup ?? FakeBackupService(),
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
  final FakeBackupService backup;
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
  final backup = FakeBackupService();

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
        // Nothing in a test may reach a real backup, key or exit.
        keyStoreProvider.overrideWithValue(MemoryKeyStore()),
        backupServiceProvider.overrideWithValue(backup),
        appExitProvider.overrideWithValue(() => backup.exits++),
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
    backup: backup,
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
