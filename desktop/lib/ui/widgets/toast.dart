import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

OverlayEntry? _current;
Timer? _timer;

/// Shows [text] for about 3 seconds at the top of the window. A new toast
/// replaces the one on screen.
void showToast(BuildContext context, String text) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final t = context.sign;
  _remove();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      top: 84,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Material(
            color: t.btn,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Text(
                text,
                textDirection: TextDirection.rtl,
                style: TextStyle(
                  color: t.btt,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  _current = entry;
  overlay.insert(entry);
  _timer = Timer(const Duration(milliseconds: 3200), _remove);
}

void _remove() {
  _timer?.cancel();
  _timer = null;
  final e = _current;
  _current = null;
  if (e != null && e.mounted) e.remove();
}
