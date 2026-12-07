import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartSha256;
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'signing.dart';

/// Name of the license file in the app's folder.
const licenseFileName = 'license.json';

/// A license file is a few hundred bytes. Anything bigger is not one.
const _maxLicenseBytes = 16 * 1024;

const _fields = {
  'tenantId',
  'salonName',
  'edition',
  'machineId',
  'issued',
  'signature',
};

/// What the signed license file says. Only [checkLicense] and
/// [inspectLicense] make one, and only from a file that passed the check.
class License {
  const License({
    required this.tenantId,
    required this.salonName,
    required this.edition,
    required this.machineId,
    required this.issued,
  });

  /// The salon this license is for. The database belongs to it.
  final String tenantId;
  final String salonName;

  /// `offline` or `online`. The app reports this edition, never a setting.
  final String edition;

  /// The one PC this license works on.
  final String machineId;
  final DateTime issued;
}

enum LicenseCheck {
  /// Signed by the owner, for this PC.
  ok,

  /// There is no license file.
  missing,

  /// A good license, but made for another PC.
  wrongPc,

  /// Not a license, or changed after it was signed.
  broken,
}

/// The answer of [inspectLicense]: the check, and the license when ok.
typedef LicenseResult = ({LicenseCheck check, License? license});

/// Checks the license file [f] for the PC [machineId]. [publicKey] is the
/// owner's public key (the app's built-in one unless a test gives its own).
Future<LicenseCheck> checkLicense(
  File f,
  String machineId, {
  SimplePublicKey? publicKey,
}) async => (await inspectLicense(f, machineId, publicKey: publicKey)).check;

/// Like [checkLicense], and gives the license when it is ok.
Future<LicenseResult> inspectLicense(
  File f,
  String machineId, {
  SimplePublicKey? publicKey,
}) async {
  try {
    if (!await f.exists()) return (check: LicenseCheck.missing, license: null);
    if (await f.length() > _maxLicenseBytes) {
      return (check: LicenseCheck.broken, license: null);
    }
    final text = utf8.decode(await f.readAsBytes());
    return inspectLicenseText(text, machineId, publicKey: publicKey);
  } catch (_) {
    // Unreadable or not text: nothing to trust.
    return (check: LicenseCheck.broken, license: null);
  }
}

/// The check on license [text] itself. The signature is checked first: a
/// license whose PC number was edited is broken, not "another PC".
Future<LicenseResult> inspectLicenseText(
  String text,
  String machineId, {
  SimplePublicKey? publicKey,
}) async {
  const broken = (check: LicenseCheck.broken, license: null);
  try {
    if (text.length > _maxLicenseBytes) return broken;
    // A leading byte-order mark is what Notepad adds; it says nothing.
    final body = text.startsWith('﻿') ? text.substring(1) : text;
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return broken;
    if (json.length != _fields.length || !json.keys.every(_fields.contains)) {
      return broken;
    }
    final values = <String, String>{};
    for (final k in _fields) {
      final v = json[k];
      if (v is! String) return broken;
      values[k] = v;
    }
    final tenant = values['tenantId']!;
    final edition = values['edition']!;
    final issuedText = values['issued']!;
    if (tenant.isEmpty || !licenseEditions.contains(edition)) return broken;
    final issued = DateTime.tryParse(issuedText);
    if (issued == null || !issued.isUtc) return broken;

    final signature = decodeSignature(values['signature']!);
    if (signature == null) return broken;
    final good = await verifyBytes(
      licenseBytes(
        tenantId: tenant,
        salonName: values['salonName']!,
        edition: edition,
        machineId: values['machineId']!,
        issued: issuedText,
      ),
      signature,
      publicKey ?? appPublicKey(),
    );
    if (!good) return broken;
    if (values['machineId'] != machineId) {
      return (check: LicenseCheck.wrongPc, license: null);
    }
    return (
      check: LicenseCheck.ok,
      license: License(
        tenantId: tenant,
        salonName: values['salonName']!,
        edition: edition,
        machineId: machineId,
        issued: issued,
      ),
    );
  } catch (_) {
    return broken;
  }
}

/// Puts [text] in place as the license [target], but only when it is ok for
/// [machineId]. Anything else leaves [target] as it was. The new text is
/// written beside it first and moved over, so a power cut never leaves half a
/// license.
Future<LicenseCheck> installLicenseText(
  String text,
  File target,
  String machineId, {
  SimplePublicKey? publicKey,
}) async {
  final r = await inspectLicenseText(text, machineId, publicKey: publicKey);
  if (r.check != LicenseCheck.ok) return r.check;
  final temp = File('${target.path}.new');
  try {
    await target.parent.create(recursive: true);
    await temp.writeAsString(text, flush: true);
    await temp.rename(target.path);
    return LicenseCheck.ok;
  } catch (_) {
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {}
    return LicenseCheck.broken;
  }
}

/// This PC's number: the first 16 lower case hex letters of the SHA-256 of
/// the Windows MachineGuid. [readGuid] is the reader of the registry value
/// (tests give their own). Throws [StateError] when there is no MachineGuid.
String machineId({String? Function() readGuid = readMachineGuid}) {
  final guid = readGuid()?.trim() ?? '';
  if (guid.isEmpty) throw StateError('MachineGuid is not available');
  final hash = const DartSha256().hashSync(utf8.encode(guid)).bytes;
  return hash.take(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Reads `HKLM\SOFTWARE\Microsoft\Cryptography\MachineGuid` (64-bit view), or
/// null when it cannot be read.
String? readMachineGuid() {
  if (!Platform.isWindows) return null;
  // A text value, read from the 64-bit part of the registry.
  final flags = REG_ROUTINE_FLAGS(RRF_RT_REG_SZ | 0x00010000);
  return using((arena) {
    final sub = arena.pcwstr(r'SOFTWARE\Microsoft\Cryptography');
    final name = arena.pcwstr('MachineGuid');
    final size = arena<Uint32>();
    var err = RegGetValue(
      HKEY_LOCAL_MACHINE,
      sub,
      name,
      flags,
      null,
      null,
      size,
    );
    if (err != ERROR_SUCCESS || size.value < 2) return null;
    final buffer = arena<Uint8>(size.value);
    err = RegGetValue(HKEY_LOCAL_MACHINE, sub, name, flags, null, buffer, size);
    if (err != ERROR_SUCCESS) return null;
    final units = buffer.cast<Uint16>().asTypedList(size.value ~/ 2);
    // The value ends with a zero unit.
    return String.fromCharCodes(units.takeWhile((c) => c != 0));
  });
}
