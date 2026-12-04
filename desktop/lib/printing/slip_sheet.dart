import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'receipt_widget.dart';

/// One line of a slip: a label and its value (both already text).
class SlipLine {
  const SlipLine(this.label, this.value, {this.bold = false});

  final String label, value;

  /// A line that stands out (the amount paid).
  final bool bold;
}

/// A small slip for a payment out of the drawer (an expense or a salary).
/// A line with an empty label and value is a divider. [signLine] is the
/// text of the signature line, printed last when not empty.
class SlipData {
  const SlipData({
    required this.salonName,
    required this.phone,
    required this.title,
    required this.lines,
    this.signLine = '',
  });

  final String salonName, phone, title, signLine;
  final List<SlipLine> lines;
}

const _ink = Color(0xFF000000);
const _text = TextStyle(
  fontFamily: 'Tajawal',
  fontWeight: FontWeight.w500,
  fontSize: 15,
  height: 1.6,
  color: _ink,
);

/// The slip as an 80 mm paper. Black on white, square, no shadows.
class SlipSheet extends StatelessWidget {
  const SlipSheet(this.data, {super.key});

  final SlipData data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: DefaultTextStyle(
        style: _text,
        child: Container(
          width: 288,
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _title(d.salonName, 29),
              if (d.phone.isNotEmpty)
                Text(
                  d.phone,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                ),
              Text(d.title, textAlign: TextAlign.center),
              const _Line(),
              for (final l in d.lines)
                if (l.label.isEmpty && l.value.isEmpty)
                  const _Line()
                else
                  _row(l),
              if (d.signLine.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(d.signLine),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(String s, double size) => Text(
    s,
    textAlign: TextAlign.center,
    style: TextStyle(
      fontFamily: 'Lalezar',
      fontSize: size,
      height: 1.4,
      color: _ink,
    ),
  );

  Widget _row(SlipLine l) {
    final style = l.bold
        ? const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)
        : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(l.label, style: style)),
        const SizedBox(width: 10),
        Text(l.value, style: style),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 6),
    child: SizedBox(height: 2, child: ColoredBox(color: _ink)),
  );
}

/// Draws the slip off screen as a PNG, 576 px wide.
Future<Uint8List> slipPng(SlipData d) => widgetPng(SlipSheet(d));

/// [slipPng], or null when drawing fails.
Future<Uint8List?> safeSlipPng(SlipData d) async {
  try {
    return await slipPng(d);
  } catch (_) {
    return null;
  }
}
