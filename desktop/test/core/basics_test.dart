import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/money.dart';
import 'package:salon_desk/core/windows.dart';

void main() {
  group('parsePounds', () {
    test('valid amounts', () {
      expect(parsePounds('120'), 12000);
      expect(parsePounds('١٢٠'), 12000);
      expect(parsePounds('1,200.50'), 120050);
      expect(parsePounds('١٬٢٠٠٫٥'), 120050);
      expect(parsePounds('  15.5 '), 1550);
      expect(parsePounds('0'), 0);
    });
    test('invalid amounts', () {
      for (final bad in [
        '', 'abc', '-5', '1.234', '1,2', '1,2345', ',100', '1.', '.5', '1 2',
        '99999999999999999999',
      ]) {
        expect(parsePounds(bad), isNull, reason: bad);
      }
    });
  });

  test('formatPounds', () {
    expect(formatPounds(120000), '1,200');
    expect(formatPounds(12050), '120.50');
    expect(formatPounds(0), '0');
    expect(formatPounds(5), '0.05');
    expect(formatPounds(-12050), '-120.50');
  });

  group('businessDate', () {
    test('around the day start', () {
      expect(businessDate(DateTime(2026, 12, 4, 0, 30)), '2026-12-03');
      expect(businessDate(DateTime(2026, 12, 4, 5, 59)), '2026-12-03');
      expect(businessDate(DateTime(2026, 12, 4, 6, 0)), '2026-12-04');
    });
    test('month and year edges', () {
      expect(businessDate(DateTime(2027, 1, 1, 0, 30)), '2026-12-31');
      expect(businessDate(DateTime(2026, 3, 1, 2, 0)), '2026-02-28');
      expect(businessDate(DateTime(2028, 3, 1, 2, 0)), '2028-02-29');
    });
    test('custom day start', () {
      expect(businessDate(DateTime(2026, 12, 4, 3, 0), dayStartMinute: 240),
          '2026-12-03');
      expect(businessDate(DateTime(2026, 12, 4, 4, 0), dayStartMinute: 240),
          '2026-12-04');
    });
  });

  group('windows', () {
    final ws = buildWindows(open: 780, close: 1500, length: 120);
    test('build and label', () {
      expect(ws.length, 6);
      expect(ws[1].startMinute, 900);
      expect(windowLabel(ws[0]), 'من 1 إلى 3');
      expect(windowLabel(ws[1]), 'من 3 إلى 5');
      expect(windowLabel(ws[5]), 'من 11 إلى 1');
    });
    test('half hours, short tail, bad length', () {
      final h = buildWindows(open: 930, close: 1100, length: 120);
      expect(h.length, 1);
      expect(windowLabel(h[0]), 'من 3:30 إلى 5:30');
      expect(buildWindows(open: 780, close: 1000, length: 120).length, 1);
      expect(buildWindows(open: 780, close: 1500, length: 0), isEmpty);
      expect(buildWindows(open: 780, close: 1500, length: -5), isEmpty);
    });
    test('currentWindow', () {
      expect(currentWindow(ws, DateTime(2026, 12, 4, 0, 30)), 5);
      expect(currentWindow(ws, DateTime(2026, 12, 4, 10, 0)), isNull);
      expect(currentWindow(ws, DateTime(2026, 12, 3, 13, 0)), 0);
      expect(currentWindow(ws, DateTime(2026, 12, 3, 14, 59)), 0);
      expect(currentWindow(ws, DateTime(2026, 12, 3, 15, 0)), 1);
      expect(currentWindow(ws, DateTime(2026, 12, 4, 1, 0)), isNull);
    });
    test('currentWindow ignores clock changes', () {
      // A spring-forward style day: only hour and minute count.
      expect(currentWindow(ws, DateTime(2026, 3, 27, 0, 30)), 5);
      expect(currentWindow(ws, DateTime(2026, 10, 25, 0, 30)), 5);
    });
  });

  test('FakeClock', () {
    final c = FakeClock(DateTime.utc(2026, 12, 3, 10));
    expect(c.nowUtc(), DateTime.utc(2026, 12, 3, 10));
    c.now = DateTime.utc(2026, 12, 3, 11);
    expect(c.nowUtc().hour, 11);
    expect(SystemClock().nowUtc().isUtc, isTrue);
  });
}
