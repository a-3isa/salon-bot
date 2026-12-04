// Owner tool: makes the signing key pair, ONCE.
//
//   dart run tool/make_keys.dart C:\secret\salon.key
//
// Writes the PRIVATE key to the file you name (it must end in .key and must
// not exist yet; keep it outside this repo and back it up: without it no
// license or reset code can ever be made) and prints the PUBLIC key. Paste
// the public key into lib/security/public_key.dart and build the app.
// The private key is never printed.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:salon_desk/security/signing.dart';

Future<int> makeKeys(List<String> args, StringSink out, StringSink err) async {
  if (args.length != 1) {
    err.writeln('Use: dart run tool/make_keys.dart <path ending in .key>');
    return 2;
  }
  final path = args.first;
  if (!path.toLowerCase().endsWith('.key')) {
    err.writeln('The file name must end in .key (git ignores those).');
    return 2;
  }
  final file = File(path);
  if (file.existsSync()) {
    err.writeln('That file already exists. It was not changed.');
    return 1;
  }
  // The seed is the private key (32 secret bytes).
  final random = Random.secure();
  final seed = List<int>.generate(32, (_) => random.nextInt(256));
  final publicKey = (await (await keyPairFromSeed(
    seed,
  )).extractPublicKey()).bytes;
  try {
    // Fails when the file appeared meanwhile: never overwrites.
    file.createSync(exclusive: true, recursive: true);
  } on FileSystemException {
    err.writeln('The key file could not be created. Nothing was written.');
    return 1;
  }
  file.writeAsStringSync('${base64.encode(seed)}\n', flush: true);
  out.writeln('Private key saved to $path. Keep it safe, never share it.');
  out.writeln('Public key: ${base64.encode(publicKey)}');
  out.writeln('Paste the public key into lib/security/public_key.dart.');
  return 0;
}

Future<void> main(List<String> args) async {
  exitCode = await makeKeys(args, stdout, stderr);
}
