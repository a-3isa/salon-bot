import 'dart:typed_data';

import 'receipt_data.dart';
import 'receipt_printer.dart';
import 'receipt_widget.dart';

/// Draws a receipt as a picture, or returns null when drawing fails
/// ([receiptPng] throws on a broken layer or an image error).
Future<Uint8List?> safeReceiptPng(ReceiptData data) async {
  try {
    return await receiptPng(data);
  } catch (_) {
    return null;
  }
}

/// Draws [data] with [render] and sends it to [printerName]. Never throws:
/// a missing picture, a missing printer, a failed print and an error all give
/// false. True only when the printer took the job.
Future<bool> printReceipt({
  required ReceiptData data,
  required ReceiptPrinter printer,
  required String printerName,
  required Future<Uint8List?> Function(ReceiptData) render,
}) async {
  try {
    final png = await render(data);
    if (png == null) return false;
    return await printer.printPng(png, printerName) == PrintResult.ok;
  } catch (_) {
    return false;
  }
}
