import 'dart:typed_data';

/// One service or product row on a receipt. [amount] is in piastres.
class ReceiptLine {
  const ReceiptLine({required this.name, required this.amount, this.barber});

  final String name;
  final int amount;

  /// Barber who did this service; null for a product.
  final String? barber;
}

/// Everything a receipt shows. All money is `int` piastres (100 = 1 pound).
class ReceiptData {
  const ReceiptData({
    required this.salonName,
    this.logo,
    required this.phone,
    required this.number,
    this.replaces,
    required this.at,
    required this.customer,
    this.bookingRef,
    required this.lines,
    this.discount = 0,
    required this.total,
    required this.methodLabel,
    required this.given,
    this.change = 0,
    this.owed = 0,
    this.showNumber = true,
  });

  final String salonName;
  final Uint8List? logo;
  final String phone;
  final String number;

  /// Number of the receipt this one replaces, if any.
  final String? replaces;
  final DateTime at;
  final String customer;
  final String? bookingRef;
  final List<ReceiptLine> lines;
  final int discount;
  final int total;
  final String methodLabel;
  final int given;
  final int change;
  final int owed;

  /// False when the salon chose not to print the receipt number.
  final bool showNumber;
}
