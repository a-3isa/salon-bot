import 'package:flutter/material.dart';

import '../../strings.dart';
import '../theme.dart';
import '../widgets/sign_button.dart';
import 'expenses_tab.dart';
import 'money_widgets.dart';
import 'salaries_tab.dart';
import 'stock_tab.dart';
import 'today_tab.dart';

enum _MoneyTab { today, exp, sal, stock }

/// The الحسابات tab body: the heading, four small tabs (اليوم, المصاريف,
/// المرتبات, المخزن) and the open one. The shell asks the money password
/// before this screen opens; every money action asks again when the scope
/// has closed (see `askAdmin` with the money scope).
class MoneyScreen extends StatefulWidget {
  const MoneyScreen({super.key});

  @override
  State<MoneyScreen> createState() => _MoneyScreenState();
}

class _MoneyScreenState extends State<MoneyScreen> {
  _MoneyTab _tab = _MoneyTab.today;

  String _label(_MoneyTab t) => switch (t) {
    _MoneyTab.today => S.mnToday,
    _MoneyTab.exp => S.mnExpenses,
    _MoneyTab.sal => S.mnSalaries,
    _MoneyTab.stock => S.mnStock,
  };

  Widget _body() => switch (_tab) {
    _MoneyTab.today => const TodayTab(key: ValueKey('tab-today')),
    _MoneyTab.exp => const ExpensesTab(key: ValueKey('tab-exp')),
    _MoneyTab.sal => const SalariesTab(key: ValueKey('tab-sal')),
    _MoneyTab.stock => const StockTab(key: ValueKey('tab-stock')),
  };

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      key: const ValueKey('money-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 16),
                child: Text(S.tabMoney, style: displayStyle(t.ink, 44)),
              ),
              for (final m in _MoneyTab.values)
                SignButton(
                  key: ValueKey('money-tab-${m.name}'),
                  label: _label(m),
                  kind: _tab == m ? SignKind.dark : SignKind.soft,
                  onPressed: () {
                    if (_tab != m) setState(() => _tab = m);
                  },
                ),
            ],
          ),
        ),
        Expanded(child: _body()),
      ],
    );
  }
}
