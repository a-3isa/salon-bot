import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_service.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/db/key_store.dart';
import 'package:salon_desk/strings.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/ui/settings/backup_panel.dart';
import 'package:salon_desk/ui/theme.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import '../db/helpers.dart';
import '../ui/helpers.dart' show settleApp;

/// Cheap on purpose: the real cost is tested once, in "the key is derived
/// with Argon2id".
const fastKdf = BackupKdf(memoryKiB: 64, iterations: 1, parallelism: 1);

const code = 'ABCDEFGHJKLMNPQRSTUV';
const otherCode = 'ABCDEFGHJKLMNPQRSTUW';

/// One PC: its own folder, key store, database and service.
class _Env {
  _Env._(
    this.root,
    this.app,
    this.backups,
    this.dbFile,
    this.keys,
    this.dbKey,
    this.clock,
    this.db,
    this.svc,
  );

  final Directory root, app, backups;
  final File dbFile;
  final MemoryKeyStore keys;
  final Uint8List dbKey;
  final FakeClock clock;
  AppDb db;
  final BackupService svc;
  var _n = 0;

  static Future<_Env> create({
    int keySeed = 1,
    String tenant = 'salon-1',
    DateTime? now,
    bool withCode = true,
    bool folder = true,
  }) async {
    final root = Directory.systemTemp.createTempSync('salon_bk_test');
    final app = Directory('${root.path}/app')..createSync();
    final backups = Directory('${root.path}/backups')..createSync();
    final keys = MemoryKeyStore();
    final dbKey = testKey(keySeed);
    await keys.write('db', dbKey);
    final dbFile = File('${app.path}/salon.db');
    final db = await AppDb.open(dbFile, dbKey, tenantId: tenant);
    final clock = FakeClock(now ?? DateTime.utc(2026, 12, 4, 10));
    final svc = BackupService(db: db, keys: keys, clock: clock, kdf: fastKdf);
    final e = _Env._(root, app, backups, dbFile, keys, dbKey, clock, db, svc);
    if (folder) {
      final s = await SettingsRepo(db).load();
      s.backupFolder = backups.path;
      s.name = 'صالون $keySeed';
      await SettingsRepo(db).save(s);
    }
    if (withCode) await svc.enableWithCode(code);
    return e;
  }

  Future<void> dispose() async {
    await svc.stop();
    try {
      await db.close();
    } catch (_) {}
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      fail('a file stayed locked after close()');
    }
  }

  late String barber, service;

  /// A barber, a priced service and [sales] paid sales.
  Future<void> seed({int sales = 2}) async {
    final staff = StaffRepo(db, clock);
    barber = await staff.add(
      kind: 'barber',
      name: 'أحمد',
      role: 'حلاق',
      workHours: '1-1',
      weeklyOff: 0,
      rule: PercentRule(40),
    );
    await CatalogRepo(db, clock).seedDefaults();
    final s = (await db.select(db.services).get()).first;
    service = s.id;
    await (db.update(db.services)..where((t) => t.id.equals(s.id))).write(
      const ServicesCompanion(price: Value(17000)),
    );
    for (var i = 0; i < sales; i++) {
      await pay('زبون $i');
    }
  }

  Future<PaidSale> pay(String name) =>
      SaleRepo(db, clock, StaffRepo(db, clock)).pay(
        requestId: 'req-${root.path.hashCode}-${_n++}',
        customerName: name,
        items: [
          CartItem(
            kind: 'service',
            refId: service,
            name: 'قص',
            price: 17000,
            staffId: barber,
          ),
        ],
        discount: 0,
        method: 'cash',
        given: 17000,
      );

  /// Every row of every table, settings written by the backup itself left
  /// out. Two databases with the same rows give equal maps.
  Future<Map<String, List<Map<String, Object?>>>> rows([AppDb? other]) async {
    final d = other ?? db;
    final out = <String, List<Map<String, Object?>>>{};
    for (final t in d.allTables) {
      final name = t.actualTableName;
      final r = await d.customSelect('SELECT * FROM "$name" ORDER BY 1').get();
      out[name] = [
        for (final row in r)
          if (name != 'settings' ||
              !(row.data['key'] as String).startsWith('adminBackup') &&
                  !(row.data['key'] as String).startsWith('adminApp'))
            Map<String, Object?>.of(row.data),
      ];
    }
    return out;
  }

  /// The backup files the app made in the backup folder (by name).
  List<File> files() =>
      backups
          .listSync()
          .whereType<File>()
          .where((f) => backupFileName.hasMatch(_name(f)))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  /// Names of everything in [d], sorted.
  List<String> names(Directory d) => d.listSync().map(_name).toList()..sort();

  Future<void> reopen() async {
    db = await AppDb.open(dbFile, dbKey, tenantId: db.tenantId);
  }
}

String _name(FileSystemEntity f) => f.uri.pathSegments
    .lastWhere((s) => s.isNotEmpty, orElse: () => '')
    .toString();

/// Opens the database inside backup [f] with [theCode], and returns the
/// counts of the tables that make a sale.
Future<Map<String, int>> _countsIn(File f, String theCode) async {
  final bytes = f.readAsBytesSync();
  final h = BackupHeader.parse(bytes);
  final key = await deriveBackupKey(theCode, h.salt, h.kdf);
  final tmp = Directory.systemTemp.createTempSync('salon_bk_open');
  try {
    final payload = File('${tmp.path}/p.db')
      ..writeAsBytesSync(bytes.sublist(BackupHeader.length));
    final c = raw.sqlite3.open(payload.path);
    try {
      AppDb.applyKey(c, key);
      int n(String t) =>
          c.select('SELECT count(*) AS c FROM "$t"').first['c'] as int;
      return {
        'sales': n('sales'),
        'sale_items': n('saleItems'),
        'payments': n('payments'),
        'cuts': n('cuts'),
        'receipts': n('receipts'),
      };
    } finally {
      c.close();
    }
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

Future<Map<String, int>> _counts(AppDb db) async {
  Future<int> n(String t) async =>
      (await db.customSelect('SELECT count(*) AS c FROM "$t"').getSingle())
          .read<int>('c');
  return {
    'sales': await n('sales'),
    'sale_items': await n('saleItems'),
    'payments': await n('payments'),
    'cuts': await n('cuts'),
    'receipts': await n('receipts'),
  };
}

/// Rebuilds [f] with a header changed by [change] and the same payload.
void _rewriteHeader(File f, BackupHeader Function(BackupHeader) change) {
  final bytes = f.readAsBytesSync();
  final h = change(BackupHeader.parse(bytes));
  f.writeAsBytesSync([...h.encode(), ...bytes.sublist(BackupHeader.length)]);
}

/// A file the rotation counts as made by the app: a valid header, a fake
/// payload.
File _fakeBackup(Directory dir, String name, int atSeconds) {
  final payload = Uint8List.fromList(List.filled(40, 7));
  final f = File('${dir.path}/$name');
  final h = BackupHeader(
    schema: appSchemaVersion,
    kdf: fastKdf,
    salt: Uint8List(16),
    createdAtSeconds: atSeconds,
    payloadLength: payload.length,
    payloadSha256: sha256Of(payload),
  );
  f.writeAsBytesSync([...h.encode(), ...payload]);
  return f;
}

void main() {
  // Two PCs in one test are two AppDb objects on purpose.
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  _restoreWithoutDatabaseTests();

  group('recovery code', () {
    test('has 20 characters with no 0, O, 1 or I, and two codes differ', () {
      final seen = <String>{};
      for (var i = 0; i < 300; i++) {
        final c = BackupService.generateRecoveryCode();
        expect(c.length, 20);
        expect(RegExp(r'^[A-Z2-9]{20}$').hasMatch(c), isTrue, reason: c);
        for (final bad in ['0', 'O', '1', 'I']) {
          expect(c.contains(bad), isFalse, reason: c);
        }
        seen.add(c);
      }
      expect(seen.length, 300);
      expect(recoveryAlphabet.length, 32);
      expect(recoveryAlphabet.split('').toSet().length, 32);
    });

    test('newRecoveryCode of a service makes such a code', () async {
      final e = await _Env.create(withCode: false);
      addTearDown(e.dispose);
      final c = e.svc.newRecoveryCode();
      expect(normalizeRecoveryCode(c), c);
      expect(normalizeRecoveryCode('abcde-fghjk lmnpq-rstuv'), code);
      expect(normalizeRecoveryCode('ABCDEFGHJKLMNPQRST0V'), isNull);
      expect(normalizeRecoveryCode('ABC'), isNull);
    });

    test('every symbol is equally likely (no modulo bias)', () {
      final counts = <String, int>{};
      for (var i = 0; i < 2000; i++) {
        for (final ch in BackupService.generateRecoveryCode().split('')) {
          counts[ch] = (counts[ch] ?? 0) + 1;
        }
      }
      expect(counts.length, 32);
      // 40000 symbols: 1250 each, spread about 35. 300 is far outside luck.
      for (final e in counts.entries) {
        expect(e.value, inInclusiveRange(950, 1550), reason: e.key);
      }
    });

    test('the key is derived with Argon2id at 19456 KiB, 2 rounds, 1 lane', () {
      expect(BackupKdf.production.memoryKiB, 19456);
      expect(BackupKdf.production.iterations, 2);
      expect(BackupKdf.production.parallelism, 1);
    });

    test('the app version in the code is the one in pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final m = RegExp(
        r'^version:\s*(\S+)',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(appVersion, m!.group(1));
    });
  });

  group('header', () {
    test('survives a round trip and refuses damage', () {
      final payload = Uint8List.fromList([1, 2, 3]);
      final h = BackupHeader(
        schema: 1,
        kdf: BackupKdf.production,
        salt: Uint8List.fromList(List.generate(16, (i) => i)),
        createdAtSeconds: 1800000000,
        payloadLength: 3,
        payloadSha256: sha256Of(payload),
      );
      final bytes = h.encode();
      expect(bytes.length, BackupHeader.length);
      final back = BackupHeader.parse(bytes);
      expect(back.schema, 1);
      expect(back.salt, h.salt);
      expect(back.kdf.memoryKiB, 19456);
      expect(back.createdAtSeconds, 1800000000);
      expect(back.payloadLength, 3);
      expect(back.payloadSha256, h.payloadSha256);

      for (var i = 0; i < bytes.length; i++) {
        final bad = Uint8List.fromList(bytes)..[i] ^= 0x01;
        expect(
          () => BackupHeader.parse(bad),
          throwsA(isA<BackupFormatError>()),
          reason: 'byte $i',
        );
      }
      expect(
        () => BackupHeader.parse(bytes.sublist(0, bytes.length - 1)),
        throwsA(isA<BackupFormatError>()),
      );
    });

    test('a key setting that would eat the memory is refused', () {
      final h = BackupHeader(
        schema: 1,
        kdf: const BackupKdf(memoryKiB: 4000000, iterations: 2, parallelism: 1),
        salt: Uint8List(16),
        createdAtSeconds: 1,
        payloadLength: 0,
        payloadSha256: sha256Of(Uint8List(0)),
      );
      expect(
        () => BackupHeader.parse(h.encode()),
        throwsA(isA<BackupFormatError>()),
      );
    });
  });

  group('backup', () {
    test('makes a checked salon-DATE-TIME.sbk, with no temp files left and '
        'no secret in the header', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed();
      expect(e.svc.lastGood, isNull);

      final r = await e.svc.backupNow();
      expect(r.outcome, BackupOutcome.ok);
      final f = r.file!;
      expect(backupFileName.hasMatch(_name(f)), isTrue, reason: _name(f));
      expect(e.files().map(_name), [_name(f)]);
      expect(e.names(e.backups), [_name(f)]);
      // The working folder is empty again.
      final work = Directory('${e.app.path}/backup-work');
      expect(!work.existsSync() || work.listSync().isEmpty, isTrue);

      final bytes = f.readAsBytesSync();
      final h = BackupHeader.parse(bytes);
      expect(h.schema, appSchemaVersion);
      expect(h.payloadLength, bytes.length - BackupHeader.length);
      // The header holds the salt, never a key: the stored entry (salt and
      // the derived part) is the only place both are, and it is not here.
      final entry = await e.keys.readOrCreate('backup', mayCreate: false);
      expect(containsBytes(bytes, entry.sublist(16)), isFalse);
      expect(containsBytes(bytes, e.dbKey), isFalse);
      expect(containsBytes(bytes, utf8Of(code)), isFalse);
      expect(
        containsBytes(bytes.sublist(0, BackupHeader.length), h.salt),
        isTrue,
      );
      // Nothing readable: no SQLite header, no customer name.
      expect(containsBytes(bytes, utf8Of('SQLite format 3')), isFalse);
      expect(containsBytes(bytes, utf8Of('زبون')), isFalse);

      // lastGood is the clock's now, and it survives a restart.
      expect(e.svc.lastGood, e.clock.nowUtc());
      final again = BackupService(
        db: e.db,
        keys: e.keys,
        clock: e.clock,
        kdf: fastKdf,
      );
      expect(again.lastGood, isNull);
      await again.refresh();
      expect(again.lastGood, e.clock.nowUtc());
      expect(await readSetting(e.db, 'adminBackupLastGood'), isNotNull);
    });

    test('the file cannot be opened without the code', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed();
      final r = await e.svc.backupNow();
      final bytes = r.file!.readAsBytesSync();
      final h = BackupHeader.parse(bytes);
      final tmp = Directory.systemTemp.createTempSync('salon_bk_nokey');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final payload = File('${tmp.path}/p.db')
        ..writeAsBytesSync(bytes.sublist(BackupHeader.length));

      bool opens(Uint8List key) {
        final c = raw.sqlite3.open(payload.path);
        try {
          AppDb.applyKey(c, key);
          c.select('SELECT count(*) FROM sqlite_master');
          return true;
        } on raw.SqliteException {
          return false;
        } finally {
          c.close();
        }
      }

      expect(opens(e.dbKey), isFalse, reason: 'the PC database key');
      expect(
        opens(await deriveBackupKey(otherCode, h.salt, h.kdf)),
        isFalse,
        reason: 'a wrong code',
      );
      expect(
        opens(await deriveBackupKey(code.toLowerCase(), h.salt, h.kdf)),
        isFalse,
        reason: 'the code in lower case is another password',
      );
      expect(opens(await deriveBackupKey(code, h.salt, h.kdf)), isTrue);
    });

    test('a backup made during a sale holds either all of that sale or none '
        'of it', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed();
      final before = await _counts(e.db);
      expect(before['sales'], 2);

      // A sale whose rows are written but not committed yet.
      final written = Completer<void>();
      final gate = Completer<void>();
      final inFlight = e.db.transaction(() async {
        await e.pay('زبون في النص');
        written.complete();
        await gate.future;
      });
      await written.future;
      // The sale is released right after the snapshot was taken.
      e.svc.debugStep = (step) {
        if (step == 'snapshotted' && !gate.isCompleted) gate.complete();
      };
      final first = await e.svc.backupNow();
      await inFlight;
      expect(first.outcome, BackupOutcome.ok);
      expect(await _countsIn(first.file!, code), before);

      // The next backup has the whole sale.
      e.svc.debugStep = null;
      e.clock.now = e.clock.now.add(const Duration(minutes: 1));
      final second = await e.svc.backupNow();
      final after = await _counts(e.db);
      expect(after['sales'], 3);
      expect(await _countsIn(second.file!, code), after);
      for (final k in after.keys) {
        expect(after[k], greaterThan(before[k]!), reason: k);
      }
    });

    test('a missing, read-only or full folder, and every failing step, give '
        'a result and leave no temp file and the last good date', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed();
      final good = await e.svc.backupNow();
      expect(good.ok, isTrue);
      final goodAt = e.svc.lastGood;
      final goodNames = e.names(e.backups);

      // No folder chosen / folder gone.
      var s = await SettingsRepo(e.db).load();
      s.backupFolder = '';
      await SettingsRepo(e.db).save(s);
      expect((await e.svc.backupNow()).outcome, BackupOutcome.noFolder);
      s.backupFolder = '${e.root.path}/gone';
      await SettingsRepo(e.db).save(s);
      expect((await e.svc.backupNow()).outcome, BackupOutcome.folderMissing);
      s.backupFolder = e.backups.path;
      await SettingsRepo(e.db).save(s);

      // No recovery key on this PC.
      final noKey = BackupService(
        db: e.db,
        keys: MemoryKeyStore()..write('db', e.dbKey),
        clock: e.clock,
        kdf: fastKdf,
      );
      expect((await noKey.backupNow()).outcome, BackupOutcome.noKey);

      OSError os(int code) => OSError('x', code);
      final cases = <String, (String, Object, BackupOutcome)>{
        'full at the copy': (
          'composed',
          FileSystemException('disk full', 'x', os(112)),
          BackupOutcome.folderFull,
        ),
        'full at the snapshot': (
          'snapshotted',
          FileSystemException('disk full', 'x', os(39)),
          BackupOutcome.folderFull,
        ),
        'access denied': (
          'rekeyed',
          FileSystemException('denied', 'x', os(5)),
          BackupOutcome.folderNotWritable,
        ),
        'removed while writing': (
          'composed',
          FileSystemException('gone', 'x', os(3)),
          BackupOutcome.folderMissing,
        ),
        'any other error at the rename': (
          'renaming',
          StateError('boom'),
          BackupOutcome.failed,
        ),
        'an error at the start': (
          'start',
          Exception('x'),
          BackupOutcome.failed,
        ),
      };
      for (final c in cases.entries) {
        e.svc.debugStep = (step) {
          if (step == c.value.$1) throw c.value.$2;
        };
        e.clock.now = e.clock.now.add(const Duration(minutes: 1));
        // A throw out of backupNow would fail the test right here.
        final r = await e.svc.backupNow();
        expect(r.outcome, c.value.$3, reason: c.key);
        // Nothing but the good backup, no part files, an empty work folder.
        expect(e.names(e.backups), goodNames, reason: c.key);
        final work = Directory('${e.app.path}/backup-work');
        expect(
          !work.existsSync() || work.listSync().isEmpty,
          isTrue,
          reason: c.key,
        );
        expect(e.svc.lastGood, goodAt, reason: c.key);
        // A sale still goes through.
        await e.pay('زبون ${c.key}');
      }
      e.svc.debugStep = null;
    });

    testWidgets('a missing or full backup folder does not stop a sale, and '
        'the screen shows the last good backup date', (tester) async {
      final e = await tester.runAsync(() async {
        final e = await _Env.create();
        await e.seed(sales: 1);
        return e;
      });
      addTearDown(() => tester.runAsync(e!.dispose));
      final env = e!;

      Future<void> showPanel() async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dbProvider.overrideWithValue(env.db),
              clockProvider.overrideWithValue(env.clock),
              backupServiceProvider.overrideWithValue(env.svc),
            ],
            child: MaterialApp(
              theme: SignTheme.of('signboard').toThemeData(),
              builder: (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
              home: const Scaffold(
                body: SingleChildScrollView(child: BackupPanel()),
              ),
            ),
          ),
        );
        await settleApp(tester);
      }

      await showPanel();
      expect(find.text(S.bkNone), findsOneWidget);

      // A good backup first.
      final ok = await tester.runAsync(env.svc.backupNow);
      expect(ok!.ok, isTrue);
      final goodAt = env.svc.lastGood!;
      await tester.pumpWidget(const SizedBox());
      await showPanel();
      expect(find.text(S.bkLast(backupTime(goodAt))), findsOneWidget);
      expect(find.text(S.bkNone), findsNothing);

      // The folder disappears: the next backup says why, the sale goes
      // through, and the screen still shows the last good date.
      await tester.runAsync(() async {
        env.backups.deleteSync(recursive: true);
        env.clock.now = env.clock.now.add(const Duration(hours: 1));
      });
      await tester.tap(find.byKey(const ValueKey('bk-now')));
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      expect(find.text(S.bkFolderMissing), findsOneWidget);
      expect(find.text(S.bkLast(backupTime(goodAt))), findsOneWidget);
      final paid = await tester.runAsync(() => env.pay('زبون والفولدر ضايع'));
      expect(paid!.receiptNumber, isNotNull);

      // The disk is full (the copy step fails).
      await tester.runAsync(() async => env.backups.createSync());
      env.svc.debugStep = (step) {
        if (step == 'composed') {
          throw FileSystemException('full', 'x', OSError('x', 112));
        }
      };
      await tester.tap(find.byKey(const ValueKey('bk-now')));
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      expect(find.text(S.bkFolderFull), findsOneWidget);
      expect(find.text(S.bkLast(backupTime(goodAt))), findsOneWidget);
      expect(env.svc.lastGood, goodAt);
      env.svc.debugStep = null;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    });

    test('the 31st backup removes only the oldest, and never a file the app '
        'did not make', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed(sales: 1);

      // 30 old backups with valid headers (dates in 2026, one a day), named
      // like the app names them.
      String name(int day) {
        final d = DateTime.utc(2026, 1, 1).add(Duration(days: day));
        String t(int n) => n.toString().padLeft(2, '0');
        return 'salon-${d.year}${t(d.month)}${t(d.day)}-120000.sbk';
      }

      for (var i = 0; i < 30; i++) {
        _fakeBackup(
          e.backups,
          name(i),
          DateTime.utc(
                2026,
                1,
                1,
              ).add(Duration(days: i)).millisecondsSinceEpoch ~/
              1000,
        );
      }
      // Files the app did not make.
      final strays = <String, List<int>>{
        'notes.txt': utf8Of('keep me'),
        // A name like ours but no magic header: not ours.
        'salon-20200101-120000.sbk': utf8Of('not a backup, an older photo'),
        'salon-20200102-120000.sbk.bak': [1, 2, 3],
        'salon-old.sbk': [4, 5, 6],
        'photo.sbk': [7],
      };
      strays.forEach(
        (n, b) => File('${e.backups.path}/$n').writeAsBytesSync(b),
      );
      // The app's own pre-restore copy has the magic but another name.
      final pre = _fakeBackup(
        e.backups,
        'salon-before-restore-20200101-000000.sbk',
        1,
      );
      final preBytes = pre.readAsBytesSync();
      Directory('${e.backups.path}/salon-20200103-120000.sbk').createSync();
      // 30 of ours, plus a stray with a name like ours but no magic header.
      expect(e.files(), hasLength(31));

      e.clock.now = DateTime.utc(2026, 6, 1, 10);
      final r = await e.svc.backupNow();
      expect(r.ok, isTrue);
      // Exactly 30 files the app made: the 31st pushed the oldest out.
      final made = e.files().where((f) {
        final b = f.readAsBytesSync();
        return b.length >= BackupHeader.length &&
            String.fromCharCodes(b.sublist(0, 8)) == BackupHeader.magic;
      }).toList();
      expect(made, hasLength(30));
      expect(File('${e.backups.path}/${name(0)}').existsSync(), isFalse);
      expect(File('${e.backups.path}/${name(1)}').existsSync(), isTrue);
      expect(File('${e.backups.path}/${_name(r.file!)}').existsSync(), isTrue);
      // Every stray is still there, byte for byte.
      strays.forEach((n, b) {
        expect(File('${e.backups.path}/$n').readAsBytesSync(), b, reason: n);
      });
      expect(pre.readAsBytesSync(), preBytes);
      expect(
        Directory('${e.backups.path}/salon-20200103-120000.sbk').existsSync(),
        isTrue,
      );
    });

    test(
      'rotation goes by the date in the file, not the date in the name',
      () async {
        final e = await _Env.create();
        addTearDown(e.dispose);
        await e.seed(sales: 1);
        for (var i = 0; i < 30; i++) {
          // The names run forwards with i, the dates inside run backwards.
          _fakeBackup(
            e.backups,
            'salon-202612${(i + 1).toString().padLeft(2, '0')}-120000.sbk',
            1700000000 - i * 86400,
          );
        }
        e.clock.now = DateTime.utc(2030, 1, 1);
        final r = await e.svc.backupNow();
        expect(r.ok, isTrue);
        expect(e.files(), hasLength(30));
        // The oldest inside is the one named 30 December.
        expect(
          File('${e.backups.path}/salon-20261230-120000.sbk').existsSync(),
          isFalse,
        );
        expect(
          File('${e.backups.path}/salon-20261201-120000.sbk').existsSync(),
          isTrue,
        );
      },
    );

    test('a PC clock behind the dates of 30 backups never costs the new one '
        'its file, and the result tells the truth', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed(sales: 1);
      for (var i = 0; i < 30; i++) {
        // Dates in the year 2100: the clock (2026) is far behind them.
        _fakeBackup(
          e.backups,
          'salon-202612${(i + 1).toString().padLeft(2, '0')}-120000.sbk',
          4102444800 + i * 86400,
        );
      }
      final r = await e.svc.backupNow();
      expect(r.ok, isTrue);
      expect(r.file!.existsSync(), isTrue);
      expect(e.svc.lastGood, e.clock.nowUtc());
      // 30 files stay: the oldest by date went, never the new one.
      expect(e.files(), hasLength(30));
      expect(e.files().map(_name), contains(_name(r.file!)));
      expect(
        File('${e.backups.path}/salon-20261201-120000.sbk').existsSync(),
        isFalse,
      );
      // And what is there is a backup that restores.
      expect(await _countsIn(r.file!, code), await _counts(e.db));
    });

    test(
      'two backups in the same second get two names and both stay',
      () async {
        final e = await _Env.create();
        addTearDown(e.dispose);
        await e.seed(sales: 1);
        final a = await e.svc.backupNow();
        final b = await e.svc.backupNow();
        expect(a.ok && b.ok, isTrue);
        expect(_name(a.file!), isNot(_name(b.file!)));
        expect(e.files(), hasLength(2));
      },
    );
  });

  group('every work day', () {
    test('one backup at start, then only after 6 AM of the next day', () async {
      // 02:00 local: still yesterday's work day.
      final e = await _Env.create(now: DateTime(2026, 12, 5, 2).toUtc());
      addTearDown(e.dispose);
      await e.seed(sales: 1);
      void Function(Timer)? tick;
      var cancelled = false;
      final svc = BackupService(
        db: e.db,
        keys: e.keys,
        clock: e.clock,
        kdf: fastKdf,
        periodic: (d, cb) {
          tick = cb;
          return _FakeTimer(() => cancelled = true);
        },
      );
      svc.startDaily();
      await svc.runDailyCheck(); // joins the one started by startDaily
      expect(e.files(), hasLength(1));
      expect(tick, isNotNull);

      // The timer fires again the same work day: nothing new.
      e.clock.now = DateTime(2026, 12, 5, 5, 59).toUtc();
      await svc.runDailyCheck();
      expect(e.files(), hasLength(1));

      // 06:00: a new work day.
      e.clock.now = DateTime(2026, 12, 5, 6).toUtc();
      await svc.runDailyCheck();
      expect(e.files(), hasLength(2));
      await svc.runDailyCheck();
      expect(e.files(), hasLength(2));

      // A failed day is tried again on the next tick.
      e.clock.now = DateTime(2026, 12, 6, 7).toUtc();
      var fail = true;
      svc.debugStep = (s) {
        if (s == 'snapshotted' && fail) throw StateError('no');
      };
      await svc.runDailyCheck();
      expect(e.files(), hasLength(2));
      fail = false;
      await svc.runDailyCheck();
      expect(e.files(), hasLength(3));

      await svc.stop();
      expect(cancelled, isTrue);
    });

    test(
      'a new app version backs up first; the first install only notes it',
      () async {
        final e = await _Env.create();
        addTearDown(e.dispose);
        await e.seed(sales: 1);
        // Day already covered by a good backup, so only the update rule can
        // make one.
        expect((await e.svc.backupNow()).ok, isTrue);
        expect(await readSetting(e.db, 'adminAppVersionSeen'), isNull);

        BackupService at(String v) => BackupService(
          db: e.db,
          keys: e.keys,
          clock: e.clock,
          kdf: fastKdf,
          version: v,
          periodic: (d, cb) => _FakeTimer(() {}),
        );

        // First start ever: the version is noted, no extra backup.
        e.clock.now = e.clock.now.add(const Duration(minutes: 5));
        var s = at('1.0.0');
        await s.runDailyCheck();
        expect(await readSetting(e.db, 'adminAppVersionSeen'), '1.0.0');
        expect(e.files(), hasLength(1));

        // Same version again: nothing.
        await s.runDailyCheck();
        expect(e.files(), hasLength(1));

        // A new version: a backup, made before anything else, then noted.
        e.clock.now = e.clock.now.add(const Duration(minutes: 5));
        s = at('1.1.0');
        final steps = <String>[];
        s.debugStep = steps.add;
        await s.runDailyCheck();
        expect(e.files(), hasLength(2));
        expect(steps, contains('renamed'));
        expect(await readSetting(e.db, 'adminAppVersionSeen'), '1.1.0');

        // A new version whose backup fails is tried again, not forgotten.
        e.clock.now = e.clock.now.add(const Duration(minutes: 5));
        s = at('1.2.0');
        s.debugStep = (st) {
          if (st == 'snapshotted') throw StateError('no');
        };
        await s.runDailyCheck();
        expect(await readSetting(e.db, 'adminAppVersionSeen'), '1.1.0');
        s.debugStep = null;
        await s.runDailyCheck();
        expect(await readSetting(e.db, 'adminAppVersionSeen'), '1.2.0');
        expect(e.files(), hasLength(3));
      },
    );
  });

  group('restore', () {
    late _Env a;
    late File backup;
    late Map<String, List<Map<String, Object?>>> rowsOfA;

    /// PC A: a salon with sales and a backup. Then PC B (another database
    /// key and key store) of the same salon, with its own data.
    Future<_Env> twoPcs({int bSales = 1}) async {
      a = await _Env.create(keySeed: 1);
      addTearDown(a.dispose);
      await a.seed(sales: 3);
      final r = await a.svc.backupNow();
      backup = r.file!;
      rowsOfA = await a.rows();
      final b = await _Env.create(keySeed: 2, withCode: false);
      addTearDown(b.dispose);
      await b.seed(sales: bSales);
      return b;
    }

    test('backup then restore into a new key store gives the same sales, '
        'cuts and settings', () async {
      final b = await twoPcs();
      final bBefore = await b.rows();
      expect(bBefore['sales']!.length, 1);
      expect(b.dbKey, isNot(a.dbKey));
      expect(await b.svc.hasRecoveryKey(), isFalse);

      final r = await b.svc.restore(backup, code);
      expect(r, RestoreResult.ok);

      // The app has to be started again: B's database is closed. Open the
      // file with B's own key (not A's).
      await expectLater(
        AppDb.open(b.dbFile, a.dbKey, tenantId: 'salon-1'),
        throwsA(isA<WrongKey>()),
      );
      await b.reopen();
      final rowsOfB = await b.rows();
      expect(rowsOfB['sales']!.length, 3);
      expect(rowsOfB['cuts']!.length, 3);
      expect(rowsOfB, rowsOfA);
      // Also the settings (name and the like) came across.
      final s = await SettingsRepo(b.db).load();
      expect(s.name, 'صالون 1');

      // Daily backups go on with the same code on this PC (the app was
      // started again, so a new service on the reopened database).
      final svcB = BackupService(
        db: b.db,
        keys: b.keys,
        clock: b.clock,
        kdf: fastKdf,
      );
      expect(await svcB.hasRecoveryKey(), isTrue);
      final again = await svcB.backupNow();
      // The restored settings point at A's folder, which exists here.
      expect(again.ok, isTrue);
      expect(await _countsIn(again.file!, code), await _counts(b.db));
      // The code typed with dashes, spaces and small letters works too.
      final c2 = await _Env.create(keySeed: 3, withCode: false);
      addTearDown(c2.dispose);
      expect(
        await c2.svc.restore(backup, 'abcde-fghjk lmnpq-rstuv'),
        RestoreResult.ok,
      );
    });

    test('a folder setting that came with the restore is refused when it is '
        'inside a forbidden folder or gone, never used', () async {
      final b = await twoPcs();
      expect(await b.svc.restore(backup, code), RestoreResult.ok);
      await b.reopen();
      final filesBefore = a.names(a.backups);

      // A's backup folder is inside what PC B must never write to.
      final strict = BackupService(
        db: b.db,
        keys: b.keys,
        clock: b.clock,
        kdf: fastKdf,
        forbidden: [a.root.path],
      );
      final r = await strict.backupNow();
      expect(r.outcome, BackupOutcome.folderNotAllowed);
      expect(a.names(a.backups), filesBefore);
      expect(strict.lastGood, isNull);

      // The stick is not there any more.
      final s = await SettingsRepo(b.db).load();
      s.backupFolder = '${b.root.path}/gone';
      await SettingsRepo(b.db).save(s);
      expect((await strict.backupNow()).outcome, BackupOutcome.folderMissing);
      expect(Directory('${b.root.path}/gone').existsSync(), isFalse);
    });

    test('the receipt counter never goes backwards when an older backup '
        'is restored', () async {
      // PC B sold 5 times after A's backup (which holds 3 sales).
      final b = await twoPcs(bSales: 5);
      expect(await readSetting(b.db, 'receiptCounter'), '5');
      expect(await b.svc.restore(backup, code), RestoreResult.ok);
      await b.reopen();
      // The backup had 3 receipts, the live data had issued 5: it stays 5.
      expect(await readSetting(b.db, 'receiptCounter'), '5');
      expect((await b.rows())['sales']!.length, 3);
      // The restored data has A's barber and service.
      b
        ..barber = a.barber
        ..service = a.service;
      await b.pay('after the restore');
      final numbers = (await b.db.select(b.db.receipts).get())
          .map((r) => r.number)
          .toList();
      expect(numbers, isNot(contains('0004')));
      expect(numbers, contains('0006'));
      // No number is issued twice.
      expect(numbers.toSet().length, numbers.length);
    });

    test(
      'a restored counter that is higher than the live one is kept',
      () async {
        final b = await twoPcs(bSales: 1);
        expect(await b.svc.restore(backup, code), RestoreResult.ok);
        await b.reopen();
        expect(await readSetting(b.db, 'receiptCounter'), '3');
      },
    );

    test('the date of a backup is read from its header', () async {
      final e = await _Env.create(now: DateTime.utc(2026, 12, 4, 10, 30, 15));
      addTearDown(e.dispose);
      await e.seed(sales: 1);
      final r = await e.svc.backupNow();
      expect(
        await e.svc.backupDate(r.file!),
        DateTime.utc(2026, 12, 4, 10, 30, 15),
      );
      final junk = File('${e.root.path}/junk.sbk')..writeAsBytesSync([1, 2, 3]);
      expect(await e.svc.backupDate(junk), isNull);
      expect(await e.svc.backupDate(File('${e.root.path}/none.sbk')), isNull);
    });

    test('a wrong code, a cut-off file, or a newer schema is refused and '
        'current data stays untouched', () async {
      final b = await twoPcs();
      final rowsBefore = await b.rows();
      final appBefore = b.names(b.app);
      final good = backup.readAsBytesSync();

      Future<void> refused(
        String why,
        File f,
        RestoreResult expected, {
        String theCode = code,
      }) async {
        final r = await b.svc.restore(f, theCode);
        expect(r, expected, reason: why);
        // The same rows, the same files in the app folder (the work folder
        // is empty), and the database is still open.
        expect(await b.rows(), rowsBefore, reason: why);
        expect(b.names(b.app), appBefore, reason: why);
        final work = Directory('${b.app.path}/backup-work');
        expect(
          !work.existsSync() || work.listSync().isEmpty,
          isTrue,
          reason: why,
        );
        await b.db.customSelect('SELECT 1').get();
      }

      File copyOf(String n, List<int> bytes) =>
          File('${b.root.path}/$n')..writeAsBytesSync(bytes);

      await refused(
        'wrong code',
        backup,
        RestoreResult.wrongCode,
        theCode: otherCode,
      );
      await refused(
        'too short',
        backup,
        RestoreResult.wrongCode,
        theCode: 'ABC',
      );
      await refused(
        'a 0 in it',
        backup,
        RestoreResult.wrongCode,
        theCode: 'ABCDEFGHJKLMNPQRST0V',
      );
      await refused('empty code', backup, RestoreResult.wrongCode, theCode: '');

      // Cut off at several places, and an empty file.
      for (final n in [
        0,
        5,
        BackupHeader.length - 1,
        BackupHeader.length,
        BackupHeader.length + 100,
        good.length ~/ 2,
        good.length - 1,
      ]) {
        await refused(
          'cut at $n',
          copyOf('cut$n.sbk', good.sublist(0, n)),
          RestoreResult.damaged,
        );
      }
      // One flipped bit in the payload, and in the header.
      final flipped = Uint8List.fromList(good)..[good.length ~/ 2] ^= 1;
      await refused(
        'payload bit',
        copyOf('flip.sbk', flipped),
        RestoreResult.damaged,
      );
      final flippedHead = Uint8List.fromList(good)..[20] ^= 1;
      await refused(
        'header bit',
        copyOf('flip2.sbk', flippedHead),
        RestoreResult.damaged,
      );
      await refused(
        'text file',
        copyOf('t.sbk', utf8Of('hello')),
        RestoreResult.damaged,
      );
      await refused(
        'missing',
        File('${b.root.path}/none.sbk'),
        RestoreResult.notAFile,
      );
      await refused('a folder', File(b.backups.path), RestoreResult.notAFile);

      // A newer schema: the header says so (the payload is fine).
      final newer = copyOf('newer.sbk', good);
      _rewriteHeader(newer, (h) => h.copyWith(schema: appSchemaVersion + 1));
      await refused('newer schema', newer, RestoreResult.newerSchema);

      // And a good one still works afterwards (the refusals changed nothing).
      expect(await b.svc.restore(backup, code), RestoreResult.ok);
    });

    test('a backup of another salon is refused', () async {
      final a2 = await _Env.create(keySeed: 1, tenant: 'salon-A');
      await a2.seed(sales: 1);
      final made = await a2.svc.backupNow();
      final keep = Directory.systemTemp.createTempSync('salon_bk_from_a');
      addTearDown(() => keep.deleteSync(recursive: true));
      final fileOfA = File('${keep.path}/from-a.sbk')
        ..writeAsBytesSync(made.file!.readAsBytesSync());
      final keysA = a2.keys;
      await a2.dispose();

      final b = await _Env.create(keySeed: 2, tenant: 'salon-B');
      addTearDown(b.dispose);
      await b.seed(sales: 1);
      // The backup of A was made with A's code; B knows it for this test.
      final before = await b.rows();
      final r = await b.svc.restore(fileOfA, code);
      expect(r, RestoreResult.wrongTenant);
      expect(await b.rows(), before);
      expect(keysA, isNotNull);
      await b.pay('still works');
    });

    test('restore first saves a copy of the current data', () async {
      final b = await twoPcs(bSales: 2);
      final bBefore = await b.rows();
      final r = await b.svc.restore(backup, code);
      expect(r, RestoreResult.ok);

      final copies = b.app
          .listSync()
          .whereType<File>()
          .where((f) => preRestoreName.hasMatch(_name(f)))
          .toList();
      expect(copies, hasLength(1));
      // The copy opens with B's own key and holds what B had.
      final copyDb = await AppDb.open(
        copies.single,
        b.dbKey,
        tenantId: 'salon-1',
      );
      addTearDown(copyDb.close);
      expect(await b.rows(copyDb), bBefore);
      // The file that was live is kept too, never deleted.
      final replaced = b
          .names(b.app)
          .where((n) => n.startsWith('salon.db.replaced-'));
      expect(replaced, isNotEmpty);
    });

    test(
      'a failed swap puts the old database back, and a copy exists',
      () async {
        final b = await twoPcs(bSales: 2);
        final bBefore = await b.rows();
        b.svc.debugStep = (s) {
          if (s == 'swapping') {
            throw FileSystemException('no', 'x', OSError('x', 5));
          }
        };
        final r = await b.svc.restore(backup, code);
        expect(r, RestoreResult.failedRestartNeeded);
        b.svc.debugStep = null;
        // The old data is the live data again (the app must be started once).
        await b.reopen();
        expect(await b.rows(), bBefore);
        final copies = b.app.listSync().whereType<File>().where(
          (f) => preRestoreName.hasMatch(_name(f)),
        );
        expect(copies, hasLength(1));
        expect(File('${b.app.path}/salon.db').existsSync(), isTrue);
        // No half-done file is left behind: the staging file is
        // backup-work/restored.db and the whole work folder is gone.
        expect(
          File('${b.app.path}/backup-work/restored.db').existsSync(),
          isFalse,
        );
        expect(Directory('${b.app.path}/backup-work').existsSync(), isFalse);
      },
    );

    test('the header of a later backup carries the cost the stored key was '
        'made with, so a new PC opens it with the code', () async {
      // A backs up with a small cost; B restores that (its key is now the one
      // from A's header) and runs a service whose own cost is the production
      // one; B's next backup must still say the small cost.
      a = await _Env.create(keySeed: 1);
      addTearDown(a.dispose);
      await a.seed(sales: 2);
      final fromA = (await a.svc.backupNow()).file!;
      final b = await _Env.create(keySeed: 2, withCode: false);
      addTearDown(b.dispose);
      await b.seed(sales: 1);
      final prod = BackupService(db: b.db, keys: b.keys, clock: b.clock);
      expect(await prod.restore(fromA, code), RestoreResult.ok);
      await b.reopen();
      final prod2 = BackupService(db: b.db, keys: b.keys, clock: b.clock);
      final again = await prod2.backupNow();
      expect(again.ok, isTrue);
      expect(
        BackupHeader.parse(again.file!.readAsBytesSync()).kdf.memoryKiB,
        fastKdf.memoryKiB,
      );

      // PC C has only the file and the code.
      final c = await _Env.create(keySeed: 3, withCode: false);
      addTearDown(c.dispose);
      final copy = File('${c.root.path}/b.sbk')
        ..writeAsBytesSync(again.file!.readAsBytesSync());
      expect(await c.svc.restore(copy, code), RestoreResult.ok);
      await c.reopen();
      expect(await c.rows(), await b.rows());
    });

    test('a key saved before the cost was kept counts as the production '
        'cost', () async {
      final b = await _Env.create(keySeed: 2, withCode: false);
      addTearDown(b.dispose);
      await b.seed(sales: 1);
      final prod = BackupService(db: b.db, keys: b.keys, clock: b.clock);
      final pending = await prod.prepareRecoveryKey(code);
      // Only the old kind of entry: salt and root.
      await b.keys.write('backup', pending.entry);
      final r = await prod.backupNow();
      expect(r.ok, isTrue);
      final h = BackupHeader.parse(r.file!.readAsBytesSync());
      expect(h.kdf.memoryKiB, BackupKdf.production.memoryKiB);
      final c = await _Env.create(keySeed: 3, withCode: false);
      addTearDown(c.dispose);
      final copy = File('${c.root.path}/b.sbk')
        ..writeAsBytesSync(r.file!.readAsBytesSync());
      expect(await c.svc.restore(copy, code), RestoreResult.ok);
    });

    test('a PC with no recovery key makes a new code: nothing changes until '
        'it is saved, then backups and a restore on another PC work', () async {
      final e = await _Env.create(withCode: false);
      addTearDown(e.dispose);
      await e.seed(sales: 2);
      expect((await e.svc.backupNow()).outcome, BackupOutcome.noKey);

      // A code is made and shown, then the app is closed: no key.
      final newCode = e.svc.newRecoveryCode();
      final pending = await e.svc.prepareRecoveryKey(newCode);
      expect(await e.svc.hasRecoveryKey(), isFalse);
      expect((await e.svc.backupNow()).outcome, BackupOutcome.noKey);

      // "I saved it".
      await e.svc.commitRecoveryKey(pending);
      expect(await e.svc.hasRecoveryKey(), isTrue);
      final r = await e.svc.backupNow();
      expect(r.ok, isTrue);

      final c = await _Env.create(keySeed: 3, withCode: false);
      addTearDown(c.dispose);
      final copy = File('${c.root.path}/e.sbk')
        ..writeAsBytesSync(r.file!.readAsBytesSync());
      expect(await c.svc.restore(copy, newCode), RestoreResult.ok);
      await c.reopen();
      expect(await c.rows(), await e.rows());
    });

    test('a new code replaces the old key only when saved; older backups '
        'still need their old code', () async {
      final e = await _Env.create();
      addTearDown(e.dispose);
      await e.seed(sales: 1);
      final old = (await e.svc.backupNow()).file!;
      final newCode = e.svc.newRecoveryCode();
      final pending = await e.svc.prepareRecoveryKey(newCode);
      // Not saved yet: backups still use the old code.
      final still = (await e.svc.backupNow()).file!;
      final c1 = await _Env.create(keySeed: 3, withCode: false);
      addTearDown(c1.dispose);
      final f1 = File('${c1.root.path}/still.sbk')
        ..writeAsBytesSync(still.readAsBytesSync());
      expect(await c1.svc.restore(f1, newCode), RestoreResult.wrongCode);
      await e.svc.commitRecoveryKey(pending);
      final fresh = (await e.svc.backupNow()).file!;
      final c2 = await _Env.create(keySeed: 4, withCode: false);
      addTearDown(c2.dispose);
      final f2 = File('${c2.root.path}/fresh.sbk')
        ..writeAsBytesSync(fresh.readAsBytesSync());
      expect(await c2.svc.restore(f2, code), RestoreResult.wrongCode);
      expect(await c2.svc.restore(f2, newCode), RestoreResult.ok);
      // The backup made before still opens with the old code.
      final c3 = await _Env.create(keySeed: 5, withCode: false);
      addTearDown(c3.dispose);
      final f3 = File('${c3.root.path}/old.sbk')
        ..writeAsBytesSync(old.readAsBytesSync());
      expect(await c3.svc.restore(f3, code), RestoreResult.ok);
    });

    test(
      'the second of two log deletes fails: the first log is put back',
      () async {
        final b = await twoPcs(bSales: 2);
        final bBefore = await b.rows();
        final live = b.dbFile.path;
        b.svc.debugStep = (s) {
          // The database is closed now; give the old file two logs.
          if (s == 'closed') {
            File('$live-wal').writeAsBytesSync([1, 2, 3, 4]);
            File('$live-shm').writeAsBytesSync([5, 6, 7]);
          }
          if (s == 'deleting-shm') {
            throw FileSystemException('no', '$live-shm', OSError('x', 5));
          }
        };
        final r = await b.svc.restore(backup, code);
        expect(r, RestoreResult.failedRestartNeeded);
        b.svc.debugStep = null;
        expect(File('$live-wal').readAsBytesSync(), [1, 2, 3, 4]);
        expect(File('$live-shm').readAsBytesSync(), [5, 6, 7]);
        File('$live-wal').deleteSync();
        File('$live-shm').deleteSync();
        await b.reopen();
        expect(await b.rows(), bBefore);
      },
    );

    test('the rename itself fails: the old file is still live, its logs are '
        'back, nothing half-done is left', () async {
      final b = await twoPcs(bSales: 2);
      final bBefore = await b.rows();
      final live = b.dbFile.path;
      b.svc.debugStep = (s) {
        if (s == 'closed') {
          File('$live-wal').writeAsBytesSync([1, 2, 3, 4]);
          File('$live-shm').writeAsBytesSync([5, 6, 7]);
        }
        if (s == 'replacing') {
          throw FileSystemException('no', live, OSError('x', 5));
        }
      };
      final r = await b.svc.restore(backup, code);
      expect(r, RestoreResult.failedRestartNeeded);
      b.svc.debugStep = null;
      expect(File('$live-wal').readAsBytesSync(), [1, 2, 3, 4]);
      expect(File('$live-shm').readAsBytesSync(), [5, 6, 7]);
      // The staging file and the work folder are gone.
      final work = Directory('${b.app.path}/backup-work');
      expect(!work.existsSync() || work.listSync().isEmpty, isTrue);
      expect(File('${work.path}/restored.db').existsSync(), isFalse);
      File('$live-wal').deleteSync();
      File('$live-shm').deleteSync();
      await b.reopen();
      expect(await b.rows(), bBefore);
    });

    test('a real sharing violation on the live file fails the swap and keeps '
        'the old data', () async {
      final b = await twoPcs(bSales: 2);
      final bBefore = await b.rows();
      // Another program holds the live file open: a rename over it is refused.
      final holder = b.dbFile.openSync();
      var released = false;
      void release() {
        if (!released) holder.closeSync();
        released = true;
      }

      addTearDown(release);
      final r = await b.svc.restore(backup, code);
      release();
      expect(r, RestoreResult.failedRestartNeeded);
      await b.reopen();
      expect(await b.rows(), bBefore);
    });

    test('a second restore while one runs is refused', () async {
      final b = await twoPcs();
      final first = b.svc.restore(backup, code);
      final second = b.svc.restore(backup, code);
      final rs = await Future.wait([first, second]);
      expect(rs.where((r) => r == RestoreResult.ok), hasLength(1));
      expect(rs.where((r) => r == RestoreResult.busy), hasLength(1));
    });

    test('a failure before the swap leaves the live database open and '
        'working', () async {
      final b = await twoPcs(bSales: 2);
      final bBefore = await b.rows();
      for (final step in ['presaved', 'staged']) {
        b.svc.debugStep = (s) {
          if (s == step) throw StateError('no');
        };
        expect(
          await b.svc.restore(backup, code),
          RestoreResult.failed,
          reason: step,
        );
        b.svc.debugStep = null;
        expect(await b.rows(), bBefore, reason: step);
        await b.db.customSelect('SELECT 1').get();
        final stray = b
            .names(b.app)
            .where((n) => n.contains('stage') || n.endsWith('.tmp'));
        expect(stray, isEmpty, reason: step);
      }
      final work = Directory('${b.app.path}/backup-work');
      expect(!work.existsSync() || work.listSync().isEmpty, isTrue);
    });
  });
}

/// A key store whose database key cannot be read until a new one is written
/// (a PC whose Windows user or password changed).
class _UnreadableKeys extends MemoryKeyStore {
  bool broken = true;

  @override
  Future<Uint8List> readOrCreate(String name, {bool mayCreate = true}) async {
    if (broken && name == 'db') throw KeyUnreadable(name, 'cannot unlock');
    return super.readOrCreate(name, mayCreate: mayCreate);
  }

  @override
  Future<void> write(String name, Uint8List key) async {
    if (name == 'db') broken = false;
    return super.write(name, key);
  }
}

void _restoreWithoutDatabaseTests() {
  group('restore when the database will not open', () {
    late _Env a;
    late File backup;
    late Map<String, List<Map<String, Object?>>> rowsOfA;
    late Directory root;
    late File live;

    setUp(() async {
      a = await _Env.create(keySeed: 1);
      await a.seed(sales: 3);
      backup = (await a.svc.backupNow()).file!;
      rowsOfA = await a.rows();
      // The salon's own file on the "new PC": made with a key the PC no
      // longer has.
      root = Directory.systemTemp.createTempSync('salon_bk_nodb');
      live = File('${root.path}/salon.db');
      final old = await AppDb.open(live, testKey(9), tenantId: 'salon-1');
      await writeSetting(old, 'name', 'الملف القديم');
      await old.close();
    });

    tearDown(() async {
      await a.dispose();
      root.deleteSync(recursive: true);
    });

    BackupService svcFor(MemoryKeyStore keys, {String tenant = 'salon-1'}) =>
        BackupService.withoutDatabase(
          liveFile: live,
          tenantId: tenant,
          keys: keys,
          clock: a.clock,
          kdf: fastKdf,
        );

    List<String> asideCopies() => root
        .listSync()
        .map((e) => e.path.split(RegExp(r'[\\/]')).last)
        .where((n) => n.startsWith('salon.db.replaced-'))
        .toList();

    Future<String> nameAt(File f, Uint8List key) async {
      final c = raw.sqlite3.open(f.path, mode: raw.OpenMode.readOnly);
      try {
        AppDb.applyKey(c, key);
        return c
                .select("SELECT value FROM settings WHERE key = 'name'")
                .first['value']
            as String;
      } finally {
        c.close();
      }
    }

    test('a key that does not fit: the backup comes in, the app opens with '
        'its rows, the old file is set aside and kept', () async {
      final keys = MemoryKeyStore();
      await keys.write('db', testKey(2)); // not the key of the old file
      final oldBytes = live.readAsBytesSync();
      await expectLater(
        AppDb.open(live, testKey(2), tenantId: 'salon-1'),
        throwsA(isA<WrongKey>()),
      );

      final r = await svcFor(keys).restore(backup, code);
      expect(r, RestoreResult.ok);

      // The app starts again: the key of this PC opens the restored file.
      final db = await AppDb.open(
        live,
        await keys.readOrCreate('db', mayCreate: false),
        tenantId: 'salon-1',
      );
      addTearDown(db.close);
      expect(await a.rows(db), rowsOfA);
      // The readable key was kept, not replaced.
      expect(await keys.readOrCreate('db', mayCreate: false), testKey(2));
      // The old file is still there, byte for byte, under a new name.
      final aside = asideCopies();
      expect(aside, hasLength(1));
      final copy = File('${root.path}/${aside.single}');
      expect(copy.readAsBytesSync(), oldBytes);
      expect(await nameAt(copy, testKey(9)), 'الملف القديم');
      // Daily backups go on with the code that was typed.
      expect(await svcFor(keys).hasRecoveryKey(), isTrue);
    });

    test('a PC with no database key gets a new one, saved only after the '
        'old file was copied aside', () async {
      final keys = MemoryKeyStore();
      final order = <String>[];
      final svc = svcFor(keys)
        ..debugStep = (step) {
          if (step == 'swapping') {
            // By now the copy exists, and the key may already be new.
            order.add('aside=${asideCopies().length}');
          }
        };
      expect(await svc.restore(backup, code), RestoreResult.ok);
      expect(order, ['aside=1']);
      final key = await keys.readOrCreate('db', mayCreate: false);
      final db = await AppDb.open(live, key, tenantId: 'salon-1');
      addTearDown(db.close);
      expect(await a.rows(db), rowsOfA);
      expect(asideCopies(), hasLength(1));
    });

    test('a key that cannot be unlocked is replaced by a new one that '
        'opens the restored file', () async {
      final keys = _UnreadableKeys();
      expect(await svcFor(keys).restore(backup, code), RestoreResult.ok);
      expect(keys.broken, isFalse);
      final key = await keys.readOrCreate('db', mayCreate: false);
      final db = await AppDb.open(live, key, tenantId: 'salon-1');
      addTearDown(db.close);
      expect(await a.rows(db), rowsOfA);
    });

    test(
      'a wrong code, another salon or a damaged file changes nothing',
      () async {
        final keys = MemoryKeyStore();
        final before = live.readAsBytesSync();
        expect(
          await svcFor(keys).restore(backup, otherCode),
          RestoreResult.wrongCode,
        );
        expect(
          await svcFor(keys, tenant: 'salon-X').restore(backup, code),
          RestoreResult.wrongTenant,
        );
        final cut = File('${root.path}/cut.sbk')
          ..writeAsBytesSync(backup.readAsBytesSync().sublist(0, 200));
        expect(await svcFor(keys).restore(cut, code), RestoreResult.damaged);
        expect(live.readAsBytesSync(), before);
        expect(asideCopies(), isEmpty);
        await expectLater(
          keys.readOrCreate('db', mayCreate: false),
          throwsA(isA<KeyMissing>()),
        );
      },
    );

    test(
      'a failure before the swap keeps the old file live and the copy',
      () async {
        final keys = MemoryKeyStore();
        await keys.write('db', testKey(2));
        final before = live.readAsBytesSync();
        final svc = svcFor(keys)
          ..debugStep = (step) {
            if (step == 'swapping') throw StateError('power cut');
          };
        expect(
          await svc.restore(backup, code),
          RestoreResult.failedRestartNeeded,
        );
        expect(live.readAsBytesSync(), before);
      },
    );

    test(
      'the service has no database to back up and says so quietly',
      () async {
        final svc = svcFor(MemoryKeyStore());
        expect((await svc.backupNow()).outcome, BackupOutcome.failed);
        svc.startDaily();
        await svc.stop();
        expect(svc.lastGood, isNull);
      },
    );
  });
}

class _FakeTimer implements Timer {
  _FakeTimer(this.onCancel);

  final void Function() onCancel;
  bool _active = true;

  @override
  void cancel() {
    _active = false;
    onCancel();
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}
