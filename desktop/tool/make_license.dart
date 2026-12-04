// Owner tool: makes the license file for one PC.
//
//   dart run tool/make_license.dart <key file> <tenant> <salon name> <edition> <PC number> [out file]
//
//   key file    the private key from make_keys.dart (outside the repo)
//   tenant      the salon's id, or the word new to make a fresh one
//   salon name  in quotes if it has spaces
//   edition     offline or online
//   PC number   the 16 letters the PC's license screen shows
//   out file    where to write it (default: license.json here)
//
// A new tenant id on a PC that already has data will not open the old database.
// Give the buyer the file; they choose it on the license screen. One file
// works on that one PC only.
import 'dart:io';

import 'package:salon_desk/security/signing.dart';
import 'package:uuid/uuid.dart';

import 'key_file.dart';

Future<int> makeLicense(
  List<String> args,
  StringSink out,
  StringSink err, {
  DateTime? now,
}) async {
  if (args.length < 5 || args.length > 6) {
    err.writeln(
      'Use: dart run tool/make_license.dart <key file> <tenant|new> '
      '"<salon name>" <offline|online> <PC number> [out file]\n'
      'A new tenant id on a PC that already has data will not open the old '
      "database: use that PC's old tenant id.",
    );
    return 2;
  }
  final tenant = args[1].trim() == 'new' ? const Uuid().v4() : args[1].trim();
  final salon = args[2].trim();
  final edition = args[3].trim();
  final pc = args[4].trim().toLowerCase();
  final path = args.length == 6 ? args[5] : 'license.json';
  if (tenant.isEmpty) {
    err.writeln('The tenant must not be empty.');
    return 2;
  }
  if (salon.isEmpty) {
    err.writeln('The salon name must not be empty.');
    return 2;
  }
  if (!licenseEditions.contains(edition)) {
    err.writeln('The edition must be offline or online.');
    return 2;
  }
  if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(pc)) {
    err.writeln('The PC number is 16 letters and digits (0-9, a-f).');
    return 2;
  }
  final key = await readKeyFile(args[0], err);
  if (key == null) return 1;

  final issued = (now ?? DateTime.now()).toUtc().toIso8601String();
  final signature = await signBytes(
    licenseBytes(
      tenantId: tenant,
      salonName: salon,
      edition: edition,
      machineId: pc,
      issued: issued,
    ),
    key,
  );
  File(path).writeAsStringSync(
    licenseFileText(
      tenantId: tenant,
      salonName: salon,
      edition: edition,
      machineId: pc,
      issued: issued,
      signature: encodeSignature(signature),
    ),
    flush: true,
  );
  out.writeln('License written to $path');
  out.writeln('Tenant: $tenant');
  out.writeln('Edition: $edition, PC: $pc');
  return 0;
}

Future<void> main(List<String> args) async {
  exitCode = await makeLicense(args, stdout, stderr);
}
