import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../core/wages.dart';
import '../db/app_db.dart' hide PayRule;
import 'settings_repo.dart';
import 'staff_repo.dart';

/// One barber's work on one day.
class BarberDay {
  const BarberDay({
    required this.staffId,
    required this.count,
    required this.income,
    required this.share,
  });

  final String staffId;

  /// Cuts that are not cancelled.
  final int count;

  /// Sum of their prices (before discount).
  final int income;
  final int share;
}

/// The money of one work day. It mixes dates on purpose: barber totals
/// follow the cut rows of the day, money by method follows payment dates.
class DaySummary {
  const DaySummary({
    required this.date,
    required this.incomeByMethod,
    required this.expenses,
    required this.barbers,
  });

  final String date;

  /// Net payments by method (`cash`, `card`, `instapay`, `wallet`), refunds
  /// and method moves included. Every method is present, 0 when unused.
  final Map<String, int> incomeByMethod;
  final int expenses;
  final List<BarberDay> barbers;

  int get income => incomeByMethod.values.fold(0, (a, b) => a + b);
}

/// What should be in the cash drawer at the end of a work day.
class CashDrawer {
  const CashDrawer({
    required this.date,
    required this.opening,
    required this.cash,
    required this.expenses,
    required this.advances,
    required this.salaries,
  });

  final String date;

  /// Opening cash comes from the CURRENT setting, also for past days (a
  /// saved close row keeps its own expected).
  final int opening;

  /// Net cash payments dated this day.
  final int cash;
  final int expenses;
  final int advances;
  final int salaries;

  int get expected => opening + cash - expenses - advances - salaries;
}

/// What was paid, for printing.
class SalarySlip {
  const SalarySlip({
    required this.id,
    required this.staffId,
    required this.staffName,
    required this.month,
    required this.date,
    required this.carry,
    required this.base,
    required this.shares,
    required this.advances,
    required this.paidBefore,
    required this.amount,
  });

  /// Id of the salary payment row.
  final String id;
  final String staffId;
  final String staffName;
  final String month;

  /// Work day of the payment.
  final String date;
  final int carry;
  final int base;
  final int shares;
  final int advances;

  /// Paid for this month before this payment.
  final int paidBefore;

  /// Paid now. Always above 0.
  final int amount;
}

/// Thrown by [MoneyRepo.paySalary] when nothing is due (0 or less).
class NothingToPay implements Exception {
  const NothingToPay(this.due);

  final int due;

  @override
  String toString() => 'NothingToPay(due: $due)';
}

/// Thrown by [MoneyRepo.paySalary] for a month that may not be paid: not
/// `YYYY-MM`, after the current work month, or before the latest month that
/// already has a salary payment for this barber.
class SalaryRefused implements Exception {
  const SalaryRefused(this.month);

  final String month;

  @override
  String toString() => 'SalaryRefused(month: $month)';
}

const _methods = ['cash', 'card', 'instapay', 'wallet'];

/// Day totals, the cash drawer, expenses, advances, salaries and closing.
///
/// Reads that need the database (day, drawer, wage) return Futures.
/// Payments are counted on the date of the payment row, so a change to an
/// old cut lands in the day it was made and a closed day never moves.
class MoneyRepo {
  MoneyRepo(this._db, this._clock, this._staff);

  final AppDb _db;
  final Clock _clock;
  final StaffRepo _staff;

  Future<DaySummary> day(String date) async {
    final pays = await (_db.select(
      _db.payments,
    )..where((p) => p.date.equals(date))).get();
    final income = {for (final m in _methods) m: 0};
    for (final p in pays) {
      income[p.method] = (income[p.method] ?? 0) + p.amount;
    }
    final cutRows =
        await (_db.select(_db.cuts)..where(
              (c) => c.date.equals(date) & c.status.equals('cancelled').not(),
            ))
            .get();
    final byBarber = <String, List<int>>{};
    for (final c in cutRows) {
      final t = byBarber.putIfAbsent(c.staffId, () => [0, 0, 0]);
      t[0] += 1;
      t[1] += c.price;
      t[2] += c.share;
    }
    final names = {
      for (final r in await _db.select(_db.staff).get()) r.id: r.name,
    };
    final ids = byBarber.keys.toList()
      ..sort((a, b) {
        final c = (names[a] ?? '').compareTo(names[b] ?? '');
        return c != 0 ? c : a.compareTo(b);
      });
    return DaySummary(
      date: date,
      incomeByMethod: income,
      expenses: await _expensesOn(date),
      barbers: [
        for (final id in ids)
          BarberDay(
            staffId: id,
            count: byBarber[id]![0],
            income: byBarber[id]![1],
            share: byBarber[id]![2],
          ),
      ],
    );
  }

  Future<CashDrawer> drawer(String date) async {
    final settings = await SettingsRepo(_db).load();
    final cash = await (_db.select(
      _db.payments,
    )..where((p) => p.date.equals(date) & p.method.equals('cash'))).get();
    final adv = await (_db.select(
      _db.advances,
    )..where((a) => a.date.equals(date))).get();
    final sal = await (_db.select(
      _db.salaryPayments,
    )..where((s) => s.date.equals(date))).get();
    return CashDrawer(
      date: date,
      opening: settings.openingCash,
      cash: _sum(cash.map((p) => p.amount)),
      expenses: await _expensesOn(date),
      advances: _sum(adv.map((a) => a.amount)),
      salaries: _sum(sal.map((s) => s.amount)),
    );
  }

  /// Adds an expense on [date] (today's work day when null). Returns false
  /// and writes nothing when that day is already closed. [amount] must be
  /// above 0 and [name] not empty.
  Future<bool> addExpense({
    required String name,
    required int amount,
    String? note,
    String? date,
  }) => _db.transaction(() async {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name');
    final day = date ?? await workDayNow(_db, _clock);
    // Today stays open for expenses even after a close (the day can be
    // closed again); only an earlier closed day is refused.
    final today = await workDayNow(_db, _clock);
    if (day.compareTo(today) < 0 && await _isClosed(day)) return false;
    await _db
        .into(_db.expenses)
        .insert(
          ExpensesCompanion.insert(
            date: day,
            name: name.trim(),
            amount: amount,
            note: Value(note),
          ),
        );
    return true;
  });

  /// Changes an expense in place. Returns false and changes nothing when the
  /// expense is unknown or its day is closed.
  Future<bool> editExpense(
    String id, {
    required String name,
    required int amount,
    String? note,
  }) => _db.transaction(() async {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name');
    final row = await (_db.select(
      _db.expenses,
    )..where((e) => e.id.equals(id))).getSingleOrNull();
    if (row == null || await _isClosed(row.date)) return false;
    await (_db.update(_db.expenses)..where((e) => e.id.equals(id))).write(
      ExpensesCompanion(
        name: Value(name.trim()),
        amount: Value(amount),
        note: Value(note),
      ),
    );
    return true;
  });

  /// Gives an advance to [staffId] today. [amount] must be above 0.
  Future<void> addAdvance(String staffId, int amount) async {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    await _staffRow(staffId);
    final today = await workDayNow(_db, _clock);
    await _db
        .into(_db.advances)
        .insert(
          AdvancesCompanion.insert(
            staffId: staffId,
            date: today,
            amount: amount,
          ),
        );
  }

  /// One barber's running wage for [month] (`YYYY-MM`): everything before
  /// the month is carried in. Base follows the pay rule of each month.
  Future<WageLine> wage(String staffId, String month) async {
    final cuts =
        await (_db.select(_db.cuts)..where(
              (c) =>
                  c.staffId.equals(staffId) &
                  c.status.equals('cancelled').not(),
            ))
            .get();
    final adv = await (_db.select(
      _db.advances,
    )..where((a) => a.staffId.equals(staffId))).get();
    final paid = await (_db.select(
      _db.salaryPayments,
    )..where((s) => s.staffId.equals(staffId))).get();
    return wageFor(
      month,
      baseByMonth: await _staff.baseByMonth(staffId),
      sharesByMonth: _byMonth(
        cuts.map((c) => (c.date.substring(0, 7), c.share)),
      ),
      advancesByMonth: _byMonth(
        adv.map((a) => (a.date.substring(0, 7), a.amount)),
      ),
      paidByMonth: _byMonth(paid.map((s) => (s.month, s.amount))),
    );
  }

  /// Pays what is due for [month] now and counts it in today's drawer.
  /// Throws [NothingToPay] when the due is 0 or less.
  Future<SalarySlip> paySalary(String staffId, String month) =>
      _db.transaction(() async {
        final s = await _staffRow(staffId);
        final today = await workDayNow(_db, _clock);
        if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
            month.compareTo(today.substring(0, 7)) > 0) {
          throw SalaryRefused(month);
        }
        final earlier =
            await (_db.select(_db.salaryPayments)..where(
                  (p) =>
                      p.staffId.equals(staffId) &
                      p.month.isBiggerThanValue(month),
                ))
                .get();
        if (earlier.isNotEmpty) throw SalaryRefused(month);
        final w = await wage(staffId, month);
        if (w.due <= 0) throw NothingToPay(w.due);
        final row = await _db
            .into(_db.salaryPayments)
            .insertReturning(
              SalaryPaymentsCompanion.insert(
                staffId: staffId,
                month: month,
                date: today,
                amount: w.due,
              ),
            );
        return SalarySlip(
          id: row.id,
          staffId: staffId,
          staffName: s.name,
          month: month,
          date: today,
          carry: w.carry,
          base: w.base,
          shares: w.shares,
          advances: w.advances,
          paidBefore: w.paid,
          amount: w.due,
        );
      });

  /// Closes the current work day with the cash [counted]. Saves what the
  /// drawer should hold, the count and the difference (counted minus
  /// expected). A day can be closed again; every close keeps its own row.
  Future<DayClose> closeDay(int counted) => _db.transaction(() async {
    if (counted < 0) throw ArgumentError.value(counted, 'counted');
    final today = await workDayNow(_db, _clock);
    final expected = (await drawer(today)).expected;
    return _db
        .into(_db.dayCloses)
        .insertReturning(
          DayClosesCompanion.insert(
            date: today,
            at: _clock.nowUtc(),
            expected: expected,
            counted: counted,
            difference: counted - expected,
          ),
        );
  });

  Future<StaffData> _staffRow(String id) async {
    final s = await (_db.select(
      _db.staff,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (s == null) throw ArgumentError.value(id, 'staffId', 'unknown');
    return s;
  }

  Future<bool> _isClosed(String date) async =>
      (await (_db.select(_db.dayCloses)
                ..where((c) => c.date.equals(date))
                ..limit(1))
              .get())
          .isNotEmpty;

  Future<int> _expensesOn(String date) async => _sum(
    (await (_db.select(
      _db.expenses,
    )..where((e) => e.date.equals(date))).get()).map((e) => e.amount),
  );

  int _sum(Iterable<int> xs) => xs.fold(0, (a, b) => a + b);

  Map<String, int> _byMonth(Iterable<(String, int)> rows) {
    final out = <String, int>{};
    for (final (m, v) in rows) {
      out[m] = (out[m] ?? 0) + v;
    }
    return out;
  }
}
