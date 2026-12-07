import '../strings.dart';

/// A booking window. [startMinute] counts from midnight of the work day, so
/// 1 AM after midnight is 1500.
class BookingWindow {
  const BookingWindow(this.index, this.startMinute, this.lengthMinutes);

  final int index;
  final int startMinute;
  final int lengthMinutes;

  int get endMinute => startMinute + lengthMinutes;
}

/// Cuts [open, close) into pieces of [length] minutes. A last piece shorter
/// than [length] is dropped. A [length] of 0 or less gives no windows.
List<BookingWindow> buildWindows({
  required int open,
  required int close,
  required int length,
}) {
  if (length <= 0) return const [];
  final out = <BookingWindow>[];
  for (var s = open; s + length <= close; s += length) {
    out.add(BookingWindow(out.length, s, length));
  }
  return out;
}

String _hour12(int minute) {
  final h = (minute ~/ 60) % 24 % 12;
  final m = minute % 60;
  final base = h == 0 ? 12 : h;
  return m == 0 ? '$base' : '$base:${m.toString().padLeft(2, '0')}';
}

/// Arabic label such as `من 3 إلى 5`.
String windowLabel(BookingWindow w) =>
    '${S.windowFrom} ${_hour12(w.startMinute)} ${S.windowTo} ${_hour12(w.endMinute)}';

/// Index of the window that holds the local time, or null when none does.
/// Works from hour and minute, never from a duration, so clock changes
/// do not matter.
int? currentWindow(
  List<BookingWindow> ws,
  DateTime local, {
  int dayStartMinute = 360,
}) {
  var m = local.hour * 60 + local.minute;
  if (m < dayStartMinute) m += 1440;
  for (final w in ws) {
    if (m >= w.startMinute && m < w.endMinute) return w.index;
  }
  return null;
}
