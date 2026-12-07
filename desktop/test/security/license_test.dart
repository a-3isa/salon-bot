import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/security/license.dart';
import 'package:salon_desk/security/reset_code.dart';
import 'package:salon_desk/security/signing.dart';

import '../../tool/make_keys.dart' as make_keys;
import '../../tool/make_license.dart' as make_license;
import '../../tool/make_reset.dart' as make_reset;

const _pcA = '0123456789abcdef';
const _pcB = 'fedcba9876543210';
const _issued = '2026-12-04T10:00:00.000Z';

void main() {
  late SimpleKeyPair pair;
  late SimplePublicKey pub;
  late Directory dir;

  setUpAll(() async {
    pair = await Ed25519().newKeyPair();
    pub = await pair.extractPublicKey();
  });

  setUp(() => dir = Directory.systemTemp.createTempSync('salon_lic'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A license text signed by [by] (the test key unless given).
  Future<String> signed({
    String tenant = 'tenant-1',
    String salon = 'صالون النخبة',
    String edition = 'offline',
    String machine = _pcA,
    String issued = _issued,
    SimpleKeyPair? by,
  }) async {
    final bytes = licenseBytes(
      tenantId: tenant,
      salonName: salon,
      edition: edition,
      machineId: machine,
      issued: issued,
    );
    return licenseFileText(
      tenantId: tenant,
      salonName: salon,
      edition: edition,
      machineId: machine,
      issued: issued,
      signature: encodeSignature(await signBytes(bytes, by ?? pair)),
    );
  }

  File write(String text, [String name = 'license.json']) =>
      File('${dir.path}${Platform.pathSeparator}$name')
        ..writeAsStringSync(text);

  Future<LicenseCheck> check(File f, [String pc = _pcA]) =>
      checkLicense(f, pc, publicKey: pub);

  group('license', () {
    test(
      "a good license is ok; one changed letter is broken; another PC's is wrongPc",
      () async {
        final text = await signed();
        final f = write(text);
        expect(await check(f), LicenseCheck.ok);

        final r = await inspectLicense(f, _pcA, publicKey: pub);
        expect(r.check, LicenseCheck.ok);
        expect(r.license!.tenantId, 'tenant-1');
        expect(r.license!.salonName, 'صالون النخبة');
        expect(r.license!.edition, 'offline');
        expect(r.license!.machineId, _pcA);
        expect(r.license!.issued, DateTime.utc(2026, 12, 4, 10));
        expect(r.license!.issued.isUtc, isTrue);

        // Every single character changed, one at a time, anywhere in the
        // file: never ok. (X, or Y where the letter already is X.)
        final runes = text.runes.toList();
        for (var i = 0; i < runes.length; i++) {
          final c = String.fromCharCode(runes[i]);
          final swap = c == 'X' ? 'Y' : 'X';
          final changed =
              String.fromCharCodes(runes.sublist(0, i)) +
              swap +
              String.fromCharCodes(runes.sublist(i + 1));
          final got = await check(write(changed, 'changed.json'));
          expect(got, LicenseCheck.broken, reason: 'char $i "$c" -> "$swap"');
        }

        // A valid license of another PC.
        expect(await check(f, _pcB), LicenseCheck.wrongPc);
        // No file.
        expect(
          await check(File('${dir.path}${Platform.pathSeparator}none.json')),
          LicenseCheck.missing,
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'a changed PC number inside the file is broken, not wrongPc',
      () async {
        final text = (await signed()).replaceFirst(_pcA, _pcB);
        expect(await check(write(text), _pcB), LicenseCheck.broken);
        expect(await check(write(text), _pcA), LicenseCheck.broken);
      },
    );

    test('an edition that is not offline or online is broken', () async {
      final f = write(await signed(edition: 'enterprise'));
      expect(await check(f), LicenseCheck.broken);
      expect(
        await check(write(await signed(edition: 'online'), 'o.json')),
        LicenseCheck.ok,
      );
    });

    test('a license signed with another key is broken', () async {
      final other = await Ed25519().newKeyPair();
      final f = write(await signed(by: other));
      expect(await check(f), LicenseCheck.broken);
    });

    test('empty, garbage, extra or missing fields are broken', () async {
      final good = jsonDecode(await signed()) as Map<String, dynamic>;
      Future<LicenseCheck> with_(Map<String, Object?> m) =>
          check(write(jsonEncode(m), 'x.json'));

      expect(await check(write('')), LicenseCheck.broken);
      expect(await check(write('not json at all')), LicenseCheck.broken);
      expect(await check(write('[]')), LicenseCheck.broken);
      expect(await check(write('{}')), LicenseCheck.broken);
      expect(await with_({...good, 'extra': 'x'}), LicenseCheck.broken);
      expect(await with_({...good, 'tenantId': 5}), LicenseCheck.broken);
      expect(
        await with_({...good, 'issued': 'yesterday'}),
        LicenseCheck.broken,
      );
      for (final key in good.keys) {
        final m = {...good}..remove(key);
        expect(await with_(m), LicenseCheck.broken, reason: 'no $key');
      }
      File(
        '${dir.path}${Platform.pathSeparator}bin.json',
      ).writeAsBytesSync([0xff, 0xfe, 0x00, 0x41]);
      expect(
        await check(File('${dir.path}${Platform.pathSeparator}bin.json')),
        LicenseCheck.broken,
      );
      expect(await check(write(' ' * 100000, 'big.json')), LicenseCheck.broken);
    });

    test(
      'spaces, a final new line and a BOM around a good license are fine',
      () async {
        final text = await signed();
        expect(await check(write('$text\r\n', 'a.json')), LicenseCheck.ok);
        expect(await check(write('﻿$text', 'b.json')), LicenseCheck.ok);
      },
    );

    test('a license with an empty tenant is broken', () async {
      expect(await check(write(await signed(tenant: ''))), LicenseCheck.broken);
    });

    test('install copies the file only after it passes the check', () async {
      final target = File('${dir.path}${Platform.pathSeparator}license.json');
      final bad = (await signed()).replaceFirst('offline', 'online');
      expect(
        await installLicenseText(bad, target, _pcA, publicKey: pub),
        LicenseCheck.broken,
      );
      expect(target.existsSync(), isFalse);
      expect(
        await installLicenseText(await signed(), target, _pcB, publicKey: pub),
        LicenseCheck.wrongPc,
      );
      expect(target.existsSync(), isFalse);

      final good = await signed();
      expect(
        await installLicenseText(good, target, _pcA, publicKey: pub),
        LicenseCheck.ok,
      );
      expect(target.readAsStringSync(), good);

      // A new good license (an upgrade to Online) replaces the old one.
      final upgrade = await signed(edition: 'online');
      expect(
        await installLicenseText(upgrade, target, _pcA, publicKey: pub),
        LicenseCheck.ok,
      );
      expect(target.readAsStringSync(), upgrade);
      await installLicenseText(good, target, _pcA, publicKey: pub);

      // A later bad one leaves the working license as it was.
      expect(
        await installLicenseText('{}', target, _pcA, publicKey: pub),
        LicenseCheck.broken,
      );
      expect(target.readAsStringSync(), good);
      // No half-written file is left beside it.
      expect(
        dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last),
        ['license.json'],
      );
    });
  });

  group('machine id', () {
    test(
      'is the first 16 lower case letters of the SHA-256 of MachineGuid',
      () async {
        const guid = 'D0B3C2A1-1111-4222-8333-ABCDEF012345';
        final full = await Sha256().hash(utf8.encode(guid));
        final hex = full.bytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        final id = machineId(readGuid: () => guid);
        expect(id, hex.substring(0, 16));
        expect(id, matches(RegExp(r'^[0-9a-f]{16}$')));
        expect(machineId(readGuid: () => guid), id);
        expect(machineId(readGuid: () => '$guid-2'), isNot(id));
      },
    );

    test('an unreadable MachineGuid is an error, never a made-up number', () {
      expect(() => machineId(readGuid: () => null), throwsStateError);
      expect(() => machineId(readGuid: () => '  '), throwsStateError);
    });
  });

  group('owner tools', () {
    test(
      'make_keys refuses to overwrite and never prints the private key',
      () async {
        final keyFile = '${dir.path}${Platform.pathSeparator}owner.key';
        final out = StringBuffer(), err = StringBuffer();
        expect(await make_keys.makeKeys([keyFile], out, err), 0);
        final saved = File(keyFile).readAsStringSync();
        expect(saved.trim(), isNotEmpty);
        expect(out.toString(), isNot(contains(saved.trim())));
        expect(err.toString(), isNot(contains(saved.trim())));
        expect(out.toString(), contains('Public key'));

        final out2 = StringBuffer(), err2 = StringBuffer();
        expect(await make_keys.makeKeys([keyFile], out2, err2), isNot(0));
        expect(File(keyFile).readAsStringSync(), saved);
        expect(
          out2.toString() + err2.toString(),
          isNot(contains(saved.trim())),
        );

        // A name that is not *.key could end up in git: refused.
        final other = '${dir.path}${Platform.pathSeparator}owner.txt';
        expect(
          await make_keys.makeKeys([other], StringBuffer(), err),
          isNot(0),
        );
        expect(File(other).existsSync(), isFalse);
        expect(await make_keys.makeKeys([], StringBuffer(), err), isNot(0));
      },
    );

    test('make_keys refuses a path inside a git work tree', () async {
      final repo = Directory('${dir.path}${Platform.pathSeparator}repo')
        ..createSync();
      Directory('${repo.path}${Platform.pathSeparator}.git').createSync();
      final deep =
          '${repo.path}${Platform.pathSeparator}sub'
          '${Platform.pathSeparator}owner.key';
      final out = StringBuffer(), err = StringBuffer();
      expect(await make_keys.makeKeys([deep], out, err), isNot(0));
      expect(err.toString(), contains('git work tree'));
      expect(File(deep).existsSync(), isFalse);
      expect(Directory(File(deep).parent.path).existsSync(), isFalse);
      expect(out.toString(), isEmpty);

      // A .git file (a worktree or submodule) counts as well.
      final tree = Directory('${dir.path}${Platform.pathSeparator}wt')
        ..createSync();
      File('${tree.path}${Platform.pathSeparator}.git').writeAsStringSync('x');
      final other = '${tree.path}${Platform.pathSeparator}owner.key';
      expect(
        await make_keys.makeKeys([other], StringBuffer(), StringBuffer()),
        isNot(0),
      );
      expect(File(other).existsSync(), isFalse);
    });

    test('make_keys removes a key file it could not finish writing', () async {
      final keyFile = '${dir.path}${Platform.pathSeparator}half.key';
      final out = StringBuffer(), err = StringBuffer();
      final code = await make_keys.makeKeys(
        [keyFile],
        out,
        err,
        write: (f, text) {
          f.writeAsStringSync('par');
          throw const FileSystemException('disk full');
        },
      );
      expect(code, isNot(0));
      expect(File(keyFile).existsSync(), isFalse);
      expect(out.toString(), isNot(contains('Public key')));
      // A second try works: nothing was left in the way.
      expect(
        await make_keys.makeKeys([keyFile], StringBuffer(), StringBuffer()),
        0,
      );
    });

    test(
      'make_license usage warns that a new tenant will not open old data',
      () async {
        final err = StringBuffer();
        expect(await make_license.makeLicense([], StringBuffer(), err), 2);
        expect(err.toString(), contains('new tenant id'));
        expect(err.toString(), contains('will not open the old database'));
      },
    );

    test(
      'a license made by make_license is ok in the app, a reset made by make_reset works',
      () async {
        final keyFile = '${dir.path}${Platform.pathSeparator}owner.key';
        final out = StringBuffer();
        await make_keys.makeKeys([keyFile], out, StringBuffer());
        final printed = RegExp(
          r'Public key: (\S+)',
        ).firstMatch(out.toString())!.group(1)!;
        final ownerPub = publicKeyFromBase64(printed);

        final licOut = '${dir.path}${Platform.pathSeparator}made.json';
        final msg = StringBuffer();
        expect(
          await make_license.makeLicense(
            [keyFile, 'new', 'صالون الأمل', 'online', _pcA, licOut],
            msg,
            StringBuffer(),
            now: DateTime.utc(2026, 12, 4, 10),
          ),
          0,
        );
        final r = await inspectLicense(File(licOut), _pcA, publicKey: ownerPub);
        expect(r.check, LicenseCheck.ok);
        expect(r.license!.edition, 'online');
        expect(r.license!.salonName, 'صالون الأمل');
        expect(r.license!.tenantId, hasLength(36)); // a made-up UUID
        expect(msg.toString(), contains(r.license!.tenantId));
        // The app's built-in key is not the owner's: this license is not ok there.
        expect(await checkLicense(File(licOut), _pcA), LicenseCheck.broken);
        expect(
          (await inspectLicense(File(licOut), _pcB, publicKey: ownerPub)).check,
          LicenseCheck.wrongPc,
        );

        // Bad arguments are refused and write nothing.
        for (final args in [
          <String>[],
          [keyFile, 'new', 'x', 'gold', _pcA, licOut],
          [keyFile, 'new', 'x', 'offline', 'short', licOut],
          [keyFile, '', 'x', 'offline', _pcA, licOut],
          [
            '${dir.path}${Platform.pathSeparator}none.key',
            'new',
            'x',
            'offline',
            _pcA,
            licOut,
          ],
        ]) {
          final before = File(licOut).readAsStringSync();
          expect(
            await make_license.makeLicense(
              args,
              StringBuffer(),
              StringBuffer(),
            ),
            isNot(0),
            reason: '$args',
          );
          expect(File(licOut).readAsStringSync(), before);
        }

        // A reset code from the tool opens the reset in the app.
        final db = AppDb.memory();
        addTearDown(db.close);
        final lock = AdminLock(db, FakeClock(DateTime.utc(2026, 12, 4, 10)));
        final rc = ResetCode(
          db,
          FakeClock(DateTime.utc(2026, 12, 4, 10)),
          lock,
          machineId: _pcA,
          publicKey: ownerPub,
        );
        final challenge = await rc.newChallenge();
        final code = StringBuffer();
        expect(
          await make_reset.makeReset(
            [keyFile, challenge, _pcA],
            code,
            StringBuffer(),
          ),
          0,
        );
        final res = await rc.redeem(
          code.toString().trim(),
          'new-pass',
          action: 'reset',
        );
        expect(res.status, ResetStatus.accepted);
        expect(await lock.unlock('new-pass', action: 'x'), isA<Unlocked>());

        expect(
          await make_reset.makeReset(
            [keyFile, 'zzz', _pcA],
            StringBuffer(),
            StringBuffer(),
          ),
          isNot(0),
        );
        expect(
          await make_reset.makeReset(
            [keyFile, challenge, 'bad'],
            StringBuffer(),
            StringBuffer(),
          ),
          isNot(0),
        );
        expect(
          await make_reset.makeReset([], StringBuffer(), StringBuffer()),
          isNot(0),
        );
      },
    );
  });

  group('reset code', () {
    late AppDb db;
    late FakeClock clock;
    late AdminLock lock;

    setUp(() async {
      db = AppDb.memory();
      clock = FakeClock(DateTime.utc(2026, 12, 4, 10));
      lock = AdminLock(db, clock);
      await lock.setPassword('old-pass');
    });
    tearDown(() => db.close());

    ResetCode service({
      String pc = _pcA,
      SimplePublicKey? key,
      Random? random,
    }) => ResetCode(
      db,
      clock,
      lock,
      machineId: pc,
      publicKey: key ?? pub,
      random: random,
    );

    /// What the owner's tool would give for [challenge] on [pc].
    Future<String> codeFor(
      String challenge,
      String pc, [
      SimpleKeyPair? by,
    ]) async => encodeResetCode(
      await signBytes(
        resetBytes(challenge: challenge, machineId: pc),
        by ?? pair,
      ),
    );

    Future<bool> oldPasswordWorks() async =>
        await lock.unlock('old-pass', action: 'check') is Unlocked;

    test('a fresh challenge is 128 random bits, shown in groups', () async {
      final rc = service();
      final seen = <String>{};
      for (var i = 0; i < 20; i++) {
        final c = await rc.newChallenge();
        expect(c, matches(RegExp(r'^([0-9a-f]{4}-){7}[0-9a-f]{4}$')));
        expect(normalizeChallenge(c), hasLength(32));
        seen.add(c);
      }
      expect(seen, hasLength(20));
    });

    test(
      'a reset code works once, only on its PC, and only for the shown challenge',
      () async {
        final rc = service();
        final first = await rc.newChallenge();
        final codeFirst = await codeFor(first, _pcA);

        // A fresh challenge replaces the old one: the old code is refused.
        final second = await rc.newChallenge();
        expect(second, isNot(first));
        expect(
          (await rc.redeem(codeFirst, 'brand-new', action: 'r')).status,
          ResetStatus.refused,
        );
        expect(await oldPasswordWorks(), isTrue);

        // Another PC: the same challenge, a code made for A, redeemed on B.
        final codeSecond = await codeFor(second, _pcA);
        final onB = service(pc: _pcB);
        expect(
          (await onB.redeem(codeSecond, 'brand-new', action: 'r')).status,
          ResetStatus.refused,
        );
        // A code made for B does not open A either.
        final forB = await codeFor(second, _pcB);
        expect(
          (await rc.redeem(forB, 'brand-new', action: 'r')).status,
          ResetStatus.refused,
        );
        expect(await oldPasswordWorks(), isTrue);

        // The right code for the shown challenge on its PC works.
        final ok = await rc.redeem(codeSecond, 'brand-new', action: 'r');
        expect(ok.status, ResetStatus.accepted);
        expect(await lock.unlock('brand-new', action: 'x'), isA<Unlocked>());
        expect(
          await lock.unlock('old-pass', action: 'x'),
          isA<WrongPassword>(),
        );

        // Once: the same code again, a new challenge with the same code, and a
        // restart of the app (new service, same database).
        expect(
          (await rc.redeem(codeSecond, 'again-1', action: 'r')).status,
          ResetStatus.refused,
        );
        await rc.newChallenge();
        expect(
          (await rc.redeem(codeSecond, 'again-2', action: 'r')).status,
          ResetStatus.refused,
        );
        expect(
          (await service().redeem(codeSecond, 'again-3', action: 'r')).status,
          ResetStatus.refused,
        );
        // Even when the used challenge is put back as the shown one, the saved
        // used list refuses it.
        await writeSetting(
          db,
          'adminResetChallenge',
          normalizeChallenge(second),
        );
        expect(
          (await service().redeem(codeSecond, 'again-4', action: 'r')).status,
          ResetStatus.refused,
        );
        expect(await lock.unlock('brand-new', action: 'x'), isA<Unlocked>());
      },
    );

    test(
      'a code for a challenge never shown, or signed by another key, is refused',
      () async {
        final rc = service();
        final shown = await rc.newChallenge();
        expect(
          (await rc.redeem(
            await codeFor('0' * 32, _pcA),
            'brand-new',
            action: 'r',
          )).status,
          ResetStatus.refused,
        );
        final other = await Ed25519().newKeyPair();
        expect(
          (await rc.redeem(
            await codeFor(shown, _pcA, other),
            'brand-new',
            action: 'r',
          )).status,
          ResetStatus.refused,
        );
        // A license signature is not a reset code, even over the same words.
        final lic = encodeResetCode(
          await signBytes(
            licenseBytes(
              tenantId: normalizeChallenge(shown),
              salonName: _pcA,
              edition: 'offline',
              machineId: _pcA,
              issued: _issued,
            ),
            pair,
          ),
        );
        expect(
          (await rc.redeem(lic, 'brand-new', action: 'r')).status,
          ResetStatus.refused,
        );
        expect(await oldPasswordWorks(), isTrue);
      },
    );

    test(
      'a code is read with spaces, new lines and a challenge typed in capitals',
      () async {
        final rc = service();
        final c = await rc.newChallenge();
        final code = await codeFor(c, _pcA);
        final spaced = '  ${code.substring(0, 20)}\n ${code.substring(20)}\r\n';
        expect(
          (await rc.redeem(spaced, 'spaced-pw', action: 'r')).status,
          ResetStatus.accepted,
        );
        // The owner may type the challenge in capitals into the tool.
        final c2 = await rc.newChallenge();
        final code2 = await codeFor(c2.toUpperCase(), _pcA);
        expect(
          (await rc.redeem(code2, 'caps-pw', action: 'r')).status,
          ResetStatus.accepted,
        );
      },
    );

    test(
      'wrong, malformed or empty codes get the same plain refusal and never crash',
      () async {
        final rc = service();
        final c = await rc.newChallenge();
        final good = await codeFor(c, _pcA);
        final flipped =
            good.substring(0, 5) +
            (good[5] == 'A' ? 'B' : 'A') +
            good.substring(6);
        final bad = <String>[
          '',
          '   ',
          'abc',
          'not base64 !!',
          'AAAA',
          base64Url.encode(List.filled(64, 0)),
          base64Url.encode(List.filled(63, 7)),
          flipped,
          '$good$good',
          'A' * 20000,
          '\u0000\u0001',
          'صالون',
          good.substring(0, good.length - 1),
        ];
        final answers = <Object>{};
        var tries = 0;
        for (final code in bad) {
          // Keep the attempt cap out of this test: it has its own test.
          await writeSetting(db, 'adminResetFails', '0');
          final r = await rc.redeem(code, 'new-pass-1', action: 'r');
          answers.add((r.status, r.minutes));
          expect(
            r.status,
            ResetStatus.refused,
            reason:
                'code "${code.length > 40 ? '${code.substring(0, 40)}...' : code}"',
          );
          expect(await oldPasswordWorks(), isTrue);
          tries++;
        }
        // One identical answer for every kind of mistake.
        expect(answers, hasLength(1), reason: '$tries codes');
        // No challenge on screen at all: refused the same way.
        await writeSetting(db, 'adminResetFails', '0');
        await writeSetting(db, 'adminResetChallenge', '');
        final none = await rc.redeem(good, 'x-pass', action: 'r');
        expect((none.status, none.minutes), answers.single);
      },
    );

    test(
      'five wrong codes lock the reset for 10 minutes, even for the right code',
      () async {
        final rc = service();
        final c = await rc.newChallenge();
        final good = await codeFor(c, _pcA);
        for (var i = 0; i < 4; i++) {
          expect(
            (await rc.redeem('wrong-$i', 'brand-new', action: 'r')).status,
            ResetStatus.refused,
          );
        }
        final fifth = await rc.redeem('wrong-4', 'brand-new', action: 'r');
        expect(fifth.status, ResetStatus.locked);
        expect(fifth.minutes, ResetCode.lockMinutes);

        // The right code is not even looked at while locked.
        final locked = await rc.redeem(good, 'brand-new', action: 'r');
        expect(locked.status, ResetStatus.locked);
        expect(await oldPasswordWorks(), isTrue);
        // The wait is saved: a restart does not clear it, and a new challenge
        // does not either.
        final again = service();
        expect(
          (await again.redeem(good, 'brand-new', action: 'r')).status,
          ResetStatus.locked,
        );
        await again.newChallenge();
        expect(
          (await again.redeem(good, 'brand-new', action: 'r')).status,
          ResetStatus.locked,
        );

        // A shorter wait is shown as the minutes that are left.
        clock.now = clock.now.add(const Duration(minutes: 7));
        final left = await again.redeem('wrong', 'brand-new', action: 'r');
        expect(left.status, ResetStatus.locked);
        expect(left.minutes, 3);

        // After the 10 minutes the right code works.
        clock.now = clock.now.add(const Duration(minutes: 4));
        final c3 = await again.newChallenge();
        final code3 = await codeFor(c3, _pcA);
        expect(
          (await again.redeem(code3, 'brand-new', action: 'r')).status,
          ResetStatus.accepted,
        );
      },
    );

    test('wrong tries are counted together across restarts', () async {
      await service().newChallenge();
      for (var i = 0; i < 3; i++) {
        await service().redeem('w$i', 'brand-new', action: 'r');
      }
      expect(
        (await service().redeem('w3', 'brand-new', action: 'r')).status,
        ResetStatus.refused,
      );
      expect(
        (await service().redeem('w4', 'brand-new', action: 'r')).status,
        ResetStatus.locked,
      );
    });

    test(
      'a too short new password is refused before the code is spent or counted',
      () async {
        final rc = service();
        final c = await rc.newChallenge();
        final code = await codeFor(c, _pcA);
        await expectLater(
          rc.redeem(code, 'abc', action: 'r'),
          throwsArgumentError,
        );
        expect(await readSetting(db, 'adminResetFails') ?? '0', '0');
        expect(await oldPasswordWorks(), isTrue);
        expect(
          (await rc.redeem(code, 'abcd', action: 'r')).status,
          ResetStatus.accepted,
        );
      },
    );

    test(
      'a good reset clears the admin lockout at once, a wrong code does not',
      () async {
        for (var i = 0; i < 5; i++) {
          await lock.unlock('wrong-$i', action: 'x');
        }
        expect(await lock.unlock('old-pass', action: 'x'), isA<LockedOut>());
        expect(await readSetting(db, 'adminLockUntil'), isNot('0'));

        final rc = service();
        final c = await rc.newChallenge();
        // A wrong code leaves the lock where it was.
        expect(
          (await rc.redeem('wrong', 'brand-new', action: 'r')).status,
          ResetStatus.refused,
        );
        expect(await lock.unlock('old-pass', action: 'x'), isA<LockedOut>());
        expect(await readSetting(db, 'adminLockUntil'), isNot('0'));

        // The right code sets the password and opens the lock together.
        expect(
          (await rc.redeem(
            await codeFor(c, _pcA),
            'brand-new',
            action: 'r',
          )).status,
          ResetStatus.accepted,
        );
        expect(await readSetting(db, 'adminFails'), '0');
        expect(await readSetting(db, 'adminLockUntil'), '0');
        expect(await lock.unlock('brand-new', action: 'x'), isA<Unlocked>());
      },
    );

    test(
      'a good reset also forgets the wrong passwords counted so far',
      () async {
        for (var i = 0; i < 3; i++) {
          await lock.unlock('wrong-$i', action: 'x');
        }
        expect(await readSetting(db, 'adminFails'), '3');
        final rc = service();
        final c = await rc.newChallenge();
        expect(
          (await rc.redeem(
            await codeFor(c, _pcA),
            'brand-new',
            action: 'r',
          )).status,
          ResetStatus.accepted,
        );
        expect(await readSetting(db, 'adminFails'), '0');
        // The count starts again: four wrong tries do not lock.
        for (var i = 0; i < 4; i++) {
          expect(
            await lock.unlock('wrong-$i', action: 'x'),
            isA<WrongPassword>(),
          );
        }
      },
    );

    test(
      'a reset opens no screen and writes the audit log; reset keys stay on the device',
      () async {
        final rc = service();
        final c = await rc.newChallenge();
        await rc.redeem('wrong', 'brand-new', action: 'reset-action');
        await rc.redeem(
          await codeFor(c, _pcA),
          'brand-new',
          action: 'reset-action',
        );
        for (final scope in [
          AdminScope.cuts,
          AdminScope.money,
          AdminScope.settings,
          AdminScope.staff,
        ]) {
          expect(lock.isOpen(scope), isFalse);
        }
        final rows = await (db.select(
          db.auditLog,
        )..where((a) => a.action.equals('reset-action'))).get();
        expect(rows.map((r) => r.ok), [false, true]);
        // Every key the reset writes starts with admin (never synced).
        final keys = (await db.select(db.settings).get()).map((s) => s.key);
        for (final k in keys.where((k) => k.toLowerCase().contains('reset'))) {
          expect(k, startsWith('admin'));
        }
      },
    );
  });
}
