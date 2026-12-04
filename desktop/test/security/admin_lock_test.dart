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
      final r = await lock.unlock('secret-pass', action: 'a');
      expect(r, isA<LockedOut>());
      expect((r as LockedOut).minutes, lessThanOrEqualTo(10));
      // Also after a restart, with the clock still back.
      final again = await AdminLock(
        db,
        clock,
      ).unlock('secret-pass', action: 'a');
      expect(again, isA<LockedOut>());
      expect((again as LockedOut).minutes, lessThanOrEqualTo(10));
      // Real time passing past the lockout (clock back at its old value plus
      // 10 minutes) opens it.
      clock.now = DateTime.utc(2026, 5, 10, 12, 10, 1);
      expect(await lock.unlock('secret-pass', action: 'a'), isA<Unlocked>());
    },
  );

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
      // A try refused during lockout also adds one row.
      await fiveWrong(lock);
      final before = (await db.select(db.auditLog).get()).length;
      await lock.unlock('secret-pass', action: 'refused');
      final after = await db.select(db.auditLog).get();
      expect(after.length, before + 1);
      expect(after.any((r) => r.action.contains('secret-pass')), isFalse);
    },
  );

  test('a password shorter than 4 characters is refused', () async {
    expect(() => lock.setPassword('abc'), throwsArgumentError);
    // The old password still works.
    expect(await lock.unlock('secret-pass', action: 'a'), isA<Unlocked>());
  });
}
