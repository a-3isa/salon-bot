import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// A labelled text box: label above, thick border, flat corners.
class Field extends StatelessWidget {
  const Field({
    super.key,
    required this.label,
    this.controller,
    this.focusNode,
    this.obscure = false,
    this.autofocus = false,
    this.enabled = true,
    this.keyboardType,
    this.inputFormatters,
    this.onSubmitted,
    this.onChanged,
  });

  final String label;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool obscure;
  final bool autofocus;
  final bool enabled;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final line = OutlineInputBorder(
      borderRadius: BorderRadius.zero,
      borderSide: BorderSide(color: t.ln, width: 3),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontWeight: FontWeight.w700, color: t.ink),
        ),
        const SizedBox(height: 5),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            obscureText: obscure,
            autofocus: autofocus,
            enabled: enabled,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            onSubmitted: onSubmitted,
            onChanged: onChanged,
            autocorrect: false,
            enableSuggestions: false,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: t.ink,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: t.pa,
              isDense: false,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 14,
              ),
              border: line,
              enabledBorder: line,
              disabledBorder: line,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.zero,
                borderSide: BorderSide(color: t.tag, width: 3),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
