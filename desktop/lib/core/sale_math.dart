/// Money figures for one sale, all in piastres.
class SaleTotals {
  /// Sum of the line prices before discount.
  final int subtotal;

  /// Amount really taken off (never more than the subtotal).
  final int discount;
  final int total;

  /// Given beyond the total. Never negative.
  final int change;

  /// Still unpaid. Never negative.
  final int owed;

  const SaleTotals({
    required this.subtotal,
    required this.discount,
    required this.total,
    required this.change,
    required this.owed,
  });
}

SaleTotals totalsOf(List<int> prices, {int discount = 0, required int given}) {
  if (prices.any((p) => p < 0)) {
    throw ArgumentError.value(prices, 'prices', 'must not be negative');
  }
  if (discount < 0) {
    throw ArgumentError.value(discount, 'discount', 'must not be negative');
  }
  if (given < 0) {
    throw ArgumentError.value(given, 'given', 'must not be negative');
  }
  final subtotal = prices.fold<int>(0, (a, b) => a + b);
  final taken = discount > subtotal ? subtotal : discount;
  final total = subtotal - taken;
  return SaleTotals(
    subtotal: subtotal,
    discount: taken,
    total: total,
    change: given > total ? given - total : 0,
    owed: total > given ? total - given : 0,
  );
}

/// The part of an agreed [discount] that still applies when only the lines
/// worth [active] are left out of [all] (the sum of every line before
/// discount, cancelled ones included, since lines are never deleted).
///
/// The discount is split in proportion to the line prices, rounded down to a
/// whole piastre, so it depends only on the lines that are left and not on
/// the order they were cancelled in. Never more than [active].
int discountOnActive({
  required int discount,
  required int active,
  required int all,
}) {
  if (discount <= 0 || active <= 0 || all <= 0) return 0;
  final part = discount * active ~/ all;
  return part < active ? part : active;
}
