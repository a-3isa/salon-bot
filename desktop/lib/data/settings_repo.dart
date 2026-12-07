import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;

import '../core/clock.dart';
import '../db/app_db.dart';

/// The salon's settings. Saved as key/value rows; a missing row means the
/// default. [tenantId] comes from the database and is never saved from here.
class SalonSettings {
  SalonSettings({
    required this.tenantId,
    this.name = '',
    this.phone = '',
    this.theme = 'signboard',
    this.edition = 'offline',
    this.printer = '',
    this.backupFolder = '',
    this.logo,
    this.capacity = 3,
    this.openMinute = 780,
    this.closeMinute = 1500,
    this.windowLength = 120,
    this.daysAhead = 7,
    this.dayStartMinute = 360,
    this.openingCash = 50000,
    this.printReceiptNumber = true,
  });

  String tenantId, name, phone, theme, edition, printer, backupFolder;
  Uint8List? logo;
  int capacity,
      openMinute,
      closeMinute,
      windowLength,
      daysAhead,
      dayStartMinute,
      openingCash;

  /// Whether the receipt number (and the number it replaces) is printed.
  /// The number is always saved; this only hides it on paper.
  bool printReceiptNumber;
}

class SettingsRepo {
  SettingsRepo(this._db);

  final AppDb _db;

  Future<SalonSettings> load() async =>
      _fromRows(await _db.select(_db.settings).get());

  Stream<SalonSettings> watch() =>
      _db.select(_db.settings).watch().map(_fromRows);

  Future<void> save(SalonSettings s) => _db.transaction(() async {
    final values = <String, String>{
      'name': s.name,
      'phone': s.phone,
      'theme': s.theme,
      'edition': s.edition,
      'printer': s.printer,
      'backupFolder': s.backupFolder,
      // Rows are never deleted: no logo is an empty value.
      'logo': s.logo == null ? '' : base64Encode(s.logo!),
      'capacity': '${s.capacity}',
      'openMinute': '${s.openMinute}',
      'closeMinute': '${s.closeMinute}',
      'windowLength': '${s.windowLength}',
      'daysAhead': '${s.daysAhead}',
      'dayStartMinute': '${s.dayStartMinute}',
      'openingCash': '${s.openingCash}',
      'printReceiptNumber': s.printReceiptNumber ? '1' : '0',
    };
    for (final e in values.entries) {
      await writeSetting(_db, e.key, e.value);
    }
  });

  SalonSettings _fromRows(List<Setting> rows) {
    final m = {for (final r in rows) r.key: r.value};
    int num(String k, int d) => int.tryParse(m[k] ?? '') ?? d;
    final logo = m['logo'];
    return SalonSettings(
      tenantId: _db.tenantId,
      name: m['name'] ?? '',
      phone: m['phone'] ?? '',
      theme: m['theme'] ?? 'signboard',
      edition: m['edition'] ?? 'offline',
      printer: m['printer'] ?? '',
      backupFolder: m['backupFolder'] ?? '',
      logo: logo == null || logo.isEmpty ? null : base64Decode(logo),
      capacity: num('capacity', 3),
      openMinute: num('openMinute', 780),
      closeMinute: num('closeMinute', 1500),
      windowLength: num('windowLength', 120),
      daysAhead: num('daysAhead', 7),
      dayStartMinute: num('dayStartMinute', 360),
      openingCash: num('openingCash', 50000),
      printReceiptNumber: m['printReceiptNumber'] != '0',
    );
  }
}

/// Writes one setting row (updates it when it exists, never deletes).
Future<void> writeSetting(AppDb db, String key, String value) async {
  final changed =
      await (db.update(db.settings)..where((s) => s.key.equals(key))).write(
        SettingsCompanion(value: Value(value)),
      );
  if (changed == 0) {
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: key, value: value));
  }
}

/// Makes the saved edition the licensed one. The app calls it at every start,
/// so a database edited by hand never changes the edition the app reports.
Future<void> pinEdition(AppDb db, String edition) async {
  if (await readSetting(db, 'edition') != edition) {
    await writeSetting(db, 'edition', edition);
  }
}

/// Reads one setting row, or null when it was never written.
Future<String?> readSetting(AppDb db, String key) async {
  final row = await (db.select(
    db.settings,
  )..where((s) => s.key.equals(key))).getSingleOrNull();
  return row?.value;
}

/// The work day (`YYYY-MM-DD`) of the clock's now, using the saved day start.
Future<String> workDayNow(AppDb db, Clock clock) async {
  final start =
      int.tryParse(await readSetting(db, 'dayStartMinute') ?? '') ?? 360;
  return businessDate(clock.nowUtc().toLocal(), dayStartMinute: start);
}
