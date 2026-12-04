import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/payout.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';

/// How a barber is paid: a percentage of each cut, or a fixed monthly
/// salary. Nothing else. A change holds from today and touches new cuts
/// only. A percentage over 100 and a negative salary are refused.
///
/// The password is asked by the caller and once more on saving when the
/// scope has closed. [onBack] leaves the screen (also after a save).
class PaySetupScreen extends ConsumerStatefulWidget {
  const PaySetupScreen({super.key, required this.staff, required this.onBack});

  final StaffData staff;
  final VoidCallback onBack;

  @override
  ConsumerState<PaySetupScreen> createState() => _PaySetupScreenState();
}

class _PaySetupScreenState extends ConsumerState<PaySetupScreen> {
  final _pct = TextEditingController(text: '0');
  final _salary = TextEditingController();
  bool _percent = true;
  bool _loaded = false;
  bool _loadFailed = false;
  String? _focused;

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
    _pct.dispose();
    _salary.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final repo = ref.read(staffRepoProvider);
    try {
      final today = await workDayNow(db, clock);
      final rule = await repo.ruleOn(widget.staff.id, today);
      if (!mounted) return;
      setState(() {
        switch (rule) {
          case PercentRule(:final pct):
            _percent = true;
            _pct.text = '$pct';
          case SalaryRule(:final salary):
            _percent = false;
            _salary.text = formatPounds(salary);
        }
        _loaded = true;
      });
    } catch (_) {
      // The saved rule is unknown: say so, and never offer to save over it.
      if (!mounted) return;
      setState(() => _loadFailed = true);
    }
  }

  void _pick(bool percent) => setState(() {
    _percent = percent;
    _error = null;
  });

  Future<void> _save() async {
    if (_busy || !_loaded) return;
    final PayRule rule;
    if (_percent) {
      final pct = int.tryParse(latinDigits(_pct.text.trim()));
      if (pct == null || pct < 0 || pct > 100) {
        setState(() => _error = S.psBadPct);
        return;
      }
      rule = PercentRule(pct);
    } else {
      final salary = parsePounds(_salary.text);
      if (salary == null) {
        setState(() => _error = S.psBadSalary);
        return;
      }
      rule = SalaryRule(salary);
    }
    final repo = ref.read(staffRepoProvider);
    final back = widget.onBack;
    final id = widget.staff.id;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await askAdmin(
        context,
        action: S.actionStaffPay,
        scope: AdminScope.staff,
      );
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        return;
      }
      await repo.setPayRule(id, rule);
      if (!mounted) return;
      showToast(context, S.psSaved);
      back();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.sfFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final error = _loadFailed ? S.psLoadFailed : _error;
    return Column(
      key: const ValueKey('pay-setup-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  S.psTitle(widget.staff.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: SignTheme.display,
                    fontSize: 44,
                    height: 1.1,
                    color: t.ink,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SignButton(
                key: const ValueKey('ps-back'),
                label: S.back,
                kind: SignKind.outline,
                onPressed: widget.onBack,
              ),
              const SizedBox(width: 10),
              SignButton(
                key: const ValueKey('ps-save'),
                label: S.save,
                icon: Icons.check,
                kind: SignKind.main,
                onPressed: _loaded ? _save : null,
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      key: const ValueKey('ps-error'),
                      color: t.act,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        error,
                        style: TextStyle(
                          color: t.at,
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _tile(
                        t,
                        keyName: 'percent',
                        selected: _percent,
                        title: S.psPercent,
                        hint: S.psPercentHint,
                        field: Field(
                          key: const ValueKey('ps-percent'),
                          label: S.psPercentUnit,
                          controller: _pct,
                          enabled: _percent,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() => _error = null),
                          onSubmitted: (_) => _save(),
                        ),
                        onPick: () => _pick(true),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _tile(
                        t,
                        keyName: 'salary',
                        selected: !_percent,
                        title: S.psSalary,
                        hint: S.psSalaryHint,
                        field: Field(
                          key: const ValueKey('ps-salary'),
                          label: S.psSalaryUnit,
                          controller: _salary,
                          enabled: !_percent,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() => _error = null),
                          onSubmitted: (_) => _save(),
                        ),
                        onPick: () => _pick(false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  S.psNote,
                  style: TextStyle(
                    color: t.ink,
                    fontWeight: FontWeight.w700,
                    fontSize: 17,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _tile(
    SignTheme t, {
    required String keyName,
    required bool selected,
    required String title,
    required String hint,
    required Widget field,
    required VoidCallback onPick,
  }) {
    final fg = selected ? t.bt : t.ink;
    return Container(
      decoration: BoxDecoration(
        color: selected ? t.b1 : t.pa,
        border: _focused == keyName
            ? Border.all(color: t.tag, width: 3)
            : Border.all(color: Colors.transparent, width: 3),
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            inMutuallyExclusiveGroup: true,
            checked: selected,
            button: true,
            label: title,
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('ps-type-$keyName'),
              onTap: onPick,
              focusColor: Colors.transparent,
              onFocusChange: (v) => setState(() {
                if (v) {
                  _focused = keyName;
                } else if (_focused == keyName) {
                  _focused = null;
                }
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 38,
                      color: fg,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontFamily: SignTheme.display,
                          fontSize: 36,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Text(
            hint,
            style: TextStyle(
              color: fg,
              fontWeight: FontWeight.w700,
              fontSize: 17,
            ),
          ),
          const SizedBox(height: 12),
          field,
        ],
      ),
    );
  }
}
