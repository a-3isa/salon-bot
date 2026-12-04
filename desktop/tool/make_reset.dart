// Owner tool: makes a one-time password reset code.
//
//   dart run tool/make_reset.dart <key file> <challenge> <PC number>
//
//   challenge   the groups of letters the app shows on its reset screen
//   PC number   the 16 letters of that PC (the license screen shows them)
//
// Send the printed code to the salon. It works once, on that PC, for that
// challenge only.
import 'dart:io';

import 'package:salon_desk/security/signing.dart';

import 'key_file.dart';

Future<int> makeReset(List<String> args, StringSink out, StringSink err) async {
  if (args.length != 3) {
    err.writeln(
      'Use: dart run tool/make_reset.dart <key file> <challenge> <PC number>',
    );
    return 2;
  }
  final challenge = normalizeChallenge(args[1]);
  final pc = args[2].trim().toLowerCase();
  if (!isChallenge(challenge)) {
    err.writeln('The challenge is 32 letters and digits (0-9, a-f).');
    return 2;
  }
  if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(pc)) {
    err.writeln('The PC number is 16 letters and digits (0-9, a-f).');
    return 2;
  }
  final key = await readKeyFile(args[0], err);
  if (key == null) return 1;
  final signature = await signBytes(
    resetBytes(challenge: challenge, machineId: pc),
    key,
  );
  out.writeln(encodeResetCode(signature));
  return 0;
}

Future<void> main(List<String> args) async {
  exitCode = await makeReset(args, stdout, stderr);
}
