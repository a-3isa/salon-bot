import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/catalog_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../providers.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/sign_button.dart';

/// Lists the services shown in the app and returns the one picked, or null.
/// Hidden services are not offered (a booking that already holds one gets it
/// without the picker).
Future<Service?> pickService(BuildContext context) => showDialog<Service>(
  context: context,
  builder: (_) => const _Picker<Service>(products: false),
);

/// Lists the active products with what is left in stock after [inCart] (units
/// already in the cart by product id). A product with nothing left cannot be
/// picked. Returns the product picked, or null.
Future<Product?> pickProduct(
  BuildContext context, {
  required Map<String, int> inCart,
}) => showDialog<Product>(
  context: context,
  builder: (_) => _Picker<Product>(products: true, inCart: inCart),
);

class _Picker<T> extends ConsumerStatefulWidget {
  const _Picker({required this.products, this.inCart = const {}});

  final bool products;
  final Map<String, int> inCart;

  @override
  ConsumerState<_Picker<T>> createState() => _PickerState<T>();
}

class _PickerState<T> extends ConsumerState<_Picker<T>> {
  List<Service> _services = const [];
  List<ProductStock> _products = const [];
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final catalog = ref.read(catalogRepoProvider);
    try {
      if (widget.products) {
        final all = await catalog.watchProducts().first;
        _products = [
          for (final p in all)
            if (p.product.active) p,
        ];
      } else {
        _services = await catalog.watchServices(shownInApp: true).first;
      }
      if (!mounted) return;
      setState(() => _loaded = true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final buttons = <Widget>[];
    if (widget.products) {
      for (final p in _products) {
        final left = p.qty - (widget.inCart[p.product.id] ?? 0);
        buttons.add(
          SignButton(
            key: ValueKey('pick-${p.product.id}'),
            label:
                '${p.product.name} ${formatPounds(p.product.sellPrice)} '
                '($left)',
            kind: SignKind.soft,
            onPressed: left > 0
                ? () => Navigator.of(context).pop(p.product)
                : null,
          ),
        );
      }
    } else {
      for (final s in _services) {
        final price = s.price;
        buttons.add(
          SignButton(
            key: ValueKey('pick-${s.id}'),
            label: price == null ? s.name : '${s.name} ${formatPounds(price)}',
            kind: SignKind.soft,
            // A service with no price cannot be sold.
            onPressed: price == null
                ? null
                : () => Navigator.of(context).pop(s),
          ),
        );
      }
    }
    return DialogFrame(
      key: const ValueKey('picker-dialog'),
      title: widget.products ? S.payPickProduct : S.payPickService,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_failed)
            const Text(S.payLoadFailed)
          else if (_loaded && buttons.isEmpty)
            Text(widget.products ? S.payNoProducts : S.payNoServices)
          else
            Wrap(spacing: 10, runSpacing: 10, children: buttons),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SignButton(
              label: S.back,
              kind: SignKind.outline,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}
