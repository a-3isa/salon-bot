import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../data/booking_repo.dart';
import '../data/catalog_repo.dart';
import '../data/cut_repo.dart';
import '../data/money_repo.dart';
import '../data/sale_repo.dart';
import '../data/settings_repo.dart';
import '../data/staff_repo.dart';
import '../db/app_db.dart';
import '../printing/receipt_data.dart';
import '../printing/receipt_printer.dart';
import '../printing/record_sheet.dart';
import '../printing/safe_print.dart';
import '../printing/slip_sheet.dart';
import '../security/admin_lock.dart';
import 'settings/logo_picker.dart';

/// The open database. main.dart and tests override it.
final dbProvider = Provider<AppDb>(
  (ref) => throw StateError('dbProvider must be overridden'),
);

/// Source of time. Tests override it with a FakeClock.
final clockProvider = Provider<Clock>((ref) => const SystemClock());

/// The one admin lock of the app (its try counter lives in the instance).
final adminLockProvider = Provider<AdminLock>(
  (ref) => AdminLock(ref.watch(dbProvider), ref.watch(clockProvider)),
);

/// The salon's settings, read once. After saving settings call
/// `ref.invalidate(settingsProvider)`. (A database stream would leave a
/// zero-length timer behind in widget tests, so this reads once.)
final settingsProvider = FutureProvider<SalonSettings>(
  (ref) => SettingsRepo(ref.watch(dbProvider)).load(),
);

/// Saves [settings] and reloads [settingsProvider], so the app (theme, salon
/// name) changes at once. Every screen that saves settings must use this.
/// Get the container with `ProviderScope.containerOf(context)`.
Future<void> saveSettings(
  ProviderContainer container,
  SalonSettings settings,
) async {
  await SettingsRepo(container.read(dbProvider)).save(settings);
  container.invalidate(settingsProvider);
  await container.read(settingsProvider.future);
}

/// Barbers and workers.
final staffRepoProvider = Provider<StaffRepo>(
  (ref) => StaffRepo(ref.watch(dbProvider), ref.watch(clockProvider)),
);

/// Desk bookings.
final bookingRepoProvider = Provider<BookingRepo>(
  (ref) => BookingRepo(
    ref.watch(dbProvider),
    ref.watch(clockProvider),
    ref.watch(staffRepoProvider),
  ),
);

/// Services and products.
final catalogRepoProvider = Provider<CatalogRepo>(
  (ref) => CatalogRepo(ref.watch(dbProvider), ref.watch(clockProvider)),
);

/// Payments and receipts.
final saleRepoProvider = Provider<SaleRepo>(
  (ref) => SaleRepo(
    ref.watch(dbProvider),
    ref.watch(clockProvider),
    ref.watch(staffRepoProvider),
  ),
);

/// The cuts list, edits, cancels and product refunds.
final cutRepoProvider = Provider<CutRepo>(
  (ref) => CutRepo(
    ref.watch(dbProvider),
    ref.watch(clockProvider),
    ref.watch(staffRepoProvider),
  ),
);

/// Wages, advances and the cash drawer.
final moneyRepoProvider = Provider<MoneyRepo>(
  (ref) => MoneyRepo(
    ref.watch(dbProvider),
    ref.watch(clockProvider),
    ref.watch(staffRepoProvider),
  ),
);

/// The printer. Tests override it with a fake so nothing reaches a real one.
final receiptPrinterProvider = Provider<ReceiptPrinter>(
  (ref) => WindowsReceiptPrinter(),
);

/// Draws a receipt as a picture, or null when that fails. Tests override it.
final receiptRendererProvider =
    Provider<Future<Uint8List?> Function(ReceiptData)>(
      (ref) => safeReceiptPng,
    );

/// Draws a staff record as a picture, or null when that fails. Tests
/// override it.
final recordRendererProvider =
    Provider<Future<Uint8List?> Function(RecordData)>((ref) => safeRecordPng);

/// Draws a money slip (expense or salary) as a picture, or null when that
/// fails. Tests override it.
final slipRendererProvider = Provider<Future<Uint8List?> Function(SlipData)>(
  (ref) => safeSlipPng,
);

/// Lets the person pick a logo file: the bytes, or null when cancelled.
/// Tests override it so no file window opens.
final logoPickerProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => pickLogoFile,
);
