import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../providers.dart';
import '../setup/reset_dialog.dart';
import '../theme.dart';
import 'dialog_frame.dart';
import 'field.dart';
import 'sign_button.dart';

/// Asks for the admin password and returns true when it was right.
///
/// [action] says in Arabic what the password is for (shown to the person and
/// written to the audit log). With a [scope] that is already open nothing is
/// asked: the scope is touched and the answer is true. Esc or رجوع returns
/// false. Everything works offline.
Future<bool> askAdmin(
  BuildContext c, {
  required String action,
  String? scope,
}) async {
  final lock = ProviderScope.containerOf(c).read(adminLockProvider);
  if (scope != null && lock.isOpen(scope)) {
    lock.touch(scope);
    return true;
  }
  final ok = await showDialog<bool>(
    context: c,
    builder: (_) => _LockDialog(lock: lock, action: action, scope: scope),
  );
  return ok ?? false;
}

class _LockDialog extends StatefulWidget {
  const _LockDialog({
    required this.lock,
    required this.action,
    required this.scope,
  });

  final AdminLock lock;
  final String action;
  final String? scope;

  @override
  State<_LockDialog> createState() => _LockDialogState();
}

class _LockDialogState extends State<_LockDialog> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;

  /// Shown after a forgotten password was reset: the new one is asked next.
  String? _notice;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _controller.text;
    if (_busy || password.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    var ok = false;
    try {
      // The hash runs in another isolate, so this stays smooth.
      final r = await widget.lock.unlock(
        password,
        action: widget.action,
        scope: widget.scope,
      );
      switch (r) {
        case Unlocked():
          ok = true;
        case WrongPassword(:final left):
          error = S.adminWrong(left);
        case LockedOut(:final minutes):
          error = S.adminLocked(minutes);
      }
    } catch (_) {
      error = S.adminError;
    }
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    _controller.clear();
    setState(() {
      _busy = false;
      _error = error;
    });
    _focus.requestFocus();
  }

  Future<void> _forgot() async {
    if (_busy) return;
    final reset = await showResetDialog(context);
    if (!mounted) return;
    if (reset) {
      setState(() {
        _notice = S.pwChanged;
        _error = null;
      });
    }
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return PopScope(
      canPop: !_busy,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_busy) Navigator.of(context).pop(false);
          },
        },
        child: DialogFrame(
          key: const ValueKey('admin-dialog'),
          title: S.adminTitle,
          subtitle: S.adminWhy(widget.action),
          width: 540,
          strong: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Field(
                key: const ValueKey('admin-password'),
                label: S.adminPasswordLabel,
                controller: _controller,
                focusNode: _focus,
                obscure: true,
                autofocus: true,
                enabled: !_busy,
                onSubmitted: (_) => _submit(),
              ),
              if (_notice != null) ...[
                const SizedBox(height: 15),
                Semantics(
                  liveRegion: true,
                  child: Container(
                    key: const ValueKey('admin-notice'),
                    color: t.bd,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Text(
                      _notice!,
                      style: TextStyle(
                        color: t.bdt,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 15),
                Semantics(
                  liveRegion: true,
                  child: Container(
                    color: t.act,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: t.at,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 15),
              Row(
                children: [
                  Expanded(
                    child: SignButton(
                      key: const ValueKey('admin-submit'),
                      label: S.adminContinue,
                      big: true,
                      onPressed: _busy ? null : _submit,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_busy)
                    SizedBox(
                      width: 32,
                      height: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 4,
                        color: t.bt,
                      ),
                    )
                  else
                    SignButton(
                      label: S.back,
                      kind: SignKind.outline,
                      big: true,
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SignButton(
                  key: const ValueKey('admin-forgot'),
                  label: S.rsForgot,
                  kind: SignKind.outline,
                  onPressed: _busy ? null : _forgot,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
