import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:salon_desk/security/signing.dart';

/// Reads the owner's private key file written by make_keys.dart. Null (and a
/// line on [err]) when the file is missing or is not a key file. The key is
/// never printed.
Future<SimpleKeyPair?> readKeyFile(String path, StringSink err) async {
  final file = File(path);
  if (!file.existsSync()) {
    err.writeln('The key file was not found.');
    return null;
  }
  try {
    final seed = base64.decode(file.readAsStringSync().trim());
    if (seed.length != 32) throw const FormatException('length');
    return await keyPairFromSeed(seed);
  } catch (_) {
    err.writeln('That file is not a key file made by make_keys.dart.');
    return null;
  }
}
