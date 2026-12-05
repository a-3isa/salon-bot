import 'dart:async';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../core/clock.dart';
import '../data/settings_repo.dart';
import '../db/app_db.dart';
import 'admin_lock.dart';
import 'signing.dart';

enum ResetStatus {
  /// The code was good: the new password is saved.
  accepted,

  /// Not accepted. One answer for every reason (wrong, old, other PC,
  /// already used, malformed, empty), so a guess learns nothing.
  refused,

  /// Too many wrong tries: nothing is looked at until [ResetResult.minutes]
  /// have passed.
  locked,
}

class ResetResult {
  const ResetResult(this.status, {this.minutes = 0});

  final ResetStatus status;

  /// Whole minutes left (only with [ResetStatus.locked]).
  final int minutes;
}

/// The one-time password reset.
///
/// The app makes a random challenge and shows it ([newChallenge]). The owner
/// signs challenge plus this PC's number with the private key (tool/
/// make_reset.dart) and sends the code. [redeem] checks that signature with
/// the public key, sets the new admin password and spends the challenge.
///
/// - The code only fits the challenge shown last, so a fresh challenge makes
///   every older code useless.
/// - It only fits this PC (the PC's number is in the signed bytes).
/// - It works once: a spent challenge is saved (`adminResetUsed:<challenge>`)
///   and refused forever, also after a restart.
/// - 5 wrong tries lock the reset for 10 minutes, saved like the password
///   lockout, so closing the app does not give the tries back.
///
/// Every key written here starts with `admin`: like the password hash it
/// must never leave the device. Exactly one instance per app, like
/// [AdminLock]. Nothing here opens an admin screen.
class ResetCode {
  ResetCode(
    this._db,
    this._clock,
    this._lock, {
    required this.machineId,
    required this.publicKey,
    this.random,
  });

  static const maxTries = 5;
  static const lockMinutes = 10;

  static const _challengeKey = 'adminResetChallenge';
  static const _failsKey = 'adminResetFails';
  static const _lockKey = 'adminResetLockUntil';
  static const _usedPrefix = 'adminResetUsed:';

  final AppDb _db;
  final Clock _clock;
  final AdminLock _lock;

  /// This PC's number: part of what the owner signs.
  final String machineId;

  /// The owner's public key. The app holds no private key.
  final SimplePublicKey publicKey;

  /// Where challenges come from (a secure random unless a test gives one).
  final Random? random;

  Future<void> _queue = Future.value();

  /// Makes a new challenge, saves it as the only one that counts and returns
  /// it as shown to the person (`ab12-cd34-...`). Call it every time the
  /// reset screen opens.
  Future<String> newChallenge() async {
    final c = newChallengeHex(random);
    await writeSetting(_db, _challengeKey, c);
    return showChallenge(c);
  }

  /// Tries [code] and, when it is good, sets [newPassword]. [action] is
  /// written to the audit log (never the password or the code). Throws
  /// [ArgumentError] for a password shorter than 4 characters, before the
  /// code is looked at, spent or counted.
  Future<ResetResult> redeem(
    String code,
    String newPassword, {
    required String action,
  }) async {
    if (newPassword.length < 4) {
      throw ArgumentError('password too short (minimum 4 characters)');
    }
    // One try at a time, so the counter cannot be raced and a code cannot be
    // spent twice.
    final run = _queue.then((_) => _redeem(code, newPassword, action));
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return await run;
  }

  Future<ResetResult> _redeem(
    String code,
    String newPassword,
    String action,
  ) async {
    final now = _clock.nowUtc().millisecondsSinceEpoch;
    const lockMs = lockMinutes * 60000;
    var fails = await _readInt(_failsKey);
    var lockUntil = await _readInt(_lockKey);

    if (lockUntil > now) {
      if (lockUntil - now > lockMs) {
        // The PC clock went back: restart the wait at a full 10 minutes.
        lockUntil = now + lockMs;
        await writeSetting(_db, _lockKey, '$lockUntil');
      }
      await _log(action, false, now);
      return ResetResult(
        ResetStatus.locked,
        minutes: ((lockUntil - now + 59999) ~/ 60000).clamp(1, lockMinutes),
      );
    }
    if (lockUntil != 0) {
      await writeSetting(_db, _lockKey, '0');
      await writeSetting(_db, _failsKey, '0');
      fails = 0;
    }

    final challenge = await _shownChallenge();
    if (challenge != null && await _good(code, challenge)) {
      // Spend it first: whatever happens next, this code never works again.
      await _db.transaction(() async {
        await writeSetting(_db, '$_usedPrefix$challenge', '1');
        await writeSetting(_db, _challengeKey, '');
        if (fails != 0) await writeSetting(_db, _failsKey, '0');
        // The person who forgot the password has usually locked the admin
        // by guessing: the new password must work at once. (Only an accepted
        // code does this; a wrong one never touches the password lockout.)
        await writeSetting(_db, 'adminFails', '0');
        await writeSetting(_db, 'adminLockUntil', '0');
      });
      await _lock.setPassword(newPassword);
      await _log(action, true, now);
      return const ResetResult(ResetStatus.accepted);
    }

    fails++;
    await _log(action, false, now);
    if (fails >= maxTries) {
      await writeSetting(_db, _lockKey, '${now + lockMs}');
      await writeSetting(_db, _failsKey, '0');
      return const ResetResult(ResetStatus.locked, minutes: lockMinutes);
    }
    await writeSetting(_db, _failsKey, '$fails');
    return const ResetResult(ResetStatus.refused);
  }

  /// The challenge on screen, or null when none is shown or it was spent.
  Future<String?> _shownChallenge() async {
    final c = await readSetting(_db, _challengeKey);
    if (c == null || !isChallenge(c)) return null;
    if (await readSetting(_db, '$_usedPrefix$c') != null) return null;
    return c;
  }

  Future<bool> _good(String code, String challenge) async {
    final signature = decodeResetCode(code);
    if (signature == null) return false;
    return verifyBytes(
      resetBytes(challenge: challenge, machineId: machineId),
      signature,
      publicKey,
    );
  }

  Future<int> _readInt(String key) async =>
      int.tryParse(await readSetting(_db, key) ?? '') ?? 0;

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
