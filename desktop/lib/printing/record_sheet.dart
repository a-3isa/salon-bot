import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/money.dart';
import '../strings.dart';
import 'receipt_widget.dart';

/// One cut line of a printed record. [date] is shown as given. Money is
/// piastres.
class RecordRow {
  const RecordRow({
    required this.date,
    required this.customer,
    required this.service,
    required this.price,
    required this.share,
    required this.receipt,
  });

  final String date, customer, service, receipt;
  final int price, share;
}

/// Everything a printed staff record shows. All money is `int` piastres.
/// [shares] is the sum of the listed rows' shares, [base] the monthly salary,
/// [advances] and [paid] this month's, and [due] what is still owed (the
/// running balance, see `WageLine.due`).
class RecordData {
  const RecordData({
    required this.salonName,
    required this.phone,
    required this.staffName,
    required this.periodLabel,
    required this.rows,
    required this.cutCount,
    required this.shares,
    required this.base,
    required this.advances,
    required this.paid,
    required this.due,
  });

  final String salonName, phone, staffName, periodLabel;
  final List<RecordRow> rows;
  final int cutCount, shares, base, advances, paid, due;
}

const _ink = Color(0xFF000000);
const _text = TextStyle(
  fontFamily: 'Tajawal',
  fontWeight: FontWeight.w500,
  fontSize: 15,
  height: 1.6,
  color: _ink,
);

/// The record as an 80 mm slip. Black on white, square, no shadows.
class RecordSheet extends StatelessWidget {
  const RecordSheet(this.data, {super.key});

  final RecordData data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: DefaultTextStyle(
        style: _text,
        child: Container(
          width: 288,
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _title(d.salonName, 29),
              Text(
                d.phone,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
              ),
              const _Line(),
              _title('${S.recSheetTitle} ${d.staffName}', 24),
              Text(d.periodLabel, textAlign: TextAlign.center),
              const _Line(),
              if (d.rows.isEmpty) Text(S.recNoCuts),
              for (final r in d.rows) ...[
                _row('${r.customer} - ${r.service}', formatPounds(r.price)),
                _row(
                  '${r.date}  #${r.receipt}',
                  '${S.recShares} ${formatPounds(r.share)}',
                  small: true,
                ),
              ],
              const _Line(),
              _row(S.recCuts, '${d.cutCount}'),
              _row(S.recShares, '${formatPounds(d.shares)} ${S.rcPound}'),
              if (d.base > 0)
                _row(S.recBase, '${formatPounds(d.base)} ${S.rcPound}'),
              _row(S.recAdvances, '${formatPounds(d.advances)} ${S.rcPound}'),
              _row(S.recPaid, '${formatPounds(d.paid)} ${S.rcPound}'),
              _row(S.recDue, '${formatPounds(d.due)} ${S.rcPound}', bold: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(String s, double size) => Text(
    s,
    textAlign: TextAlign.center,
    style: TextStyle(
      fontFamily: 'Lalezar',
      fontSize: size,
      height: 1.4,
      color: _ink,
    ),
  );

  Widget _row(
    String label,
    String value, {
    bool bold = false,
    bool small = false,
  }) {
    final style = bold
        ? const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)
        : small
        ? const TextStyle(fontSize: 13)
        : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: style)),
        const SizedBox(width: 10),
        Text(value, style: style),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 6),
    child: SizedBox(height: 2, child: ColoredBox(color: _ink)),
  );
}

/// Draws the record off screen as a PNG, 576 px wide.
Future<Uint8List> recordPng(RecordData d) => widgetPng(RecordSheet(d));

/// [recordPng], or null when drawing fails.
Future<Uint8List?> safeRecordPng(RecordData d) async {
  try {
    return await recordPng(d);
  } catch (_) {
    return null;
  }
}
