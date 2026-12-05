import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../format.dart';
import '../money/money_widgets.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';

class _AuditLine {
  const _AuditLine(this.at, this.action, this.ok);

  final DateTime at;
  final String action;
  final bool ok;
}

/// Changing the admin password, and the list of every time it was used.
///
/// The old password is required: it is checked with `AdminLock.unlock`, so a
/// wrong one counts as a try (5 wrong tries lock it for 10 minutes) and is
/// written to the log. The new one needs 4 characters and a second typing.
class PasswordSection extends ConsumerStatefulWidget {
  const PasswordSection({super.key});

  @override
  ConsumerState<PasswordSection> createState() => _PasswordSectionState();
}

class _PasswordSectionState extends ConsumerState<PasswordSection> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();

  /// Set before the first await of a change.
  bool _busy = false;
  String? _error;
  List<_AuditLine> _audit = const [];
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _loadAudit();
  }

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _loadAudit() async {
    final token = ++_token;
    final db = ref.read(dbProvider);
    try {
      final rows =
          await (db.select(db.auditLog)
                ..orderBy([(a) => OrderingTerm.desc(a.at)])
                ..limit(30))
              .get();
      if (!mounted || token != _token) return;
      setState(() {
        _audit = [for (final r in rows) _AuditLine(r.at, r.action, r.ok)];
      });
    } catch (_) {
      // The list stays as it was.
    }
  }

  Future<void> _change() async {
    if (_busy) return;
    final old = _old.text;
    final next = _new.text;
    if (old.isEmpty) return _fail(S.pwNeedOld);
    if (next.length < 4) return _fail(S.pwShort);
    if (next != _confirm.text) return _fail(S.pwMismatch);
    final lock = ref.read(adminLockProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    var changed = false;
    try {
      final r = await lock.unlock(
        old,
        action: S.actionChangePassword,
        scope: AdminScope.settings,
      );
      switch (r) {
        case Unlocked():
          await lock.setPassword(next);
          changed = true;
        case WrongPassword(:final left):
          error = S.adminWrong(left);
        case LockedOut(:final minutes):
          error = S.adminLocked(minutes);
      }
    } catch (_) {
      error = S.pwFailed;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      if (changed) {
        _old.clear();
        _new.clear();
        _confirm.clear();
      }
    });
    if (changed) showToast(context, S.pwChanged);
    _loadAudit();
  }

  void _fail(String text) => setState(() => _error = text);

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('password-section'),
          color: t.pa,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(S.pwTitle, style: displayStyle(t.ink, 34)),
              const SizedBox(height: 10),
              Field(
                key: const ValueKey('pw-old'),
                label: S.pwOld,
                controller: _old,
                obscure: true,
                enabled: !_busy,
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 10),
              Field(
                key: const ValueKey('pw-new'),
                label: S.pwNew,
                controller: _new,
                obscure: true,
                enabled: !_busy,
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 10),
              Field(
                key: const ValueKey('pw-confirm'),
                label: S.pwConfirm,
                controller: _confirm,
                obscure: true,
                enabled: !_busy,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _change(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                ErrorBanner(_error!, key: const ValueKey('pw-error')),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  SignButton(
                    key: const ValueKey('pw-save'),
                    label: S.pwChange,
                    icon: Icons.lock,
                    kind: SignKind.dark,
                    onPressed: _change,
                  ),
                  const SizedBox(width: 12),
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
        const SizedBox(height: 16),
        Container(
          key: const ValueKey('audit-list'),
          color: t.soft,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(S.auTitle, style: displayStyle(t.ink, 30)),
              const SizedBox(height: 6),
              if (_audit.isEmpty) Text(S.auEmpty, style: boldStyle(t.ink)),
              for (var i = 0; i < _audit.length; i++) _line(t, i, _audit[i]),
            ],
          ),
        ),
      ],
    );
  }

  Widget _line(SignTheme t, int i, _AuditLine a) {
    final local = a.at.toLocal();
    return Container(
      key: ValueKey('audit-row-$i'),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.action, style: boldStyle(t.ink)),
                Text(
                  '${shortDate(isoDay(local))} ${clockText(local)}',
                  style: TextStyle(fontSize: 15, color: t.ink),
                ),
              ],
            ),
          ),
          Container(
            color: a.ok ? t.bd : t.act,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Text(
              a.ok ? S.auOk : S.auFail,
              key: ValueKey('audit-ok-$i'),
              style: boldStyle(a.ok ? t.bdt : t.at, 16),
            ),
          ),
        ],
      ),
    );
  }
}
