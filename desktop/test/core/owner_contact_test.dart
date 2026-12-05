import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/owner_contact.dart';

// Only fake contact details here: this repo is public.
void main() {
  test('a build with no define has no contact lines', () {
    // The tests run without --dart-define, so the value is empty.
    expect(ownerContact, isEmpty);
    expect(contactLines(ownerContact), isEmpty);
  });

  test('splits on a real line break', () {
    expect(contactLines('Ahmed 0100 000 0000\ntest@example.com'), [
      'Ahmed 0100 000 0000',
      'test@example.com',
    ]);
    expect(contactLines('a\r\nb\rc'), ['a', 'b', 'c']);
  });

  test('splits on the two characters backslash and n', () {
    expect(contactLines(r'line 1\nline 2\n\nline 3'), [
      'line 1',
      'line 2',
      'line 3',
    ]);
    // Both kinds can be mixed.
    expect(contactLines('a\\nb\nc'), ['a', 'b', 'c']);
  });

  test('trims and drops empty lines', () {
    expect(contactLines('  one  \n\n   \n\t two\t\n'), ['one', 'two']);
    expect(contactLines(''), isEmpty);
    expect(contactLines('  \n \\n  '), isEmpty);
  });

  test('keeps the first 4 lines and ignores the rest', () {
    expect(contactLines('1\n2\n3\n4\n5\n6'), ['1', '2', '3', '4']);
    expect(contactLines('\n1\n\n2\n\n3\n4\n5'), ['1', '2', '3', '4']);
  });

  test('cuts a line to 200 characters, not bytes', () {
    final out = contactLines('${'x' * 200}\n${'y' * 201}\n${'م' * 500}');
    expect(out[0], 'x' * 200);
    expect(out[1], 'y' * 200);
    expect(out[2].runes.length, 200);
  });

  test('markup and links stay plain text', () {
    expect(contactLines('<b>x</b> https://example.com'), [
      '<b>x</b> https://example.com',
    ]);
  });
}
