import 'package:flutter/material.dart';

import '../money/money_widgets.dart';
import '../theme.dart';

/// A color-set button: three swatches and the name; thick border, and the
/// accent border while it has the keyboard focus.
class ThemeButton extends StatefulWidget {
  const ThemeButton({
    super.key,
    required this.theme,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final SignTheme theme;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  State<ThemeButton> createState() => _ThemeButtonState();
}

class _ThemeButtonState extends State<ThemeButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    Widget swatch(Color c) => Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: c,
        border: Border.all(color: t.ink, width: 1),
      ),
    );
    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: widget.label,
      child: Material(
        color: widget.selected ? t.soft : Colors.transparent,
        shape: const RoundedRectangleBorder(),
        child: InkWell(
          onTap: widget.onPressed,
          onFocusChange: (v) => setState(() => _focused = v),
          focusColor: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border.all(color: _focused ? t.tag : t.ink, width: 3),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                swatch(widget.theme.head),
                const SizedBox(width: 4),
                swatch(widget.theme.b1),
                const SizedBox(width: 4),
                swatch(widget.theme.b2),
                const SizedBox(width: 8),
                Text(widget.label, style: boldStyle(t.ink, 17)),
                if (widget.selected) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.check, size: 18, color: t.ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
