import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/payout.dart';
import '../../data/staff_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../data/settings_repo.dart';
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../format.dart';
import '../providers.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/sign_select.dart';
import '../widgets/toast.dart';
import '../theme.dart';

/// Opens the add form ([staff] null) or the edit form of one person. [kind]
/// is `barber` or `worker` (a person's own kind when editing). Returns true
/// when something was saved or the person was removed. The caller asks the
/// password to open the form, and the form asks it again before it writes
/// (it may have stood open past the idle lock). First-run setup has no
/// password yet: it passes [askPassword] false.
Future<bool> showStaffForm(
  BuildContext context, {
  required String kind,
  StaffData? staff,
  bool askPassword = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => StaffForm(
        kind: staff?.kind ?? kind,
        staff: staff,
        askPassword: askPassword,
      ),
    ) ??
    false;

class StaffForm extends ConsumerStatefulWidget {
  const StaffForm({
    super.key,
    required this.kind,
    this.staff,
    this.askPassword = true,
  });

  final String kind;
  final StaffData? staff;

  /// False only in first-run setup, before any password exists.
  final bool askPassword;

  @override
  ConsumerState<StaffForm> createState() => _StaffFormState();
}

class _StaffFormState extends ConsumerState<StaffForm> {
  final _name = TextEditingController();
  final _role = TextEditingController();
  final _hours = TextEditingController();
  final _salary = TextEditingController();
  final _pct = TextEditingController(text: '40');
  int _weekly = 5;
  int? _oldSalary; // piastres, the worker's rule when the form opened

  /// Set before the first await of a save or a removal.
  bool _busy = false;
  String? _error;

  /// A NEW barber on a fixed monthly salary instead of a percentage. A worker
  /// is always on a salary. Changing a saved barber's pay is done on the pay
  /// setup screen, not here.
  bool _barberSalary = false;

  bool get _worker => widget.kind == 'worker';
  bool get _editing => widget.staff != null;
  bool get _salaryPay => _worker || (!_editing && _barberSalary);

  @override
  void initState() {
    super.initState();
    final s = widget.staff;
    if (s != null) {
      _name.text = s.name;
      _role.text = s.role;
      _hours.text = s.workHours;
      _weekly = s.weeklyOff;
      if (_worker) _loadSalary(s);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _role.dispose();
    _hours.dispose();
    _salary.dispose();
    _pct.dispose();
    super.dispose();
  }

  Future<void> _loadSalary(StaffData s) async {
    final repo = ref.read(staffRepoProvider);
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    try {
      final today = await workDayNow(db, clock);
      final rule = await repo.ruleOn(s.id, today);
      if (!mounted) return;
      if (rule is SalaryRule) {
        _oldSalary = rule.salary;
        _salary.text = formatPounds(rule.salary);
      }
    } catch (_) {
      // The box stays empty; saving it empty is refused.
    }
  }

  void _fail(String text) => setState(() {
    _busy = false;
    _error = text;
  });

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.length < 2) return _fail(S.sfNeedName);
    int? pct;
    int? salary;
    if (_salaryPay) {
      salary = parsePounds(_salary.text);
      if (salary == null) return _fail(S.sfBadSalary);
    } else if (!_editing) {
      pct = int.tryParse(latinDigits(_pct.text.trim()));
      if (pct == null || pct < 0 || pct > 100) return _fail(S.sfBadPct);
    }
    final repo = ref.read(staffRepoProvider);
    final kind = widget.kind;
    final existing = widget.staff;
    final role = _worker ? _role.text.trim() : S.sfBarberRole;
    final hours = _worker ? _hours.text.trim() : (existing?.workHours ?? '');
    final weekly = _weekly;
    final oldSalary = _oldSalary;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The form may have stood open past the idle lock: the password again
      // before anything is written.
      final ok =
          !widget.askPassword ||
          await askAdmin(
            context,
            action: existing == null ? S.actionStaffAdd : S.actionStaffEdit,
            scope: AdminScope.staff,
          );
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        return;
      }
      if (existing == null) {
        await repo.add(
          kind: kind,
          name: name,
          role: role,
          workHours: hours,
          weeklyOff: weekly,
          rule: _salaryPay ? SalaryRule(salary!) : PercentRule(pct!),
        );
      } else {
        await repo.update(
          id: existing.id,
          name: name,
          role: role,
          workHours: hours,
          weeklyOff: weekly,
        );
        if (_worker && salary != oldSalary) {
          await repo.setPayRule(existing.id, SalaryRule(salary!));
        }
      }
      if (!mounted) return;
      showToast(context, S.sfSaved);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      _fail(S.sfFailed);
    }
  }

  Future<void> _remove() async {
    final s = widget.staff;
    if (_busy || s == null) return;
    final repo = ref.read(staffRepoProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok =
          !widget.askPassword ||
          await askAdmin(
            context,
            action: S.actionStaffEdit,
            scope: AdminScope.staff,
          );
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        return;
      }
      final r = await repo.remove(s.id);
      if (!mounted) return;
      switch (r) {
        case RemoveResult.ok:
          showToast(context, S.sfRemoved);
          Navigator.of(context).pop(true);
        case RemoveResult.hasBookings:
          _fail(S.sfHasBookings);
        case RemoveResult.lastBarber:
          _fail(S.sfLastBarber);
      }
    } catch (_) {
      if (!mounted) return;
      _fail(S.sfFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final s = widget.staff;
    final title = s != null
        ? S.sfEdit(s.name)
        : (_worker ? S.sfNewWorker : S.sfNewBarber);
    Widget gap() => const SizedBox(height: 12);
    // While a save or a removal is under way the window cannot be closed
    // (Escape, a click outside and the back button all do nothing).
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('staff-form'),
        title: title,
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(
              key: const ValueKey('sf-name'),
              label: S.sfName,
              controller: _name,
              autofocus: true,
              onChanged: (_) => setState(() => _error = null),
            ),
            if (_worker) ...[
              gap(),
              Field(
                key: const ValueKey('sf-role'),
                label: S.sfRole,
                controller: _role,
              ),
              gap(),
              Field(
                key: const ValueKey('sf-hours'),
                label: S.sfHours,
                controller: _hours,
              ),
              gap(),
              Field(
                key: const ValueKey('sf-salary'),
                label: S.sfSalary,
                controller: _salary,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => _error = null),
              ),
            ] else if (!_editing) ...[
              gap(),
              SignSelect<bool>(
                key: const ValueKey('sf-paykind'),
                label: S.sfPayKind,
                value: _barberSalary,
                items: [(false, S.psPercent), (true, S.psSalary)],
                onChanged: (v) => setState(() {
                  _barberSalary = v;
                  _error = null;
                }),
              ),
              gap(),
              if (_barberSalary)
                Field(
                  key: const ValueKey('sf-salary'),
                  label: S.sfSalary,
                  controller: _salary,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _error = null),
                )
              else
                Field(
                  key: const ValueKey('sf-pct'),
                  label: S.sfPct,
                  controller: _pct,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _error = null),
                ),
            ],
            gap(),
            SignSelect<int>(
              key: const ValueKey('sf-weekly'),
              label: S.sfWeekly,
              value: _weekly,
              items: [for (var i = 0; i < 7; i++) (i, S.weekdays[i])],
              onChanged: (v) => setState(() => _weekly = v),
            ),
            if (_error != null) ...[
              gap(),
              Semantics(
                liveRegion: true,
                child: Container(
                  key: const ValueKey('sf-error'),
                  color: t.act,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: t.at,
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SignButton(
                  key: const ValueKey('sf-save'),
                  label: S.save,
                  icon: Icons.check,
                  kind: SignKind.main,
                  onPressed: _save,
                ),
                SignButton(
                  key: const ValueKey('sf-close'),
                  label: S.back,
                  kind: SignKind.outline,
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
                if (_editing)
                  SignButton(
                    key: const ValueKey('sf-remove'),
                    label: S.sfRemove,
                    kind: SignKind.outline,
                    onPressed: _remove,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
