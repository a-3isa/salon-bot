import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../core/payout.dart';
import '../db/app_db.dart' hide PayRule;
import 'settings_repo.dart';

enum RemoveResult { ok, hasBookings, lastBarber }

/// Every month key (`YYYY-MM`) from [from] through [to], both included.
/// Empty when [to] is before [from]. The one place month keys are built.
List<String> monthKeys(String from, String to) {
  final out = <String>[];
  var y = int.parse(from.substring(0, 4));
  var m = int.parse(from.substring(5, 7));
  var key = from;
  while (key.compareTo(to) <= 0) {
    out.add(key);
    m++;
    if (m > 12) {
      m = 1;
      y++;
    }
    key = '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}';
  }
  return out;
}

/// The last day (`YYYY-MM-DD`) of a `YYYY-MM` month.
String _lastDay(String month) {
  final y = int.parse(month.substring(0, 4));
  final m = int.parse(month.substring(5, 7));
  final d = DateTime.utc(y, m + 1, 0).day;
  return '$month-${d.toString().padLeft(2, '0')}';
}

/// Barbers and workers, their days off and their pay rules.
///
/// Reads that need the database (ruleOn, baseByMonth, isOff) return Futures.
class StaffRepo {
  StaffRepo(this._db, this._clock);

  final AppDb _db;
  final Clock _clock;

  /// Active staff of one [kind] (`barber` or `worker`), by name.
  /// With [includeRemoved] the ones who left are listed too.
  Stream<List<StaffData>> watch(String kind, {bool includeRemoved = false}) {
    final q = _db.select(_db.staff)
      ..where((s) => s.kind.equals(kind))
      ..orderBy([(s) => OrderingTerm.asc(s.name)]);
    if (!includeRemoved) q.where((s) => s.active.equals(true));
    return q.watch();
  }

  /// Adds a person with a first pay rule that holds from the first day of
  /// [hiredMonth] (this month when null). Returns the new id.
  Future<String> add({
    required String kind,
    required String name,
    required String role,
    required String workHours,
    required int weeklyOff,
    required PayRule rule,
    String? hiredMonth,
  }) => _db.transaction(() async {
    final month = hiredMonth ?? (await workDayNow(_db, _clock)).substring(0, 7);
    final row = await _db
        .into(_db.staff)
        .insertReturning(
          StaffCompanion.insert(
            kind: kind,
            name: name,
            role: role,
            workHours: workHours,
            weeklyOff: weeklyOff,
            hiredMonth: month,
          ),
        );
    await _db
        .into(_db.payRules)
        .insert(
          PayRulesCompanion.insert(
            staffId: row.id,
            fromDate: '$month-01',
            json: rule.toJson(),
          ),
        );
    return row.id;
  });

  Future<void> update({
    required String id,
    required String name,
    required String role,
    required String workHours,
    required int weeklyOff,
  }) => (_db.update(_db.staff)..where((s) => s.id.equals(id))).write(
    StaffCompanion(
      name: Value(name),
      role: Value(role),
      workHours: Value(workHours),
      weeklyOff: Value(weeklyOff),
    ),
  );

  /// Soft remove. Refuses to remove the only active barber, or a barber
  /// with an open booking today or later.
  Future<RemoveResult> remove(String id) => _db.transaction(() async {
    final s = await (_db.select(
      _db.staff,
    )..where((t) => t.id.equals(id))).getSingle();
    final today = await workDayNow(_db, _clock);
    if (s.kind == 'barber' && s.active) {
      final others =
          await (_db.select(_db.staff)..where(
                (t) =>
                    t.kind.equals('barber') &
                    t.active.equals(true) &
                    t.id.equals(id).not(),
              ))
              .get();
      if (others.isEmpty) return RemoveResult.lastBarber;
    }
    final open =
        await (_db.select(_db.bookings)
              ..where(
                (b) =>
                    b.staffId.equals(id) &
                    b.status.equals('open') &
                    b.date.isBiggerOrEqualValue(today),
              )
              ..limit(1))
            .get();
    if (open.isNotEmpty) return RemoveResult.hasBookings;
    await (_db.update(_db.staff)..where((t) => t.id.equals(id))).write(
      StaffCompanion(
        active: const Value(false),
        leftMonth: Value(today.substring(0, 7)),
      ),
    );
    return RemoveResult.ok;
  });

  /// Marks or unmarks one day off. Unmarking keeps the row with off false.
  Future<void> setOff(String id, String date, bool off) =>
      _db.transaction(() async {
        final changed =
            await (_db.update(_db.staffDays)
                  ..where((d) => d.staffId.equals(id) & d.date.equals(date)))
                .write(StaffDaysCompanion(off: Value(off)));
        if (changed == 0) {
          await _db
              .into(_db.staffDays)
              .insert(
                StaffDaysCompanion.insert(
                  staffId: id,
                  date: date,
                  off: Value(off),
                ),
              );
        }
      });

  /// A saved mark for the date wins, either way. With none, the weekly day
  /// off decides (0 = Sunday).
  Future<bool> isOff(StaffData s, String date) async {
    final row =
        await (_db.select(_db.staffDays)
              ..where((d) => d.staffId.equals(s.id) & d.date.equals(date)))
            .getSingleOrNull();
    if (row != null) return row.off;
    return DateTime.parse(date).weekday % 7 == s.weeklyOff;
  }

  /// Saves [r] as a new rule that holds from today. A second change on the
  /// same day replaces the first one's row.
  Future<void> setPayRule(String id, PayRule r) => _db.transaction(() async {
    final today = await workDayNow(_db, _clock);
    final changed =
        await (_db.update(_db.payRules)
              ..where((p) => p.staffId.equals(id) & p.fromDate.equals(today)))
            .write(PayRulesCompanion(json: Value(r.toJson())));
    if (changed == 0) {
      await _db
          .into(_db.payRules)
          .insert(
            PayRulesCompanion.insert(
              staffId: id,
              fromDate: today,
              json: r.toJson(),
            ),
          );
    }
  });

  /// The rule with the latest start not after [date]. A date before the
  /// first rule gets the first rule.
  Future<PayRule> ruleOn(String id, String date) async {
    final rows =
        await (_db.select(_db.payRules)
              ..where((p) => p.staffId.equals(id))
              ..orderBy([(p) => OrderingTerm.asc(p.fromDate)]))
            .get();
    if (rows.isEmpty) return SalaryRule(0);
    var pick = rows.first;
    for (final r in rows) {
      if (r.fromDate.compareTo(date) <= 0) pick = r;
    }
    return PayRule.fromJson(pick.json);
  }

  /// Month (`YYYY-MM`) to monthly base: the salary of the rule in force on
  /// the month's last day (today for this month), 0 for a percentage.
  /// Runs from the hired month through this month, or the month he left.
  Future<Map<String, int>> baseByMonth(String id) async {
    final s = await (_db.select(
      _db.staff,
    )..where((t) => t.id.equals(id))).getSingle();
    final today = await workDayNow(_db, _clock);
    final thisMonth = today.substring(0, 7);
    var last = s.leftMonth ?? thisMonth;
    if (last.compareTo(thisMonth) > 0) last = thisMonth;
    final out = <String, int>{};
    for (final m in monthKeys(s.hiredMonth, last)) {
      final rule = await ruleOn(id, m == thisMonth ? today : _lastDay(m));
      out[m] = switch (rule) {
        SalaryRule(:final salary) => salary,
        PercentRule() => 0,
      };
    }
    return out;
  }
}
