import '../core/clock.dart';
import 'backup_service.dart' show BackupOutcome;

/// How the backups are doing, for the warning strip of the shell.
enum BackupHealth {
  /// Nothing to say.
  fine,

  /// The last attempt failed.
  failed,

  /// The last good backup is older than 2 work days.
  tooOld,
}

/// A good backup older than this many work days is too old.
const int backupMaxAgeWorkDays = 2;

/// Judges the backups. A failed last attempt ([lastOutcome], what the service
/// last tried; "busy" is not a failure) wins; otherwise a [lastGood] backup
/// from more than [backupMaxAgeWorkDays] work days before [nowUtc] warns. No
/// backup yet and no attempt yet is fine: the first one is made at start.
/// Work days change at [dayStartMinute], like everywhere in the app.
BackupHealth backupHealth({
  required DateTime nowUtc,
  required DateTime? lastGood,
  BackupOutcome? lastOutcome,
  required int dayStartMinute,
}) {
  if (lastOutcome != null &&
      lastOutcome != BackupOutcome.ok &&
      lastOutcome != BackupOutcome.busy) {
    return BackupHealth.failed;
  }
  if (lastGood == null) return BackupHealth.fine;
  final today = _day(
    businessDate(nowUtc.toLocal(), dayStartMinute: dayStartMinute),
  );
  final then = _day(
    businessDate(lastGood.toLocal(), dayStartMinute: dayStartMinute),
  );
  return today.difference(then).inDays > backupMaxAgeWorkDays
      ? BackupHealth.tooOld
      : BackupHealth.fine;
}

DateTime _day(String iso) => DateTime.utc(
  int.parse(iso.substring(0, 4)),
  int.parse(iso.substring(5, 7)),
  int.parse(iso.substring(8, 10)),
);
