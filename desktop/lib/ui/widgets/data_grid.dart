import 'package:flutter/material.dart';

import '../theme.dart';

/// One column of a [DataGrid]. A column with a [sortKey] can be sorted by
/// tapping its header.
class GridColumn<T> {
  const GridColumn({
    required this.label,
    required this.cell,
    this.sortKey,
    this.flex = 1,
  });

  final String label;
  final Widget Function(T row) cell;

  /// A value that can be compared (number, text, date). Null values go last.
  final Comparable<Object>? Function(T row)? sortKey;
  final int flex;
}

/// A simple table: header with sortable cells, one line per row, thick
/// lines between. It does not scroll: put it in a scroll view.
class DataGrid<T> extends StatefulWidget {
  const DataGrid({
    super.key,
    required this.columns,
    required this.rows,
    this.onRowTap,
    this.rowHeight = 56,
  });

  final List<GridColumn<T>> columns;
  final List<T> rows;
  final void Function(T row)? onRowTap;
  final double rowHeight;

  @override
  State<DataGrid<T>> createState() => _DataGridState<T>();
}

class _DataGridState<T> extends State<DataGrid<T>> {
  int? _sorted;
  bool _ascending = true;

  void _tap(int i) => setState(() {
    if (_sorted == i) {
      _ascending = !_ascending;
    } else {
      _sorted = i;
      _ascending = true;
    }
  });

  List<T> get _ordered {
    final i = _sorted;
    final key = i == null ? null : widget.columns[i].sortKey;
    if (key == null) return widget.rows;
    final list = [...widget.rows];
    list.sort((a, b) {
      final x = key(a), y = key(b);
      if (x == null && y == null) return 0;
      if (x == null) return 1; // nulls last in both directions
      if (y == null) return -1;
      final c = x.compareTo(y);
      return _ascending ? c : -c;
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final line = BorderSide(color: t.ln, width: 3);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 48,
          decoration: BoxDecoration(border: Border(bottom: line)),
          child: Row(
            children: [
              for (var i = 0; i < widget.columns.length; i++)
                Expanded(
                  flex: widget.columns[i].flex,
                  child: _header(context, i),
                ),
            ],
          ),
        ),
        for (final row in _ordered)
          InkWell(
            onTap: widget.onRowTap == null ? null : () => widget.onRowTap!(row),
            child: Container(
              constraints: BoxConstraints(minHeight: widget.rowHeight),
              decoration: BoxDecoration(border: Border(bottom: line)),
              child: Row(
                children: [
                  for (final c in widget.columns)
                    Expanded(
                      flex: c.flex,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: c.cell(row),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _header(BuildContext context, int i) {
    final t = context.sign;
    final col = widget.columns[i];
    final active = _sorted == i;
    final text = Text(
      col.label,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: active ? t.tag : t.ink,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (col.sortKey == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Align(alignment: AlignmentDirectional.centerStart, child: text),
      );
    }
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => _tap(i),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Flexible(child: text),
              const SizedBox(width: 4),
              Icon(
                active
                    ? (_ascending ? Icons.arrow_upward : Icons.arrow_downward)
                    : Icons.unfold_more,
                size: 18,
                color: active ? t.tag : t.ink,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
