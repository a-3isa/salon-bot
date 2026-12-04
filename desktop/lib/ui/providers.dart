import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../data/settings_repo.dart';
import '../db/app_db.dart';
import '../security/admin_lock.dart';

/// The open database. main.dart and tests override it.
final dbProvider = Provider<AppDb>(
  (ref) => throw StateError('dbProvider must be overridden'),
);

/// Source of time. Tests override it with a FakeClock.
final clockProvider = Provider<Clock>((ref) => const SystemClock());

/// The one admin lock of the app (its try counter lives in the instance).
final adminLockProvider = Provider<AdminLock>(
  (ref) => AdminLock(ref.watch(dbProvider), ref.watch(clockProvider)),
);

/// The salon's settings, read once. After saving settings call
/// `ref.invalidate(settingsProvider)`. (A database stream would leave a
/// zero-length timer behind in widget tests, so this reads once.)
final settingsProvider = FutureProvider<SalonSettings>(
  (ref) => SettingsRepo(ref.watch(dbProvider)).load(),
);
