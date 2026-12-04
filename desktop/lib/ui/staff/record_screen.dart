import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/payout.dart';
import '../../core/wages.dart';
import '../../data/cut_repo.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../printing/receipt_printer.dart';
import '../../printing/record_sheet.dart';
import '../../strings.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/sign_button.dart';

const _rowHeight = 52.0;

const _periods = [
  ('today', S.recToday),
  ('week', S.recWeek),
  ('month', S.recMonth),
  ('all', S.recAll),
];

/// The columns of the list: the header word and the share of the width.
const _columns = [
  (S.fDay, 12),
  (S.ctColTime, 9),
  (S.ctColCustomer, 20),
  (S.ctColService, 18),
  (S.ctColPrice, 11),
  (S.ctColShare, 11),
  (S.ctColReceipt, 11),
];

/// One person's record: his cuts (customer, service, price, share, receipt),
/// this month's cut count, share, salary, advances, what was paid out and
/// what he is still owed, and a button that prints it.
///
/// The password is asked by the caller. A salaried barber's cuts are listed
/// with a share of 0 and the salary counts in the balance. Cancelled cuts are
/// not listed. [onBack] leaves the record.
class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key, required this.staff, required this.onBack});

  final StaffData staff;
  final VoidCallback onBack;

  @override
  ConsumerState<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends ConsumerState<RecordScreen> {
  String _period = 'month';
  String _today = '';
  List<CutRow> _rows = const [];
  int _monthCount = 0, _monthIncome = 0;
  WageLine? _wage;
  PayRule? _rule;
  bool _loaded = false;
  bool _failed = false;
  int _token = 0;

  /// Set before the first await of a print.
  bool _printing = false;
  bool? _printOk;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final token = ++_token;
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final cuts = ref.read(cutRepoProvider);
    final money = ref.read(moneyRepoProvider);
    final staff = ref.read(staffRepoProvider);
    final id = widget.staff.id;
    final period = _period;
    try {
      final today = await workDayNow(db, clock);
      final month = today.substring(0, 7);
      final (from, to) = switch (period) {
        'today' => (today, today),
        'week' => (plusDays(today, -6), today),
        'month' => ('$month-01', '$month-31'),
        _ => (null, null),
      };
      CutFilter filter(String? a, String? b) =>
          CutFilter(staffId: id, status: 'saved', fromDate: a, toDate: b);
      final rows = await cuts.list(
        filter(from, to),
        CutSort.date,
        ascending: false,
      );
      final monthRows = period == 'month'
          ? rows
          : await cuts.list(filter('$month-01', '$month-31'), CutSort.date);
      final wage = await money.wage(id, month);
      final rule = await staff.ruleOn(id, today);
      if (!mounted || token != _token) return;
      setState(() {
        _today = today;
        _rows = rows;
        _monthCount = monthRows.length;
        _monthIncome = monthRows.fold<int>(0, (a, r) => a + r.price);
        _wage = wage;
        _rule = rule;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  void _setPeriod(String p) {
    if (_period == p) return;
    setState(() {
      _period = p;
      _printOk = null;
    });
    _reload();
  }

  String _periodLabel() {
    if (_period == 'today') return shortDate(_today);
    if (_period == 'week') return S.recLast7;
    if (_period == 'all') return S.recAllCuts;
    final m = int.tryParse(_today.length >= 7 ? _today.substring(5, 7) : '');
    return m == null || m < 1 || m > 12 ? S.recMonth : S.months[m - 1];
  }

  RecordData _data(SalonSettings settings) {
    final wage = _wage!;
    return RecordData(
      salonName: settings.name,
      phone: settings.phone,
      staffName: widget.staff.name,
      periodLabel: _periodLabel(),
      rows: [
        for (final r in _rows)
          RecordRow(
            date: shortDate(r.date),
            customer: r.customerName,
            service: r.serviceName,
            price: r.price,
            share: r.share,
            receipt: r.receiptNumber,
          ),
      ],
      cutCount: _rows.length,
      shares: _rows.fold<int>(0, (a, r) => a + r.share),
      base: wage.base,
      advances: wage.advances,
      paid: wage.paid,
      due: wage.due,
    );
  }

  Future<void> _print() async {
    if (_printing || _wage == null) return;
    // Everything from `ref` is taken now: the screen may close while the
    // printer works.
    final printer = ref.read(receiptPrinterProvider);
    final render = ref.read(recordRendererProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    setState(() {
      _printing = true;
      _printOk = null;
    });
    var ok = false;
    try {
      final settings = await settingsFuture;
      ok = await _send(_data(settings), printer, settings.printer, render);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _printing = false;
      _printOk = ok;
    });
  }

  Future<bool> _send(
    RecordData data,
    ReceiptPrinter printer,
    String printerName,
    Future<Uint8List?> Function(RecordData) render,
  ) async {
    try {
      final png = await render(data);
      if (png == null) return false;
      return await printer.printPng(png, printerName) == PrintResult.ok;
    } catch (_) {
      return false;
    }
  }

  String _money(int v) => '${formatPounds(v)} ${S.rcPound}';

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      key: const ValueKey('record-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  S.rcTitle(widget.staff.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: SignTheme.display,
                    fontSize: 44,
                    height: 1.1,
                    color: t.ink,
                  ),
                ),
              ),
              const SizedBox(width: 20),
              for (final p in _periods) ...[
                SignButton(
                  key: ValueKey('record-period-${p.$1}'),
                  label: p.$2,
                  kind: _period == p.$1 ? SignKind.dark : SignKind.soft,
                  onPressed: () => _setPeriod(p.$1),
                ),
                const SizedBox(width: 6),
              ],
              const Spacer(),
              SignButton(
                key: const ValueKey('record-back'),
                label: S.back,
                kind: SignKind.outline,
                onPressed: widget.onBack,
              ),
            ],
          ),
        ),
        Expanded(
          child: !_loaded
              ? Center(
                  child: _failed
                      ? Text(
                          S.stLoadFailed,
                          style: TextStyle(
                            color: t.ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 20,
                          ),
                        )
                      : const SizedBox.shrink(),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 4, child: _summary(t)),
                      const SizedBox(width: 16),
                      Expanded(flex: 7, child: _list(t)),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _kv(
    SignTheme t,
    String label,
    String value, {
    String? key,
    bool big = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: t.bt,
              fontSize: big ? 22 : 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Text(
          value,
          key: key == null ? null : ValueKey(key),
          style: TextStyle(
            color: t.bt,
            fontSize: big ? 28 : 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );

  Widget _summary(SignTheme t) {
    final wage = _wage!;
    final kind = switch (_rule) {
      PercentRule(:final pct) => S.recPercent(pct),
      SalaryRule() => S.recSalaryKind,
      null => '',
    };
    return Container(
      color: t.b1,
      padding: const EdgeInsets.all(18),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.staff.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: SignTheme.display,
                fontSize: 56,
                height: 1,
                color: t.bt,
              ),
            ),
            const SizedBox(height: 10),
            _kv(t, S.recShareSince, _money(wage.shares), key: 'record-shares'),
            _kv(t, S.recCuts, '$_monthCount', key: 'record-count'),
            _kv(t, S.recIncome, _money(_monthIncome), key: 'record-income'),
            _kv(t, S.recPayKind, kind, key: 'record-kind'),
            if (wage.base > 0)
              _kv(t, S.recBase, _money(wage.base), key: 'record-base'),
            _kv(
              t,
              S.recAdvances,
              _money(wage.advances),
              key: 'record-advances',
            ),
            _kv(t, S.recPaid, _money(wage.paid), key: 'record-paid'),
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: t.ln, width: 3)),
              ),
              child: _kv(
                t,
                S.recDue,
                _money(wage.due),
                key: 'record-due',
                big: true,
              ),
            ),
            const SizedBox(height: 16),
            SignButton(
              key: const ValueKey('record-print'),
              label: S.recPrint,
              icon: Icons.print,
              kind: SignKind.dark,
              onPressed: _printing ? null : _print,
            ),
            if (_printOk != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: _printOk!
                    ? Text(
                        S.printOk,
                        key: const ValueKey('record-status'),
                        style: TextStyle(
                          color: t.bt,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : Container(
                        key: const ValueKey('record-status'),
                        color: t.act,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Text(
                          S.recPrintFailed,
                          style: TextStyle(
                            color: t.at,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _list(SignTheme t) {
    final line = BorderSide(color: t.ln, width: 3);
    final shares = _rows.fold<int>(0, (a, r) => a + r.share);
    return Container(
      color: t.pa,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _periodLabel(),
                  style: TextStyle(
                    fontFamily: SignTheme.display,
                    fontSize: 34,
                    color: t.ink,
                  ),
                ),
              ),
              Text(
                '${S.recCutsN(_rows.length)}، ${S.recShares} '
                '${formatPounds(shares)}',
                style: TextStyle(
                  color: t.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            height: 44,
            decoration: BoxDecoration(border: Border(bottom: line)),
            child: Row(
              children: [
                for (final c in _columns)
                  Expanded(
                    flex: c.$2,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          c.$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: t.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _rows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      S.recNoCuts,
                      style: TextStyle(
                        color: t.ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: _rows.length,
                    itemExtent: _rowHeight,
                    itemBuilder: (context, i) => _row(t, _rows[i], line),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(SignTheme t, CutRow r, BorderSide line) {
    Widget cell(int flex, String text, {bool bold = false, String? key}) =>
        Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                text,
                key: key == null ? null : ValueKey(key),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  color: t.ink,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        );
    return Container(
      key: ValueKey('record-row-${r.id}'),
      decoration: BoxDecoration(border: Border(bottom: line)),
      child: Row(
        children: [
          cell(_columns[0].$2, shortDate(r.date)),
          cell(_columns[1].$2, clockText(r.at.toLocal())),
          cell(_columns[2].$2, r.customerName, bold: true),
          cell(_columns[3].$2, r.serviceName),
          cell(_columns[4].$2, formatPounds(r.price), bold: true),
          cell(
            _columns[5].$2,
            formatPounds(r.share),
            bold: true,
            key: 'record-share-${r.id}',
          ),
          cell(_columns[6].$2, r.receiptNumber),
        ],
      ),
    );
  }
}
