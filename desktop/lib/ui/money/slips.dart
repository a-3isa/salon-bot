import 'dart:typed_data';

import '../../core/money.dart';
import '../../data/money_repo.dart';
import '../../data/settings_repo.dart';
import '../../printing/receipt_printer.dart';
import '../../printing/slip_sheet.dart';
import '../../strings.dart';
import '../format.dart';

String _money(int piastres) => '${formatPounds(piastres)} ${S.rcPound}';

/// The slip of an expense paid out of the drawer.
SlipData expenseSlip({
  required SalonSettings salon,
  required String date,
  required String name,
  required int amount,
  String? note,
}) => SlipData(
  salonName: salon.name,
  phone: salon.phone,
  title: S.slipExpense,
  lines: [
    SlipLine(S.exName, name),
    SlipLine(S.rcDate, shortDate(date)),
    if (note != null && note.trim().isNotEmpty) SlipLine(S.exNote, note.trim()),
    const SlipLine('', ''),
    SlipLine(S.slipAmount, _money(amount), bold: true),
  ],
  signLine: S.slipSign,
);

/// The slip of a salary paid out of the drawer.
SlipData salarySlipData({
  required SalonSettings salon,
  required SalarySlip slip,
}) {
  final m = int.tryParse(slip.month.substring(5, 7)) ?? 1;
  return SlipData(
    salonName: salon.name,
    phone: salon.phone,
    title: S.slipSalary,
    lines: [
      SlipLine(S.slipName, slip.staffName),
      SlipLine(S.slipMonth, S.months[(m - 1).clamp(0, 11)]),
      SlipLine(S.rcDate, shortDate(slip.date)),
      const SlipLine('', ''),
      if (slip.carry != 0) SlipLine(S.slCarry, formatPounds(slip.carry)),
      SlipLine(S.slBase, formatPounds(slip.base)),
      SlipLine(S.slShare, formatPounds(slip.shares)),
      SlipLine(S.slAdvances, formatPounds(-slip.advances)),
      if (slip.paidBefore != 0)
        SlipLine(S.slipPaidBefore, formatPounds(-slip.paidBefore)),
      const SlipLine('', ''),
      SlipLine(S.slipAmount, _money(slip.amount), bold: true),
    ],
    signLine: S.slipSign,
  );
}

/// Draws [slip] and sends it to [printerName]. Never throws: true only when
/// the printer took the job.
Future<bool> printSlip({
  required SlipData slip,
  required ReceiptPrinter printer,
  required String printerName,
  required Future<Uint8List?> Function(SlipData) render,
}) async {
  try {
    final png = await render(slip);
    if (png == null) return false;
    return await printer.printPng(png, printerName) == PrintResult.ok;
  } catch (_) {
    return false;
  }
}
