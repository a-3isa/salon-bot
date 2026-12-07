import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../security/reset_code.dart';
import '../../strings.dart';
import '../money/money_widgets.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';

/// Opens the forgotten-password box. True when a code was accepted and the new
/// admin password is saved. Nothing is unlocked by it: the person still types
/// the new password where it is asked.
Future<bool> showResetDialog(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => const ResetDialog(),
    ) ??
    false;

/// Shows the challenge (new every time this box opens) to send to the owner,
/// and takes the code that comes back with a new password.
class ResetDialog extends ConsumerStatefulWidget {
  const ResetDialog({super.key});

  @override
  ConsumerState<ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends ConsumerState<ResetDialog> {
  final _code = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  String? _challenge;
  bool _copied = false;

  /// Set before the first await of a try.
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final reset = ref.read(resetCodeProvider);
    try {
      final c = await reset.newChallenge();
      if (mounted) setState(() => _challenge = c);
    } catch (_) {
      if (mounted) setState(() => _error = S.adminError);
    }
  }

  Future<void> _copy() async {
    final c = _challenge;
    if (c == null) return;
    await Clipboard.setData(ClipboardData(text: c));
    if (mounted) setState(() => _copied = true);
  }

  void _fail(String text) => setState(() {
    _busy = false;
    _error = text;
  });

  Future<void> _apply() async {
    if (_busy || _challenge == null) return;
    final next = _new.text;
    if (next.length < 4) return _fail(S.pwShort);
    if (next != _confirm.text) return _fail(S.pwMismatch);
    final reset = ref.read(resetCodeProvider);
    final code = _code.text;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    var accepted = false;
    try {
      final r = await reset.redeem(code, next, action: S.actionResetPassword);
      switch (r.status) {
        case ResetStatus.accepted:
          accepted = true;
        case ResetStatus.refused:
          error = S.rsRefused;
        case ResetStatus.locked:
          error = S.adminLocked(r.minutes);
      }
    } catch (_) {
      error = S.pwFailed;
    }
    if (!mounted) return;
    if (accepted) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final challenge = _challenge;
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('reset-dialog'),
        title: S.rsTitle,
        subtitle: S.rsHint,
        width: 660,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(S.rsChallenge, style: boldStyle(t.ink, 17)),
            const SizedBox(height: 4),
            Container(
              color: t.soft,
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SelectableText(
                    challenge ?? '',
                    key: const ValueKey('rs-challenge'),
                    textDirection: TextDirection.ltr,
                    style: boldStyle(t.ink, 22),
                  ),
                  SignButton(
                    key: const ValueKey('rs-copy'),
                    label: S.copy,
                    icon: Icons.copy,
                    kind: SignKind.outline,
                    onPressed: challenge == null ? null : _copy,
                  ),
                  if (_copied) Text(S.copied, style: boldStyle(t.ink, 18)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('rs-code'),
              label: S.rsCode,
              controller: _code,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 10),
            Field(
              key: const ValueKey('rs-new'),
              label: S.pwNew,
              controller: _new,
              obscure: true,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 10),
            Field(
              key: const ValueKey('rs-confirm'),
              label: S.pwConfirm,
              controller: _confirm,
              obscure: true,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _apply(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ErrorBanner(_error!, key: const ValueKey('rs-error')),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SignButton(
                  key: const ValueKey('rs-apply'),
                  label: S.pwChange,
                  icon: Icons.lock,
                  kind: SignKind.main,
                  onPressed: _busy ? null : _apply,
                ),
                SignButton(
                  key: const ValueKey('rs-cancel'),
                  label: S.back,
                  kind: SignKind.outline,
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
                if (_busy)
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 4,
                      color: t.tag,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
