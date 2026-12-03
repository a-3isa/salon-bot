// Money is whole piastres (100 = 1 pound). Never a double.

/// Largest whole-pound digit count accepted, so the piastre total can never
/// overflow.
const int _maxWholeDigits = 12;

final RegExp _number = RegExp(r'^(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?$');

String _latinDigits(String text) {
  final out = StringBuffer();
  for (final r in text.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      out.writeCharCode(0x30 + r - 0x0660); // Arabic-Indic
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      out.writeCharCode(0x30 + r - 0x06F0); // Eastern Arabic-Indic
    } else if (r == 0x066C) {
      out.write(','); // Arabic thousands mark
    } else if (r == 0x066B) {
      out.write('.'); // Arabic decimal mark
    } else {
      out.writeCharCode(r);
    }
  }
  return out.toString();
}

/// Typed pounds to piastres, or null when the text is not a valid amount.
int? parsePounds(String text) {
  final m = _number.firstMatch(_latinDigits(text.trim()));
  if (m == null) return null;
  final whole = m.group(1)!.replaceAll(',', '');
  if (whole.length > _maxWholeDigits) return null;
  final frac = (m.group(2) ?? '').padRight(2, '0');
  return int.parse(whole) * 100 + (frac.isEmpty ? 0 : int.parse(frac));
}

/// Piastres to text: whole pounds, or two decimals when piastres remain.
String formatPounds(int piastres) {
  final a = piastres.abs();
  final grouped = (a ~/ 100).toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'),
        (_) => ',',
      );
  final c = a % 100;
  final frac = c == 0 ? '' : '.${c.toString().padLeft(2, '0')}';
  return '${piastres < 0 ? '-' : ''}$grouped$frac';
}
