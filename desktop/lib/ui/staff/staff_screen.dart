import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/payout.dart';
import '../../data/cut_repo.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';
import 'pay_setup_screen.dart';
import 'record_screen.dart';
import 'staff_form.dart';

/// What a card shows once the password was given.
class _Numbers {
  const _Numbers({required this.count, this.share, this.salary});

  final int count;

  /// A percentage barber's share this month (piastres), else null.
  final int? share;

  /// The monthly salary (piastres) of someone on a salary, else null.
  final int? salary;
}

/// The team tab: barbers and workers as cards. Without the password it shows
/// who works today, the weekly day off and a button to mark today off. With
/// the password (scope staff) cards also show this month's cut count, share
/// or salary, and the record, pay settings, add, edit and remove open.
///
/// The password is asked per action and stays open until the tab is left,
/// when it is closed. Everything is read with plain queries and read again
/// after a change.
class StaffScreen extends ConsumerStatefulWidget {
  const StaffScreen({super.key});

  @override
  ConsumerState<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends ConsumerState<StaffScreen> {
  late final AdminLock _lock;
  String _kind = 'barber';
  List<StaffData> _staff = const [];
  Map<String, bool> _off = {};
  Map<String, _Numbers> _numbers = {};
  bool _unlocked = false;
  bool _loaded = false;
  bool _failed = false;
  int _token = 0;

  /// A password question or a day-off change is under way (a second press
  /// does nothing).
  bool _asking = false;
  final _marking = <String>{};

  StaffData? _record;
  StaffData? _paySetup;

  @override
  void initState() {
    super.initState();
    _lock = ref.read(adminLockProvider);
    _unlocked = _lock.isOpen(AdminScope.staff);
    _reload();
  }

  @override
  void dispose() {
    // Leaving the tab closes the password screen.
    _lock.close(AdminScope.staff);
    super.dispose();
  }

  Future<void> _reload() async {
    final token = ++_token;
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final staffRepo = ref.read(staffRepoProvider);
    final cuts = ref.read(cutRepoProvider);
    final money = ref.read(moneyRepoProvider);
    final withNumbers = _unlocked;
    try {
      final staff =
          await (db.select(db.staff)
                ..where((s) => s.active.equals(true))
                ..orderBy([(s) => OrderingTerm.asc(s.name)]))
              .get();
      final today = await workDayNow(db, clock);
      final month = today.substring(0, 7);
      final off = <String, bool>{};
      final numbers = <String, _Numbers>{};
      for (final s in staff) {
        off[s.id] = await staffRepo.isOff(s, today);
        if (!withNumbers) continue;
        final rule = await staffRepo.ruleOn(s.id, today);
        final rows = await cuts.list(
          CutFilter(
            staffId: s.id,
            fromDate: '$month-01',
            toDate: '$month-31',
            status: 'saved',
          ),
          CutSort.date,
        );
        final wage = await money.wage(s.id, month);
        numbers[s.id] = switch (rule) {
          SalaryRule(:final salary) => _Numbers(
            count: rows.length,
            salary: salary,
          ),
          PercentRule() => _Numbers(count: rows.length, share: wage.shares),
        };
      }
      if (!mounted || token != _token) return;
      setState(() {
        _staff = staff;
        _off = off;
        _numbers = numbers;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  /// Asks for the password of the staff scope. True when it is open.
  Future<bool> _ask(String action) async {
    if (_asking) return false;
    _asking = true;
    try {
      final ok = await askAdmin(
        context,
        action: action,
        scope: AdminScope.staff,
      );
      if (!ok || !mounted) return false;
      if (!_unlocked) {
        setState(() => _unlocked = true);
        _reload();
      }
      return true;
    } finally {
      _asking = false;
    }
  }

  Future<void> _toggleOff(StaffData s) async {
    if (!_marking.add(s.id)) return;
    final repo = ref.read(staffRepoProvider);
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    try {
      final today = await workDayNow(db, clock);
      final nowOff = _off[s.id] ?? await repo.isOff(s, today);
      await repo.setOff(s.id, today, !nowOff);
      var open = 0;
      if (!nowOff) {
        open =
            (await (db.select(db.bookings)..where(
                      (b) =>
                          b.staffId.equals(s.id) &
                          b.date.equals(today) &
                          b.status.equals('open'),
                    ))
                    .get())
                .length;
      }
      if (!mounted) return;
      if (!nowOff) {
        showToast(context, open > 0 ? S.stOffWarn(open) : S.stOffMarked);
      }
      await _reload();
    } catch (_) {
      // The mark was not saved; the button shows the old state.
    } finally {
      _marking.remove(s.id);
    }
  }

  Future<void> _new() async {
    final kind = _kind;
    if (!await _ask(S.actionStaffAdd) || !mounted) return;
    await showStaffForm(context, kind: kind);
    // Whatever way the form closed, the cards are read again.
    if (mounted) _reload();
  }

  Future<void> _edit(StaffData s) async {
    if (!await _ask(S.actionStaffEdit) || !mounted) return;
    await showStaffForm(context, kind: s.kind, staff: s);
    if (mounted) _reload();
  }

  Future<void> _openRecord(StaffData s) async {
    if (!await _ask(S.actionStaffRecord) || !mounted) return;
    setState(() => _record = s);
  }

  Future<void> _openPay(StaffData s) async {
    if (!await _ask(S.actionStaffPay) || !mounted) return;
    setState(() => _paySetup = s);
  }

  void _back() {
    setState(() {
      _record = null;
      _paySetup = null;
    });
    _reload();
  }

  void _switch(String kind) {
    if (_kind == kind) return;
    setState(() => _kind = kind);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    if (record != null) {
      return RecordScreen(
        key: ValueKey('record-of-${record.id}'),
        staff: record,
        onBack: _back,
      );
    }
    final pay = _paySetup;
    if (pay != null) {
      return PaySetupScreen(
        key: ValueKey('pay-setup-of-${pay.id}'),
        staff: pay,
        onBack: _back,
      );
    }
    final t = context.sign;
    final barbers = _kind == 'barber';
    final list = [
      for (final s in _staff)
        if (s.kind == _kind) s,
    ];
    return Column(
      key: const ValueKey('staff-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Row(
            children: [
              Text(
                S.tabTeam,
                style: TextStyle(
                  fontFamily: SignTheme.display,
                  fontSize: 44,
                  height: 1.1,
                  color: t.ink,
                ),
              ),
              const SizedBox(width: 24),
              SignButton(
                key: const ValueKey('staff-tab-barber'),
                label: S.stBarbers,
                kind: barbers ? SignKind.dark : SignKind.soft,
                onPressed: () => _switch('barber'),
              ),
              const SizedBox(width: 8),
              SignButton(
                key: const ValueKey('staff-tab-worker'),
                label: S.stWorkers,
                kind: barbers ? SignKind.soft : SignKind.dark,
                onPressed: () => _switch('worker'),
              ),
              const Spacer(),
              if (!_unlocked) ...[
                SignButton(
                  key: const ValueKey('staff-unlock'),
                  label: S.stUnlock,
                  icon: Icons.lock,
                  kind: SignKind.outline,
                  onPressed: () => _ask(S.actionStaffNumbers),
                ),
                const SizedBox(width: 10),
              ],
              SignButton(
                key: const ValueKey('staff-new'),
                label: barbers ? S.stNewBarber : S.stNewWorker,
                icon: Icons.add,
                kind: SignKind.main,
                onPressed: _new,
              ),
            ],
          ),
        ),
        Expanded(
          child: !_loaded
              ? Center(
                  child: _failed
                      ? Text(
                          S.stLoadFailed,
                          style: TextStyle(
                            color: t.ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 20,
                          ),
                        )
                      : const SizedBox.shrink(),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    final columns = box.maxWidth >= 1100 ? 3 : 2;
                    final width =
                        (box.maxWidth - 40 - 16 * (columns - 1)) / columns;
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                      child: list.isEmpty
                          ? Text(
                              S.stNoStaff,
                              style: TextStyle(
                                color: t.ink,
                                fontWeight: FontWeight.w700,
                                fontSize: 20,
                              ),
                            )
                          : Wrap(
                              spacing: 16,
                              runSpacing: 16,
                              children: [
                                for (var i = 0; i < list.length; i++)
                                  SizedBox(
                                    width: width,
                                    child: _card(t, list[i], i),
                                  ),
                              ],
                            ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _card(SignTheme t, StaffData s, int i) {
    final barber = s.kind == 'barber';
    final (bg, fg) = barber
        ? (i.isEven ? (t.b1, t.bt) : (t.b2, t.bt))
        : switch (i % 3) {
            0 => (t.b1, t.bt),
            1 => (t.pa, t.ink),
            _ => (t.b2, t.bt),
          };
    final off = _off[s.id] ?? false;
    final n = _numbers[s.id];
    final status = off
        ? S.stIsOff
        : barber
        ? S.stWorking
        : S.stWorkingWorker;
    TextStyle bold(double size) =>
        TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: fg);
    return Container(
      key: ValueKey('staff-card-${s.id}'),
      color: bg,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: SignTheme.display,
                    fontSize: 38,
                    height: 1.1,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  barber ? status : '$status\n${s.role}',
                  textAlign: TextAlign.end,
                  style: bold(16),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final d in const [6, 0, 1, 2, 3, 4, 5])
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    color: s.weeklyOff == d ? t.act : null,
                    decoration: s.weeklyOff == d
                        ? null
                        : BoxDecoration(
                            border: Border.all(color: fg, width: 2),
                          ),
                    child: Column(
                      children: [
                        Text(
                          S.dayLetters[d],
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                            color: s.weeklyOff == d ? t.at : fg,
                          ),
                        ),
                        if (s.weeklyOff == d)
                          Text(
                            S.stDayOff,
                            maxLines: 1,
                            style: TextStyle(fontSize: 11, color: t.at),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (s.workHours.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${S.stHours}: ${s.workHours}', style: bold(16)),
          ],
          if (n != null) ...[
            const SizedBox(height: 8),
            Text(
              S.stCountMonth(n.count),
              key: ValueKey('staff-count-${s.id}'),
              style: bold(18),
            ),
            if (n.share != null)
              Text(
                S.stShareMonth(formatPounds(n.share!)),
                key: ValueKey('staff-share-${s.id}'),
                style: bold(18),
              ),
            if (n.salary != null)
              Text(
                S.stSalary(formatPounds(n.salary!)),
                key: ValueKey('staff-salary-${s.id}'),
                style: bold(18),
              ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SignButton(
                key: ValueKey('staff-off-${s.id}'),
                label: off ? S.stBackToWork : S.stOffToday,
                kind: SignKind.soft,
                onPressed: () => _toggleOff(s),
              ),
              if (barber)
                SignButton(
                  key: ValueKey('staff-record-${s.id}'),
                  label: S.stRecordBtn,
                  icon: Icons.lock,
                  kind: SignKind.outline,
                  onPressed: () => _openRecord(s),
                ),
              if (barber)
                SignButton(
                  key: ValueKey('staff-pay-${s.id}'),
                  label: S.stPayBtn,
                  icon: Icons.lock,
                  kind: SignKind.outline,
                  onPressed: () => _openPay(s),
                ),
              SignButton(
                key: ValueKey('staff-edit-${s.id}'),
                label: S.stEditBtn,
                icon: Icons.lock,
                kind: SignKind.outline,
                onPressed: () => _edit(s),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
