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

/// The folder with a `.git` entry above [path] (or the one it is in), or
/// null. A key inside a git work tree could be committed by mistake.
Directory? gitWorkTreeOf(String path) {
  var dir = File(path).absolute.parent;
  while (true) {
    if (FileSystemEntity.typeSync('${dir.path}${Platform.pathSeparator}.git') !=
        FileSystemEntityType.notFound) {
      return dir;
    }
    final up = dir.parent;
    if (up.path == dir.path) return null;
    dir = up;
  }
}

void _writeKey(File file, String text) =>
    file.writeAsStringSync(text, flush: true);

/// [write] is only for tests: it puts the key text in the file.
Future<int> makeKeys(
  List<String> args,
  StringSink out,
  StringSink err, {
  void Function(File file, String text) write = _writeKey,
}) async {
  if (args.length != 1) {
    err.writeln('Use: dart run tool/make_keys.dart <path ending in .key>');
    return 2;
  }
  final path = args.first;
  if (!path.toLowerCase().endsWith('.key')) {
    err.writeln('The file name must end in .key (git ignores those).');
    return 2;
  }
  final tree = gitWorkTreeOf(path);
  if (tree != null) {
    err.writeln(
      'That path is inside a git work tree (${tree.path}). A private key '
      'there could be committed by mistake. Choose a folder outside every '
      'repo. Nothing was written.',
    );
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
  try {
    write(file, '${base64.encode(seed)}\n');
  } catch (_) {
    // Never leave an empty or half-written key file behind.
    try {
      file.deleteSync();
    } catch (_) {}
    err.writeln('The key could not be written. The file was removed.');
    return 1;
  }
  out.writeln('Private key saved to $path. Keep it safe, never share it.');
  out.writeln('Public key: ${base64.encode(publicKey)}');
  out.writeln('Paste the public key into lib/security/public_key.dart.');
  return 0;
}

Future<void> main(List<String> args) async {
  exitCode = await makeKeys(args, stdout, stderr);
}
