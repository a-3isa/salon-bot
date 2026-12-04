import 'package:flutter/material.dart';

import '../theme.dart';

/// The frame of every dialog: flat panel, big heading, scrolls when the
/// window is small. Put it inside `showDialog`.
class DialogFrame extends StatelessWidget {
  const DialogFrame({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.width = 620,
    this.strong = false,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final double width;

  /// Colored block (b1) instead of the plain panel.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final bg = strong ? t.b1 : t.pa;
    final fg = strong ? t.bt : t.ink;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      shape: const RoundedRectangleBorder(),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 26),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: fg),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: SignTheme.display,
                      fontSize: 40,
                      height: 1.1,
                      color: fg,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(subtitle!),
                  ],
                  const SizedBox(height: 15),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
