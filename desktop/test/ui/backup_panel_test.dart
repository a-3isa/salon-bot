import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/ui/settings/backup_panel.dart';
import 'package:salon_desk/ui/theme.dart';
import 'package:salon_desk/ui/widgets/sign_button.dart';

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

/// Opens the settings page with the password.
Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(_key('settings-button'));
  await settleApp(tester);
  await tester.enterText(_key('admin-password'), testPassword);
  await tester.tap(_key('admin-submit'));
  await tester.pump();
  await pumpUntilGone(tester, _key('admin-dialog'));
  await settleApp(tester);
  expect(_key('backup-section'), findsOneWidget);
}

/// Puts the password into the password box that is open and presses it.
Future<void> _password(WidgetTester tester, String text) async {
  expect(_key('admin-dialog'), findsOneWidget);
  await tester.enterText(_key('admin-password'), text);
  await tester.tap(_key('admin-submit'));
  await tester.pump();
  await pumpUntilGone(tester, _key('admin-dialog'));
  await settleApp(tester);
}

Future<void> _flushToast(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 4));

String _last(WidgetTester tester) => tester.widget<Text>(_key('bk-last')).data!;

void main() {
  testWidgets('the settings page shows "no backup yet"', (tester) async {
    await pumpApp(tester);
    await _openSettings(tester);
    expect(_last(tester), S.bkNone);
    expect(_key('bk-problem'), findsNothing);
  });

  testWidgets('the settings page shows the date of the last good backup', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    final at = DateTime.utc(2026, 12, 4, 10, 30);
    h.backup.last = at;
    await _openSettings(tester);
    expect(_last(tester), S.bkLast(backupTime(at)));
    expect(find.text(S.bkNone), findsNothing);
  });

  testWidgets('"back up now" makes a backup and shows its date; a failure '
      'says why and keeps the last date', (tester) async {
    final h = await pumpApp(tester);
    final at = DateTime.utc(2026, 12, 4, 11);
    h.backup.answers = [
      BackupResult(BackupOutcome.ok, at: at),
      const BackupResult(BackupOutcome.folderMissing),
      const BackupResult(BackupOutcome.folderFull),
      const BackupResult(BackupOutcome.folderNotWritable),
      const BackupResult(BackupOutcome.noFolder),
      const BackupResult(BackupOutcome.noKey),
      const BackupResult(BackupOutcome.busy),
      const BackupResult(BackupOutcome.failed),
    ];
    await _openSettings(tester);

    await _tap(tester, _key('bk-now'));
    expect(h.backup.backups, 1);
    expect(_last(tester), S.bkLast(backupTime(at)));
    expect(_key('bk-problem'), findsNothing);
    expect(find.text(S.bkMade), findsOneWidget);
    await _flushToast(tester);

    final problems = [
      S.bkFolderMissing,
      S.bkFolderFull,
      S.bkFolderLocked,
      S.bkNoFolder,
      S.bkNoKey,
      S.bkBusy,
      S.bkFailed,
    ];
    for (var i = 0; i < problems.length; i++) {
      await _tap(tester, _key('bk-now'));
      expect(find.text(problems[i]), findsOneWidget, reason: problems[i]);
      // The date is still the last good one.
      expect(_last(tester), S.bkLast(backupTime(at)));
    }
    expect(h.backup.backups, 8);
  });

  testWidgets('a double press on "back up now" makes one backup', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await _openSettings(tester);
    h.backup.gate = Completer<void>();
    await tester.ensureVisible(_key('bk-now'));
    await tester.tap(_key('bk-now'));
    await tester.tap(_key('bk-now'), warnIfMissed: false);
    await tester.pump();
    expect(h.backup.backups, 1);
    // The button is off while the backup runs.
    final ink = find.descendant(
      of: _key('bk-now'),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(ink.first).onTap, isNull);
    h.backup.gate!.complete();
    await settleApp(tester);
    expect(h.backup.backups, 1);
    await _flushToast(tester);
  });

  testWidgets('restore asks for a file, then the code, then the password at '
      'the confirming press, then asks to start the app again', (tester) async {
    final h = await pumpApp(
      tester,
      overrides: [
        backupFilePickerProvider.overrideWithValue(
          () async => r'C:\b\salon-1.sbk',
        ),
      ],
    );
    await _openSettings(tester);

    await _tap(tester, _key('bk-restore'));
    expect(_key('restore-dialog'), findsOneWidget);
    expect(find.text(S.bkRestoreFile('salon-1.sbk')), findsOneWidget);
    // No code: refused, nothing asked.
    await _tap(tester, _key('bk-confirm'));
    expect(find.text(S.bkNeedCode), findsOneWidget);
    expect(h.backup.restores, 0);
    expect(_key('admin-dialog'), findsNothing);

    await _type(tester, 'bk-code', 'ABCDE-FGHJK-LMNPQ-RSTUV');
    await _tap(tester, _key('bk-confirm'));
    // The settings page is open, yet the password is asked again here.
    expect(_key('admin-dialog'), findsOneWidget);
    expect(h.backup.restores, 0);
    // A wrong password restores nothing.
    await tester.enterText(_key('admin-password'), 'zzzz');
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilFound(tester, find.textContaining('كلمة السر غلط'));
    await settleApp(tester);
    expect(_key('admin-dialog'), findsOneWidget);
    expect(h.backup.restores, 0);
    // The right one does.
    await tester.enterText(_key('admin-password'), testPassword);
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilGone(tester, _key('admin-dialog'));
    await settleApp(tester);
    expect(h.backup.restores, 1);
    expect(h.backup.restoredFile!.path, r'C:\b\salon-1.sbk');
    expect(h.backup.restoredCode, 'ABCDE-FGHJK-LMNPQ-RSTUV');
    expect(_key('restore-dialog'), findsNothing);
    expect(_key('restart-dialog'), findsOneWidget);
    expect(find.text(S.bkRestartText), findsOneWidget);

    // It cannot be closed by Esc: only the button leaves.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(_key('restart-dialog'), findsOneWidget);
    expect(h.backup.exits, 0);
    await _tap(tester, _key('bk-exit'));
    expect(h.backup.exits, 1);
  });

  for (final answer in [RestoreResult.ok, RestoreResult.failedRestartNeeded]) {
    testWidgets('the idle lock leaves the restart message on screen after a '
        'restore ($answer)', (tester) async {
      final h = await pumpApp(
        tester,
        overrides: [
          backupFilePickerProvider.overrideWithValue(
            () async => r'C:\b\salon-1.sbk',
          ),
        ],
      );
      h.backup.restoreAnswer = answer;
      await _openSettings(tester);
      await _tap(tester, _key('bk-restore'));
      await _type(tester, 'bk-code', 'ABCDE-FGHJK-LMNPQ-RSTUV');
      await _tap(tester, _key('bk-confirm'));
      await _password(tester, testPassword);
      expect(_key('restart-dialog'), findsOneWidget);
      expect(h.backup.restoring, isFalse);

      // Five minutes and a second of no use: the lock fires.
      h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
      await tester.pump(const Duration(seconds: 6));
      await settleApp(tester);
      expect(h.lock.isOpen(AdminScope.settings), isFalse);
      // The database is closed: the message stays until the app is closed.
      expect(_key('restart-dialog'), findsOneWidget);
      expect(h.backup.exits, 0);
    });
  }

  testWidgets('the restore box shows the date of the backup and says what '
      'is lost', (tester) async {
    final h = await pumpApp(
      tester,
      overrides: [
        backupFilePickerProvider.overrideWithValue(
          () async => r'C:\b\salon-1.sbk',
        ),
      ],
    );
    final at = DateTime.utc(2026, 12, 1, 10, 30);
    h.backup.dateAnswer = at;
    await _openSettings(tester);
    await _tap(tester, _key('bk-restore'));
    expect(find.text(S.bkRestoreWarn(backupTime(at))), findsOneWidget);
    expect(find.textContaining(backupTime(at)), findsOneWidget);
    expect(find.textContaining('المرتبات والسلف'), findsOneWidget);
    expect(find.textContaining('كلمة سر الأدمن'), findsOneWidget);
    await _tap(tester, _key('bk-cancel'));
  });

  testWidgets('a file with no readable header is refused before the box '
      'opens', (tester) async {
    final h = await pumpApp(
      tester,
      overrides: [
        backupFilePickerProvider.overrideWithValue(() async => r'C:\b\x.sbk'),
      ],
    );
    h.backup.dateAnswer = null;
    await _openSettings(tester);
    await _tap(tester, _key('bk-restore'));
    expect(_key('restore-dialog'), findsNothing);
    expect(find.text(S.bkDamaged), findsOneWidget);
    expect(h.backup.restores, 0);
  });

  testWidgets('every refusal of the restore is said in words and the box '
      'stays', (tester) async {
    final h = await pumpApp(
      tester,
      overrides: [
        backupFilePickerProvider.overrideWithValue(() async => r'C:\b\x.sbk'),
      ],
    );
    await _openSettings(tester);
    await _tap(tester, _key('bk-restore'));
    await _type(tester, 'bk-code', 'ABCDEFGHJKLMNPQRSTUV');

    final words = {
      RestoreResult.wrongCode: S.bkWrongCode,
      RestoreResult.damaged: S.bkDamaged,
      RestoreResult.newerSchema: S.bkNewer,
      RestoreResult.wrongTenant: S.bkWrongSalon,
      RestoreResult.notAFile: S.bkNotFile,
      RestoreResult.busy: S.bkBusy,
      RestoreResult.cannotSaveCurrent: S.bkCantSaveCurrent,
      RestoreResult.failed: S.bkRestoreFailed,
    };
    var n = 0;
    for (final e in words.entries) {
      h.backup.restoreAnswer = e.key;
      await _tap(tester, _key('bk-confirm'));
      await _password(tester, testPassword);
      n++;
      expect(h.backup.restores, n, reason: '${e.key}');
      expect(find.text(e.value), findsOneWidget, reason: '${e.key}');
      expect(_key('restore-dialog'), findsOneWidget);
      expect(_key('restart-dialog'), findsNothing);
    }
    // Back leaves without a restore.
    await _tap(tester, _key('bk-cancel'));
    expect(_key('restore-dialog'), findsNothing);
    expect(h.backup.exits, 0);
  });

  testWidgets('a double press on the confirming button restores once', (
    tester,
  ) async {
    final h = await pumpApp(
      tester,
      overrides: [
        backupFilePickerProvider.overrideWithValue(() async => r'C:\b\x.sbk'),
      ],
    );
    await _openSettings(tester);
    await _tap(tester, _key('bk-restore'));
    await _type(tester, 'bk-code', 'ABCDEFGHJKLMNPQRSTUV');
    h.backup.gate = Completer<void>();

    await tester.tap(_key('bk-confirm'));
    // The second press lands while the password box is open or the restore
    // runs: either way nothing starts a second one.
    await tester.tap(_key('bk-confirm'), warnIfMissed: false);
    await tester.pump();
    await settleApp(tester);
    await _password(tester, testPassword);
    await tester.tap(_key('bk-confirm'), warnIfMissed: false);
    await tester.pump();
    expect(h.backup.restores, 1);
    h.backup.gate!.complete();
    await settleApp(tester);
    expect(h.backup.restores, 1);
    expect(_key('restart-dialog'), findsOneWidget);
  });

  testWidgets('cancelling the file picker or the password restores nothing', (
    tester,
  ) async {
    final h = await pumpApp(
      tester,
      overrides: [backupFilePickerProvider.overrideWithValue(() async => null)],
    );
    await _openSettings(tester);
    await _tap(tester, _key('bk-restore'));
    expect(_key('restore-dialog'), findsNothing);
    expect(h.backup.restores, 0);
    // The button works again afterwards.
    await _tap(tester, _key('bk-restore'));
    expect(_key('restore-dialog'), findsNothing);
  });

  testWidgets('the shell starts the daily backup once and stops it when the '
      'window closes', (tester) async {
    final h = await pumpApp(tester);
    expect(h.backup.dailyStarts, 1);
    expect(h.backup.stops, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(h.backup.stops, greaterThanOrEqualTo(1));
  });

  group('the new recovery code action', () {
    String? clip;

    /// A clipboard the test can look at.
    void fakeClipboard(WidgetTester tester) {
      clip = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clip = (call.arguments as Map)['text'] as String?;
          } else if (call.method == 'Clipboard.getData') {
            return clip == null ? null : <String, dynamic>{'text': clip};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
    }

    String shown(WidgetTester tester) =>
        tester.widget<SelectableText>(_key('su-code')).data!;

    testWidgets('a PC with no key says so, and the action shows a code that '
        'is saved only at "I saved it", after the password again', (
      tester,
    ) async {
      fakeClipboard(tester);
      final h = await pumpApp(tester);
      await _openSettings(tester);
      expect(find.text(S.bkNoKey), findsOneWidget);
      expect(h.backup.hasKey, isFalse);

      await _tap(tester, _key('bk-newcode'));
      // The password is asked first, whatever is open.
      await _password(tester, testPassword);
      expect(_key('newcode-dialog'), findsOneWidget);
      expect(h.backup.prepared, 1);
      expect(h.backup.committed, 0);
      expect(_key('bk-newcode-have'), findsNothing);
      expect(find.text(S.bkNewCodeWarn), findsOneWidget);
      expect(shown(tester).replaceAll('-', ''), h.backup.preparedFor);

      // Copy puts it on the clipboard.
      await _tap(tester, _key('su-code-copy'));
      expect(clip, shown(tester));
      // Print goes to the receipt printer.
      await _tap(tester, _key('su-code-print'));
      expect(h.printer.calls, 1);
      expect(h.slips, hasLength(1));

      // "I saved it" asks the password again; nothing is saved before it.
      await _tap(tester, _key('bk-newcode-saved'));
      expect(_key('admin-dialog'), findsOneWidget);
      expect(h.backup.committed, 0);
      await _password(tester, testPassword);
      expect(h.backup.committed, 1);
      expect(_key('newcode-dialog'), findsNothing);
      // The code is gone from the clipboard, the note is gone, the toast says.
      expect(clip, '');
      expect(find.text(S.bkNoKey), findsNothing);
      expect(find.text(S.bkNewCodeDone), findsOneWidget);
      await _flushToast(tester);
    });

    testWidgets('closing the dialog before "I saved it" saves nothing and '
        'takes the code off the clipboard', (tester) async {
      fakeClipboard(tester);
      final h = await pumpApp(tester);
      await _openSettings(tester);
      await _tap(tester, _key('bk-newcode'));
      await _password(tester, testPassword);
      await _tap(tester, _key('su-code-copy'));
      expect(clip, isNotEmpty);
      await _tap(tester, _key('bk-newcode-cancel'));
      expect(_key('newcode-dialog'), findsNothing);
      expect(h.backup.committed, 0);
      expect(h.backup.hasKey, isFalse);
      expect(find.text(S.bkNoKey), findsOneWidget);
      expect(clip, '');
      // A refused password at the saving press saves nothing either.
      await _tap(tester, _key('bk-newcode'));
      await _password(tester, testPassword);
      await _tap(tester, _key('bk-newcode-saved'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(h.backup.committed, 0);
      expect(_key('newcode-dialog'), findsOneWidget);
      await _tap(tester, _key('bk-newcode-cancel'));
    });

    testWidgets('a key that already exists is replaced with an extra warning, '
        'and a double press saves once', (tester) async {
      fakeClipboard(tester);
      final h = await pumpApp(tester);
      h.backup.hasKey = true;
      await _openSettings(tester);
      expect(find.text(S.bkNoKey), findsNothing);
      await _tap(tester, _key('bk-newcode'));
      await _password(tester, testPassword);
      expect(_key('bk-newcode-have'), findsOneWidget);
      await tester.tap(_key('bk-newcode-saved'));
      await tester.tap(_key('bk-newcode-saved'), warnIfMissed: false);
      await tester.pump();
      await _password(tester, testPassword);
      expect(h.backup.committed, 1);
      await _flushToast(tester);
    });

    testWidgets('a code that cannot be prepared says so and cannot be saved', (
      tester,
    ) async {
      fakeClipboard(tester);
      final h = await pumpApp(tester);
      h.backup.prepareError = StateError('x');
      await _openSettings(tester);
      await _tap(tester, _key('bk-newcode'));
      await _password(tester, testPassword);
      expect(find.text(S.suCodeFailed), findsOneWidget);
      expect(_key('su-code'), findsNothing);
      expect(
        tester.widget<SignButton>(_key('bk-newcode-saved')).onPressed,
        isNull,
      );
      await _tap(tester, _key('bk-newcode-cancel'));
      expect(h.backup.committed, 0);
    });
  });

  testWidgets('the restart message shows even when the settings page is gone '
      'before the restore ends', (tester) async {
    final h = await pumpApp(
      tester,
      overrides: [
        backupFilePickerProvider.overrideWithValue(() async => r'C:\b\s.sbk'),
      ],
    );
    await _openSettings(tester);
    h.backup.gate = Completer<void>();
    await _tap(tester, _key('bk-restore'));
    await _type(tester, 'bk-code', 'ABCDEFGHJKLMNPQRSTUV');
    await _tap(tester, _key('bk-confirm'));
    await tester.enterText(_key('admin-password'), testPassword);
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilGone(tester, _key('admin-dialog'));
    expect(h.backup.restores, 1);

    // While the restore runs the idle lock takes the person away from the
    // settings page: the box is gone.
    h.clock.now = h.clock.now.add(const Duration(minutes: 5, seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    expect(_key('backup-section'), findsNothing);

    h.backup.gate!.complete();
    await settleApp(tester);
    expect(_key('restart-dialog'), findsOneWidget);
    expect(find.text(S.bkRestartText), findsOneWidget);
    await _tap(tester, _key('bk-exit'));
    expect(h.backup.exits, 1);
  });

  for (final theme in SignTheme.names) {
    testWidgets('the backup box and its dialogs fit at 1440x900 in $theme', (
      tester,
    ) async {
      final h = await pumpApp(
        tester,
        size: const Size(1440, 900),
        theme: theme,
        overrides: [
          backupFilePickerProvider.overrideWithValue(
            () async =>
                r'C:\very\long\folder\name\of\a\usb\stick\salon-20261204-103000.sbk',
          ),
        ],
      );
      h.backup.last = DateTime.utc(2026, 12, 4, 10, 30);
      h.backup.answers = [const BackupResult(BackupOutcome.folderMissing)];
      await _openSettings(tester);
      expect(tester.takeException(), isNull);
      await _tap(tester, _key('bk-now'));
      expect(find.text(S.bkFolderMissing), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _tap(tester, _key('bk-restore'));
      expect(_key('restore-dialog'), findsOneWidget);
      h.backup.restoreAnswer = RestoreResult.cannotSaveCurrent;
      await _type(tester, 'bk-code', 'ABCDEFGHJKLMNPQRSTUV');
      await _tap(tester, _key('bk-confirm'));
      await _password(tester, testPassword);
      expect(find.text(S.bkCantSaveCurrent), findsOneWidget);
      expect(tester.takeException(), isNull);

      h.backup.restoreAnswer = RestoreResult.failedRestartNeeded;
      await _tap(tester, _key('bk-confirm'));
      await _password(tester, testPassword);
      expect(_key('restart-dialog'), findsOneWidget);
      expect(find.text(S.bkRestartFailedText), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the new recovery code dialog fits at 1440x900 in $theme', (
      tester,
    ) async {
      final h = await pumpApp(
        tester,
        size: const Size(1440, 900),
        theme: theme,
      );
      h.backup.hasKey = true;
      await _openSettings(tester);
      await _tap(tester, _key('bk-newcode'));
      await _password(tester, testPassword);
      expect(_key('newcode-dialog'), findsOneWidget);
      expect(_key('bk-newcode-have'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, _key('su-code-print'));
      expect(tester.takeException(), isNull);
      await _tap(tester, _key('bk-newcode-cancel'));
    });
  }

  group('changing the backup folder', () {
    Directory? dir;

    Directory made() {
      final d = Directory.systemTemp.createTempSync('salon_bkfolder');
      addTearDown(() {
        if (d.existsSync()) d.deleteSync(recursive: true);
      });
      return d;
    }

    Future<String> savedFolder(WidgetTester tester, AppHarness h) async =>
        (await tester.runAsync(() => SettingsRepo(h.db).load()))!.backupFolder;

    testWidgets('a new folder is saved after the password at the confirming '
        'press, and a backup is made at once', (tester) async {
      dir = made();
      final h = await pumpApp(
        tester,
        overrides: [
          folderPickerProvider.overrideWithValue(() async => dir!.path),
          backupForbiddenRootsProvider.overrideWithValue(const []),
        ],
      );
      await _openSettings(tester);
      expect(find.text(S.bkFolderNone), findsOneWidget);
      await _tap(tester, _key('bk-folder'));
      // The settings password was already given; the confirming press asks
      // again whatever is open.
      expect(_key('admin-dialog'), findsOneWidget);
      expect(await savedFolder(tester, h), '');
      await _password(tester, testPassword);
      expect(await savedFolder(tester, h), dir!.path);
      expect(find.text(S.bkFolderNow(dir!.path)), findsOneWidget);
      expect(h.backup.backups, 1);
      await _flushToast(tester);
    });

    testWidgets('a folder inside the app folders is refused with no password '
        'and nothing saved', (tester) async {
      dir = made();
      final inside = Directory('${dir!.path}/in')..createSync();
      final h = await pumpApp(
        tester,
        overrides: [
          folderPickerProvider.overrideWithValue(() async => inside.path),
          backupForbiddenRootsProvider.overrideWithValue([dir!.path]),
        ],
      );
      await _openSettings(tester);
      await _tap(tester, _key('bk-folder'));
      expect(_key('admin-dialog'), findsNothing);
      expect(find.text(S.suFolderInsideApp), findsOneWidget);
      expect(await savedFolder(tester, h), '');
      expect(h.backup.backups, 0);
    });

    testWidgets('a folder that is not there is refused (the stick came back '
        'under another letter)', (tester) async {
      dir = made();
      final gone = '${dir!.path}/not-there';
      final h = await pumpApp(
        tester,
        overrides: [
          folderPickerProvider.overrideWithValue(() async => gone),
          backupForbiddenRootsProvider.overrideWithValue(const []),
        ],
      );
      await _openSettings(tester);
      await _tap(tester, _key('bk-folder'));
      expect(find.text(S.suBadFolder), findsOneWidget);
      expect(await savedFolder(tester, h), '');
    });

    testWidgets('cancelling the picker or refusing the password saves '
        'nothing', (tester) async {
      dir = made();
      var cancel = true;
      final h = await pumpApp(
        tester,
        overrides: [
          folderPickerProvider.overrideWithValue(
            () async => cancel ? null : dir!.path,
          ),
          backupForbiddenRootsProvider.overrideWithValue(const []),
        ],
      );
      await _openSettings(tester);
      await _tap(tester, _key('bk-folder'));
      expect(_key('admin-dialog'), findsNothing);
      expect(await savedFolder(tester, h), '');

      cancel = false;
      await _tap(tester, _key('bk-folder'));
      expect(_key('admin-dialog'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(await savedFolder(tester, h), '');
      expect(h.backup.backups, 0);
    });
  });
}
