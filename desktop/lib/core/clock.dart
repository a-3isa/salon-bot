/// Source of the current time. Tests use [FakeClock].
abstract class Clock {
  DateTime nowUtc();
}

class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime nowUtc() => DateTime.now().toUtc();
}

class FakeClock implements Clock {
  FakeClock(this.now);

  DateTime now;

  @override
  DateTime nowUtc() => now.toUtc();
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The work day (`YYYY-MM-DD`) a local time belongs to. Times before
/// [dayStartMinute] (default 6:00) still belong to the day before.
/// Uses calendar date, hour and minute only, so clock changes do not matter.
String businessDate(DateTime local, {int dayStartMinute = 360}) {
  final minuteOfDay = local.hour * 60 + local.minute;
  final day = minuteOfDay < dayStartMinute
      ? DateTime.utc(local.year, local.month, local.day - 1)
      : DateTime.utc(local.year, local.month, local.day);
  return '${day.year.toString().padLeft(4, '0')}-${_two(day.month)}-${_two(day.day)}';
}
