import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/db/app_db.dart';

const ali = 'Mohamed Ali Hassan';
const arabicName = 'محمد علي حسن';

Uint8List testKey([int seed = 1]) =>
    Uint8List.fromList(List.generate(32, (i) => (i * 7 + seed) & 0xff));

String hexOf(Uint8List k) =>
    k.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// True when [needle] appears anywhere in [haystack].
bool containsBytes(Uint8List haystack, List<int> needle) {
  outer:
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// Bytes of [text] as UTF-8, which is how SQLite stores it.
List<int> utf8Of(String text) => utf8.encode(text);

Future<void> addCustomer(AppDb db, String name) =>
    db.into(db.customers).insert(CustomersCompanion.insert(name: name));

Future<int> rowCount(AppDb db, String table) async {
  final r = await db.customSelect('SELECT count(*) AS c FROM "$table"').get();
  return r.single.read<int>('c');
}

/// A thrown error whose text contains [part] (a SQLite constraint message).
Matcher failsWith(String part) => throwsA(
  predicate(
    (Object e) => e.toString().contains(part),
    'an error mentioning "$part"',
  ),
);
