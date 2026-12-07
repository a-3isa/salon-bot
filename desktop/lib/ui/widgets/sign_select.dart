import 'package:flutter/material.dart';

import '../theme.dart';

/// A labelled drop-down in the Signboard look: label above, thick border
/// that turns to the accent color while it has the keyboard focus.
///
/// [items] pairs a value with its label. A null [onChanged] disables it.
class SignSelect<T> extends StatefulWidget {
  const SignSelect({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.width,
  });

  final String label;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T>? onChanged;

  /// A fixed width, or null to fill what the parent gives.
  final double? width;

  @override
  State<SignSelect<T>> createState() => _SignSelectState<T>();
}

class _SignSelectState<T> extends State<SignSelect<T>> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final enabled = widget.onChanged != null;
    final has = widget.items.any((i) => i.$1 == widget.value);
    return SizedBox(
      width: widget.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: t.ink,
            ),
          ),
          const SizedBox(height: 4),
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (v) => setState(() => _focused = v),
            child: Container(
              height: 50,
              padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
              decoration: BoxDecoration(
                color: t.pa,
                border: Border.all(color: _focused ? t.tag : t.ln, width: 3),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<T>(
                  value: has ? widget.value : null,
                  isExpanded: true,
                  onChanged: enabled ? (v) => widget.onChanged!(v as T) : null,
                  dropdownColor: t.pa,
                  focusColor: Colors.transparent,
                  borderRadius: BorderRadius.zero,
                  iconEnabledColor: t.ink,
                  iconDisabledColor: t.ink.withValues(alpha: 0.5),
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: t.ink,
                    fontFamily: SignTheme.body,
                  ),
                  items: [
                    for (final i in widget.items)
                      DropdownMenuItem<T>(
                        value: i.$1,
                        child: Text(
                          i.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
