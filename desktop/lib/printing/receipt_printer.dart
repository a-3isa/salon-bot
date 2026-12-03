import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

enum PrintResult { ok, noPrinter, failed }

abstract class ReceiptPrinter {
  /// Names of the printers Windows knows. Empty when none, never throws.
  Future<List<String>> printers();

  /// Prints a receipt picture (576 px wide) on [printer].
  Future<PrintResult> printPng(Uint8List png, String printer);
}

/// Puts the picture on an 80 mm wide PDF page and sends it straight to the
/// Windows printer, with no dialog.
class WindowsReceiptPrinter implements ReceiptPrinter {
  WindowsReceiptPrinter({Future<List<Printer>> Function()? listPrinters})
      : _list = listPrinters ?? Printing.listPrinters;

  final Future<List<Printer>> Function() _list;

  static const _paperWidth = 80 * PdfPageFormat.mm;
  static const _printWidth = 72 * PdfPageFormat.mm;

  Future<List<Printer>> _safeList() async {
    try {
      return await _list();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<String>> printers() async =>
      [for (final p in await _safeList()) p.name];

  @override
  Future<PrintResult> printPng(Uint8List png, String printer) async {
    final found = (await _safeList()).where((p) => p.name == printer);
    if (found.isEmpty) return PrintResult.noPrinter;
    try {
      final image = pw.MemoryImage(png);
      final height = _printWidth * image.height! / image.width!;
      final format = PdfPageFormat(
        _paperWidth,
        height,
        marginLeft: (_paperWidth - _printWidth) / 2,
        marginRight: (_paperWidth - _printWidth) / 2,
      );
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (_) => pw.Image(image, width: _printWidth, fit: pw.BoxFit.fill),
        ),
      );
      final bytes = await doc.save();
      final ok = await Printing.directPrintPdf(
        printer: found.first,
        onLayout: (_) async => bytes,
        format: format,
        usePrinterSettings: false,
      );
      return ok ? PrintResult.ok : PrintResult.failed;
    } catch (_) {
      return PrintResult.failed;
    }
  }
}
