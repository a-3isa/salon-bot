/// One barber's wage for one month, in piastres.
class WageLine {
  /// Net of every earlier month (base + shares - advances - paid).
  final int carry;
  final int base;
  final int shares;
  final int advances;
  final int paid;

  const WageLine({
    required this.carry,
    required this.base,
    required this.shares,
    required this.advances,
    required this.paid,
  });

  /// What is still owed. May be negative when the barber was overpaid.
  int get due => carry + base + shares - advances - paid;
}

/// Months are `YYYY-MM` text, which sorts in date order.
WageLine wageFor(
  String month, {
  required Map<String, int> baseByMonth,
  required Map<String, int> sharesByMonth,
  required Map<String, int> advancesByMonth,
  required Map<String, int> paidByMonth,
}) {
  var carry = 0;
  final months = {
    ...baseByMonth.keys,
    ...sharesByMonth.keys,
    ...advancesByMonth.keys,
    ...paidByMonth.keys,
  };
  for (final m in months) {
    if (m.compareTo(month) >= 0) continue;
    carry += (baseByMonth[m] ?? 0) +
        (sharesByMonth[m] ?? 0) -
        (advancesByMonth[m] ?? 0) -
        (paidByMonth[m] ?? 0);
  }
  return WageLine(
    carry: carry,
    base: baseByMonth[month] ?? 0,
    shares: sharesByMonth[month] ?? 0,
    advances: advancesByMonth[month] ?? 0,
    paid: paidByMonth[month] ?? 0,
  );
}
