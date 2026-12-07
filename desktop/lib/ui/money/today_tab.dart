import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/money_repo.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import 'close_day_dialog.dart';
import 'money_widgets.dart';

class _BarberLine {
  const _BarberLine(this.id, this.name, this.count, this.income, this.share);

  final String id, name;
  final int count, income, share;
}

class _Data {
  const _Data(this.day, this.drawer, this.barbers, this.lastClose);

  final DaySummary day;
  final CashDrawer drawer;
  final List<_BarberLine> barbers;
  final DayClose? lastClose;
}

/// الحسابات, اليوم: the day's income by payment method, expenses, each
/// barber's numbers and the cash drawer with the close-the-day button. All
/// numbers come from [MoneyRepo.day] and [MoneyRepo.drawer], read once and
/// read again after closing.
class TodayTab extends ConsumerStatefulWidget {
  const TodayTab({super.key});

  @override
  ConsumerState<TodayTab> createState() => _TodayTabState();
}

class _TodayTabState extends ConsumerState<TodayTab> {
  _Data? _data;
  bool _failed = false;
  int _token = 0;

  /// The password question or the close box is open (a second press does
  /// nothing).
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final token = ++_token;
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final money = ref.read(moneyRepoProvider);
    try {
      final date = await workDayNow(db, clock);
      final day = await money.day(date);
      final drawer = await money.drawer(date);
      final staff = await db.select(db.staff).get();
      final names = {for (final s in staff) s.id: s.name};
      final byId = {for (final b in day.barbers) b.staffId: b};
      final ids = <String>{
        for (final s in staff)
          if (s.kind == 'barber' && s.active) s.id,
        ...byId.keys,
      }.toList()..sort((a, b) => (names[a] ?? '').compareTo(names[b] ?? ''));
      final closes =
          await (db.select(db.dayCloses)
                ..where((c) => c.date.equals(date))
                ..orderBy([(c) => OrderingTerm.desc(c.at)])
                ..limit(1))
              .get();
      if (!mounted || token != _token) return;
      setState(() {
        _data = _Data(day, drawer, [
          for (final id in ids)
            _BarberLine(
              id,
              names[id] ?? '',
              byId[id]?.count ?? 0,
              byId[id]?.income ?? 0,
              byId[id]?.share ?? 0,
            ),
        ], closes.isEmpty ? null : closes.single);
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    try {
      final ok = await askAdmin(
        context,
        action: S.actionCloseDay,
        scope: AdminScope.money,
      );
      if (!ok || !mounted) return;
      await showCloseDayDialog(context);
    } finally {
      _closing = false;
    }
    // Whatever way the box closed, the numbers are read again.
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) {
      return Center(
        child: _failed ? const MoneyNote(S.mnLoadFailed) : const SizedBox(),
      );
    }
    final t = context.sign;
    final left = _incomeCard(t, d);
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < d.barbers.length; i++)
          _barberBlock(t, d.barbers[i], i),
        _drawerCard(t, d),
      ],
    );
    return SingleChildScrollView(
      key: const ValueKey('today-tab'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 900) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [left, const SizedBox(height: 16), right],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: left),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: right),
            ],
          );
        },
      ),
    );
  }

  Widget _incomeCard(SignTheme t, _Data d) {
    final day = d.day;
    String label(String m) => methodLabel(m);
    return Container(
      color: t.pa,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(S.tdIncome, style: boldStyle(t.ink, 22)),
          const SizedBox(height: 4),
          Text(
            pounds(day.income),
            key: const ValueKey('today-income'),
            style: displayStyle(t.ink, 64),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 30,
            runSpacing: 4,
            children: [
              for (final m in const ['cash', 'card', 'instapay', 'wallet'])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label(m), style: boldStyle(t.ink, 20)),
                    const SizedBox(width: 8),
                    Text(
                      pounds(day.incomeByMethod[m] ?? 0),
                      key: ValueKey('today-method-$m'),
                      style: displayStyle(t.tag, 28),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.ln, width: 3)),
            ),
            padding: const EdgeInsets.only(top: 10),
            child: KvRow(
              S.tdExpenses,
              pounds(day.expenses),
              valueKey: 'today-expenses',
              bold: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _barberBlock(SignTheme t, _BarberLine b, int i) {
    final bg = i.isEven ? t.b1 : t.b2;
    return Container(
      color: bg,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  b.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(t.bt, 44),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                pounds(b.income),
                key: ValueKey('today-barber-${b.id}-income'),
                style: displayStyle(t.bt, 30),
              ),
            ],
          ),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.bt, width: 3)),
            ),
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              children: [
                KvRow(
                  S.tdCuts,
                  '${b.count}',
                  valueKey: 'today-barber-${b.id}-count',
                  color: t.bt,
                ),
                KvRow(
                  S.tdShare,
                  pounds(b.share),
                  valueKey: 'today-barber-${b.id}-share',
                  color: t.bt,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _drawerCard(SignTheme t, _Data d) {
    final w = d.drawer;
    final last = d.lastClose;
    String lastText(DayClose c) => switch (c.difference) {
      0 => S.tdBalanced,
      final x when x > 0 => S.tdMore(formatPounds(x)),
      final x => S.tdLess(formatPounds(-x)),
    };
    return Container(
      color: t.soft,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(S.tdDrawer, style: displayStyle(t.ink, 32)),
          const SizedBox(height: 6),
          KvRow(S.tdOpening, pounds(w.opening), valueKey: 'drawer-opening'),
          KvRow(S.tdCash, pounds(w.cash), valueKey: 'drawer-cash'),
          KvRow(S.tdExpenses, pounds(-w.expenses), valueKey: 'drawer-expenses'),
          if (w.advances != 0)
            KvRow(
              S.tdAdvances,
              pounds(-w.advances),
              valueKey: 'drawer-advances',
            ),
          if (w.salaries != 0)
            KvRow(
              S.tdSalaries,
              pounds(-w.salaries),
              valueKey: 'drawer-salaries',
            ),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.ln, width: 3)),
            ),
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.only(top: 6),
            child: KvRow(
              S.tdExpected,
              pounds(w.expected),
              valueKey: 'drawer-expected',
              bold: true,
            ),
          ),
          if (last != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                key: const ValueKey('drawer-last-close'),
                children: [
                  Expanded(
                    child: Text(
                      S.tdLastClose(pounds(last.counted)),
                      style: boldStyle(t.ink),
                    ),
                  ),
                  Text(lastText(last), style: boldStyle(t.tag)),
                ],
              ),
            ),
          const SizedBox(height: 14),
          SignButton(
            key: const ValueKey('close-day-button'),
            label: last == null ? S.tdClose : S.tdCloseAgain,
            icon: Icons.lock,
            kind: SignKind.main,
            onPressed: _close,
          ),
        ],
      ),
    );
  }
}
