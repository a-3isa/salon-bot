import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../printing/receipt_data.dart';
import '../../printing/receipt_widget.dart';
import '../../printing/safe_print.dart';
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/sign_button.dart';

/// Shows one saved receipt in a window, with a print button.
///
/// With [print] the receipt is also sent to the printer at once (after a
/// payment). A failed print never touches the sale: the window says so and
/// the button prints again. A receipt is marked printed only after the
/// printer took it. [clockWentBack] adds the small clock warning.
Future<void> showReceipt(
  BuildContext context,
  String receiptId, {
  bool print = false,
  bool clockWentBack = false,
}) => showDialog<void>(
  context: context,
  builder: (_) => ReceiptView(
    receiptId: receiptId,
    printNow: print,
    clockWentBack: clockWentBack,
  ),
);

class ReceiptView extends ConsumerStatefulWidget {
  const ReceiptView({
    super.key,
    required this.receiptId,
    this.printNow = false,
    this.clockWentBack = false,
  });

  final String receiptId;
  final bool printNow;
  final bool clockWentBack;

  @override
  ConsumerState<ReceiptView> createState() => _ReceiptViewState();
}

class _ReceiptViewState extends ConsumerState<ReceiptView> {
  ReceiptData? _data;
  ui.Image? _logo;
  bool _loadFailed = false;
  bool _printing = false;
  bool _failed = false;
  bool _printed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _logo?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(saleRepoProvider);
    ReceiptData data;
    ui.Image? logo;
    try {
      data = await repo.receipt(widget.receiptId);
      if (data.logo != null) {
        try {
          final codec = await ui.instantiateImageCodec(data.logo!);
          logo = (await codec.getNextFrame()).image;
        } catch (_) {
          logo = null; // a bad logo: show the receipt without it
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (!mounted) {
      logo?.dispose();
      return;
    }
    setState(() {
      _data = data;
      _logo = logo;
    });
    if (widget.printNow) await _print();
  }

  Future<void> _print() async {
    final data = _data;
    if (_printing || data == null) return;
    // Everything from `ref` is taken now: the window may close while the
    // printer works, and the print and the mark still finish.
    final repo = ref.read(saleRepoProvider);
    final printer = ref.read(receiptPrinterProvider);
    final render = ref.read(receiptRendererProvider);
    final settings = ref.read(settingsProvider.future);
    final id = widget.receiptId;
    setState(() {
      _printing = true;
      _failed = false;
    });
    var ok = false;
    try {
      final name = (await settings).printer;
      ok = await printReceipt(
        data: data,
        printer: printer,
        printerName: name,
        render: render,
      );
      if (ok) {
        try {
          await repo.markPrinted(id);
        } catch (_) {
          // It did print; the missing mark is not worth a scary message.
        }
      }
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _printing = false;
      _failed = !ok;
      _printed = ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final data = _data;
    return Dialog(
      key: const ValueKey('receipt-dialog'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      shape: const RoundedRectangleBorder(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          color: t.soft,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Center(
                    child: data != null
                        ? ReceiptWidget(data, logoImage: _logo)
                        : _loadFailed
                        ? Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              S.rvLoadFailed,
                              style: TextStyle(
                                color: t.ink,
                                fontWeight: FontWeight.w700,
                                fontSize: 20,
                              ),
                            ),
                          )
                        : const SizedBox(height: 120),
                  ),
                ),
              ),
              if (widget.clockWentBack) ...[
                const SizedBox(height: 10),
                Text(
                  S.payClockWentBack,
                  key: const ValueKey('clock-warning'),
                  style: TextStyle(
                    color: t.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (_printing || _failed || _printed) ...[
                const SizedBox(height: 10),
                _status(t),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  SignButton(
                    key: const ValueKey('receipt-print'),
                    label: _failed ? S.rvPrintAgain : S.rvPrint,
                    kind: SignKind.main,
                    onPressed: data == null || _printing ? null : _print,
                  ),
                  SignButton(
                    key: const ValueKey('receipt-close'),
                    label: S.rvClose,
                    kind: SignKind.outline,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _status(SignTheme t) {
    if (_failed) {
      return Semantics(
        liveRegion: true,
        child: Container(
          key: const ValueKey('receipt-status'),
          color: t.act,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            S.payPrintFailed,
            style: TextStyle(
              color: t.at,
              fontWeight: FontWeight.w700,
              fontSize: 18,
            ),
          ),
        ),
      );
    }
    return Semantics(
      liveRegion: true,
      child: Text(
        _printing ? S.rvPrinting : S.printOk,
        key: const ValueKey('receipt-status'),
        style: TextStyle(
          color: t.ink,
          fontWeight: FontWeight.w700,
          fontSize: 18,
        ),
      ),
    );
  }
}
