import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings_repo.dart';
import '../../printing/slip_sheet.dart';
import '../../strings.dart';
import '../money/money_widgets.dart' show boldStyle;
import '../money/slips.dart' show printSlip;
import '../providers.dart';
import '../theme.dart';
import 'sign_button.dart';

/// `ABCDE-FGHJK-LMNPQ-RSTUV`.
String groupRecoveryCode(String c) => [
  for (var i = 0; i < c.length; i += 5)
    c.substring(i, i + 5 > c.length ? c.length : i + 5),
].join('-');

/// Empties the clipboard when it still holds [code] (the person copied it).
/// Anything else on the clipboard is left alone. Never throws.
Future<void> clearClipboardIfCode(String code) async {
  try {
    final now = await Clipboard.getData(Clipboard.kTextPlain);
    final text = now?.text;
    if (text == null) return;
    final plain = text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (plain == code.replaceAll('-', '').toUpperCase()) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  } catch (_) {
    // The clipboard is not ours to insist on.
  }
}

/// A recovery code shown large, with a copy button and a print button (the
/// slip goes to the receipt printer). Used by the setup step and by the
/// "new recovery code" action of the backup box. The code lives only in the
/// widget that holds it; it is never logged.
class RecoveryCodeView extends ConsumerStatefulWidget {
  const RecoveryCodeView({super.key, required this.code, this.enabled = true});

  final String code;

  /// False while the screen around it is busy.
  final bool enabled;

  @override
  ConsumerState<RecoveryCodeView> createState() => _RecoveryCodeViewState();
}

class _RecoveryCodeViewState extends ConsumerState<RecoveryCodeView> {
  bool _copied = false;
  bool _printing = false;
  String? _printNote;

  Future<void> _copy() async {
    await Clipboard.setData(
      ClipboardData(text: groupRecoveryCode(widget.code)),
    );
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _print() async {
    if (_printing) return;
    _printing = true;
    final code = widget.code;
    final db = ref.read(dbProvider);
    final printer = ref.read(receiptPrinterProvider);
    final render = ref.read(slipRendererProvider);
    setState(() => _printNote = null);
    var ok = false;
    try {
      final s = await SettingsRepo(db).load();
      final g = groupRecoveryCode(code).split('-');
      final half = (g.length + 1) ~/ 2;
      ok = await printSlip(
        slip: SlipData(
          salonName: s.name,
          phone: s.phone,
          title: S.bkSlipTitle,
          lines: [
            SlipLine('', g.take(half).join('-'), bold: true),
            SlipLine('', g.skip(half).join('-'), bold: true),
          ],
          signLine: S.bkSlipNote,
        ),
        printer: printer,
        printerName: s.printer,
        render: render,
      );
    } catch (_) {
      ok = false;
    }
    _printing = false;
    if (!mounted) return;
    setState(() => _printNote = ok ? S.suCodePrinted : S.suCodePrintFailed);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('su-code-box'),
          color: t.head,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(
              groupRecoveryCode(widget.code),
              key: const ValueKey('su-code'),
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                fontSize: 44,
                letterSpacing: 2,
                color: t.ht,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SignButton(
              key: const ValueKey('su-code-copy'),
              label: _copied ? S.copied : S.copy,
              icon: Icons.copy,
              kind: SignKind.outline,
              onPressed: widget.enabled ? _copy : null,
            ),
            SignButton(
              key: const ValueKey('su-code-print'),
              label: S.suCodePrint,
              icon: Icons.print,
              kind: SignKind.outline,
              onPressed: widget.enabled ? _print : null,
            ),
          ],
        ),
        if (_printNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _printNote!,
              key: const ValueKey('su-code-print-note'),
              style: boldStyle(t.ink, 17),
            ),
          ),
      ],
    );
  }
}
