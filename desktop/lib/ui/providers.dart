import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show SimplePublicKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../backup/backup_service.dart';
import '../core/app_paths.dart';
import '../core/clock.dart';
import '../core/owner_contact.dart';
import '../data/booking_repo.dart';
import '../data/catalog_repo.dart';
import '../data/cut_repo.dart';
import '../data/money_repo.dart';
import '../data/sale_repo.dart';
import '../data/settings_repo.dart';
import '../data/setup_state.dart';
import '../data/staff_repo.dart';
import '../db/app_db.dart';
import '../db/key_store.dart';
import '../printing/receipt_data.dart';
import '../printing/receipt_printer.dart';
import '../printing/record_sheet.dart';
import '../printing/safe_print.dart';
import '../printing/slip_sheet.dart';
import '../security/admin_lock.dart';
import '../security/license.dart';
import '../security/reset_code.dart';
import '../security/signing.dart';
import 'settings/backup_file_picker.dart';
import 'settings/logo_picker.dart';
import 'setup/folder_picker.dart';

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

/// The license this app runs under (main.dart sets it after the license
/// check). Null only in tests that do not care about it.
final licenseProvider = Provider<License?>((ref) => null);

/// This PC's number, as the license screen shows it. Tests override it.
final machineIdProvider = Provider<String>((ref) => machineId());

/// The owner's public key that licenses and reset codes are checked with.
/// Tests override it with a key of their own.
final licensePublicKeyProvider = Provider<SimplePublicKey>(
  (ref) => appPublicKey(),
);

/// The one password reset service of the app.
final resetCodeProvider = Provider<ResetCode>(
  (ref) => ResetCode(
    ref.watch(dbProvider),
    ref.watch(clockProvider),
    ref.watch(adminLockProvider),
    machineId: ref.watch(machineIdProvider),
    publicKey: ref.watch(licensePublicKeyProvider),
  ),
);

/// The salon's settings, read once. After saving settings call
/// `ref.invalidate(settingsProvider)`. (A database stream would leave a
/// zero-length timer behind in widget tests, so this reads once.)
///
/// The edition is the LICENSE's, never the saved setting.
final settingsProvider = FutureProvider<SalonSettings>((ref) async {
  final s = await SettingsRepo(ref.watch(dbProvider)).load();
  final licensed = ref.watch(licenseProvider);
  if (licensed != null) s.edition = licensed.edition;
  return s;
});

/// Saves [settings] and reloads [settingsProvider], so the app (theme, salon
/// name) changes at once. Every screen that saves settings must use this.
/// Get the container with `ProviderScope.containerOf(context)`. The edition
/// saved is always the license's.
Future<void> saveSettings(
  ProviderContainer container,
  SalonSettings settings,
) async {
  final licensed = container.read(licenseProvider);
  if (licensed != null) settings.edition = licensed.edition;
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
    Provider<Future<Uint8List?> Function(ReceiptData)>((ref) => safeReceiptPng);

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

/// Lets the person pick a folder: its path, or null when cancelled. Tests
/// override it so no folder window opens.
final folderPickerProvider = Provider<Future<String?> Function()>(
  (ref) => pickFolder,
);

/// Folders a backup folder must not be in (see [backupForbiddenRoots]).
/// Tests override it so the real profile is never looked at.
final backupForbiddenRootsProvider = Provider<List<String>>(
  (ref) => backupForbiddenRoots(Platform.environment),
);

/// Where first-run setup stands. After a step is saved call
/// `ref.invalidate(setupStateProvider)` when the app must re-decide between
/// the setup and the shell.
final setupStateProvider = FutureProvider<SetupState>(
  (ref) => readSetupState(ref.watch(dbProvider)),
);

/// This PC's key store (the database key, the backup key). main.dart gives
/// the Windows one; tests give a memory one.
final keyStoreProvider = Provider<KeyStore>(
  (ref) => throw StateError('keyStoreProvider must be overridden'),
);

/// The Argon2id cost of the recovery code. Tests use a cheap one.
final backupKdfProvider = Provider<BackupKdf>((ref) => BackupKdf.production);

/// The one backup service of the app: the daily backup, the recovery code and
/// the restore.
final backupServiceProvider = Provider<BackupService>((ref) {
  final service = BackupService(
    db: ref.watch(dbProvider),
    keys: ref.watch(keyStoreProvider),
    clock: ref.watch(clockProvider),
    kdf: ref.watch(backupKdfProvider),
    forbidden: ref.watch(backupForbiddenRootsProvider),
  );
  ref.onDispose(() => unawaited(service.stop()));
  return service;
});

/// Lets the person pick a backup file: its path, or null when cancelled.
/// Tests override it so no file window opens.
final backupFilePickerProvider = Provider<Future<String?> Function()>(
  (ref) => pickBackupFile,
);

/// Closes the app (after a restore). Tests override it.
final appExitProvider = Provider<void Function()>(
  (ref) =>
      () => exit(0),
);

/// The owner's contact lines built into the program (none without the
/// `MAQAS_CONTACT` define). Tests override it with fake lines.
final ownerContactProvider = Provider<List<String>>(
  (ref) => contactLines(ownerContact),
);
