import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../db/app_db.dart';
import '../strings.dart';
import 'settings_repo.dart';

enum SaveServiceResult { ok, noName, needsPrice }

/// A product and what is in stock (the sum of its stock moves).
class ProductStock {
  const ProductStock(this.product, this.qty);
  final Product product;
  final int qty;
}

const _seededKey = 'servicesSeeded';

class CatalogRepo {
  CatalogRepo(this._db, this._clock);

  final AppDb _db;
  final Clock _clock;
  Future<void>? _seeding;

  /// Adds the default services once. Safe to call again and from several
  /// places: it does nothing when the settings key says it already ran.
  Future<void> seedDefaults() => _seeding ??= _seed().catchError((Object e) {
    _seeding = null;
    throw e;
  });

  Future<void> _seed() => _db.transaction(() async {
    if (await readSetting(_db, _seededKey) != null) return;
    for (var i = 0; i < S.defaultServices.length; i++) {
      await _db
          .into(_db.services)
          .insert(
            ServicesCompanion.insert(
              name: S.defaultServices[i],
              showInApp: const Value(false),
              showInBot: const Value(false),
              sort: Value(i + 1),
            ),
          );
    }
    await writeSetting(_db, _seededKey, '1');
  });

  Stream<List<Service>> watchServices({bool shownInApp = false}) {
    final q = _db.select(_db.services)
      ..orderBy([
        (s) => OrderingTerm.asc(s.sort),
        (s) => OrderingTerm.asc(s.createdAt),
      ]);
    if (shownInApp) q.where((s) => s.showInApp.equals(true));
    return Stream.fromFuture(seedDefaults()).asyncExpand((_) => q.watch());
  }

  /// Saves a new or changed service. A new one (an id not yet saved) goes
  /// last in the list.
  Future<SaveServiceResult> saveService(Service s) async {
    if (s.name.trim().isEmpty) return SaveServiceResult.noName;
    if (s.price == null && (s.showInApp || s.showInBot)) {
      return SaveServiceResult.needsPrice;
    }
    await seedDefaults();
    await _db.transaction(() async {
      final name = s.name.trim();
      final exists = await (_db.select(
        _db.services,
      )..where((t) => t.id.equals(s.id))).getSingleOrNull();
      if (exists == null) {
        final top = await (_db.selectOnly(
          _db.services,
        )..addColumns([_db.services.sort.max()])).getSingle();
        final last = top.read(_db.services.sort.max()) ?? 0;
        await _db
            .into(_db.services)
            .insert(
              ServicesCompanion.insert(
                id: Value(s.id),
                name: name,
                price: Value(s.price),
                showInApp: Value(s.showInApp),
                showInBot: Value(s.showInBot),
                sort: Value(s.sort > last ? s.sort : last + 1),
              ),
            );
      } else {
        await (_db.update(_db.services)..where((t) => t.id.equals(s.id))).write(
          ServicesCompanion(
            name: Value(name),
            price: Value(s.price),
            showInApp: Value(s.showInApp),
            showInBot: Value(s.showInBot),
            sort: Value(s.sort),
          ),
        );
      }
    });
    return SaveServiceResult.ok;
  }

  Stream<List<ProductStock>> watchProducts() {
    final p = _db.products;
    final m = _db.stockMoves;
    final qty = m.qty.sum();
    final q =
        (_db.select(p).join([leftOuterJoin(m, m.productId.equalsExp(p.id))]))
          ..addColumns([qty])
          ..groupBy([p.id])
          ..orderBy([OrderingTerm.asc(p.name)]);
    return q.watch().map(
      (rows) => [
        for (final r in rows) ProductStock(r.readTable(p), r.read(qty) ?? 0),
      ],
    );
  }

  Future<void> saveProduct(Product x) async {
    final companion = ProductsCompanion(
      name: Value(x.name),
      minQty: Value(x.minQty),
      buyPrice: Value(x.buyPrice),
      sellPrice: Value(x.sellPrice),
      active: Value(x.active),
    );
    await _db.transaction(() async {
      final changed = await (_db.update(
        _db.products,
      )..where((t) => t.id.equals(x.id))).write(companion);
      if (changed == 0) {
        await _db
            .into(_db.products)
            .insert(
              ProductsCompanion.insert(
                id: Value(x.id),
                name: x.name,
                minQty: Value(x.minQty),
                buyPrice: x.buyPrice,
                sellPrice: x.sellPrice,
                active: Value(x.active),
              ),
            );
      }
    });
  }

  /// Puts [qty] more in stock and records what it cost as an expense, or
  /// neither.
  Future<void> addStock(String productId, int qty) async {
    if (qty <= 0) throw ArgumentError.value(qty, 'qty', 'must be positive');
    final date = await workDayNow(_db, _clock);
    await _db.transaction(() async {
      final p = await (_db.select(
        _db.products,
      )..where((t) => t.id.equals(productId))).getSingle();
      await _db
          .into(_db.stockMoves)
          .insert(
            StockMovesCompanion.insert(
              productId: productId,
              qty: qty,
              reason: 'purchase',
              date: date,
            ),
          );
      await _db
          .into(_db.expenses)
          .insert(
            ExpensesCompanion.insert(
              date: date,
              name: p.name,
              amount: qty * p.buyPrice,
            ),
          );
    });
  }
}
