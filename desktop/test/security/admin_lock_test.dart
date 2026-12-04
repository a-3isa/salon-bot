import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/db/app_db.dart';
import 'package:salon_desk/security/admin_lock.dart';

void main() {
  late AppDb db;
  late FakeClock clock;
  late AdminLock lock;

  setUp(() async {
    db = AppDb.memory();
    clock = FakeClock(DateTime.utc(2026, 5, 10, 12));
    lock = AdminLock(db, clock);
    await lock.setPassword('secret-pass');
  });

  tearDown(() => db.close());

  Future<UnlockResult> wrong() => lock.unlock('nope', action: 'try');

  Future<void> fiveWrong(AdminLock l) async {
    for (var i = 0; i < 5; i++) {
      await l.unlock('nope', action: 'try');
    }
  }

  test('stored value is a salted Argon2id hash and not the password', () async {
    final stored = (await readSetting(db, 'adminHash'))!;
    expect(stored, isNot(contains('secret-pass')));
    expect(stored, startsWith('argon2id:m=19456,t=2,p=1:'));
    // Same password again: a new random salt gives a different value.
    await lock.setPassword('secret-pass');
    expect(await readSetting(db, 'adminHash'), isNot(stored));
    expect(await lock.unlock('secret-pass', action: 'a'), isA<Unlocked>());
  });

  test(
    '5 wrong tries return LockedOut(10), also after the app restarts',
    () async {
      for (var i = 1; i <= 4; i++) {
        final r = await wrong();
        expect(r, isA<WrongPassword>());
        expect((r as WrongPassword).left, 5 - i);
      }
      final fifth = await wrong();
      expect(fifth, isA<LockedOut>());
      expect((fifth as LockedOut).minutes, 10);

      final restarted = AdminLock(db, clock);
      final r = await restarted.unlock('secret-pass', action: 'a');
      expect(r, isA<LockedOut>());
    },
  );

  test('the right password during lockout is still refused; it works after 10 '
      'minutes', () async {
    await fiveWrong(lock);
    clock.now = clock.now.add(const Duration(minutes: 5));
    final mid = await lock.unlock('secret-pass', action: 'a');
    expect(mid, isA<LockedOut>());
    expect((mid as LockedOut).minutes, 5);
    clock.now = clock.now.add(const Duration(minutes: 5, seconds: 1));
    expect(await lock.unlock('secret-pass', action: 'a'), isA<Unlocked>());
    // The counter was reset: a wrong try has 4 left again.
    expect(((await wrong()) as WrongPassword).left, 4);
  });

  test('a right password resets the wrong counter', () async {
    await wrong();
    await wrong();
    await lock.unlock('secret-pass', action: 'a');
    expect(((await wrong()) as WrongPassword).left, 4);
  });

  test(
    'after moving the PC clock back one hour during lockout, the password '
    'is still refused and LockedOut never shows more than 10 minutes',
    () async {
      await fiveWrong(lock);
      clock.now = clock.now.subtract(const Duration(hours: 1));
      Future<int> minutes() async {
        final r = await lock.unlock('secret-pass', action: 'a');
        expect(r, isA<LockedOut>());
        return (r as LockedOut).minutes;
      }

      // The wait restarts at a full 10 minutes.
      expect(await minutes(), 10);
      // After a restart, with the clock still back.
      final again = await AdminLock(
        db,
        clock,
      ).unlock('secret-pass', action: 'a');
      expect((again as LockedOut).minutes, 10);
      // Small steps: the minutes go down.
      clock.now = clock.now.add(const Duration(minutes: 3));
      expect(await minutes(), 7);
      clock.now = clock.now.add(const Duration(minutes: 4));
      expect(await minutes(), 3);
      clock.now = clock.now.add(const Duration(minutes: 2, seconds: 30));
      expect(await minutes(), 1);
      // 10 real minutes after the setback it unlocks.
      clock.now = DateTime.utc(2026, 5, 10, 11, 10, 1);
      expect(await lock.unlock('secret-pass', action: 'a'), isA<Unlocked>());
    },
  );

  test('a clock set back does not keep a scope open', () async {
    await lock.unlock('secret-pass', action: 'a', scope: 'cuts');
    clock.now = clock.now.subtract(const Duration(hours: 1));
    expect(lock.isOpen('cuts'), isFalse);
  });

  test('a damaged stored hash is a wrong try with one audit row', () async {
    await writeSetting(db, 'adminHash', 'argon2id:m=19456,t=2,p=1:@@@:@@@');
    final r = await wrong();
    expect(r, isA<WrongPassword>());
    expect((r as WrongPassword).left, 4);
    final rows = await db.select(db.auditLog).get();
    expect(rows.length, 1);
    expect(rows.single.ok, isFalse);
  });

  test('the stored hash equals Argon2id computed directly', () async {
    final stored = (await readSetting(db, 'adminHash'))!.split(':');
    final salt = base64Decode(stored[2]);
    final key = await Argon2id(
      memory: 19456,
      parallelism: 1,
      iterations: 2,
      hashLength: 32,
    ).deriveKeyFromPassword(password: 'secret-pass', nonce: salt);
    expect(base64Encode(await key.extractBytes()), stored[3]);
    expect(salt.length, 16);
  });

  test('two unlock calls started together each count one try', () async {
    final results = await Future.wait([
      for (var i = 0; i < 6; i++) lock.unlock('nope', action: 'try'),
    ]);
    expect(results.take(4).map((r) => (r as WrongPassword).left).toList(), [
      4,
      3,
      2,
      1,
    ]);
    expect(results[4], isA<LockedOut>());
    expect(results[5], isA<LockedOut>());
    expect((await db.select(db.auditLog).get()).length, 6);
  });

  test('a 4 character password is accepted', () async {
    await lock.setPassword('abcd');
    expect(await lock.unlock('abcd', action: 'a'), isA<Unlocked>());
  });

  test('an open scope closes after 5 minutes without touch', () async {
    expect(lock.isOpen('cuts'), isFalse);
    await lock.unlock('secret-pass', action: 'a', scope: 'cuts');
    expect(lock.isOpen('cuts'), isTrue);
    expect(lock.isOpen('money'), isFalse);
    clock.now = clock.now.add(const Duration(minutes: 4));
    expect(lock.isOpen('cuts'), isTrue);
    lock.touch('cuts');
    clock.now = clock.now.add(const Duration(minutes: 4));
    expect(lock.isOpen('cuts'), isTrue);
    clock.now = clock.now.add(const Duration(minutes: 2));
    expect(lock.isOpen('cuts'), isFalse);
  });

  test('a wrong password does not open the scope', () async {
    await lock.unlock('nope', action: 'a', scope: 'money');
    expect(lock.isOpen('money'), isFalse);
  });

  test('close("cuts") locks it again', () async {
    await lock.unlock('secret-pass', action: 'a', scope: 'cuts');
    lock.close('cuts');
    expect(lock.isOpen('cuts'), isFalse);
  });

  test(
    'every try, right or wrong, adds one auditLog row with the action',
    () async {
      await lock.unlock('nope', action: 'cut.delete');
      await lock.unlock('secret-pass', action: 'money.open');
      final rows = await db.select(db.auditLog).get();
      expect(rows.map((r) => r.action).toList(), ['cut.delete', 'money.open']);
      expect(rows.map((r) => r.ok).toList(), [false, true]);
      // Each of 5 wrong tries adds exactly one row.
      for (var i = 1; i <= 5; i++) {
        await lock.unlock('nope', action: 'w$i');
        expect((await db.select(db.auditLog).get()).length, 2 + i);
      }
      // A try refused during lockout also adds one row, with ok false.
      await lock.unlock('secret-pass', action: 'refused');
      final after = await db.select(db.auditLog).get();
      expect(after.length, 8);
      expect(after.last.action, 'refused');
      expect(after.last.ok, isFalse);
      expect(after.any((r) => r.action.contains('secret-pass')), isFalse);
    },
  );

  test('a password shorter than 4 characters is refused', () async {
    expect(() => lock.setPassword('abc'), throwsArgumentError);
    // The old password still works.
    expect(await lock.unlock('secret-pass', action: 'a'), isA<Unlocked>());
  });
}
