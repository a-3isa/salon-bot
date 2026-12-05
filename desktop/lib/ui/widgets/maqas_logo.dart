import 'package:flutter/material.dart';

/// The Maqas icon (yellow scissors on a cobalt tile), a square of [size].
/// Decoration only: it is left out of the screen reader's reading.
class MaqasLogo extends StatelessWidget {
  const MaqasLogo({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Image.asset(
        'assets/brand/maqas-icon-512.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.high,
        // A missing file must never break the screen it decorates.
        errorBuilder: (_, _, _) => SizedBox(width: size, height: size),
      ),
    );
  }
}
