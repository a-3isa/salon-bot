import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../core/clock.dart';
import '../data/settings_repo.dart';
import '../db/app_db.dart';

/// Scopes the admin can open: each is locked on its own.
class AdminScope {
  static const cuts = 'cuts';
  static const money = 'money';
  static const settings = 'settings';
  static const staff = 'staff';
}

sealed class UnlockResult {
  const UnlockResult();
}

class Unlocked extends UnlockResult {
  const Unlocked();
}

class WrongPassword extends UnlockResult {
  const WrongPassword(this.left);

  /// Wrong tries left before the lockout starts.
  final int left;
}

class LockedOut extends UnlockResult {
  const LockedOut(this.minutes);

  /// Whole minutes left, rounded up, never more than [AdminLock.lockMinutes].
  final int minutes;
}

const _memoryKiB = 19456; // 19 MB
const _iterations = 2;
const _parallelism = 1;
const _hashLength = 32;
const _saltLength = 16;
const _prefix = 'argon2id:m=$_memoryKiB,t=$_iterations,p=$_parallelism';

/// The admin password lock.
///
/// The password is saved only as a salted Argon2id hash in the settings table
/// (key `adminHash`). Wrong tries and the lockout end are saved too
/// (`adminFails`, `adminLockUntil`). If the PC clock is moved back so the
/// lockout end is more than a full lockout away, the wait restarts at a full
/// lockout, so moving the clock back cannot shorten it.
/// Open scopes live in memory only.
///
/// Notes:
/// - Exactly one AdminLock per app: the try counter is serialized inside the
///   instance only.
/// - `adminHash` and the other `admin*` settings must never be synced
///   (the spec keeps the password out of Supabase).
/// - [setPassword] has no guard: the UI must check the old password or the
///   reset code first.
/// - Moving the PC clock forward ends a lockout at once (accepted by spec).
///   Moving it back restarts the wait at a full 10 minutes.
class AdminLock {
  AdminLock(this._db, this._clock);

  static const maxTries = 5;
  static const lockMinutes = 10;
  static const idleMinutes = 5;

  final AppDb _db;
  final Clock _clock;
  final Map<String, DateTime> _touched = {};
  Future<void> _queue = Future.value();

  /// Saves a new password. Throws [ArgumentError] when it is shorter than 4
  /// characters. The message never contains the password.
  Future<void> setPassword(String password) async {
    if (password.length < 4) {
      throw ArgumentError('password too short (minimum 4 characters)');
    }
    final salt = _randomSalt();
    final hash = await Isolate.run(() => _hash(password, salt));
    await writeSetting(
      _db,
      'adminHash',
      '$_prefix:${base64Encode(salt)}:${base64Encode(hash)}',
    );
  }

  /// Checks [password]. [action] is written to the audit log (never the
  /// password). On success with a [scope], that scope opens.
  Future<UnlockResult> unlock(
    String password, {
    required String action,
    String? scope,
  }) {
    // One try at a time, so the counter cannot be raced.
    final run = _queue.then((_) => _unlock(password, action, scope));
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  bool isOpen(String scope) {
    final t = _touched[scope];
    if (t == null) return false;
    final d = _clock.nowUtc().difference(t);
    // A clock set back counts as closed.
    return !d.isNegative && d < const Duration(minutes: idleMinutes);
  }

  void touch(String scope) {
    if (isOpen(scope)) _touched[scope] = _clock.nowUtc();
  }

  void close(String scope) => _touched.remove(scope);

  Future<UnlockResult> _unlock(
    String password,
    String action,
    String? scope,
  ) async {
    final now = _clock.nowUtc().millisecondsSinceEpoch;
    const lockMs = lockMinutes * 60000;

    var fails = await _readInt('adminFails');
    var lockUntil = await _readInt('adminLockUntil');

    if (lockUntil > now) {
      if (lockUntil - now > lockMs) {
        // The PC clock went back: restart the wait at a full 10 minutes.
        lockUntil = now + lockMs;
        await writeSetting(_db, 'adminLockUntil', '$lockUntil');
      }
      await _log(action, false, now);
      return LockedOut(_minutesLeft(lockUntil - now));
    }
    if (lockUntil != 0) {
      // The lockout is over.
      await writeSetting(_db, 'adminLockUntil', '0');
      await writeSetting(_db, 'adminFails', '0');
      fails = 0;
    }

    if (await _matches(password)) {
      if (fails != 0) await writeSetting(_db, 'adminFails', '0');
      await _log(action, true, now);
      if (scope != null) _touched[scope] = _clock.nowUtc();
      return const Unlocked();
    }

    fails++;
    await _log(action, false, now);
    if (fails >= maxTries) {
      final until = now + const Duration(minutes: lockMinutes).inMilliseconds;
      await writeSetting(_db, 'adminLockUntil', '$until');
      await writeSetting(_db, 'adminFails', '0');
      return const LockedOut(lockMinutes);
    }
    await writeSetting(_db, 'adminFails', '$fails');
    return WrongPassword(maxTries - fails);
  }

  int _minutesLeft(int millis) {
    final m = (millis + 59999) ~/ 60000;
    return m.clamp(1, lockMinutes);
  }

  Future<int> _readInt(String key) async =>
      int.tryParse(await readSetting(_db, key) ?? '') ?? 0;

  Future<bool> _matches(String password) async {
    try {
      final stored = await readSetting(_db, 'adminHash');
      if (stored == null) return false;
      final parts = stored.split(':');
      if (parts.length != 4 || '${parts[0]}:${parts[1]}' != _prefix) {
        return false;
      }
      final salt = base64Decode(parts[2]);
      final expected = base64Decode(parts[3]);
      final actual = await Isolate.run(() => _hash(password, salt));
      return _constantTimeEquals(actual, expected);
    } catch (_) {
      // A damaged hash or a failed hash run is a wrong try, never a crash.
      return false;
    }
  }

  Future<void> _log(String action, bool ok, int atMillis) => _db
      .into(_db.auditLog)
      .insert(
        AuditLogCompanion.insert(
          at: DateTime.fromMillisecondsSinceEpoch(atMillis, isUtc: true),
          action: action,
          ok: ok,
        ),
      );
}

List<int> _randomSalt() {
  final r = Random.secure();
  return List<int>.generate(_saltLength, (_) => r.nextInt(256));
}

/// Runs inside an isolate: only plain values go in and out.
Future<List<int>> _hash(String password, List<int> salt) async {
  final algo = Argon2id(
    memory: _memoryKiB,
    parallelism: _parallelism,
    iterations: _iterations,
    hashLength: _hashLength,
  );
  final key = await algo.deriveKeyFromPassword(password: password, nonce: salt);
  return key.extractBytes();
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  var diff = a.length ^ b.length;
  final n = min(a.length, b.length);
  for (var i = 0; i < n; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
