import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';
import 'money_widgets.dart';
import 'slips.dart';

/// الحسابات, المصاريف: the expenses newest first and this month's total.
/// A new expense or a change asks the money password (it is not asked again
/// while the money scope is open). "اصرف واطبع" saves the expense and prints
/// a small slip; a failed print keeps the expense.
class ExpensesTab extends ConsumerStatefulWidget {
  const ExpensesTab({super.key});

  @override
  ConsumerState<ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends ConsumerState<ExpensesTab> {
  List<Expense> _rows = const [];
  int _monthTotal = 0;
  bool _loaded = false;
  bool _failed = false;
  int _token = 0;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final token = ++_token;
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    try {
      final today = await workDayNow(db, clock);
      final rows =
          await (db.select(db.expenses)..orderBy([
                (e) => OrderingTerm.desc(e.date),
                (e) => OrderingTerm.desc(e.createdAt),
              ]))
              .get();
      final month = today.substring(0, 7);
      var total = 0;
      for (final e in rows) {
        if (e.date.startsWith(month)) total += e.amount;
      }
      if (!mounted || token != _token) return;
      setState(() {
        _rows = rows;
        _monthTotal = total;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _open(String action, {Expense? expense}) async {
    if (_asking) return;
    _asking = true;
    try {
      final ok = await askAdmin(
        context,
        action: action,
        scope: AdminScope.money,
      );
      if (!ok || !mounted) return;
      await showDialog<bool>(
        context: context,
        builder: (_) => ExpenseDialog(expense: expense),
      );
    } finally {
      _asking = false;
    }
    // Whatever way the box closed, the list is read again.
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      key: const ValueKey('expenses-tab'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: t.b1,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 14,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(S.exMonthTotal, style: boldStyle(t.bt, 22)),
                    Text(
                      pounds(_monthTotal),
                      key: const ValueKey('exp-month-total'),
                      style: displayStyle(t.bt, 40),
                    ),
                  ],
                ),
              ),
              SignButton(
                key: const ValueKey('exp-new'),
                label: S.exNew,
                icon: Icons.add,
                kind: SignKind.main,
                onPressed: () => _open(S.actionExpense),
              ),
            ],
          ),
        ),
        Expanded(child: _list(t)),
      ],
    );
  }

  Widget _list(SignTheme t) {
    if (!_loaded) {
      return Center(
        child: _failed ? const MoneyNote(S.mnLoadFailed) : const SizedBox(),
      );
    }
    if (_rows.isEmpty) {
      return const Align(
        alignment: AlignmentDirectional.topStart,
        child: MoneyNote(S.exEmpty),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 10, 28, 4),
          child: Row(
            children: [
              SizedBox(
                width: 130,
                child: Text(S.exDate, style: boldStyle(t.tag, 17)),
              ),
              Expanded(child: Text(S.exName, style: boldStyle(t.tag, 17))),
              SizedBox(
                width: 150,
                child: Text(S.exAmount, style: boldStyle(t.tag, 17)),
              ),
              const SizedBox(width: 130),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
            itemCount: _rows.length,
            itemBuilder: (context, i) => _row(t, _rows[i]),
          ),
        ),
      ],
    );
  }

  Widget _row(SignTheme t, Expense e) {
    final note = e.note;
    return Container(
      key: ValueKey('exp-row-${e.id}'),
      constraints: const BoxConstraints(minHeight: 62),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: Text(shortDate(e.date), style: boldStyle(t.ink)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(t.ink, 26),
                ),
                if (note != null && note.isNotEmpty)
                  Text(
                    note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, color: t.ink),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 150,
            child: Text(
              pounds(e.amount),
              key: ValueKey('exp-amount-${e.id}'),
              style: boldStyle(t.ink, 22),
            ),
          ),
          SizedBox(
            width: 130,
            child: SignButton(
              key: ValueKey('exp-edit-${e.id}'),
              label: S.ctEdit,
              icon: Icons.edit,
              kind: SignKind.soft,
              onPressed: () => _open(S.actionExpenseEdit, expense: e),
            ),
          ),
        ],
      ),
    );
  }
}

/// The new-expense box ([expense] null) or the change box of one expense.
/// The new one saves and prints; a change only saves.
class ExpenseDialog extends ConsumerStatefulWidget {
  const ExpenseDialog({super.key, this.expense});

  final Expense? expense;

  @override
  ConsumerState<ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends ConsumerState<ExpenseDialog> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  /// Set before the first await of a save.
  bool _busy = false;
  String? _error;

  bool get _editing => widget.expense != null;

  @override
  void initState() {
    super.initState();
    final e = widget.expense;
    if (e != null) {
      _name.text = e.name;
      _amount.text = formatPounds(e.amount);
      _note.text = e.note ?? '';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _fail(String text) => setState(() {
    _busy = false;
    _error = text;
  });

  Future<void> _confirm() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty) return _fail(S.exNeedName);
    final amount = parsePounds(_amount.text);
    if (amount == null || amount <= 0) return _fail(S.exNeedAmount);
    final note = _note.text.trim().isEmpty ? null : _note.text.trim();
    // Everything from `ref` is taken now: the box is held open while saving
    // and printing, but nothing is read after an await.
    final money = ref.read(moneyRepoProvider);
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final printer = ref.read(receiptPrinterProvider);
    final render = ref.read(slipRendererProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    final existing = widget.expense;
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!await askMoney(
          context,
          existing != null ? S.actionExpenseEdit : S.actionExpense,
        ) ||
        !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      if (existing != null) {
        final ok = await money.editExpense(
          existing.id,
          name: name,
          amount: amount,
          note: note,
        );
        if (!mounted) return;
        if (!ok) return _fail(S.exClosed);
        showToast(context, S.ceSaved);
        Navigator.of(context).pop(true);
        return;
      }
      final date = await workDayNow(db, clock);
      final ok = await money.addExpense(
        name: name,
        amount: amount,
        note: note,
        date: date,
      );
      if (!ok) {
        if (!mounted) return;
        return _fail(S.exAddClosed);
      }
      // The expense is saved. A failed print never undoes it.
      var printed = false;
      try {
        final settings = await settingsFuture;
        printed = await printSlip(
          slip: expenseSlip(
            salon: settings,
            date: date,
            name: name,
            amount: amount,
            note: note,
          ),
          printer: printer,
          printerName: settings.printer,
          render: render,
        );
      } catch (_) {
        printed = false;
      }
      if (!mounted) return;
      showToast(context, printed ? S.printOk : S.exPrintFailed);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      _fail(S.exFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('exp-dialog'),
        title: _editing ? S.exEdit : S.exNew,
        subtitle: S.exInfo,
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(
              key: const ValueKey('exp-name'),
              label: S.exName,
              controller: _name,
              autofocus: true,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('exp-amount'),
              label: S.exAmount,
              controller: _amount,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _confirm(),
            ),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('exp-note'),
              label: S.exNote,
              controller: _note,
              enabled: !_busy,
              onSubmitted: (_) => _confirm(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ErrorBanner(_error!, key: const ValueKey('exp-error')),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SignButton(
                  key: const ValueKey('exp-confirm'),
                  label: _editing ? S.save : S.exPay,
                  icon: _editing ? Icons.check : Icons.print,
                  kind: SignKind.main,
                  onPressed: _confirm,
                ),
                SignButton(
                  key: const ValueKey('exp-cancel'),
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
