import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/wages.dart';
import '../../data/money_repo.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/sign_select.dart';
import '../widgets/toast.dart';
import 'money_widgets.dart';
import 'slips.dart';

String _monthName(String month) {
  final m = int.tryParse(month.substring(5, 7)) ?? 1;
  return S.months[(m - 1).clamp(0, 11)];
}

String _monthLabel(String month) =>
    '${_monthName(month)} ${month.substring(0, 4)}';

/// The month before or after [month] (`YYYY-MM`).
String _shiftMonth(String month, int by) {
  final y = int.parse(month.substring(0, 4));
  final m = int.parse(month.substring(5, 7));
  final d = DateTime.utc(y, m + by);
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}';
}

/// الحسابات, المرتبات: one line per person for a month (base, share,
/// advances, paid, left) with "اصرف واطبع" and a new advance. Paying asks
/// the money password and then, when something is due, the person confirms
/// the amount. Nothing due, a month that did not come and a month before an
/// already paid one show a clear message and pay nothing.
class SalariesTab extends ConsumerStatefulWidget {
  const SalariesTab({super.key});

  @override
  ConsumerState<SalariesTab> createState() => _SalariesTabState();
}

class _SalariesTabState extends ConsumerState<SalariesTab> {
  String? _month;
  List<StaffData> _staff = const [];
  Map<String, WageLine> _wages = const {};
  bool _loaded = false;
  bool _failed = false;

  /// The numbers on screen are the ones of the month shown (false while a
  /// month is loading): pay buttons wait for it.
  bool _fresh = false;
  int _token = 0;
  String? _message;

  /// A password question, a payment or an advance box is under way (a second
  /// press does nothing).
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final token = ++_token;
    _fresh = false;
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final money = ref.read(moneyRepoProvider);
    try {
      var month = _month;
      month ??= (await workDayNow(db, clock)).substring(0, 7);
      final rows =
          await (db.select(db.staff)
                ..where((s) => s.active.equals(true))
                ..orderBy([(s) => OrderingTerm.asc(s.name)]))
              .get();
      final staff = [
        for (final s in rows)
          if (s.kind == 'barber') s,
        for (final s in rows)
          if (s.kind != 'barber') s,
      ];
      final wages = <String, WageLine>{};
      for (final s in staff) {
        wages[s.id] = await money.wage(s.id, month);
      }
      if (!mounted || token != _token) return;
      setState(() {
        _month = month;
        _staff = staff;
        _wages = wages;
        _loaded = true;
        _failed = false;
        _fresh = true;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  void _step(int by) {
    final m = _month;
    if (m == null) return;
    setState(() {
      _month = _shiftMonth(m, by);
      _message = null;
      _fresh = false;
    });
    _reload();
  }

  Future<void> _advance() async {
    if (_busy || _staff.isEmpty) return;
    _busy = true;
    try {
      final ok = await askAdmin(
        context,
        action: S.actionAdvance,
        scope: AdminScope.money,
      );
      if (!ok || !mounted) return;
      await showDialog<bool>(
        context: context,
        builder: (_) => AdvanceDialog(staff: _staff),
      );
    } finally {
      _busy = false;
    }
    if (mounted) _reload();
  }

  Future<void> _pay(StaffData s) async {
    if (_busy) return;
    _busy = true;
    // Everything from `ref` is taken now: the tab may be left while the
    // printer works.
    final money = ref.read(moneyRepoProvider);
    final printer = ref.read(receiptPrinterProvider);
    final render = ref.read(slipRendererProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    final month = _month;
    if (month == null || !_fresh) {
      _busy = false;
      return;
    }
    setState(() => _message = null);
    try {
      final ok = await askAdmin(
        context,
        action: S.actionPaySalary,
        scope: AdminScope.money,
      );
      if (!ok || !mounted) return;
      // The amount in the question is read now, the same way the payment
      // works it out, never taken from the screen.
      final due = (await money.wage(s.id, month)).due;
      if (!mounted) return;
      if (due > 0) {
        final yes = await showDialog<bool>(
          context: context,
          builder: (_) => _PayConfirm(name: s.name, due: due),
        );
        if (yes != true || !mounted) return;
        // The box may have stood open: the password again, then the amount
        // once more. A changed amount is shown, never paid unseen.
        if (!await askMoney(context, S.actionPaySalary) || !mounted) return;
        final again = (await money.wage(s.id, month)).due;
        if (!mounted) return;
        if (again != due) {
          setState(() => _message = S.slChanged);
          return;
        }
      }
      SalarySlip slip;
      try {
        slip = await money.paySalary(s.id, month);
      } on NothingToPay {
        if (mounted) setState(() => _message = S.slNothing(s.name));
        return;
      } on SalaryRefused {
        if (mounted) setState(() => _message = S.slRefused);
        return;
      } catch (_) {
        if (mounted) setState(() => _message = S.slFailed);
        return;
      }
      // The salary is saved. A failed print never undoes it.
      var printed = false;
      try {
        final settings = await settingsFuture;
        printed = await printSlip(
          slip: salarySlipData(salon: settings, slip: slip),
          printer: printer,
          printerName: settings.printer,
          render: render,
        );
      } catch (_) {
        printed = false;
      }
      if (!mounted) return;
      showToast(context, printed ? S.slDone(s.name) : S.slPrintFailed);
    } finally {
      _busy = false;
      if (mounted) _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final month = _month;
    final total = _wages.values.fold(0, (a, w) => a + w.due);
    return Column(
      key: const ValueKey('salaries-tab'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: t.b1,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
          child: Wrap(
            spacing: 20,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S.slUnpaid(month == null ? '' : _monthName(month)),
                      style: boldStyle(t.bt, 22),
                    ),
                    Text(
                      pounds(total),
                      key: const ValueKey('sal-total-due'),
                      style: displayStyle(t.bt, 40),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SignButton(
                    key: const ValueKey('sal-month-prev'),
                    label: S.slPrevMonth,
                    icon: Icons.chevron_right,
                    kind: SignKind.outline,
                    onPressed: month == null ? null : () => _step(-1),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Text(
                      month == null ? '' : _monthLabel(month),
                      key: const ValueKey('sal-month'),
                      style: displayStyle(t.bt, 30),
                    ),
                  ),
                  SignButton(
                    key: const ValueKey('sal-month-next'),
                    label: S.slNextMonth,
                    icon: Icons.chevron_left,
                    kind: SignKind.outline,
                    onPressed: month == null ? null : () => _step(1),
                  ),
                ],
              ),
              SignButton(
                key: const ValueKey('sal-adv-new'),
                label: S.adNew,
                icon: Icons.add,
                kind: SignKind.main,
                onPressed: _advance,
              ),
            ],
          ),
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
            child: ErrorBanner(_message!, key: const ValueKey('sal-message')),
          ),
        Expanded(child: _table(t)),
      ],
    );
  }

  Widget _table(SignTheme t) {
    if (!_loaded) {
      return Center(
        child: _failed ? const MoneyNote(S.mnLoadFailed) : const SizedBox(),
      );
    }
    if (_staff.isEmpty) {
      return const Align(
        alignment: AlignmentDirectional.topStart,
        child: MoneyNote(S.slNoStaff),
      );
    }
    Widget head(String text, int flex) => Expanded(
      flex: flex,
      child: Text(text, style: boldStyle(t.tag, 17)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 10, 28, 4),
          child: Row(
            children: [
              head(S.slName, 4),
              head(S.slBase, 3),
              head(S.slShare, 3),
              head(S.slAdvances, 3),
              head(S.slPaid, 3),
              head(S.slDue, 3),
              const Expanded(flex: 4, child: SizedBox()),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
            itemCount: _staff.length,
            itemBuilder: (context, i) => _row(t, _staff[i]),
          ),
        ),
      ],
    );
  }

  Widget _row(SignTheme t, StaffData s) {
    final w = _wages[s.id];
    if (w == null) return const SizedBox.shrink();
    Widget cell(String key, int v, int flex, {bool bold = false}) => Expanded(
      flex: flex,
      child: Text(
        pounds(v),
        key: ValueKey('$key-${s.id}'),
        style: boldStyle(t.ink, bold ? 24 : 20),
      ),
    );
    return Container(
      key: ValueKey('sal-row-${s.id}'),
      constraints: const BoxConstraints(minHeight: 70),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(t.ink, 28),
                ),
                if (w.carry != 0)
                  Text(
                    '${S.slCarry}: ${pounds(w.carry)}',
                    key: ValueKey('sal-carry-${s.id}'),
                    style: TextStyle(fontSize: 15, color: t.ink),
                  ),
              ],
            ),
          ),
          cell('sal-base', w.base, 3),
          cell('sal-share', w.shares, 3),
          cell('sal-adv', w.advances, 3),
          cell('sal-paid', w.paid, 3),
          cell('sal-due', w.due, 3, bold: true),
          Expanded(
            flex: 4,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SignButton(
                key: ValueKey('sal-pay-${s.id}'),
                label: w.due > 0 ? S.slPay : S.slNoDue,
                icon: w.due > 0 ? Icons.print : null,
                kind: w.due > 0 ? SignKind.main : SignKind.soft,
                onPressed: _fresh ? () => _pay(s) : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "تصرف X لـ Y؟" with the amount; true when the person says yes. A second
/// press on the yes button does nothing.
class _PayConfirm extends StatefulWidget {
  const _PayConfirm({required this.name, required this.due});

  final String name;
  final int due;

  @override
  State<_PayConfirm> createState() => _PayConfirmState();
}

class _PayConfirmState extends State<_PayConfirm> {
  bool _done = false;

  void _yes() {
    if (_done) return;
    _done = true;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return DialogFrame(
      key: const ValueKey('sal-confirm'),
      title: S.slAsk(formatPounds(widget.due), widget.name),
      subtitle: S.slAskText,
      width: 560,
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          SignButton(
            key: const ValueKey('sal-confirm-yes'),
            label: S.slPay,
            icon: Icons.print,
            kind: SignKind.main,
            onPressed: _yes,
          ),
          SignButton(
            key: const ValueKey('sal-confirm-no'),
            label: S.back,
            kind: SignKind.outline,
            onPressed: () {
              if (_done) return;
              _done = true;
              Navigator.of(context).pop(false);
            },
          ),
        ],
      ),
    );
  }
}

/// The new-advance box: who and how much. Saves one advance for today.
class AdvanceDialog extends ConsumerStatefulWidget {
  const AdvanceDialog({super.key, required this.staff});

  final List<StaffData> staff;

  @override
  ConsumerState<AdvanceDialog> createState() => _AdvanceDialogState();
}

class _AdvanceDialogState extends ConsumerState<AdvanceDialog> {
  final _amount = TextEditingController();
  late String _who = widget.staff.first.id;

  /// Set before the first await of a save.
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final amount = parsePounds(_amount.text);
    if (amount == null || amount <= 0) {
      setState(() => _error = S.adNeedAmount);
      return;
    }
    final money = ref.read(moneyRepoProvider);
    final who = _who;
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!await askMoney(context, S.actionAdvance) || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      await money.addAdvance(who, amount);
      if (!mounted) return;
      showToast(context, S.adSaved);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.adFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('adv-dialog'),
        title: S.adNew,
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SignSelect<String>(
              key: const ValueKey('adv-person'),
              label: S.adWho,
              value: _who,
              items: [for (final s in widget.staff) (s.id, s.name)],
              onChanged: _busy ? null : (v) => setState(() => _who = v),
            ),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('adv-amount'),
              label: S.adAmount,
              controller: _amount,
              autofocus: true,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _confirm(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ErrorBanner(_error!, key: const ValueKey('adv-error')),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SignButton(
                  key: const ValueKey('adv-confirm'),
                  label: S.save,
                  icon: Icons.check,
                  kind: SignKind.main,
                  onPressed: _confirm,
                ),
                SignButton(
                  key: const ValueKey('adv-cancel'),
                  label: S.back,
                  kind: SignKind.outline,
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
