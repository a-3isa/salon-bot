import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/security/public_key.dart';

import '../../tool/check_release.dart';

const _good = '''
name: salon_desk
msix_config:
  display_name: Barber Pro
  publisher_display_name: Ahmed Salon Software
  identity_name: BarberPro.Desk
  msix_version: 0.1.0.0
  install_certificate: false
''';

const _nl = '\n';
const _otherKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';

void main() {
  test(
    'the key in the code is the owner\'s real key, not the throw-away one',
    () {
      expect(licensePublicKeyBase64, isNot(throwawayPublicKey));
      expect(licensePublicKeyBase64, hasLength(44));
    },
  );

  test('a real key and real names pass', () {
    expect(checkRelease(publicKey: _otherKey, pubspec: _good), isEmpty);
  });

  test('the throw-away key fails', () {
    final p = checkRelease(publicKey: throwawayPublicKey, pubspec: _good);
    expect(p, hasLength(1));
    expect(p.single, contains('public key'));
  });

  test(
    'the placeholder publisher name fails; the decided product name passes',
    () {
      final cases = {
        'publisher_display_name: OWNER NAME HERE': 'publisher_display_name',
      };
      for (final ok in [
        'display_name: Salon Desk',
        'identity_name: SalonDesk.Offline',
      ]) {
        final key = ok.split(':').first;
        final text = _good
            .split('\n')
            .map((l) => l.trimLeft().startsWith('$key:') ? '  $ok' : l)
            .join('\n');
        expect(
          checkRelease(publicKey: _otherKey, pubspec: text),
          isEmpty,
          reason: ok,
        );
      }
      for (final e in cases.entries) {
        final key = e.key.split(':').first;
        final text = _good
            .split('\n')
            .map((l) => l.trimLeft().startsWith('$key:') ? '  ${e.key}' : l)
            .join('\n');
        final p = checkRelease(publicKey: _otherKey, pubspec: text);
        expect(p, hasLength(1), reason: e.key);
        expect(p.single, contains(e.value));
      }
    },
  );

  test('quotes and a trailing comment do not hide a placeholder', () {
    String put(String key, String value) => _good
        .split(_nl)
        .map((l) => l.trimLeft().startsWith('$key:') ? '  $key: $value' : l)
        .join(_nl);
    for (final v in [
      '"OWNER NAME HERE"',
      "'OWNER NAME HERE'",
      '"OWNER NAME HERE" # change me',
      'OWNER NAME HERE # change me',
    ]) {
      final p = checkRelease(
        publicKey: _otherKey,
        pubspec: put('publisher_display_name', v),
      );
      expect(p, hasLength(1), reason: v);
      expect(p.single, contains('publisher_display_name'), reason: v);
    }
    // The decided product name, quoted, passes.
    expect(
      checkRelease(
        publicKey: _otherKey,
        pubspec: put('display_name', '"Salon Desk"'),
      ),
      isEmpty,
    );
    // An empty quoted value is missing.
    final empty = checkRelease(
      publicKey: _otherKey,
      pubspec: put('display_name', '""'),
    );
    expect(empty.single, contains('missing'));
    // Quoted real names pass.
    expect(
      checkRelease(
        publicKey: _otherKey,
        pubspec: put('display_name', '"Barber Pro"'),
      ),
      isEmpty,
    );
  });

  test('a missing or empty name fails', () {
    final none = _good
        .split('\n')
        .where((l) => !l.contains('publisher_display_name'))
        .join('\n');
    expect(
      checkRelease(publicKey: _otherKey, pubspec: none).single,
      contains('publisher_display_name'),
    );
    final empty = _good.replaceFirst(
      'display_name: Barber Pro',
      'display_name:',
    );
    expect(
      checkRelease(publicKey: _otherKey, pubspec: empty).single,
      contains('display_name'),
    );
  });

  test('a commented line does not count', () {
    final text = '$_good  # display_name: Salon Desk\n';
    expect(checkRelease(publicKey: _otherKey, pubspec: text), isEmpty);
  });

  test('all the problems are listed together', () {
    final p = checkRelease(
      publicKey: throwawayPublicKey,
      pubspec: 'msix_config:\n  display_name: Salon Desk\n',
    );
    // The throw-away key, plus publisher_display_name and identity_name missing.
    expect(p.length, 3);
  });

  test('the real pubspec has the three msix names the check reads', () {
    final text = File('pubspec.yaml').readAsStringSync();
    final fields = msixFields(text);
    for (final k in [
      'display_name',
      'publisher_display_name',
      'identity_name',
    ]) {
      expect(fields.containsKey(k), isTrue, reason: k);
    }
  });

  test('the command prints the problems and returns 1; a clean run is 0', () {
    final out = StringBuffer(), err = StringBuffer();
    expect(
      runCheck(
        publicKey: throwawayPublicKey,
        pubspec: _good,
        out: out,
        err: err,
      ),
      1,
    );
    expect(err.toString(), contains('public key'));
    final out2 = StringBuffer(), err2 = StringBuffer();
    expect(
      runCheck(publicKey: _otherKey, pubspec: _good, out: out2, err: err2),
      0,
    );
    expect(out2.toString(), contains('ready'));
    expect(err2.toString(), isEmpty);
  });

  group('the build defines file', () {
    // Only fake contact details here: this repo is public.
    // In the JSON text the line break is written as two backslashes and n,
    // so the value holds the two characters backslash and n, not a real break.
    const good = r'{"MAQAS_CONTACT": "Ahmed 0100 000 0000\\ntest@example.com"}';

    test('a JSON with a contact line is good', () {
      expect(checkDefines(good), isEmpty);
      // The two characters backslash and n also split lines.
      expect(checkDefines(r'{"MAQAS_CONTACT": "a\\nb"}'), isEmpty);
      // Other defines may be there.
      expect(
        checkDefines('{"OTHER": 1, "MAQAS_CONTACT": "test@example.com"}'),
        isEmpty,
      );
    });

    test('not JSON, not an object, no key, not text or no line all fail', () {
      for (final bad in [
        '',
        'not json',
        '[1, 2]',
        '"text"',
        '{}',
        '{"MAQAS_CONTACT": 5}',
        '{"MAQAS_CONTACT": null}',
        '{"MAQAS_CONTACT": ""}',
        '{"MAQAS_CONTACT": "   "}',
        r'{"MAQAS_CONTACT": "\\n \\n"}',
        '{"maqas_contact": "test@example.com"}',
      ]) {
        final p = checkDefines(bad);
        expect(p, hasLength(1), reason: bad);
        // The message never carries the contact text.
        expect(p.single, isNot(contains('example.com')), reason: bad);
      }
    });

    test('a real line break in the value fails (it breaks the build)', () {
      // JSON "\n" decodes to a real line break.
      final p = checkDefines('{"MAQAS_CONTACT": "a\\nb"}');
      expect(p, hasLength(1));
      expect(p.single, contains('line break'));
      expect(p.single, isNot(contains('example.com')));
    });

    test('without the file a clean run passes with a warning', () {
      final out = StringBuffer(), err = StringBuffer();
      expect(
        runCheck(publicKey: _otherKey, pubspec: _good, out: out, err: err),
        0,
      );
      expect(out.toString(), contains('WARNING'));
      expect(out.toString(), contains('contact was not checked'));
      expect(err.toString(), isEmpty);
    });

    test('with a good file a clean run passes with no warning', () {
      final out = StringBuffer(), err = StringBuffer();
      expect(
        runCheck(
          publicKey: _otherKey,
          pubspec: _good,
          out: out,
          err: err,
          defines: (path: 'C:/x/build_defines.json', text: good),
        ),
        0,
      );
      expect(out.toString(), isNot(contains('WARNING')));
      expect(out.toString() + err.toString(), isNot(contains('example.com')));
    });

    test('with a bad or unreadable file the run fails', () {
      for (final text in ['{"MAQAS_CONTACT": ""}', 'oops', null]) {
        final out = StringBuffer(), err = StringBuffer();
        expect(
          runCheck(
            publicKey: _otherKey,
            pubspec: _good,
            out: out,
            err: err,
            defines: (path: 'C:/x/build_defines.json', text: text),
          ),
          1,
          reason: '$text',
        );
        expect(err.toString(), contains('NOT ready'));
      }
    });

    test('the defines problems come with the other problems', () {
      final err = StringBuffer();
      expect(
        runCheck(
          publicKey: throwawayPublicKey,
          pubspec: _good,
          out: StringBuffer(),
          err: err,
          defines: (path: 'p', text: '{}'),
        ),
        1,
      );
      expect(err.toString(), contains('public key'));
      expect(err.toString(), contains('MAQAS_CONTACT'));
    });
  });
}
