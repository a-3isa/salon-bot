// Release guard: run this FIRST before building a version for a customer.
//
//   dart run tool/check_release.dart [path of the build defines JSON]
//
// With the path of the defines file (the one given to
// `flutter build windows --dart-define-from-file=...`, kept outside the
// repo) it also fails unless the file holds a non-empty MAQAS_CONTACT with at
// least one contact line. Without it, a warning says the contact was not
// checked. The contact itself is never printed.
//
// Fails (exit code 1) while the throw-away license key or a placeholder name
// is still in the project: the public key in lib/security/public_key.dart,
// and display_name, publisher_display_name and identity_name of msix_config in
// pubspec.yaml. It reads the project only; it never touches a private key.
import 'dart:convert';
import 'dart:io';

import 'package:salon_desk/core/owner_contact.dart';
import 'package:salon_desk/security/public_key.dart';

/// The public key whose private half was thrown away. No license can ever be
/// made for it, so a build that still carries it cannot be sold.
const throwawayPublicKey = '1gKL03gTggKoGoMc9un00S0lUploIT5uTwCZ2sk1Dms=';

/// The names msix_config must carry. A value is the placeholder text that
/// still blocks a release; null means the owner decided the name (the
/// product name "Maqas" and its identity Maqas.Desk), so it only
/// has to be there.
const _placeholders = <String, String?>{
  'display_name': null,
  'publisher_display_name': 'OWNER NAME HERE',
  'identity_name': null,
};

/// The `key: value` lines (two-space indent, not commented) of the
/// `msix_config` block of [pubspec].
Map<String, String> msixFields(String pubspec) {
  final out = <String, String>{};
  var inBlock = false;
  for (final line in pubspec.split(RegExp(r'\r?\n'))) {
    if (!inBlock) {
      if (line.trimRight() == 'msix_config:') inBlock = true;
      continue;
    }
    // The block ends at the next line that starts in column 0.
    if (line.isNotEmpty && !line.startsWith(' ') && !line.startsWith('#')) {
      break;
    }
    final m = RegExp(r'^  ([A-Za-z_]+):\s*(.*?)\s*$').firstMatch(line);
    if (m != null) out[m.group(1)!] = yamlValue(m.group(2)!);
  }
  return out;
}

/// A YAML scalar as plain text: matching single or double quotes are taken
/// off, and a trailing `# comment` is dropped, so `"Maqas" # x` and
/// `Maqas` are the same value.
String yamlValue(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return '';
  final q = v[0];
  if (q == '"' || q == "'") {
    final end = v.indexOf(q, 1);
    if (end > 0) return v.substring(1, end);
    return v.substring(1);
  }
  final hash = v.indexOf(RegExp(r'\s#'));
  return (hash >= 0 ? v.substring(0, hash) : v).trim();
}

/// What still blocks a release (empty: nothing). Pure: the caller gives the
/// public key and the text of pubspec.yaml.
List<String> checkRelease({
  required String publicKey,
  required String pubspec,
}) {
  final problems = <String>[];
  if (publicKey.trim() == throwawayPublicKey) {
    problems.add(
      'The license public key in lib/security/public_key.dart is the '
      'throw-away one. Run "dart run tool/make_keys.dart <path>.key" and '
      'paste the public key there.',
    );
  }
  final fields = msixFields(pubspec);
  _placeholders.forEach((key, placeholder) {
    final v = fields[key];
    if (v == null || v.isEmpty || (placeholder != null && v == placeholder)) {
      problems.add(
        'msix_config $key in pubspec.yaml is '
        '${v == null || v.isEmpty ? 'missing' : 'still "$placeholder"'}. '
        'Set the real one.',
      );
    }
  });
  return problems;
}

/// What is wrong with the build defines [jsonText] (the text of the file for
/// `--dart-define-from-file`): it must be a JSON object with a MAQAS_CONTACT
/// string that holds at least one contact line. Empty when it is good. The
/// contact text is never put in a message.
List<String> checkDefines(String jsonText) {
  Object? json;
  try {
    json = jsonDecode(jsonText);
  } catch (_) {
    return ['The defines file is not valid JSON.'];
  }
  if (json is! Map) {
    return ['The defines file must be a JSON object with MAQAS_CONTACT.'];
  }
  final contact = json['MAQAS_CONTACT'];
  if (contact is! String) {
    return ['MAQAS_CONTACT is missing in the defines file (it must be text).'];
  }
  // A real line break in a define breaks `flutter build windows`: MSBuild
  // turns the encoded %0A back into a line break inside the compiler command.
  // The app also splits on the two characters backslash and n, so write that.
  if (contact.contains('\n') || contact.contains('\r')) {
    return [
      'MAQAS_CONTACT holds a real line break, which breaks the Windows '
          'build. In the JSON file write \\\\n (two backslashes and n) '
          'between the lines.',
    ];
  }
  if (contactLines(contact).isEmpty) {
    return ['MAQAS_CONTACT in the defines file has no contact line.'];
  }
  return const [];
}

/// Prints the result; returns the exit code (0 ready, 1 not ready).
///
/// [defines] is the defines file given on the command line: its [path] and
/// its [text] (null when it could not be read). Null when none was given:
/// the contact is then not checked, and a warning line says so.
int runCheck({
  required String publicKey,
  required String pubspec,
  required StringSink out,
  required StringSink err,
  ({String path, String? text})? defines,
}) {
  final problems = checkRelease(publicKey: publicKey, pubspec: pubspec);
  if (defines != null) {
    final text = defines.text;
    problems.addAll(
      text == null
          ? ['The defines file could not be read: ${defines.path}']
          : checkDefines(text),
    );
  }
  if (problems.isEmpty) {
    out.writeln('Release check passed: nothing is a placeholder, ready.');
    if (defines == null) {
      out.writeln(
        'WARNING: the contact was not checked. Give the defines file: '
        'dart run tool/check_release.dart <defines.json>',
      );
    }
    return 0;
  }
  err.writeln('NOT ready for a release:');
  for (final p in problems) {
    err.writeln('- $p');
  }
  return 1;
}

void main(List<String> args) {
  final pubspec = File('pubspec.yaml');
  if (!pubspec.existsSync()) {
    stderr.writeln(
      'Run this from the desktop folder (pubspec.yaml not found).',
    );
    exitCode = 2;
    return;
  }
  ({String path, String? text})? defines;
  if (args.isNotEmpty) {
    String? text;
    try {
      text = File(args.first).readAsStringSync();
    } catch (_) {}
    defines = (path: args.first, text: text);
  }
  exitCode = runCheck(
    publicKey: licensePublicKeyBase64,
    pubspec: pubspec.readAsStringSync(),
    out: stdout,
    err: stderr,
    defines: defines,
  );
}
