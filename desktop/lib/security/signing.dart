import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'public_key.dart';

// What the app and the owner's tools (tool/*.dart) share: the exact bytes that
// get signed, and the text forms of keys, signatures and challenges. This file
// has no Flutter or Windows imports, so a plain `dart run` script can use it.
// The app only ever VERIFIES. The private key lives in a file outside the
// repo and is read by the tools alone.

/// The two editions a license can grant.
const licenseEditions = ['offline', 'online'];

/// The app's built-in public key (see public_key.dart).
SimplePublicKey appPublicKey() => publicKeyFromBase64(licensePublicKeyBase64);

SimplePublicKey publicKeyFromBase64(String text) =>
    SimplePublicKey(base64.decode(text.trim()), type: KeyPairType.ed25519);

/// The key pair of a 32-byte private seed (the owner's `*.key` file).
Future<SimpleKeyPair> keyPairFromSeed(List<int> seed) =>
    Ed25519().newKeyPairFromSeed(seed);

Uint8List _framed(String domain, List<String> fields) {
  final out = BytesBuilder();
  void put(String s) {
    final b = utf8.encode(s);
    out.add([
      (b.length >> 24) & 255,
      (b.length >> 16) & 255,
      (b.length >> 8) & 255,
      b.length & 255,
    ]);
    out.add(b);
  }

  put(domain);
  for (final f in fields) {
    put(f);
  }
  return out.toBytes();
}

/// The bytes a license signature covers. Every field has its length in front
/// of it, so no two different licenses give the same bytes, and the first
/// field names the purpose, so a reset code can never pass as a license.
Uint8List licenseBytes({
  required String tenantId,
  required String salonName,
  required String edition,
  required String machineId,
  required String issued,
}) => _framed('SalonDesk/license/v1', [
  tenantId,
  salonName,
  edition,
  machineId,
  issued,
]);

/// The bytes a reset code signs: the challenge the app showed and the PC's
/// number.
Uint8List resetBytes({required String challenge, required String machineId}) =>
    _framed('SalonDesk/reset/v1', [normalizeChallenge(challenge), machineId]);

/// The text of a license file. Four lines of fields, then the signature.
String licenseFileText({
  required String tenantId,
  required String salonName,
  required String edition,
  required String machineId,
  required String issued,
  required String signature,
}) => const JsonEncoder.withIndent('  ').convert({
  'tenantId': tenantId,
  'salonName': salonName,
  'edition': edition,
  'machineId': machineId,
  'issued': issued,
  'signature': signature,
});

Future<Uint8List> signBytes(Uint8List data, SimpleKeyPair key) async =>
    Uint8List.fromList((await Ed25519().sign(data, keyPair: key)).bytes);

/// True only when [signature] is a good Ed25519 signature of [data] by
/// [publicKey]. Never throws.
Future<bool> verifyBytes(
  Uint8List data,
  List<int> signature,
  SimplePublicKey publicKey,
) async {
  if (signature.length != 64) return false;
  try {
    return await Ed25519().verify(
      data,
      signature: Signature(signature, publicKey: publicKey),
    );
  } catch (_) {
    return false;
  }
}

/// A signature as it sits in a license file (standard base64).
String encodeSignature(List<int> bytes) => base64.encode(bytes);

/// The signature bytes of [text], or null unless it is exactly the canonical
/// base64 text of 64 bytes (a changed last letter that leaves the bytes the
/// same is still refused).
Uint8List? decodeSignature(String text) {
  try {
    final bytes = base64.decode(text);
    if (base64.encode(bytes) != text) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}

/// A reset code as the owner sends it: URL-safe base64 without `=`, so it
/// survives a chat message.
String encodeResetCode(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// The signature bytes of a pasted reset code, or null when it is not one.
/// Spaces and new lines (a code split by a chat app) are ignored.
Uint8List? decodeResetCode(String text) {
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (t.isEmpty || t.length > 200) return null;
  try {
    final bytes = base64Url.decode(base64Url.normalize(t));
    if (encodeResetCode(bytes) != t) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}

/// A challenge in its one inner form: lower case letters and digits, no
/// dashes or spaces.
String normalizeChallenge(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');

/// True when [normalized] is 32 hex letters (128 bits).
bool isChallenge(String normalized) =>
    RegExp(r'^[0-9a-f]{32}$').hasMatch(normalized);

/// A new challenge: 128 bits from [random] (a secure one unless a test gives
/// its own), as 32 hex letters.
String newChallengeHex([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// A challenge as it is shown and read aloud: groups of four, `ab12-cd34-...`.
String showChallenge(String normalized) => [
  for (var i = 0; i < normalized.length; i += 4) normalized.substring(i, i + 4),
].join('-');
