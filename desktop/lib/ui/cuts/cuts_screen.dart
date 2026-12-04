import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/cut_repo.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';
import '../widgets/sign_select.dart';
import 'cut_edit_screen.dart';

const _rowHeight = 60.0;

/// The columns, in order: the sort, the header word and the share of the
/// width. The last column (the edit button) has no sort.
const _columns = [
  (CutSort.date, S.ctColDate, 12),
  (CutSort.time, S.ctColTime, 9),
  (CutSort.customer, S.ctColCustomer, 16),
  (CutSort.barber, S.ctColBarber, 11),
  (CutSort.service, S.ctColService, 16),
  (CutSort.price, S.ctColPrice, 8),
  (CutSort.share, S.ctColShare, 8),
  (CutSort.method, S.ctColMethod, 9),
  (CutSort.receipt, S.ctColReceipt, 8),
];
const _actionFlex = 11;

/// Columns that sort from the biggest first (as in the mockup).
const _bigFirst = {CutSort.date, CutSort.time, CutSort.price, CutSort.share};

/// The cuts tab: search, filters, totals that follow them, and the list.
/// The password is asked by the shell before this opens.
///
/// The list is read with plain queries (no database stream) and again after
/// every filter, sort or edit. It is a [ListView.builder] with a fixed row
/// height, so only the rows in view are built, however many cuts there are.
/// [onNewSale] opens the payment screen for a walk-in.
class CutsScreen extends ConsumerStatefulWidget {
  const CutsScreen({super.key, required this.onNewSale});

  final VoidCallback onNewSale;

  @override
  ConsumerState<CutsScreen> createState() => _CutsScreenState();
}

class _CutsScreenState extends ConsumerState<CutsScreen> {
  String _period = 'month';
  String _from = '', _to = '';
  String _barber = '', _service = '', _method = '', _price = '', _status = '';
  final _search = TextEditingController();
  CutSort _sort = CutSort.date;
  bool _ascending = false;

  List<CutRow> _rows = const [];
  CutTotals _totals = const CutTotals(count: 0, income: 0, shares: 0, salon: 0);
  List<StaffData> _barbers = const [];
  List<Service> _services = const [];
  bool _loaded = false;
  bool _failed = false;
  int _token = 0;

  CutRow? _editing;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<CutFilter> _filter() async {
    // `ref` is not used after an await: both are read first.
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final today = await workDayNow(db, clock);
    String? from, to;
    switch (_period) {
      case 'today':
        from = to = today;
      case 'yest':
        from = to = plusDays(today, -1);
      case 'week':
        from = plusDays(today, -6);
        to = today;
      case 'month':
        from = '${today.substring(0, 7)}-01';
        to = '${today.substring(0, 7)}-31';
      case 'range':
        from = isDayText(_from) ? _from : null;
        to = isDayText(_to) ? _to : null;
    }
    int? min, max;
    switch (_price) {
      case '1':
        max = 7999;
      case '2':
        min = 8000;
        max = 12000;
      case '3':
        min = 12001;
    }
    final search = _search.text.trim();
    return CutFilter(
      fromDate: from,
      toDate: to,
      staffId: _barber.isEmpty ? null : _barber,
      serviceId: _service.isEmpty ? null : _service,
      method: _method.isEmpty ? null : _method,
      status: switch (_status) {
        'ok' || 'ed' => 'saved',
        'no' => 'cancelled',
        _ => null,
      },
      edited: switch (_status) {
        'ok' => false,
        'ed' => true,
        _ => null,
      },
      search: search.isEmpty ? null : search,
      minPrice: min,
      maxPrice: max,
    );
  }

  Future<void> _reload() async {
    final token = ++_token;
    final repo = ref.read(cutRepoProvider);
    final db = ref.read(dbProvider);
    final sort = _sort;
    final ascending = _ascending;
    try {
      final filter = await _filter();
      final rows = await repo.list(filter, sort, ascending: ascending);
      final totals = await repo.totals(filter);
      final barbers =
          await (db.select(db.staff)
                ..where((s) => s.kind.equals('barber'))
                ..orderBy([(s) => OrderingTerm.asc(s.name)]))
              .get();
      final services = await (db.select(
        db.services,
      )..orderBy([(s) => OrderingTerm.asc(s.sort)])).get();
      if (!mounted || token != _token) return;
      setState(() {
        _rows = rows;
        _totals = totals;
        _barbers = barbers;
        _services = services;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  void _changed(VoidCallback change) {
    setState(change);
    _reload();
  }

  void _sortBy(CutSort s) {
    _changed(() {
      if (_sort == s) {
        _ascending = !_ascending;
      } else {
        _sort = s;
        _ascending = !_bigFirst.contains(s);
      }
    });
  }

  void _clear() {
    _search.clear();
    _changed(() {
      _period = 'month';
      _from = _to = '';
      _barber = _service = _method = _price = _status = '';
    });
  }

  void _closeEdit() {
    setState(() => _editing = null);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final edit = _editing;
    if (edit != null) {
      return CutEditScreen(
        key: ValueKey('cut-edit-screen-of-${edit.id}'),
        cut: edit,
        onClose: _closeEdit,
      );
    }
    final t = context.sign;
    return Column(
      key: const ValueKey('cuts-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bar(t),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: _filters(),
        ),
        _totalsBlock(t),
        Expanded(child: _table(t)),
      ],
    );
  }

  Widget _bar(SignTheme t) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
    child: Row(
      children: [
        Text(
          S.tabCuts,
          style: TextStyle(
            fontFamily: SignTheme.display,
            fontSize: 44,
            height: 1.1,
            color: t.ink,
          ),
        ),
        const SizedBox(width: 24),
        SizedBox(
          width: 320,
          child: Field(
            key: const ValueKey('cuts-search'),
            label: S.ctSearchHint,
            controller: _search,
            onChanged: (_) => _reload(),
          ),
        ),
        const Spacer(),
        SignButton(
          key: const ValueKey('cuts-new'),
          label: S.payNewSale,
          icon: Icons.add,
          kind: SignKind.main,
          onPressed: widget.onNewSale,
        ),
      ],
    ),
  );

  List<(String, String)> _all(List<(String, String)> rest) => [
    ('', S.ctAny),
    ...rest,
  ];

  Widget _filters() {
    final methods = [
      ('cash', S.methodCash),
      ('card', S.methodCard),
      ('instapay', S.methodInstapay),
      ('wallet', S.methodWallet),
    ];
    Widget sel(
      String key,
      String label,
      String value,
      List<(String, String)> items,
      ValueChanged<String> set,
    ) => SizedBox(
      width: 150,
      child: SignSelect<String>(
        key: ValueKey(key),
        label: label,
        value: value,
        items: items,
        onChanged: (v) => _changed(() => set(v)),
      ),
    );
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        sel('cuts-f-period', S.ctPeriod, _period, [
          ('today', S.today),
          ('yest', S.ctYesterday),
          ('week', S.ctWeek),
          ('month', S.ctMonth),
          ('range', S.ctRange),
          ('all', S.ctAll),
        ], (v) => _period = v),
        if (_period == 'range') ...[
          SizedBox(
            width: 150,
            child: Field(
              key: const ValueKey('cuts-f-from'),
              label: S.ctFrom,
              onChanged: (v) => _changed(() => _from = v.trim()),
            ),
          ),
          SizedBox(
            width: 150,
            child: Field(
              key: const ValueKey('cuts-f-to'),
              label: S.ctTo,
              onChanged: (v) => _changed(() => _to = v.trim()),
            ),
          ),
        ],
        sel(
          'cuts-f-barber',
          S.fBarber,
          _barber,
          _all([for (final b in _barbers) (b.id, b.name)]),
          (v) => _barber = v,
        ),
        sel(
          'cuts-f-service',
          S.ctService,
          _service,
          _all([for (final s in _services) (s.id, s.name)]),
          (v) => _service = v,
        ),
        sel(
          'cuts-f-method',
          S.ctMethod,
          _method,
          _all(methods),
          (v) => _method = v,
        ),
        sel(
          'cuts-f-price',
          S.ctPrice,
          _price,
          _all([
            ('1', S.ctPriceUnder80),
            ('2', S.ctPrice80to120),
            ('3', S.ctPriceOver120),
          ]),
          (v) => _price = v,
        ),
        sel(
          'cuts-f-status',
          S.ctStatus,
          _status,
          _all([('ok', S.stOk), ('ed', S.stEdited), ('no', S.stCancelled)]),
          (v) => _status = v,
        ),
        SignButton(
          key: const ValueKey('cuts-f-clear'),
          label: S.ctClear,
          kind: SignKind.outline,
          onPressed: _clear,
        ),
      ],
    );
  }

  Widget _totalsBlock(SignTheme t) {
    Widget one(String label, String key, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 17,
              color: t.bt,
            ),
          ),
          Text(
            value,
            key: ValueKey(key),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: SignTheme.display,
              fontSize: 34,
              height: 1.1,
              color: t.bt,
            ),
          ),
        ],
      ),
    );
    String money(int v) => '${formatPounds(v)} ${S.rcPound}';
    return Container(
      color: t.b1,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      margin: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          one(S.ctTotalCuts, 'cuts-total-count', '${_totals.count}'),
          one(S.ctTotalIncome, 'cuts-total-income', money(_totals.income)),
          one(S.ctTotalShares, 'cuts-total-shares', money(_totals.shares)),
          one(S.ctTotalSalon, 'cuts-total-salon', money(_totals.salon)),
        ],
      ),
    );
  }

  Widget _table(SignTheme t) {
    final line = BorderSide(color: t.ln, width: 3);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 48,
            decoration: BoxDecoration(border: Border(bottom: line)),
            child: Row(
              children: [
                for (final c in _columns)
                  Expanded(
                    flex: c.$3,
                    child: _HeaderCell(
                      key: ValueKey('cuts-sort-${c.$1.name}'),
                      label: c.$2,
                      active: _sort == c.$1,
                      ascending: _ascending,
                      onTap: () => _sortBy(c.$1),
                    ),
                  ),
                const Expanded(flex: _actionFlex, child: SizedBox.shrink()),
              ],
            ),
          ),
          Expanded(
            child: !_loaded
                ? Center(
                    child: _failed
                        ? Text(
                            S.ctLoadFailed,
                            style: TextStyle(
                              color: t.ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 20,
                            ),
                          )
                        : const SizedBox.shrink(),
                  )
                : _rows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      S.ctEmpty,
                      style: TextStyle(
                        color: t.ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 20,
                      ),
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey('cuts-list'),
                    itemCount: _rows.length,
                    itemExtent: _rowHeight,
                    itemBuilder: (context, i) => _CutRowView(
                      key: ValueKey('cut-row-${_rows[i].id}'),
                      row: _rows[i],
                      onEdit: () => setState(() => _editing = _rows[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _HeaderCell extends StatefulWidget {
  const _HeaderCell({
    super.key,
    required this.label,
    required this.active,
    required this.ascending,
    required this.onTap,
  });

  final String label;
  final bool active, ascending;
  final VoidCallback onTap;

  @override
  State<_HeaderCell> createState() => _HeaderCellState();
}

class _HeaderCellState extends State<_HeaderCell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final color = widget.active ? t.tag : t.ink;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (v) => setState(() => _focused = v),
        focusColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            border: _focused ? Border.all(color: t.tag, width: 3) : null,
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                widget.active
                    ? (widget.ascending
                          ? Icons.arrow_upward
                          : Icons.arrow_downward)
                    : Icons.unfold_more,
                size: 17,
                color: color,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CutRowView extends StatelessWidget {
  const _CutRowView({super.key, required this.row, required this.onEdit});

  final CutRow row;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final cancelled = row.status == 'cancelled';
    final base = TextStyle(
      fontSize: 17,
      color: cancelled ? t.ink.withValues(alpha: 0.6) : t.ink,
    );
    Widget cell(int flex, Widget child) => Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Align(alignment: AlignmentDirectional.centerStart, child: child),
      ),
    );
    Widget text(String s, {bool bold = false, bool strike = false}) => Text(
      s,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: base.copyWith(
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        decoration: strike ? TextDecoration.lineThrough : null,
      ),
    );
    final tag = cancelled
        ? S.stCancelled
        : row.edited
        ? S.stEdited
        : null;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.ln, width: 3)),
      ),
      child: Row(
        children: [
          cell(_columns[0].$3, text(shortDate(row.date))),
          cell(_columns[1].$3, text(clockText(row.at.toLocal()))),
          cell(_columns[2].$3, text(row.customerName, bold: true)),
          cell(_columns[3].$3, text(row.staffName, bold: true)),
          cell(
            _columns[4].$3,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text(row.serviceName)),
                if (tag != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    color: t.bd,
                    child: Text(
                      tag,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: t.bdt,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          cell(
            _columns[5].$3,
            text(formatPounds(row.price), bold: true, strike: cancelled),
          ),
          cell(_columns[6].$3, text(formatPounds(row.share))),
          cell(_columns[7].$3, text(methodLabel(row.method))),
          cell(_columns[8].$3, text(row.receiptNumber)),
          Expanded(
            flex: _actionFlex,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: SignButton(
                key: ValueKey('cut-edit-${row.id}'),
                label: S.ctEdit,
                icon: Icons.edit,
                kind: SignKind.soft,
                onPressed: onEdit,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
