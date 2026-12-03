import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/core/sale_math.dart';
import 'package:salon_desk/core/wages.dart';

void main() {
  group('shareOf', () {
    test('percent of price', () {
      expect(shareOf(PercentRule(40), 12000), 4800);
    });
    test('half piastre rounds up', () {
      expect(shareOf(PercentRule(33), 1050), 347);
    });
    test('0 and 100 percent', () {
      expect(shareOf(PercentRule(0), 12000), 0);
      expect(shareOf(PercentRule(100), 12000), 12000);
    });
    test('salary gives 0', () {
      expect(shareOf(SalaryRule(300000), 12000), 0);
    });
    test('negative price throws', () {
      expect(() => shareOf(PercentRule(40), -1), throwsArgumentError);
    });
  });

  group('PayRule', () {
    test('json round trip', () {
      for (final r in [PercentRule(40), SalaryRule(300000)]) {
        expect(PayRule.fromJson(r.toJson()), r);
      }
    });
    test('value equality', () {
      expect(PercentRule(40), PercentRule(40));
      expect(PercentRule(40).hashCode, PercentRule(40).hashCode);
      expect(PercentRule(40) == PercentRule(41), isFalse);
      expect(SalaryRule(5) == PercentRule(5), isFalse);
    });
    test('range checks', () {
      expect(() => PercentRule(-1), throwsArgumentError);
      expect(() => PercentRule(101), throwsArgumentError);
      expect(() => SalaryRule(-1), throwsArgumentError);
      expect(SalaryRule(0), SalaryRule(0));
    });
    test('fromJson rejects bad input', () {
      expect(() => PayRule.fromJson('{"type":"bonus","x":1}'),
          throwsFormatException);
      expect(() => PayRule.fromJson('not json'), throwsFormatException);
      expect(() => PayRule.fromJson('{"type":"percent"}'),
          throwsFormatException);
      expect(() => PayRule.fromJson('{"type":"percent","pct":101}'),
          throwsArgumentError);
      expect(() => PayRule.fromJson('{"type":"salary","salary":-5}'),
          throwsArgumentError);
    });
  });

  group('totalsOf', () {
    test('discount, change', () {
      final t = totalsOf([12000, 7000], discount: 2000, given: 20000);
      expect([t.subtotal, t.discount, t.total, t.change, t.owed],
          [19000, 2000, 17000, 3000, 0]);
    });
    test('discount above subtotal counts as subtotal', () {
      final t = totalsOf([1000], discount: 5000, given: 0);
      expect([t.total, t.discount, t.change, t.owed], [0, 1000, 0, 0]);
    });
    test('owed when given is short', () {
      final t = totalsOf([1000], given: 400);
      expect([t.total, t.change, t.owed], [1000, 0, 600]);
    });
    test('empty list', () {
      final t = totalsOf([], given: 0);
      expect([t.subtotal, t.total, t.change, t.owed], [0, 0, 0, 0]);
    });
    test('negative inputs throw', () {
      expect(() => totalsOf([-1], given: 0), throwsArgumentError);
      expect(() => totalsOf([1], discount: -1, given: 0), throwsArgumentError);
      expect(() => totalsOf([1], given: -1), throwsArgumentError);
    });
  });

  group('wageFor', () {
    test('cut after fully paid month lowers next month', () {
      final w = wageFor('2026-12',
          baseByMonth: {'2026-11': 300000, '2026-12': 300000},
          sharesByMonth: {'2026-11': 95200, '2026-12': 50000},
          advancesByMonth: {'2026-12': 20000},
          paidByMonth: {'2026-11': 400000});
      expect([w.carry, w.due], [-4800, 325200]);
    });
    test('year change and months after are handled', () {
      final w = wageFor('2027-01',
          baseByMonth: {'2026-12': 100, '2027-01': 50, '2027-02': 999},
          sharesByMonth: {'2026-12': 10},
          advancesByMonth: {'2026-12': 5},
          paidByMonth: {'2026-12': 20, '2027-03': 777});
      expect(w.carry, 85);
      expect([w.base, w.shares, w.advances, w.paid], [50, 0, 0, 0]);
      expect(w.due, 135);
    });
    test('no data is zero and due may be negative', () {
      final w = wageFor('2026-01',
          baseByMonth: {},
          sharesByMonth: {},
          advancesByMonth: {'2026-01': 300},
          paidByMonth: {});
      expect([w.carry, w.due], [0, -300]);
    });
  });
}
