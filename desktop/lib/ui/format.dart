import '../core/windows.dart';
import '../strings.dart';

/// `4 ديسمبر` for a work day `2026-12-04` (the text itself when it is not a
/// day).
String shortDate(String iso) {
  if (iso.length < 10) return iso;
  final m = int.tryParse(iso.substring(5, 7));
  final d = int.tryParse(iso.substring(8, 10));
  if (m == null || d == null || m < 1 || m > 12) return iso;
  return '$d ${S.months[m - 1]}';
}

/// `3:40` (12-hour clock, no am or pm) of a local time.
String clockText(DateTime local) {
  final h = (local.hour + 11) % 12 + 1;
  return '$h:${local.minute.toString().padLeft(2, '0')}';
}

/// The word for a payment method key (`cash`, `card`, `instapay`, `wallet`).
String methodLabel(String method) => switch (method) {
  'cash' => S.methodCash,
  'card' => S.methodCard,
  'instapay' => S.methodInstapay,
  'wallet' => S.methodWallet,
  _ => method,
};

/// `YYYY-MM-DD` of a date.
String isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The work day [n] days after (or before, when negative) [iso].
String plusDays(String iso, int n) {
  final d = DateTime.parse(iso);
  return isoDay(DateTime.utc(d.year, d.month, d.day + n));
}

/// Whether [text] is a real day written `YYYY-MM-DD`.
bool isDayText(String text) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) return false;
  final p = DateTime.tryParse(text);
  return p != null && isoDay(p) == text;
}

/// Digits of any script to `0-9`, so `٣:٤٠` reads as `3:40`.
String latinDigits(String text) {
  final out = StringBuffer();
  for (final r in text.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      out.writeCharCode(0x30 + r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      out.writeCharCode(0x30 + r - 0x06F0);
    } else {
      out.writeCharCode(r);
    }
  }
  return out.toString();
}

/// `13:00` for minutes counted from midnight of the work day (1500 is 1:00).
String hmText(int minute) {
  final m = minute % 1440;
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
}

/// Minutes of a typed `H` or `H:MM` (0 to 23 hours), or null.
int? parseHm(String text) {
  final m = RegExp(
    r'^(\d{1,2})(?::(\d{2}))?$',
  ).firstMatch(latinDigits(text.trim()));
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2) ?? '0');
  if (h > 23 || min > 59) return null;
  return h * 60 + min;
}

/// The hours typed in the settings and setup screens, as saved: the opening
/// hour of the work day counts from [dayStart] (an hour before it is after
/// midnight, plus 1440), and a closing time before the opening one is after
/// midnight too. Null when a time or the length cannot be read.
({int open, int close, int length})? typedHours(
  String open,
  String close,
  String length, {
  required int dayStart,
}) {
  final o = parseHm(open);
  final c = parseHm(close);
  final len = int.tryParse(latinDigits(length.trim()));
  if (o == null || c == null || len == null) return null;
  final from = o < dayStart ? o + 1440 : o;
  final to = c < from ? c + 1440 : c;
  return (open: from, close: to, length: len);
}

/// True when the closing time of [hours] is past the start of the next work
/// day ([dayStart] the next morning), so the hours would run into it.
bool hoursPastNextDay(
  ({int open, int close, int length}) hours,
  int dayStart,
) => hours.close > dayStart + 1440;

/// How many booking windows [hours] make (0 when they cannot be read).
int windowCountOf(({int open, int close, int length})? hours) {
  if (hours == null) return 0;
  return buildWindows(
    open: hours.open,
    close: hours.close,
    length: hours.length,
  ).length;
}
