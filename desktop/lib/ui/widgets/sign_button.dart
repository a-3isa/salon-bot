import 'package:flutter/material.dart';

import '../theme.dart';

/// Look of a [SignButton].
enum SignKind {
  /// The one main action: alert color, big heading font.
  main,

  /// Dark button.
  dark,

  /// Soft fill.
  soft,

  /// Only a thick outline.
  outline,
}

/// A flat, sharp-cornered button of the Signboard look.
class SignButton extends StatefulWidget {
  const SignButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.kind = SignKind.main,
    this.big = false,
  });

  final String label;
  final IconData? icon;
  final SignKind kind;

  /// Taller button with larger text (for the main step of a screen).
  final bool big;

  /// Null disables the button.
  final VoidCallback? onPressed;

  @override
  State<SignButton> createState() => _SignButtonState();
}

class _SignButtonState extends State<SignButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final (bg, fg) = switch (widget.kind) {
      SignKind.main => (t.act, t.at),
      SignKind.dark => (t.btn, t.btt),
      SignKind.soft => (t.soft, t.ink),
      SignKind.outline => (Colors.transparent, t.ink),
    };
    final isMain = widget.kind == SignKind.main;
    final height = widget.big ? 70.0 : (isMain ? 56.0 : 46.0);
    final style = TextStyle(
      fontFamily: isMain ? SignTheme.display : SignTheme.body,
      fontWeight: isMain ? FontWeight.w400 : FontWeight.w700,
      fontSize: widget.big ? 28 : (isMain ? 25 : 18),
      color: fg,
      height: 1.2,
    );
    final enabled = widget.onPressed != null;
    final border = _focused
        ? Border.all(color: t.tag, width: 3)
        : (widget.kind == SignKind.outline
              ? Border.all(color: fg, width: 3)
              : null);

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Material(
          color: bg,
          shape: const RoundedRectangleBorder(),
          child: InkWell(
            onTap: widget.onPressed,
            onFocusChange: (v) => setState(() => _focused = v),
            hoverColor: fg.withValues(alpha: 0.08),
            focusColor: Colors.transparent,
            child: Container(
              constraints: BoxConstraints(minHeight: height),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(border: border),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.icon != null) ...[
                    Icon(widget.icon, color: fg, size: widget.big ? 30 : 24),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      widget.label,
                      style: style,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
