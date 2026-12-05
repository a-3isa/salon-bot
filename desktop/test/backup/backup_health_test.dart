import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/backup/backup_health.dart';
import 'package:salon_desk/backup/backup_service.dart';

void main() {
  final now = DateTime.utc(2026, 12, 10, 12);
  BackupHealth h({DateTime? last, BackupOutcome? outcome}) => backupHealth(
    nowUtc: now,
    lastGood: last,
    lastOutcome: outcome,
    dayStartMinute: 360,
  );

  test('a fresh start with no backup yet and no attempt is fine', () {
    expect(h(), BackupHealth.fine);
  });

  test('a backup of today or yesterday is fine', () {
    expect(h(last: now), BackupHealth.fine);
    expect(h(last: now.subtract(const Duration(days: 1))), BackupHealth.fine);
    expect(h(last: now.subtract(const Duration(days: 2))), BackupHealth.fine);
  });

  test('a good backup older than 2 work days warns', () {
    expect(h(last: now.subtract(const Duration(days: 3))), BackupHealth.tooOld);
    expect(
      h(last: now.subtract(const Duration(days: 30))),
      BackupHealth.tooOld,
    );
  });

  test('the work day changes at the day start, not at midnight', () {
    // 2026-12-10 05:00 local still belongs to 2026-12-09. A backup made on
    // 2026-12-07 at 07:00 is 2 work days old: fine. One a day earlier is not.
    final early = DateTime(2026, 12, 10, 5).toUtc();
    expect(
      backupHealth(
        nowUtc: early,
        lastGood: DateTime(2026, 12, 7, 7).toUtc(),
        dayStartMinute: 360,
      ),
      BackupHealth.fine,
    );
    expect(
      backupHealth(
        nowUtc: early,
        lastGood: DateTime(2026, 12, 6, 7).toUtc(),
        dayStartMinute: 360,
      ),
      BackupHealth.tooOld,
    );
  });

  test('a failed last attempt warns even when the last good one is today', () {
    for (final o in BackupOutcome.values) {
      final r = h(last: now, outcome: o);
      if (o == BackupOutcome.ok || o == BackupOutcome.busy) {
        expect(r, BackupHealth.fine, reason: '$o');
      } else {
        expect(r, BackupHealth.failed, reason: '$o');
      }
    }
  });

  test('a failed attempt with no good backup at all warns', () {
    expect(h(outcome: BackupOutcome.noFolder), BackupHealth.failed);
  });

  test('failed wins over too old', () {
    expect(
      h(
        last: now.subtract(const Duration(days: 9)),
        outcome: BackupOutcome.folderMissing,
      ),
      BackupHealth.failed,
    );
  });
}
