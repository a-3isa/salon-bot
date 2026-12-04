import 'package:drift/drift.dart' show Value;

import '../db/app_db.dart';

/// Only the digits of [phone], with Arabic-Indic (٠-٩) and Persian (۰-۹)
/// digits turned into plain ones. Empty when there are none.
String normalizePhone(String phone) {
  final out = StringBuffer();
  for (final c in phone.runes) {
    if (c >= 0x30 && c <= 0x39) {
      out.writeCharCode(c);
    } else if (c >= 0x660 && c <= 0x669) {
      out.writeCharCode(0x30 + c - 0x660);
    } else if (c >= 0x6F0 && c <= 0x6F9) {
      out.writeCharCode(0x30 + c - 0x6F0);
    }
  }
  return out.toString();
}

class CustomerRepo {
  CustomerRepo(this._db);

  final AppDb _db;

  /// The customer with this phone, or a new one. The phone is saved as
  /// digits only. With no phone (or none usable) a new customer is always
  /// made. Joins the caller's transaction when there is one.
  Future<Customer> findOrCreate({required String name, String? phone}) =>
      _db.transaction(() async {
        final digits = normalizePhone(phone ?? '');
        if (digits.isNotEmpty) {
          final found =
              await (_db.select(_db.customers)
                    ..where((c) => c.phone.equals(digits))
                    ..limit(1))
                  .getSingleOrNull();
          if (found != null) return found;
        }
        return _db
            .into(_db.customers)
            .insertReturning(
              CustomersCompanion.insert(
                name: name,
                phone: digits.isEmpty ? const Value.absent() : Value(digits),
              ),
            );
      });
}
