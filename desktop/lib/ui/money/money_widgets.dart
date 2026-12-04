import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../strings.dart';
import '../theme.dart';

/// `85 جنيه` for piastres.
String pounds(int piastres) => S.payPounds(formatPounds(piastres));

/// The red line a box or a tab shows when something is refused. A screen
/// reader announces it when it appears.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Semantics(
      liveRegion: true,
      child: Container(
        color: t.act,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Text(
          text,
          style: TextStyle(
            color: t.at,
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
    );
  }
}

/// A label on one side and a value on the other. [valueKey] marks the value
/// text so a test can read it.
class KvRow extends StatelessWidget {
  const KvRow(
    this.label,
    this.value, {
    super.key,
    this.valueKey,
    this.bold = false,
    this.color,
  });

  final String label, value;
  final String? valueKey;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final c = color ?? t.ink;
    final key = valueKey;
    final style = TextStyle(
      fontSize: bold ? 24 : 19,
      fontWeight: FontWeight.w700,
      color: c,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(
            value,
            key: key == null ? null : ValueKey<String>(key),
            style: style,
          ),
        ],
      ),
    );
  }
}

/// The big heading of a block (display font).
TextStyle displayStyle(Color color, double size) => TextStyle(
  fontFamily: SignTheme.display,
  fontSize: size,
  height: 1.15,
  color: color,
);

/// A bold body line of the given size.
TextStyle boldStyle(Color color, [double size = 19]) =>
    TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: color);

/// Shows [text] centered, bold (an empty list or a failed load).
class MoneyNote extends StatelessWidget {
  const MoneyNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, style: boldStyle(t.ink, 20)),
    );
  }
}
