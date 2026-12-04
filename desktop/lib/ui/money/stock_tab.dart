import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/catalog_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../db/tables.dart' show newRowId;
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

/// الحسابات, المخزن: the products with what is in stock, the least wanted,
/// buying and selling prices and the stock value. A product at or below its
/// least count shows "محتاج تشتري". "زوّد أو عدّل" adds stock (written as an
/// expense) or changes the product; "منتج جديد" adds one.
class StockTab extends ConsumerStatefulWidget {
  const StockTab({super.key});

  @override
  ConsumerState<StockTab> createState() => _StockTabState();
}

class _StockTabState extends ConsumerState<StockTab> {
  List<ProductStock> _rows = const [];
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
    final catalog = ref.read(catalogRepoProvider);
    try {
      // A plain read: a stream would leave a timer behind in tests.
      final all = await catalog.watchProducts().first;
      if (!mounted || token != _token) return;
      setState(() {
        _rows = [
          for (final p in all)
            if (p.product.active) p,
        ];
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _open({ProductStock? row}) async {
    if (_asking) return;
    _asking = true;
    try {
      final ok = await askAdmin(
        context,
        action: S.actionStock,
        scope: AdminScope.money,
      );
      if (!ok || !mounted) return;
      await showDialog<bool>(
        context: context,
        builder: (_) => ProductDialog(row: row),
      );
    } finally {
      _asking = false;
    }
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      key: const ValueKey('stock-tab'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 4, 28, 8),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: SignButton(
              key: const ValueKey('stock-new'),
              label: S.skNew,
              icon: Icons.add,
              kind: SignKind.main,
              onPressed: () => _open(),
            ),
          ),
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
    if (_rows.isEmpty) {
      return const Align(
        alignment: AlignmentDirectional.topStart,
        child: MoneyNote(S.skEmpty),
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
          padding: const EdgeInsets.fromLTRB(28, 4, 28, 4),
          child: Row(
            children: [
              head(S.skProduct, 4),
              head(S.skQty, 4),
              head(S.skMin, 2),
              head(S.skBuy, 2),
              head(S.skSell, 2),
              head(S.skValue, 3),
              const Expanded(flex: 3, child: SizedBox()),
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

  Widget _row(SignTheme t, ProductStock r) {
    final p = r.product;
    final low = r.qty <= p.minQty;
    Widget num(String text, int flex) => Expanded(
      flex: flex,
      child: Text(text, style: boldStyle(t.ink, 20)),
    );
    return Container(
      key: ValueKey('stock-row-${p.id}'),
      constraints: const BoxConstraints(minHeight: 66),
      decoration: BoxDecoration(
        color: low ? t.soft : null,
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: displayStyle(t.ink, 27),
            ),
          ),
          Expanded(
            flex: 4,
            child: Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${r.qty}',
                  key: ValueKey('stock-qty-${p.id}'),
                  style: boldStyle(t.ink, 24),
                ),
                if (low)
                  Container(
                    key: ValueKey('stock-low-${p.id}-badge'),
                    color: t.bd,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    child: Text(
                      S.skLow,
                      key: ValueKey('stock-low-${p.id}'),
                      style: boldStyle(t.bdt, 16),
                    ),
                  ),
              ],
            ),
          ),
          num('${p.minQty}', 2),
          num(formatPounds(p.buyPrice), 2),
          num(formatPounds(p.sellPrice), 2),
          num(pounds(r.qty * p.buyPrice), 3),
          Expanded(
            flex: 3,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SignButton(
                key: ValueKey('stock-edit-${p.id}'),
                label: S.skEdit,
                kind: SignKind.soft,
                onPressed: () => _open(row: r),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The new-product box ([row] null) or the add-stock-or-change box.
/// Adding a count writes the cost as an expense (CatalogRepo.addStock).
class ProductDialog extends ConsumerStatefulWidget {
  const ProductDialog({super.key, this.row});

  final ProductStock? row;

  @override
  ConsumerState<ProductDialog> createState() => _ProductDialogState();
}

class _ProductDialogState extends ConsumerState<ProductDialog> {
  final _name = TextEditingController();
  final _qty = TextEditingController();
  final _added = TextEditingController(text: '0');
  final _min = TextEditingController(text: '3');
  final _buy = TextEditingController();
  final _sell = TextEditingController();

  /// Set before the first await of a save.
  bool _busy = false;
  String? _error;

  bool get _editing => widget.row != null;

  /// One id for the whole box: a retry after a failed stock add saves the
  /// same product row, never a second one.
  late final String _id = widget.row?.product.id ?? newRowId();

  @override
  void initState() {
    super.initState();
    final p = widget.row?.product;
    if (p != null) {
      _min.text = '${p.minQty}';
      _buy.text = formatPounds(p.buyPrice);
      _sell.text = formatPounds(p.sellPrice);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _qty, _added, _min, _buy, _sell]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fail(String text) => setState(() {
    _busy = false;
    _error = text;
  });

  int? _count(TextEditingController c) {
    final v = int.tryParse(latinDigits(c.text.trim()));
    return v == null || v < 0 ? null : v;
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final existing = widget.row?.product;
    final name = existing?.name ?? _name.text.trim();
    if (!_editing && name.isEmpty) return _fail(S.skNeedName);
    final qty = _count(_editing ? _added : _qty);
    final min = _count(_min);
    final buy = parsePounds(_buy.text);
    final sell = parsePounds(_sell.text);
    if (qty == null || min == null || buy == null || sell == null) {
      return _fail(S.skBadNumbers);
    }
    final catalog = ref.read(catalogRepoProvider);
    final db = ref.read(dbProvider);
    final now = ref.read(clockProvider).nowUtc();
    final id = _id;
    final product = Product(
      id: id,
      tenantId: existing?.tenantId ?? db.tenantId,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      name: name,
      minQty: min,
      buyPrice: buy,
      sellPrice: sell,
      active: true,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!await askMoney(context, S.actionStock) || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      await catalog.saveProduct(product);
      if (qty > 0) await catalog.addStock(id, qty);
      if (!mounted) return;
      showToast(context, S.skSaved);
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      _fail(S.skFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.row?.product;
    Widget gap() => const SizedBox(height: 12);
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('stock-dialog'),
        title: p?.name ?? S.skNew,
        subtitle: S.skInfo,
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_editing)
              Field(
                key: const ValueKey('stk-added'),
                label: S.skAdded,
                controller: _added,
                autofocus: true,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => _error = null),
              )
            else ...[
              Field(
                key: const ValueKey('stk-name'),
                label: S.skName,
                controller: _name,
                autofocus: true,
                enabled: !_busy,
                onChanged: (_) => setState(() => _error = null),
              ),
              gap(),
              Field(
                key: const ValueKey('stk-qty'),
                label: S.skCount,
                controller: _qty,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => _error = null),
              ),
            ],
            gap(),
            Field(
              key: const ValueKey('stk-min'),
              label: S.skMin,
              controller: _min,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => _error = null),
            ),
            gap(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Field(
                    key: const ValueKey('stk-buy'),
                    label: S.skBuyPrice,
                    controller: _buy,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Field(
                    key: const ValueKey('stk-sell'),
                    label: S.skSellPrice,
                    controller: _sell,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) => _confirm(),
                  ),
                ),
              ],
            ),
            if (_error != null) ...[
              gap(),
              ErrorBanner(_error!, key: const ValueKey('stk-error')),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SignButton(
                  key: const ValueKey('stk-confirm'),
                  label: S.save,
                  icon: Icons.check,
                  kind: SignKind.main,
                  onPressed: _confirm,
                ),
                SignButton(
                  key: const ValueKey('stk-cancel'),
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
