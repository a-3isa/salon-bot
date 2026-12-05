import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';
import 'money_widgets.dart';

/// Opens the close-the-day box: it shows what the drawer should hold, asks
/// for the counted cash, saves it and shows the difference. Returns true
/// when the day was closed. The password is asked by the caller. A day can
/// be closed again after a later sale (each close keeps its own row).
Future<bool> showCloseDayDialog(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => const CloseDayDialog(),
    ) ??
    false;

class CloseDayDialog extends ConsumerStatefulWidget {
  const CloseDayDialog({super.key});

  @override
  ConsumerState<CloseDayDialog> createState() => _CloseDayDialogState();
}

class _CloseDayDialogState extends ConsumerState<CloseDayDialog> {
  final _counted = TextEditingController();

  /// What the drawer should hold, null until read.
  int? _expected;
  DayClose? _saved;

  /// Set before the first await of a save.
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final money = ref.read(moneyRepoProvider);
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    try {
      final today = await workDayNow(db, clock);
      final drawer = await money.drawer(today);
      if (!mounted) return;
      setState(() => _expected = drawer.expected);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = S.mnLoadFailed);
    }
  }

  Future<void> _confirm() async {
    if (_busy || _saved != null || _expected == null) return;
    final counted = parsePounds(_counted.text);
    if (counted == null) {
      setState(() => _error = S.cdNeedAmount);
      return;
    }
    final money = ref.read(moneyRepoProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!await askMoney(context, S.actionCloseDay) || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      final close = await money.closeDay(counted);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saved = close;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.cdFailed;
      });
    }
  }

  String _resultText(DayClose c) {
    final d = c.difference;
    if (d == 0) return S.cdBalanced;
    return d > 0 ? S.cdMore(formatPounds(d)) : S.cdLess(formatPounds(-d));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final expected = _expected;
    final saved = _saved;
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('close-dialog'),
        title: S.cdTitle,
        subtitle: expected == null ? null : S.cdInfo(formatPounds(expected)),
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (expected != null)
              KvRow(
                S.cdExpected,
                pounds(expected),
                valueKey: 'close-expected',
                bold: true,
              ),
            const SizedBox(height: 12),
            if (saved == null) ...[
              Field(
                key: const ValueKey('close-counted'),
                label: S.cdCounted,
                controller: _counted,
                autofocus: true,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _confirm(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                ErrorBanner(_error!, key: const ValueKey('close-error')),
              ],
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SignButton(
                    key: const ValueKey('close-confirm'),
                    label: S.cdConfirm,
                    icon: Icons.lock,
                    kind: SignKind.main,
                    onPressed: _confirm,
                  ),
                  SignButton(
                    key: const ValueKey('close-cancel'),
                    label: S.back,
                    kind: SignKind.outline,
                    onPressed: _busy
                        ? null
                        : () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
            ] else ...[
              Semantics(
                liveRegion: true,
                child: Container(
                  color: t.b1,
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _resultText(saved),
                    key: const ValueKey('close-result'),
                    style: displayStyle(t.bt, 30),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SignButton(
                  key: const ValueKey('close-done'),
                  label: S.done,
                  icon: Icons.check,
                  kind: SignKind.main,
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
