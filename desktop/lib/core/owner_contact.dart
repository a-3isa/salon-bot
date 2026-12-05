/// The owner's contact lines, put into the program when it is built:
/// `flutter build windows --dart-define-from-file=<json file>` where the JSON
/// holds `{"MAQAS_CONTACT": "line 1\nline 2"}`. The file stays outside the
/// repo (it is public): no phone number or e-mail is in the code. Empty when
/// the program is built without the define.
const ownerContact = String.fromEnvironment('MAQAS_CONTACT');

/// How many contact lines are shown, and how long each may be.
const contactMaxLines = 4;
const contactMaxChars = 200;

/// The lines of [raw]: split on a real line break or on the two characters
/// backslash and n (as a define often carries them), each line trimmed,
/// empty ones dropped, the first [contactMaxLines] kept (the rest ignored)
/// and each cut to [contactMaxChars] characters. Plain text only: the screens
/// show it as it is, never as a link or markup.
List<String> contactLines(String raw) {
  final out = <String>[];
  for (final part in raw.split(RegExp(r'\r\n|\n|\r|\\n'))) {
    final line = part.trim();
    if (line.isEmpty) continue;
    final runes = line.runes;
    out.add(
      runes.length <= contactMaxChars
          ? line
          : String.fromCharCodes(runes.take(contactMaxChars)).trimRight(),
    );
    if (out.length == contactMaxLines) break;
  }
  return out;
}
