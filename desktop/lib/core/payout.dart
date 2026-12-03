import 'dart:convert';

/// How a barber is paid: a percentage of each cut, or a fixed monthly salary.
sealed class PayRule {
  const PayRule._();

  String toJson();

  /// Throws [FormatException] on broken text or an unknown type, and
  /// [ArgumentError] when the value is out of range.
  static PayRule fromJson(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      throw FormatException('Pay rule is not valid JSON', text);
    }
    if (data is! Map) {
      throw FormatException('Pay rule must be an object', text);
    }
    switch (data['type']) {
      case 'percent':
        final pct = data['pct'];
        if (pct is! int) throw FormatException('Missing pct', text);
        return PercentRule(pct);
      case 'salary':
        final salary = data['salary'];
        if (salary is! int) throw FormatException('Missing salary', text);
        return SalaryRule(salary);
      default:
        throw FormatException('Unknown pay rule type', text);
    }
  }
}

/// A whole percentage (0 to 100) of the price before discount.
final class PercentRule extends PayRule {
  final int pct;

  // Not const: the range check must throw ArgumentError in release builds too.
  PercentRule(this.pct) : super._() {
    if (pct < 0 || pct > 100) {
      throw ArgumentError.value(pct, 'pct', 'must be between 0 and 100');
    }
  }

  @override
  String toJson() => jsonEncode({'type': 'percent', 'pct': pct});

  @override
  bool operator ==(Object other) => other is PercentRule && other.pct == pct;

  @override
  int get hashCode => Object.hash('percent', pct);
}

/// A fixed monthly salary in piastres (0 or more).
final class SalaryRule extends PayRule {
  final int salary;

  SalaryRule(this.salary) : super._() {
    if (salary < 0) {
      throw ArgumentError.value(salary, 'salary', 'must not be negative');
    }
  }

  @override
  String toJson() => jsonEncode({'type': 'salary', 'salary': salary});

  @override
  bool operator ==(Object other) =>
      other is SalaryRule && other.salary == salary;

  @override
  int get hashCode => Object.hash('salary', salary);
}

/// The barber's share of one line. [price] is before discount. A half
/// piastre rounds up. A salary earns nothing per cut.
int shareOf(PayRule rule, int price) {
  if (price < 0) {
    throw ArgumentError.value(price, 'price', 'must not be negative');
  }
  return switch (rule) {
    PercentRule(:final pct) => (price * pct + 50) ~/ 100,
    SalaryRule() => 0,
  };
}
