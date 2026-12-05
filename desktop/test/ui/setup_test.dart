import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart'
    show recoverySavedSettingKey;
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/setup_state.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/printing/receipt_printer.dart' show PrintResult;
import 'package:salon_desk/printing/slip_sheet.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/db/key_store.dart';
import 'package:salon_desk/security/free_license.dart';
import 'package:salon_desk/security/license.dart';
import 'package:salon_desk/security/signing.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/app.dart';
import 'package:salon_desk/ui/format.dart';
import 'package:salon_desk/ui/setup/license_screen.dart';
import 'package:salon_desk/ui/setup/setup_flow.dart';
import 'package:salon_desk/ui/shell.dart';
import 'package:salon_desk/ui/theme.dart';
import 'package:salon_desk/ui/widgets/sign_button.dart';

import '../db/helpers.dart' show testKey;
import 'helpers.dart';

const _pc = '0123456789abcdef';
const _issued = '2026-12-04T10:00:00.000Z';

/// A 1x1 picture, so the logo box has real image bytes to show.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _input(String k) =>
    find.descendant(of: _key(k), matching: find.byType(TextField));

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(_input(key));
  await tester.enterText(_input(key), text);
  await tester.pump();
}

/// Waits until nothing is busy any more (the spinner of a step or dialog).
Future<void> _idle(WidgetTester tester) async {
  await tester.pump();
  await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
  await settleApp(tester);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _idle(tester);
}

Future<void> _flushToast(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 4));

FakeClock _clock() => FakeClock(DateTime.utc(2026, 12, 4, 10));

/// The folders a backup may not go in, as the tests see them: the two AppData
/// folders and the data folder of a made-up user.
const _fakeRoots = [
  r'C:\Users\fake\AppData\Local',
  r'C:\Users\fake\AppData\Roaming',
  r'C:\Users\fake\Maqas',
];

/// What [_start] built.
class _Env {
  _Env(this.db, this.clock, this.printer, this.backup);

  final AppDb db;
  final FakeClock clock;
  final FakeReceiptPrinter printer;
  final FakeBackupService backup;

  /// What the slip renderer was asked to draw (the printed recovery code).
  final slips = <SlipData>[];
  late AdminLock lock;
}

/// Opens the whole app (SalonApp) on [db] (a new empty memory database when
/// null): nothing is set up, so the setup flow shows.
Future<_Env> _start(
  WidgetTester tester, {
  AppDb? db,
  FakeClock? clock,
  Size size = const Size(1366, 768),
  Uint8List? Function()? logo,
  String Function()? folder,
  License? license,
  FakeBackupService? backup,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fakeClock = clock ?? _clock();
  final database = db ?? AppDb.memory();
  if (db == null) addTearDown(() => tester.runAsync(database.close));
  final env = _Env(
    database,
    fakeClock,
    FakeReceiptPrinter(),
    backup ?? FakeBackupService(),
  );
  env.lock = AdminLock(database, fakeClock);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(database),
        clockProvider.overrideWithValue(fakeClock),
        adminLockProvider.overrideWithValue(env.lock),
        receiptPrinterProvider.overrideWithValue(env.printer),
        slipRendererProvider.overrideWithValue((d) async {
          env.slips.add(d);
          return Uint8List.fromList([1, 2, 3]);
        }),
        // Nothing here may reach a real key store, backup or exit.
        keyStoreProvider.overrideWithValue(MemoryKeyStore()),
        backupServiceProvider.overrideWithValue(env.backup),
        appExitProvider.overrideWithValue(() => env.backup.exits++),
        logoPickerProvider.overrideWithValue(() async => logo?.call() ?? _png),
        folderPickerProvider.overrideWithValue(() async => folder?.call()),
        // The real AppData is never looked at; the temp folders of the tests
        // are under it.
        backupForbiddenRootsProvider.overrideWithValue(_fakeRoots),
        licenseProvider.overrideWithValue(license),
        machineIdProvider.overrideWithValue(_pc),
        ...overrides,
      ],
      child: const SalonApp(),
    ),
  );
  await settleApp(tester);
  return env;
}

/// Closes the app window (the database stays).
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 4));
}

Future<SalonSettings> _settings(WidgetTester tester, AppDb db) async =>
    (await tester.runAsync(() => SettingsRepo(db).load()))!;

Future<String?> _marker(WidgetTester tester, AppDb db) async =>
    await tester.runAsync<String?>(() => readSetting(db, setupStepKey));

Future<List<Service>> _services(WidgetTester tester, _Env e) async =>
    (await tester.runAsync(
      () => CatalogRepo(e.db, e.clock).watchServices().first,
    ))!;

void main() {
  late SimpleKeyPair pair;
  late SimplePublicKey pub;

  setUpAll(() async {
    pair = await Ed25519().newKeyPair();
    pub = await pair.extractPublicKey();
  });

  Future<String> licenseText({
    String tenant = 'tenant-77',
    String machine = _pc,
    String edition = 'offline',
    String salon = 'صالون الأمل',
  }) async => licenseFileText(
    tenantId: tenant,
    salonName: salon,
    edition: edition,
    machineId: machine,
    issued: _issued,
    signature: encodeSignature(
      await signBytes(
        licenseBytes(
          tenantId: tenant,
          salonName: salon,
          edition: edition,
          machineId: machine,
          issued: _issued,
        ),
        pair,
      ),
    ),
  );

  group('license screen', () {
    late Directory dir;
    String? copied;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('salon_gate');
      copied = null;
    });
    tearDown(() => dir.deleteSync(recursive: true));

    File licenseFile() =>
        File('${dir.path}${Platform.pathSeparator}license.json');

    Future<void> pumpGate(
      WidgetTester tester, {
      Future<String?> Function()? pick,
      Future<Widget> Function(License)? open,
      String theme = 'signboard',
      Size size = const Size(1366, 768),
      List<String>? contact,
      License? fallback,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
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
      await tester.pumpWidget(
        LicenseGate(
          licenseFile: licenseFile(),
          machineId: _pc,
          publicKey: pub,
          theme: theme,
          contact: contact,
          fallback: fallback,
          pickText: pick ?? () async => null,
          openApp:
              open ??
              (l) async => Text(
                'APP-OPENED ${l.tenantId} ${l.edition}',
                textDirection: TextDirection.ltr,
              ),
          failed: (e, l) =>
              const Text('APP-FAILED', textDirection: TextDirection.ltr),
        ),
      );
      await pumpUntilFound(
        tester,
        find.byWidgetPredicate(
          (w) =>
              w.key == const ValueKey('license-screen') ||
              (w is Text && w.data!.startsWith('APP-')),
        ),
      );
      await settleApp(tester);
    }

    testWidgets(
      "without a license only the license screen opens, and it shows the PC's number to copy",
      (tester) async {
        await pumpGate(tester);
        // Only the license screen: no tabs, no shell, no app.
        expect(_key('license-screen'), findsOneWidget);
        expect(find.byType(AppShell), findsNothing);
        expect(find.text(S.tabBookings), findsNothing);
        expect(find.text(S.settings), findsNothing);
        expect(find.textContaining('APP-'), findsNothing);
        expect(find.text(S.liMissing), findsOneWidget);
        // The PC's number, and a button that copies it.
        expect(find.text(_pc), findsOneWidget);
        expect(copied, isNull);
        await tester.tap(_key('li-copy'));
        await tester.pump();
        expect(copied, _pc);
        expect(find.text(S.copied), findsOneWidget);
        expect(licenseFile().existsSync(), isFalse);
      },
    );

    testWidgets('a free build opens with no license file, on the offline '
        'edition and the salon id made from the PC number', (tester) async {
      await pumpGate(tester, fallback: freeLicense(_pc, DateTime.utc(2026, 12, 5)));
      expect(_key('license-screen'), findsNothing);
      expect(find.text('APP-OPENED ${freeTenantId(_pc)} offline'), findsOne);
      expect(licenseFile().existsSync(), isFalse);
    });

    testWidgets('a good signed license still wins over the free one', (
      tester,
    ) async {
      licenseFile().writeAsStringSync(await licenseText(edition: 'online'));
      await pumpGate(tester, fallback: freeLicense(_pc, DateTime.utc(2026, 12, 5)));
      expect(find.text('APP-OPENED tenant-77 online'), findsOne);
    });

    test('the free license is offline, unnamed and tied to the PC number', () {
      final l = freeLicense(_pc, DateTime.utc(2026, 12, 5));
      expect(l.edition, 'offline');
      expect(l.salonName, '');
      expect(l.machineId, _pc);
      expect(l.tenantId, 'free-$_pc');
    });

    // Only fake contact details here: this repo is public.
    const fakeContact = ['Ahmed 0100 000 0000', 'test@example.com'];

    testWidgets('the contact lines show under the PC number, as plain '
        'selectable text', (tester) async {
      await pumpGate(
        tester,
        contact: const [...fakeContact, '<b>no markup</b>'],
      );
      expect(_key('li-contact-label'), findsOneWidget);
      expect(find.text(S.liContact), findsOneWidget);
      expect(find.text('Ahmed 0100 000 0000'), findsOneWidget);
      expect(find.text('test@example.com'), findsOneWidget);
      // Markup is shown as it is, never interpreted.
      expect(find.text('<b>no markup</b>'), findsOneWidget);
      expect(find.byType(SelectableText), findsNWidgets(3));
      // Under the PC number, and the number and the copy button stay.
      expect(
        tester.getTopLeft(_key('li-contact-0')).dy,
        greaterThan(tester.getBottomLeft(_key('li-machine')).dy),
      );
      expect(find.text(_pc), findsOneWidget);
      expect(_key('li-copy'), findsOneWidget);
    });

    testWidgets('a default build (no define) shows no contact label', (
      tester,
    ) async {
      await pumpGate(tester);
      expect(_key('license-screen'), findsOneWidget);
      expect(_key('li-contact-label'), findsNothing);
      expect(find.text(S.liContact), findsNothing);
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('the logo is on the license screen even with no contact', (
      tester,
    ) async {
      await pumpGate(tester, contact: const []);
      expect(_key('li-logo'), findsOneWidget);
    });

    testWidgets('an empty list shows no label', (tester) async {
      await pumpGate(tester, contact: const []);
      expect(_key('li-contact-label'), findsNothing);
    });

    testWidgets('the contact lines also show on the screen for a license of '
        'another salon', (tester) async {
      licenseFile().writeAsStringSync(await licenseText(tenant: 'salon-B'));
      await pumpGate(
        tester,
        contact: fakeContact,
        open: (l) async =>
            throw WrongTenant(expected: 'salon-A', found: l.tenantId),
      );
      expect(_key('license-screen'), findsOneWidget);
      expect(find.textContaining(S.liWrongSalon), findsOneWidget);
      expect(find.text(S.liContact), findsOneWidget);
      expect(find.text('Ahmed 0100 000 0000'), findsOneWidget);
    });

    for (final theme in SignTheme.names) {
      testWidgets('4 long contact lines fit at 1440 by 900 in the $theme '
          'theme: the PC number and the copy button stay on screen', (
        tester,
      ) async {
        await pumpGate(
          tester,
          theme: theme,
          size: const Size(1440, 900),
          contact: [for (var i = 0; i < 4; i++) 'ا${'م' * 199}'],
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(SelectableText), findsNWidgets(4));
        const screen = Rect.fromLTWH(0, 0, 1440, 900);
        for (final k in ['li-machine', 'li-copy']) {
          final r = tester.getRect(_key(k));
          expect(screen.contains(r.topLeft), isTrue, reason: '$k $theme');
          expect(screen.contains(r.bottomRight), isTrue, reason: '$k $theme');
        }
      });
    }

    testWidgets(
      'a bad or foreign license shows its message and installs nothing',
      (tester) async {
        await pumpGate(tester);
        Future<void> paste(String text) async {
          await _type(tester, 'li-paste', text);
          await tester.tap(_key('li-use'));
          await tester.pump();
          await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
          await settleApp(tester);
        }

        // Nothing typed yet.
        await tester.tap(_key('li-use'));
        await tester.pump();
        expect(find.text(S.liNeedText), findsOneWidget);

        await paste('not a license');
        expect(find.text(S.liBroken), findsOneWidget);
        final changed = (await licenseText()).replaceFirst('offline', 'online');
        await paste(changed);
        expect(find.text(S.liBroken), findsOneWidget);
        await paste(await licenseText(machine: 'fedcba9876543210'));
        expect(find.text(S.liWrongPc), findsOneWidget);
        expect(find.text(S.liBroken), findsNothing);
        expect(licenseFile().existsSync(), isFalse);
        expect(find.textContaining('APP-'), findsNothing);
        expect(_key('license-screen'), findsOneWidget);
      },
    );

    testWidgets('a good license is copied into place and the app opens', (
      tester,
    ) async {
      final text = await licenseText(edition: 'online');
      await pumpGate(tester, pick: () async => text);
      await tester.tap(_key('li-pick'));
      await tester.pump();
      await pumpUntilFound(tester, find.textContaining('APP-'));
      await settleApp(tester);
      expect(find.text('APP-OPENED tenant-77 online'), findsOneWidget);
      expect(_key('license-screen'), findsNothing);
      expect(licenseFile().readAsStringSync(), text);
    });

    testWidgets('a good license already in place opens the app at once', (
      tester,
    ) async {
      licenseFile().writeAsStringSync(await licenseText());
      await pumpGate(tester);
      expect(find.text('APP-OPENED tenant-77 offline'), findsOneWidget);
      expect(_key('license-screen'), findsNothing);
    });

    testWidgets(
      'a license of another PC or a broken file keeps the license screen',
      (tester) async {
        licenseFile().writeAsStringSync(
          await licenseText(machine: 'fedcba9876543210'),
        );
        await pumpGate(tester);
        expect(_key('license-screen'), findsOneWidget);
        expect(find.text(S.liWrongPc), findsOneWidget);
        expect(find.textContaining('APP-'), findsNothing);
        await tester.pumpWidget(const SizedBox());

        licenseFile().writeAsStringSync('{"tenantId": "x"}');
        await pumpGate(tester);
        expect(find.text(S.liBroken), findsOneWidget);
        expect(find.textContaining('APP-'), findsNothing);
      },
    );

    testWidgets(
      'a license of another salon than the database shows the license screen '
      'and a right license then opens, with the database untouched',
      (tester) async {
        final dbFile = File('${dir.path}${Platform.pathSeparator}salon.db');
        final key = testKey();
        // The database of salon A, with a row in it.
        await tester.runAsync(() async {
          final db = await AppDb.open(dbFile, key, tenantId: 'salon-A');
          await writeSetting(db, 'salonName', 'صالون أ');
          await db.close();
        });
        final before = dbFile.readAsBytesSync();

        AppDb? opened;
        Future<Widget> open(License l) async {
          opened = await AppDb.open(dbFile, key, tenantId: l.tenantId);
          return Text(
            'APP-OPENED ${l.tenantId}',
            textDirection: TextDirection.ltr,
          );
        }

        // A good license, but of salon B.
        licenseFile().writeAsStringSync(await licenseText(tenant: 'salon-B'));
        String? chosen;
        try {
          await pumpGate(tester, open: open, pick: () async => chosen);
          await settleApp(tester);
          expect(_key('license-screen'), findsOneWidget);
          expect(find.textContaining(S.liWrongSalon), findsOneWidget);
          expect(find.textContaining(S.liWrongSalonHint), findsOneWidget);
          // Not the generic failure, and nothing of the app.
          expect(find.text('APP-FAILED'), findsNothing);
          expect(find.textContaining('APP-'), findsNothing);
          expect(opened, isNull);
          expect(dbFile.readAsBytesSync(), before);

          // A wrong license is refused with its own words, the file stays.
          await _type(tester, 'li-paste', 'not a license');
          await tester.tap(_key('li-use'));
          await tester.pump();
          await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
          await settleApp(tester);
          expect(find.text(S.liBroken), findsOneWidget);
          expect(dbFile.readAsBytesSync(), before);

          // The right license (salon A) goes through the same check and opens.
          final right = await licenseText(tenant: 'salon-A');
          chosen = right;
          await tester.tap(_key('li-pick'));
          await tester.pump();
          await pumpUntilFound(tester, find.textContaining('APP-'));
          await settleApp(tester);
          expect(find.text('APP-OPENED salon-A'), findsOneWidget);
          expect(_key('license-screen'), findsNothing);
          expect(licenseFile().readAsStringSync(), right);
          await tester.runAsync(() async {
            expect(await readSetting(opened!, 'salonName'), 'صالون أ');
          });
        } finally {
          await tester.runAsync(() async => opened?.close());
        }
      },
    );

    testWidgets('a file that cannot be read says so and the screen stays', (
      tester,
    ) async {
      await pumpGate(
        tester,
        pick: () async => throw const FileSystemException(),
      );
      await tester.tap(_key('li-pick'));
      await tester.pump();
      await settleApp(tester);
      expect(find.text(S.liReadFailed), findsOneWidget);
      expect(_key('license-screen'), findsOneWidget);
    });

    testWidgets('the buttons show the keyboard focus ring', (tester) async {
      await pumpGate(tester);
      final t = SignTheme.of('signboard');
      Finder ring() => find.descendant(
        of: find.byType(SignButton),
        matching: find.byWidgetPredicate((w) {
          if (w is! Container) return false;
          final d = w.decoration;
          if (d is! BoxDecoration || d.border is! Border) return false;
          final b = (d.border! as Border).top;
          return b.color == t.tag && b.width == 3;
        }),
      );
      expect(ring(), findsNothing);
      var found = false;
      for (var i = 0; i < 6 && !found; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        found = ring().evaluate().isNotEmpty;
      }
      expect(found, isTrue);
    });

    for (final theme in SignTheme.names) {
      testWidgets('the license screen fits at 1440x900 in $theme', (
        tester,
      ) async {
        await pumpGate(tester, theme: theme, size: const Size(1440, 900));
        await tester.enterText(_input('li-paste'), 'x' * 300);
        await tester.tap(_key('li-use'));
        await tester.pump();
        await settleApp(tester);
        expect(find.text(S.liBroken), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('licensed edition', () {
    License lic(String edition) => License(
      tenantId: 'tenant-77',
      salonName: 'x',
      edition: edition,
      machineId: _pc,
      issued: DateTime.utc(2026, 12, 4),
    );

    test(
      'the license edition wins over the saved setting, on read and on save',
      () async {
        final db = AppDb.memory();
        addTearDown(db.close);
        await writeSetting(db, 'edition', 'offline');
        final c = ProviderContainer(
          overrides: [
            dbProvider.overrideWithValue(db),
            licenseProvider.overrideWithValue(lic('online')),
          ],
        );
        addTearDown(c.dispose);
        expect((await c.read(settingsProvider.future)).edition, 'online');

        // Even a setting someone edited cannot change what the app reports.
        final s = await c.read(settingsProvider.future);
        s.edition = 'offline';
        await saveSettings(c, s);
        expect((await SettingsRepo(db).load()).edition, 'online');
        expect((await c.read(settingsProvider.future)).edition, 'online');

        // An offline license under an online setting.
        await writeSetting(db, 'edition', 'online');
        final off = ProviderContainer(
          overrides: [
            dbProvider.overrideWithValue(db),
            licenseProvider.overrideWithValue(lic('offline')),
          ],
        );
        addTearDown(off.dispose);
        expect((await off.read(settingsProvider.future)).edition, 'offline');
        await pinEdition(db, 'offline');
        expect((await SettingsRepo(db).load()).edition, 'offline');
      },
    );

    test(
      'the backup folder and the edition round trip through the settings',
      () async {
        final db = AppDb.memory();
        addTearDown(db.close);
        expect((await SettingsRepo(db).load()).backupFolder, '');
        final s = await SettingsRepo(db).load();
        s.backupFolder = r'D:\نسخ';
        await SettingsRepo(db).save(s);
        expect((await SettingsRepo(db).load()).backupFolder, r'D:\نسخ');
      },
    );
  });

  group('setup', () {
    late Directory backup;
    setUp(() => backup = Directory.systemTemp.createTempSync('salon_backup'));
    tearDown(() => backup.deleteSync(recursive: true));

    testWidgets(
      'setup lists the 8 default services all off, asks the price of each one turned on, and saves name, logo, theme, hours, staff, services, prices, printer, password and backup folder, then opens الحجوزات',
      (tester) async {
        final e = await _start(
          tester,
          folder: () => backup.path,
          license: License(
            tenantId: 'test',
            salonName: 'اسم من الترخيص',
            edition: 'offline',
            machineId: _pc,
            issued: DateTime.utc(2026, 12, 4),
          ),
        );
        // First run: setup, not the shell.
        expect(_key('setup-flow'), findsOneWidget);
        expect(find.byType(AppShell), findsNothing);
        expect(_key('setup-step-name'), findsOneWidget);

        // 1. Name and logo. The licensed salon name is the first suggestion.
        expect(
          tester.widget<TextField>(_input('su-name')).controller!.text,
          'اسم من الترخيص',
        );
        await _type(tester, 'su-name', '   ');
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.seNeedName), findsOneWidget);
        expect(_key('setup-step-name'), findsOneWidget);
        expect(await _marker(tester, e.db), isNull);
        await _type(tester, 'su-name', 'صالون الأمل');
        await _tap(tester, _key('su-logo-pick'));
        expect(_key('su-logo-preview'), findsOneWidget);
        await _tap(tester, _key('setup-next'));
        var s = await _settings(tester, e.db);
        expect(s.name, 'صالون الأمل');
        expect(s.logo, _png);
        expect(await _marker(tester, e.db), 'theme');

        // 2. Theme.
        expect(_key('setup-step-theme'), findsOneWidget);
        await _tap(tester, _key('su-theme-night'));
        expect((await _settings(tester, e.db)).theme, 'night');
        await _tap(tester, _key('setup-next'));
        expect(await _marker(tester, e.db), 'hours');

        // 3. Hours and places.
        expect(_key('setup-step-hours'), findsOneWidget);
        await _type(tester, 'su-open', '99');
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.seBadHours), findsOneWidget);
        await _type(tester, 'su-open', '12:00');
        await _type(tester, 'su-close', '7:00');
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.seHoursTooLate('6:00')), findsOneWidget);
        await _type(tester, 'su-close', '23:00');
        await _type(tester, 'su-length', '60');
        await _type(tester, 'su-capacity', '2');
        await _tap(tester, _key('setup-next'));
        s = await _settings(tester, e.db);
        expect(
          [s.openMinute, s.closeMinute, s.windowLength, s.capacity],
          [720, 1380, 60, 2],
        );

        // 4. Staff: at least one barber.
        expect(_key('setup-step-staff'), findsOneWidget);
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.suNeedBarber), findsOneWidget);
        expect(_key('setup-step-staff'), findsOneWidget);
        await _tap(tester, _key('su-add-barber'));
        await _type(tester, 'sf-name', 'أحمد');
        await _tap(tester, _key('sf-save'));
        await _flushToast(tester);
        await _tap(tester, _key('su-add-worker'));
        await _type(tester, 'sf-name', 'منى');
        await _type(tester, 'sf-salary', '3000');
        await _tap(tester, _key('sf-save'));
        await _flushToast(tester);
        expect(find.text('أحمد'), findsOneWidget);
        expect(find.text('منى'), findsOneWidget);
        await _tap(tester, _key('setup-next'));
        final staff = (await tester.runAsync(
          () => e.db.select(e.db.staff).get(),
        ))!;
        expect(staff.map((r) => '${r.kind}:${r.name}').toSet(), {
          'barber:أحمد',
          'worker:منى',
        });
        final repo = StaffRepo(e.db, e.clock);
        final rules = (await tester.runAsync(
          () async => {
            for (final r in staff)
              r.name: await repo.ruleOn(r.id, '2026-12-04'),
          },
        ))!;
        expect((rules['أحمد']! as PercentRule).pct, 40);
        expect((rules['منى']! as SalaryRule).salary, 300000);

        // 5. Services: the 8 defaults, all off and without a price.
        expect(_key('setup-step-services'), findsOneWidget);
        var list = await _services(tester, e);
        expect(list.map((x) => x.name).toList(), S.defaultServices);
        expect(list, hasLength(8));
        expect(list.every((x) => !x.showInApp && x.price == null), isTrue);
        expect(find.text(S.svNoPrice), findsNWidgets(8));
        for (final name in S.defaultServices) {
          expect(find.text(name), findsOneWidget);
        }
        // None on: refused.
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.suNeedService), findsOneWidget);
        expect(_key('setup-step-services'), findsOneWidget);
        // Turn the first on: its price is asked; a bad price is refused.
        final first = list[0], second = list[1], third = list[2];
        await _tap(tester, _key('sv-app-${first.id}'));
        expect(_key('price-dialog'), findsOneWidget);
        await _type(tester, 'price-field', 'abc');
        await _tap(tester, _key('price-save'));
        expect(find.text(S.svBadPrice), findsOneWidget);
        await _type(tester, 'price-field', '80');
        await _tap(tester, _key('price-save'));
        // The second: cancelled, so it stays off and without a price.
        await _tap(tester, _key('sv-app-${second.id}'));
        expect(_key('price-dialog'), findsOneWidget);
        await _tap(tester, _key('price-cancel'));
        // The third: 45.50.
        await _tap(tester, _key('sv-app-${third.id}'));
        await _type(tester, 'price-field', '45.5');
        await _tap(tester, _key('price-save'));
        // An own service, then turned on (it already has its price).
        await _tap(tester, _key('sv-new'));
        await _type(tester, 'svd-name', 'حلاقة أطفال');
        await _type(tester, 'svd-price', '50');
        await _tap(tester, _key('svd-save'));
        list = await _services(tester, e);
        expect(list, hasLength(9));
        final own = list.last;
        expect(own.name, 'حلاقة أطفال');
        expect(own.price, 5000);
        expect(own.showInApp, isFalse);
        await _tap(tester, _key('sv-app-${own.id}'));
        list = await _services(tester, e);
        final byId = {for (final x in list) x.id: x};
        expect(
          [byId[first.id]!.showInApp, byId[first.id]!.price],
          [true, 8000],
        );
        expect(
          [byId[second.id]!.showInApp, byId[second.id]!.price],
          [false, null],
        );
        expect(
          [byId[third.id]!.showInApp, byId[third.id]!.price],
          [true, 4550],
        );
        expect([byId[own.id]!.showInApp, byId[own.id]!.price], [true, 5000]);
        // No bot switch: setup asks nothing about the bot.
        expect(find.text(S.svShowBot), findsNothing);
        await _tap(tester, _key('setup-next'));
        expect(await _marker(tester, e.db), 'printer');

        // 6. Printer.
        expect(_key('setup-step-printer'), findsOneWidget);
        await _tap(tester, _key('su-printer'));
        await _tap(tester, find.text('P1').last);
        await _tap(tester, _key('setup-next'));
        expect((await _settings(tester, e.db)).printer, 'P1');

        // 7. Admin password, typed twice.
        expect(_key('setup-step-password'), findsOneWidget);
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.pwShort), findsOneWidget);
        await _type(tester, 'su-pw-new', 'abc');
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.pwShort), findsOneWidget);
        await _type(tester, 'su-pw-new', 'abcd');
        await _type(tester, 'su-pw-confirm', 'abce');
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.pwMismatch), findsOneWidget);
        expect(_key('setup-step-password'), findsOneWidget);
        expect(
          await tester.runAsync(() => readSetting(e.db, 'adminHash')),
          isNull,
        );
        await _type(tester, 'su-pw-confirm', 'abcd');
        await _tap(tester, _key('setup-next'));
        expect(_key('setup-step-code'), findsOneWidget);
        expect(
          await tester.runAsync(() => e.lock.unlock('abcd', action: 'check')),
          isA<Unlocked>(),
        );

        // 8. The recovery code: made, shown, and kept only by "I saved it".
        expect(e.backup.enabled, 1);
        expect(_key('su-code'), findsOneWidget);
        expect(find.text(S.suCodeSaved), findsOneWidget);
        expect(await _marker(tester, e.db), 'code');
        await _tap(tester, _key('setup-next'));
        expect(_key('setup-step-backup'), findsOneWidget);
        expect(await _marker(tester, e.db), 'backup');
        expect(
          await tester.runAsync(
            () => readSetting(e.db, recoverySavedSettingKey),
          ),
          '1',
        );

        // 9. Backup folder: an empty or missing one is refused.
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.suNeedFolder), findsOneWidget);
        await _type(
          tester,
          'su-folder',
          '${backup.path}${Platform.pathSeparator}none',
        );
        await _tap(tester, _key('setup-next'));
        expect(find.text(S.suBadFolder), findsOneWidget);
        expect(await _marker(tester, e.db), 'backup');
        expect(find.byType(AppShell), findsNothing);
        // The picker fills the box.
        await _tap(tester, _key('su-folder-pick'));
        expect(
          tester.widget<TextField>(_input('su-folder')).controller!.text,
          backup.path,
        );
        expect(find.text(S.done), findsWidgets);
        await _tap(tester, _key('setup-next'));
        await _flushToast(tester);

        // Done: the shell opens on الحجوزات, and everything is in the repos.
        expect(await _marker(tester, e.db), setupDoneValue);
        expect(_key('setup-flow'), findsNothing);
        expect(find.byType(AppShell), findsOneWidget);
        expect(find.text(S.tabBookings), findsWidgets);
        expect(find.text('صالون الأمل'), findsWidgets);
        s = await _settings(tester, e.db);
        expect(s.name, 'صالون الأمل');
        expect(s.logo, _png);
        expect(s.theme, 'night');
        expect(s.printer, 'P1');
        expect(s.backupFolder, backup.path);
        expect(s.openMinute, 720);
        expect(s.edition, 'offline');
      },
    );

    testWidgets(
      'the backup folder may not be in AppData or in the data folder: each '
      'is refused with a message and nothing is saved, any case or slash',
      (tester) async {
        final database = AppDb.memory();
        addTearDown(() => tester.runAsync(database.close));
        await tester.runAsync(() => writeSetupStep(database, SetupStep.backup));
        final e = await _start(tester, db: database);
        expect(_key('setup-step-backup'), findsOneWidget);
        final refused = [
          ..._fakeRoots,
          r'C:\Users\fake\AppData\Local\Backups',
          r'c:\users\FAKE\appdata\roaming\x\y',
          'C:/Users/fake/Maqas/',
          r'C:\Users\fake\Maqas\..\Maqas\nsx',
        ];
        for (final path in refused) {
          await _type(tester, 'su-folder', path);
          await _tap(tester, _key('setup-next'));
          expect(find.text(S.suFolderInsideApp), findsOneWidget, reason: path);
          expect(await _marker(tester, e.db), 'backup', reason: path);
          expect((await _settings(tester, e.db)).backupFolder, '');
        }
        // A folder elsewhere is fine.
        await _type(tester, 'su-folder', backup.path);
        await _tap(tester, _key('setup-next'));
        await _flushToast(tester);
        expect(find.text(S.suFolderInsideApp), findsNothing);
        expect((await _settings(tester, e.db)).backupFolder, backup.path);
      },
    );

    testWidgets(
      'closing the app in the middle of setup starts again at the same step',
      (tester) async {
        final e = await _start(tester);
        await _type(tester, 'su-name', 'صالون النور');
        await _tap(tester, _key('setup-next'));
        await _tap(tester, _key('su-theme-rose'));
        await _tap(tester, _key('setup-next'));
        await _type(tester, 'su-open', '11:30');
        await _type(tester, 'su-capacity', '4');
        await _tap(tester, _key('setup-next'));
        await _tap(tester, _key('su-add-barber'));
        await _type(tester, 'sf-name', 'سيد');
        await _tap(tester, _key('sf-save'));
        await _flushToast(tester);
        expect(_key('setup-step-staff'), findsOneWidget);
        expect(await _marker(tester, e.db), 'staff');

        // Close the app: nothing in memory is kept.
        await _close(tester);
        final again = await _start(tester, db: e.db);
        expect(_key('setup-flow'), findsOneWidget);
        expect(_key('setup-step-staff'), findsOneWidget);
        expect(find.text('سيد'), findsOneWidget);
        expect(find.byType(AppShell), findsNothing);
        // The theme chosen earlier is already in use.
        expect((await _settings(tester, again.db)).theme, 'rose');

        // Earlier answers are kept when going back.
        await _tap(tester, _key('setup-back'));
        expect(_key('setup-step-hours'), findsOneWidget);
        expect(
          tester.widget<TextField>(_input('su-open')).controller!.text,
          '11:30',
        );
        expect(
          tester.widget<TextField>(_input('su-capacity')).controller!.text,
          '4',
        );
        await _tap(tester, _key('setup-back'));
        await _tap(tester, _key('setup-back'));
        expect(
          tester.widget<TextField>(_input('su-name')).controller!.text,
          'صالون النور',
        );
        expect(await _marker(tester, again.db), 'name');
        // And a second restart returns to the step it was left on.
        await _close(tester);
        await _start(tester, db: e.db);
        expect(_key('setup-step-name'), findsOneWidget);
      },
    );

    group('the recovery code step', () {
      String? copied;

      /// Starts the app on the code step of a fresh database.
      Future<_Env> atCodeStep(
        WidgetTester tester, {
        AppDb? db,
        FakeBackupService? backup,
      }) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            } else if (call.method == 'Clipboard.getData') {
              return copied == null ? null : <String, dynamic>{'text': copied};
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
        copied = null;
        final database = db ?? AppDb.memory();
        if (db == null) addTearDown(() => tester.runAsync(database.close));
        await tester.runAsync(() => writeSetupStep(database, SetupStep.code));
        return _start(tester, db: database, backup: backup);
      }

      String shown(WidgetTester tester) =>
          tester.widget<SelectableText>(_key('su-code')).data!;

      testWidgets('shows a new code large, with copy and print, and only '
          '"I saved it" goes on', (tester) async {
        final e = await atCodeStep(tester);
        expect(_key('setup-step-code'), findsOneWidget);
        expect(find.text(S.suCodeHint), findsOneWidget);
        expect(e.backup.enabled, 1);
        // The code on screen is the one the key was made from.
        final code = e.backup.enabledWith!;
        expect(shown(tester).replaceAll('-', ''), code);
        expect(code.length, 20);
        // Large.
        expect(
          tester.widget<SelectableText>(_key('su-code')).style!.fontSize,
          greaterThanOrEqualTo(40),
        );
        // Nothing is marked yet: closing now would make a new code.
        expect(
          await tester.runAsync(
            () => readSetting(e.db, recoverySavedSettingKey),
          ),
          isNull,
        );
        expect(find.text(S.suCodeSaved), findsOneWidget);

        // Copy.
        await _tap(tester, _key('su-code-copy'));
        expect(copied, shown(tester));
        expect(find.text(S.copied), findsOneWidget);

        // Print: a slip with the code on the receipt printer.
        await _tap(tester, _key('su-code-print'));
        expect(e.printer.calls, 1);
        expect(e.slips, hasLength(1));
        expect(e.slips.single.title, S.bkSlipTitle);
        expect(
          e.slips.single.lines.map((l) => l.value).join('-'),
          shown(tester),
        );
        expect(find.text(S.suCodePrinted), findsOneWidget);

        // A printer that fails says so, and the code stays on screen.
        e.printer.result = PrintResult.failed;
        await _tap(tester, _key('su-code-print'));
        expect(find.text(S.suCodePrintFailed), findsOneWidget);
        expect(_key('su-code'), findsOneWidget);
        expect(_key('setup-step-code'), findsOneWidget);

        // The press that says it was saved is the way on.
        await _tap(tester, _key('setup-next'));
        expect(_key('setup-step-backup'), findsOneWidget);
        expect(await _marker(tester, e.db), 'backup');
        expect(
          await tester.runAsync(
            () => readSetting(e.db, recoverySavedSettingKey),
          ),
          '1',
        );
        expect(e.backup.enabled, 1);
      });

      testWidgets('"I saved it" takes the code off the clipboard, but leaves '
          'something else there alone', (tester) async {
        final e = await atCodeStep(tester);
        await _tap(tester, _key('su-code-copy'));
        expect(copied, shown(tester));
        await _tap(tester, _key('setup-next'));
        expect(_key('setup-step-backup'), findsOneWidget);
        expect(copied, '');

        // Something else on the clipboard is not touched.
        await _tap(tester, _key('setup-back'));
        expect(e.backup.enabled, 1);
        copied = 'something the person copied later';
        await _tap(tester, _key('setup-next'));
        expect(copied, 'something the person copied later');
      });

      testWidgets('the code is not kept in any setting', (tester) async {
        final e = await atCodeStep(tester);
        final code = e.backup.enabledWith!;
        await _tap(tester, _key('setup-next'));
        final rows = await tester.runAsync(
          () => e.db.select(e.db.settings).get(),
        );
        for (final r in rows!) {
          expect(r.key.contains(code), isFalse);
          expect(r.value.contains(code), isFalse);
          expect(r.value.replaceAll('-', '').contains(code), isFalse);
        }
      });

      testWidgets('going back and forward after "I saved it" shows only a '
          'note, no new code', (tester) async {
        final e = await atCodeStep(tester);
        await _tap(tester, _key('setup-next'));
        expect(_key('setup-step-backup'), findsOneWidget);
        await _tap(tester, _key('setup-back'));
        expect(_key('setup-step-code'), findsOneWidget);
        expect(_key('su-code'), findsNothing);
        expect(_key('su-code-copy'), findsNothing);
        expect(_key('su-code-print'), findsNothing);
        expect(find.text(S.suCodeShown), findsOneWidget);
        expect(e.backup.enabled, 1);
        expect(e.backup.made, 1);
        // The way on needs no new press of "I saved it".
        expect(find.text(S.suCodeSaved), findsNothing);
        await _tap(tester, _key('setup-next'));
        expect(_key('setup-step-backup'), findsOneWidget);
        expect(e.backup.enabled, 1);
        expect(e.printer.calls, 0);
      });

      testWidgets('closing the app on the step before "I saved it" makes a '
          'NEW code on the next start', (tester) async {
        final backup = FakeBackupService();
        final e = await atCodeStep(tester, backup: backup);
        final first = shown(tester);
        expect(backup.enabled, 1);
        await _close(tester);
        await _start(tester, db: e.db, backup: backup);
        expect(_key('setup-step-code'), findsOneWidget);
        expect(backup.enabled, 2);
        expect(shown(tester), isNot(first));
        expect(shown(tester).replaceAll('-', ''), backup.enabledWith);
      });

      testWidgets('a code that cannot be prepared says so and does not go on', (
        tester,
      ) async {
        final backup = FakeBackupService()..enableError = StateError('x');
        final e = await atCodeStep(tester, backup: backup);
        expect(find.text(S.suCodeFailed), findsOneWidget);
        expect(_key('su-code'), findsNothing);
        expect(tester.widget<SignButton>(_key('setup-next')).onPressed, isNull);
        expect(await _marker(tester, e.db), 'code');
      });
    });

    testWidgets(
      'a database marked done but without an admin password never opens the shell',
      (tester) async {
        final db = AppDb.memory();
        addTearDown(() => tester.runAsync(db.close));
        await tester.runAsync(() => markSetupDone(db));
        await _start(tester, db: db);
        expect(find.byType(AppShell), findsNothing);
        expect(_key('setup-step-password'), findsOneWidget);
      },
    );

    testWidgets('a salon that finished setup opens the shell at once', (
      tester,
    ) async {
      await pumpApp(tester);
      expect(find.byType(AppShell), findsOneWidget);
      expect(_key('setup-flow'), findsNothing);
    });

    for (final theme in SignTheme.names) {
      testWidgets('every setup step fits at 1440x900 in $theme', (
        tester,
      ) async {
        final db = AppDb.memory();
        addTearDown(() => tester.runAsync(db.close));
        await tester.runAsync(() async {
          final s = await SettingsRepo(db).load();
          s.theme = theme;
          await SettingsRepo(db).save(s);
          await StaffRepo(db, _clock()).add(
            kind: 'barber',
            name: 'أحمد عبد الرحمن',
            role: 'حلاق',
            workHours: '',
            weeklyOff: 5,
            rule: PercentRule(40),
          );
        });
        for (final step in SetupStep.values) {
          await tester.runAsync(() => writeSetupStep(db, step));
          await _start(
            tester,
            db: db,
            size: const Size(1440, 900),
            folder: () => backup.path,
          );
          expect(
            _key('setup-step-${step.name}'),
            findsOneWidget,
            reason: '$theme $step',
          );
          expect(tester.takeException(), isNull, reason: '$theme $step');
          // The longest messages of the step must fit too.
          await _tap(tester, _key('setup-next'));
          expect(tester.takeException(), isNull, reason: '$theme $step');
          await _close(tester);
        }
      });
    }

    testWidgets('the setup buttons show the keyboard focus ring', (
      tester,
    ) async {
      await _start(tester);
      final t = SignTheme.of('signboard');
      Finder ring() => find.descendant(
        of: find.byType(SignButton),
        matching: find.byWidgetPredicate((w) {
          if (w is! Container) return false;
          final d = w.decoration;
          if (d is! BoxDecoration || d.border is! Border) return false;
          final b = (d.border! as Border).top;
          return b.color == t.tag && b.width == 3;
        }),
      );
      var found = false;
      for (var i = 0; i < 8 && !found; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        found = ring().evaluate().isNotEmpty;
      }
      expect(found, isTrue);
    });
  });

  group('forgotten password', () {
    final overridesFor = <Override>[];

    Future<AppHarness> openReset(
      WidgetTester tester, {
      String theme = 'signboard',
      Size size = const Size(1366, 768),
    }) async {
      overridesFor
        ..clear()
        ..addAll([
          machineIdProvider.overrideWithValue(_pc),
          licensePublicKeyProvider.overrideWithValue(pub),
        ]);
      final h = await pumpApp(
        tester,
        theme: theme,
        size: size,
        overrides: overridesFor,
      );
      await tester.tap(find.text(S.tabCuts));
      await pumpUntilFound(tester, _key('admin-dialog'));
      await settleApp(tester);
      await tester.tap(_key('admin-forgot'));
      await pumpUntilFound(tester, _key('reset-dialog'));
      await settleApp(tester);
      return h;
    }

    String shown(WidgetTester tester) =>
        tester.widget<SelectableText>(_key('rs-challenge')).data!;

    Future<String> codeFor(
      WidgetTester tester,
      String challenge, {
      String pc = _pc,
    }) async => (await tester.runAsync(
      () async => encodeResetCode(
        await signBytes(resetBytes(challenge: challenge, machineId: pc), pair),
      ),
    ))!;

    testWidgets(
      'a wrong code is refused, a good one sets a new password once, an old challenge fails',
      (tester) async {
        final h = await openReset(tester);
        final first = shown(tester);
        expect(first, matches(RegExp(r'^([0-9a-f]{4}-){7}[0-9a-f]{4}$')));
        expect(find.text(S.rsTitle), findsOneWidget);
        // The hint tells the owner to keep this box open until the code comes.
        expect(
          find.textContaining('خلي الشاشة دي مفتوحة لحد ما الكود يوصل'),
          findsOneWidget,
        );

        Future<void> submit(String code, String pw, [String? confirm]) async {
          await _type(tester, 'rs-code', code);
          await _type(tester, 'rs-new', pw);
          await _type(tester, 'rs-confirm', confirm ?? pw);
          await tester.tap(_key('rs-apply'));
          await tester.pump();
          await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
          await settleApp(tester);
        }

        // Checks first, before the code is looked at.
        await submit('abc', 'ab');
        expect(find.text(S.pwShort), findsOneWidget);
        await submit('abc', 'abcd1', 'abcd2');
        expect(find.text(S.pwMismatch), findsOneWidget);

        // A wrong code, and the code of another PC: the same plain refusal.
        await submit('abc', 'newpass1');
        expect(find.text(S.rsRefused), findsOneWidget);
        await submit(
          await codeFor(tester, first, pc: 'fedcba9876543210'),
          'newpass1',
        );
        expect(find.text(S.rsRefused), findsOneWidget);
        expect(_key('reset-dialog'), findsOneWidget);
        expect(
          await tester.runAsync(() => h.lock.unlock(testPassword, action: 'x')),
          isA<Unlocked>(),
        );

        // Closing and opening the reset again shows a new challenge: the code
        // for the first one is useless now.
        final oldCode = await codeFor(tester, first);
        await tester.tap(_key('rs-cancel'));
        await settleApp(tester);
        await tester.tap(_key('admin-forgot'));
        await pumpUntilFound(tester, _key('reset-dialog'));
        await settleApp(tester);
        final second = shown(tester);
        expect(second, isNot(first));
        await submit(oldCode, 'newpass1');
        expect(find.text(S.rsRefused), findsOneWidget);

        // The good code for the shown challenge.
        await submit(await codeFor(tester, second), 'newpass1');
        expect(_key('reset-dialog'), findsNothing);
        expect(_key('admin-dialog'), findsOneWidget);
        expect(find.text(S.pwChanged), findsOneWidget);
        // It opened nothing by itself.
        expect(h.lock.isOpen(AdminScope.cuts), isFalse);
        expect(
          await tester.runAsync(() => h.lock.unlock(testPassword, action: 'x')),
          isA<WrongPassword>(),
        );
        // The new password opens the screen.
        await tester.enterText(_key('admin-password'), 'newpass1');
        await tester.tap(_key('admin-submit'));
        await tester.pump();
        await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
        await settleApp(tester);
        expect(_key('admin-dialog'), findsNothing);
        expect(h.lock.isOpen(AdminScope.cuts), isTrue);

        // The log has the good try and the three refused ones.
        final rows = await tester.runAsync(
          () => (h.db.select(
            h.db.auditLog,
          )..where((a) => a.action.equals(S.actionResetPassword))).get(),
        );
        expect(rows!.where((r) => r.ok), hasLength(1));
        expect(rows.where((r) => !r.ok), hasLength(3));
      },
    );

    testWidgets('five wrong codes lock the reset and say how long', (
      tester,
    ) async {
      await openReset(tester);
      for (var i = 0; i < 5; i++) {
        await _type(tester, 'rs-code', 'wrong$i');
        await _type(tester, 'rs-new', 'newpass1');
        await _type(tester, 'rs-confirm', 'newpass1');
        await tester.tap(_key('rs-apply'));
        await tester.pump();
        await pumpUntilGone(tester, find.byType(CircularProgressIndicator));
        await settleApp(tester);
      }
      expect(find.text(S.adminLocked(10)), findsOneWidget);
      expect(find.text(S.rsRefused), findsNothing);
    });

    testWidgets(
      'the reset box shows the challenge to copy and does not close mid-save',
      (tester) async {
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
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
        await openReset(tester);
        await tester.tap(_key('rs-copy'));
        await tester.pump();
        expect(copied, shown(tester));
        // Escape closes it while nothing is being saved.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settleApp(tester);
        expect(_key('reset-dialog'), findsNothing);
        expect(_key('admin-dialog'), findsOneWidget);
      },
    );

    for (final theme in SignTheme.names) {
      testWidgets('the reset box fits at 1440x900 in $theme', (tester) async {
        await openReset(tester, theme: theme, size: const Size(1440, 900));
        await _type(tester, 'rs-code', 'x');
        await _type(tester, 'rs-new', 'newpass1');
        await _type(tester, 'rs-confirm', 'newpass2');
        await tester.tap(_key('rs-apply'));
        await tester.pump();
        await settleApp(tester);
        expect(find.text(S.pwMismatch), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
  group('start failures and shared hours', () {
    testWidgets(
      'a setup state that cannot be read shows the start-failed screen, not a blank window',
      (tester) async {
        await _start(
          tester,
          overrides: [
            setupStateProvider.overrideWith((ref) => throw StateError('boom')),
          ],
        );
        expect(find.text(S.startFailed), findsOneWidget);
        expect(find.text(S.startFailedHint), findsOneWidget);
        expect(find.textContaining('boom'), findsOneWidget);
        expect(find.byType(SetupFlow), findsNothing);
        expect(find.byType(AppShell), findsNothing);
      },
    );

    test('typedHours and windowCountOf keep the after-midnight rule', () {
      final day = typedHours('10:00', '22:00', '30', dayStart: 6 * 60)!;
      expect((day.open, day.close, day.length), (600, 1320, 30));
      expect(windowCountOf(day), 24);
      // Closing after midnight, and an hour before the day start counts late.
      final late = typedHours('18:00', '02:00', '60', dayStart: 6 * 60)!;
      expect((late.open, late.close), (1080, 1560));
      expect(windowCountOf(late), 8);
      final after = typedHours('01:00', '03:00', '60', dayStart: 6 * 60)!;
      expect((after.open, after.close), (1500, 1620));
      // Arabic digits are read; unreadable input gives nothing.
      expect(typedHours('١٠:٠٠', '٢٢:٠٠', '٣٠', dayStart: 6 * 60)?.length, 30);
      expect(typedHours('x', '22:00', '30', dayStart: 6 * 60), isNull);
      expect(typedHours('10:00', '22:00', 'x', dayStart: 6 * 60), isNull);
      expect(windowCountOf(null), 0);
    });
  });
}
