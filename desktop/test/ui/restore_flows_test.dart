import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/db/key_store.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/app.dart';
import 'package:salon_desk/ui/settings/backup_panel.dart' show backupTime;
import 'package:salon_desk/ui/start_failed.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import 'helpers.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  final box = find.descendant(of: _key(key), matching: find.byType(TextField));
  await tester.ensureVisible(box);
  await tester.enterText(box, text);
  await tester.pump();
}

void main() {
  group('the start-failed screen', () {
    Future<(FakeBackupService, int Function())> start(
      WidgetTester tester, {
      Object error = const _KeyProblem(),
      Future<String?> Function()? pick,
      bool withRestore = true,
    }) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backup = FakeBackupService();
      await tester.pumpWidget(
        StartFailed(
          error: error,
          restore: withRestore
              ? StartRestore(
                  service: backup,
                  pick: pick ?? () async => r'C:\b\salon-1.sbk',
                  exit: () => backup.exits++,
                )
              : null,
        ),
      );
      await settleApp(tester);
      return (backup, () => backup.exits);
    }

    testWidgets('a key that does not open the file offers the restore; a '
        'plain confirm (no password) names what is replaced, then it runs', (
      tester,
    ) async {
      final (backup, exits) = await start(tester, error: WrongKey());
      expect(_key('start-restore'), findsOneWidget);
      final at = DateTime.utc(2026, 12, 1, 10, 30);
      backup.dateAnswer = at;

      await _tap(tester, _key('start-restore'));
      expect(_key('restore-dialog'), findsOneWidget);
      expect(
        find.text(S.bkRestoreWarnUnreadable(backupTime(at))),
        findsOneWidget,
      );
      expect(find.textContaining('مش هيتمسح'), findsOneWidget);
      // No code: nothing yet.
      await _tap(tester, _key('bk-confirm'));
      expect(find.text(S.bkNeedCode), findsOneWidget);
      await _type(tester, 'bk-code', 'ABCDE-FGHJK-LMNPQ-RSTUV');
      // First press: only the question. No password box, no restore.
      await _tap(tester, _key('bk-confirm'));
      expect(_key('bk-sure'), findsOneWidget);
      expect(find.text(S.bkSureText), findsOneWidget);
      expect(backup.restores, 0);
      expect(_key('admin-dialog'), findsNothing);
      // Second press restores.
      await _tap(tester, _key('bk-confirm'));
      expect(backup.restores, 1);
      expect(backup.restoredFile!.path, r'C:\b\salon-1.sbk');
      expect(backup.restoredCode, 'ABCDE-FGHJK-LMNPQ-RSTUV');
      expect(_key('admin-dialog'), findsNothing);
      expect(_key('restart-dialog'), findsOneWidget);
      await _tap(tester, _key('bk-exit'));
      expect(exits(), 1);
    });

    testWidgets('a double press on the last button restores once', (
      tester,
    ) async {
      final (backup, _) = await start(tester, error: WrongKey());
      backup.gate = Completer<void>();
      await _tap(tester, _key('start-restore'));
      await _type(tester, 'bk-code', 'ABCDE-FGHJK-LMNPQ-RSTUV');
      await _tap(tester, _key('bk-confirm'));
      await tester.tap(_key('bk-confirm'));
      await tester.tap(_key('bk-confirm'), warnIfMissed: false);
      await tester.pump();
      expect(backup.restores, 1);
      backup.gate!.complete();
      await settleApp(tester);
      expect(backup.restores, 1);
    });

    testWidgets('a refused restore says why and asks again from the first '
        'press', (tester) async {
      final (backup, _) = await start(tester, error: WrongKey());
      backup.restoreAnswer = RestoreResult.wrongCode;
      await _tap(tester, _key('start-restore'));
      await _type(tester, 'bk-code', 'AAAAA-AAAAA-AAAAA-AAAAA');
      await _tap(tester, _key('bk-confirm'));
      await _tap(tester, _key('bk-confirm'));
      expect(find.text(S.bkWrongCode), findsOneWidget);
      expect(_key('bk-sure'), findsNothing);
      expect(_key('restart-dialog'), findsNothing);
      await _tap(tester, _key('bk-cancel'));
      expect(_key('restore-dialog'), findsNothing);
    });

    testWidgets('a cancelled picker does nothing; a file with no header says '
        'so before the box', (tester) async {
      var answer = true;
      final (backup, _) = await start(
        tester,
        error: WrongKey(),
        pick: () async => answer ? null : r'C:\b\x.sbk',
      );
      await _tap(tester, _key('start-restore'));
      expect(_key('restore-dialog'), findsNothing);
      expect(find.byKey(const ValueKey('start-restore-error')), findsNothing);
      answer = false;
      backup.dateAnswer = null;
      await _tap(tester, _key('start-restore'));
      expect(_key('restore-dialog'), findsNothing);
      expect(find.text(S.bkDamaged), findsOneWidget);
      expect(backup.restores, 0);
    });

    testWidgets('the errors a backup can mend offer it, the others do not', (
      tester,
    ) async {
      final mendable = <Object>[
        WrongKey(),
        KeyUnreadable('db', 'x'),
        // 11 corrupt, 26 not a database, and an extended code of 11.
        raw.SqliteException(extendedResultCode: 11, message: 'malformed'),
        raw.SqliteException(extendedResultCode: 26, message: 'not a db'),
        raw.SqliteException(extendedResultCode: 779, message: 'corrupt index'),
      ];
      for (final e in mendable) {
        await start(tester, error: e);
        expect(_key('start-restore'), findsOneWidget, reason: '$e');
      }
      final others = <Object>[
        NewerSchema(2, 1),
        WrongTenant(expected: 'a', found: 'b'),
        StateError('x'),
        // Disk full (13), busy (5), I/O error (10, and extended 266), read
        // only (8), locked (6), no permission (3), a plain error (1: a
        // failed migration) and a full disk with an extended code (3338).
        for (final code in [13, 5, 10, 266, 8, 6, 3, 1, 3338])
          raw.SqliteException(extendedResultCode: code, message: 'code $code'),
      ];
      for (final e in others) {
        await start(tester, error: e);
        expect(_key('start-restore'), findsNothing, reason: '$e');
      }
      // No service given (the PC number failed): no offer either.
      await start(tester, error: WrongKey(), withRestore: false);
      expect(_key('start-restore'), findsNothing);
    });
  });

  group('first-run setup', () {
    testWidgets('the first step offers "I have a backup"; the plain confirm '
        'restores without a password and asks to start again', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDb.memory();
      addTearDown(() => tester.runAsync(db.close));
      final clock = FakeClock(DateTime.utc(2026, 12, 4, 10));
      final backup = FakeBackupService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            clockProvider.overrideWithValue(clock),
            adminLockProvider.overrideWithValue(AdminLock(db, clock)),
            keyStoreProvider.overrideWithValue(MemoryKeyStore()),
            backupServiceProvider.overrideWithValue(backup),
            backupFilePickerProvider.overrideWithValue(
              () async => r'C:\b\salon-1.sbk',
            ),
            appExitProvider.overrideWithValue(() => backup.exits++),
            receiptPrinterProvider.overrideWithValue(FakeReceiptPrinter()),
            logoPickerProvider.overrideWithValue(
              () async => Uint8List.fromList([1]),
            ),
          ],
          child: const SalonApp(),
        ),
      );
      await settleApp(tester);
      expect(_key('setup-step-name'), findsOneWidget);
      // The first thing on the page.
      expect(_key('su-restore'), findsOneWidget);
      expect(find.text(S.suRestoreHint), findsOneWidget);

      final at = DateTime.utc(2026, 12, 1, 10, 30);
      backup.dateAnswer = at;
      await _tap(tester, _key('su-restore'));
      expect(find.text(S.bkRestoreWarnSetup(backupTime(at))), findsOneWidget);
      await _type(tester, 'bk-code', 'ABCDE-FGHJK-LMNPQ-RSTUV');
      await _tap(tester, _key('bk-confirm'));
      expect(backup.restores, 0);
      expect(_key('bk-sure'), findsOneWidget);
      await _tap(tester, _key('bk-confirm'));
      expect(backup.restores, 1);
      expect(_key('admin-dialog'), findsNothing);
      expect(_key('restart-dialog'), findsOneWidget);
      await _tap(tester, _key('bk-exit'));
      expect(backup.exits, 1);
    });

    testWidgets('only the first step has the restore choice', (tester) async {
      final h = await pumpApp(tester);
      // The sample salon is set up: no setup at all, no choice anywhere.
      expect(_key('su-restore'), findsNothing);
      expect(h.backup.restores, 0);
    });
  });
}

class _KeyProblem implements Exception {
  const _KeyProblem();
}
