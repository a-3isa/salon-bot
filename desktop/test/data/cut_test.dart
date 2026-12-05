import 'dart:convert';

import 'package:drift/drift.dart'
    show OrderingTerm, CustomExpression, BooleanExpressionOperators;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/cut_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;

import '../db/helpers.dart';

void main() {
  late AppDb db;
  late FakeClock clock;
  late StaffRepo staff;
  late SaleRepo sales;
  late CutRepo repo;
  late String barber;
  late String barber2;
  late String cutService;
  late String shaveService;
  late String product;

  Future<String> addBarber(PayRule rule, String name) => staff.add(
    kind: 'barber',
    name: name,
    role: 'barber',
    workHours: '9-5',
    weeklyOff: 5,
    rule: rule,
  );

  Future<String> addService(String name) async =>
      (await db
              .into(db.services)
              .insertReturning(ServicesCompanion.insert(name: name)))
          .id;

  CartItem service(String id, int price, {String? by}) => CartItem(
    kind: 'service',
    refId: id,
    name: 'svc',
    price: price,
    staffId: by ?? barber,
  );

  var seq = 0;
  Future<PaidSale> pay(
    List<CartItem> items, {
    int discount = 0,
    String method = 'cash',
    String name = 'Ali',
    int? given,
  }) {
    final total = items.fold<int>(0, (a, i) => a + i.price) - discount;
    return sales.pay(
      requestId: 'req-${seq++}',
      customerName: name,
      items: items,
      discount: discount,
      method: method,
      given: given ?? total,
    );
  }

  /// The cut of this sale with the given price (several cuts of a sale
  /// share a time, so the price picks one).
  Future<String> cutIdOf(PaidSale p, {int? price}) async {
    final rows = await (db.select(
      db.cuts,
    )..where((c) => c.saleId.equals(p.saleId))).get();
    return (price == null
            ? rows.first
            : rows.firstWhere((c) => c.price == price))
        .id;
  }

  /// An edit that changes nothing, with the given fields replaced.
  CutEdit ed({
    String customerName = 'Ali',
    String? staffId,
    String? serviceId,
    String date = '2026-05-10',
    String method = 'cash',
    int price = 15000,
    int minuteOfDay = 840,
  }) => CutEdit(
    customerName: customerName,
    staffId: staffId ?? barber,
    serviceId: serviceId ?? cutService,
    date: date,
    method: method,
    price: price,
    minuteOfDay: minuteOfDay,
  );

  Future<Edited> ok(Future<EditResult> r) async {
    final res = await r;
    expect(res, isA<Edited>(), reason: res is NotEdited ? res.message : null);
    return res as Edited;
  }

  Future<List<CutRow>> list([
    CutFilter? f,
    CutSort s = CutSort.date,
    bool asc = true,
  ]) => repo.watch(f ?? const CutFilter(), s, ascending: asc).first;

  Future<List<Payment>> payments(String saleId) =>
      (db.select(db.payments)
            ..where((p) => p.saleId.equals(saleId))
            ..orderBy([
              (p) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
          .get();

  Future<Sale> saleOf(String id) =>
      (db.select(db.sales)..where((s) => s.id.equals(id))).getSingle();

  Future<List<String>> snapshot() async => [
    for (final t in [
      'sales',
      'saleItems',
      'cuts',
      'payments',
      'stockMoves',
      'receipts',
      'cutHistory',
    ])
      '$t=${await rowCount(db, t)}',
    for (final c in await db.select(db.cuts).get())
      '${c.id}:${c.price}:${c.share}:${c.status}:${c.edited}',
    for (final s in await db.select(db.sales).get()) '${s.id}:${s.total}',
  ];

  setUp(() async {
    db = AppDb.memory();
    clock = FakeClock(DateTime(2026, 5, 10, 14));
    staff = StaffRepo(db, clock);
    sales = SaleRepo(db, clock, staff);
    repo = CutRepo(db, clock, staff);
    barber = await addBarber(PercentRule(40), 'Barber A');
    barber2 = await addBarber(PercentRule(50), 'Barber B');
    cutService = await addService('cut');
    shaveService = await addService('shave');
    product =
        (await db
                .into(db.products)
                .insertReturning(
                  ProductsCompanion.insert(
                    name: 'shampoo',
                    buyPrice: 5000,
                    sellPrice: 8000,
                  ),
                ))
            .id;
  });

  tearDown(() => db.close());

  test('filters combine; search finds by customer or receipt number; '
      'totals follow the filters and skip cancelled cuts', () async {
    final a = await pay([service(cutService, 15000)], name: 'Ali');
    clock.now = DateTime(2026, 5, 11, 15);
    final b = await pay(
      [service(shaveService, 8000, by: barber2)],
      name: 'Omar',
      method: 'card',
    );
    clock.now = DateTime(2026, 5, 12, 16);
    final c = await pay(
      [service(cutService, 12000)],
      name: 'Sara',
      method: 'instapay',
    );

    expect((await list()).length, 3);
    expect((await list(CutFilter(staffId: barber))).length, 2);
    expect(
      (await list(CutFilter(staffId: barber, serviceId: cutService))).length,
      2,
    );
    expect(
      (await list(CutFilter(staffId: barber2, serviceId: cutService))),
      isEmpty,
    );
    expect(
      (await list(
        CutFilter(fromDate: '2026-05-11', toDate: '2026-05-11'),
      )).single.customerName,
      'Omar',
    );
    expect((await list(CutFilter(method: 'card'))).single.customerName, 'Omar');
    expect(
      (await list(
        CutFilter(minPrice: 10000, maxPrice: 14000),
      )).single.customerName,
      'Sara',
    );
    expect((await list(CutFilter(minPrice: 8000, maxPrice: 12000))).length, 2);
    expect((await list(CutFilter(search: 'oma'))).single.customerName, 'Omar');
    expect(
      (await list(CutFilter(search: b.receiptNumber))).single.customerName,
      'Omar',
    );
    expect(
      (await list(
        CutFilter(staffId: barber, method: 'cash', search: 'ali'),
      )).single.customerName,
      'Ali',
    );
    expect(await list(CutFilter(staffId: barber2, method: 'cash')), isEmpty);

    var t = await repo.totals(const CutFilter());
    expect(
      [t.count, t.income, t.shares, t.salon],
      [3, 35000, 6000 + 4000 + 4800, 35000 - 14800],
    );
    t = await repo.totals(CutFilter(staffId: barber));
    expect([t.count, t.income, t.shares, t.salon], [2, 27000, 10800, 16200]);

    await ok(repo.cancel(await cutIdOf(c), reason: 'wrong one'));
    t = await repo.totals(const CutFilter());
    expect([t.count, t.income, t.shares], [2, 23000, 10000]);
    // The cancelled cut stays listed, and a status filter finds it.
    expect((await list()).length, 3);
    final cancelled = await list(CutFilter(status: 'cancelled'));
    expect(cancelled.single.customerName, 'Sara');
    expect(
      (await repo.totals(CutFilter(status: 'cancelled'))).count,
      0,
      reason: 'totals never count a cancelled cut',
    );
    expect(a.saleId, isNotEmpty);
  });

  test('each CutSort works in both directions', () async {
    await writeSetting(db, 'receiptCounter', '9998');
    // Three cuts that differ in every sortable field.
    await pay([service(cutService, 20000)], name: 'Carol');
    clock.now = DateTime(2026, 5, 11, 9, 30);
    await pay(
      [service(shaveService, 8000, by: barber2)],
      name: 'Adam',
      method: 'wallet',
    );
    clock.now = DateTime(2026, 5, 12, 18, 45);
    await pay(
      [service(cutService, 12000, by: barber2)],
      name: 'Bella',
      method: 'card',
    );

    final all = await list();
    expect(all.map((r) => r.receiptNumber), ['9999', '10000', '10001']);

    Object? Function(CutRow) key(CutSort s) => switch (s) {
      CutSort.date => (r) => r.date,
      CutSort.time => (r) => r.at.toLocal().hour * 60 + r.at.toLocal().minute,
      CutSort.customer => (r) => r.customerName,
      CutSort.barber => (r) => r.staffName,
      CutSort.service => (r) => r.serviceName,
      CutSort.price => (r) => r.price,
      CutSort.share => (r) => r.share,
      CutSort.method => (r) => r.method,
      CutSort.receipt => (r) => int.parse(r.receiptNumber),
    };

    for (final s in CutSort.values) {
      final up = await list(null, s, true);
      final down = await list(null, s, false);
      expect(up.length, 3, reason: '$s');
      expect(
        down.map((r) => r.id).toList(),
        up.map((r) => r.id).toList().reversed.toList(),
        reason: '$s both directions',
      );
      final keys = up.map(key(s)).toList();
      final sorted = [...keys]..sort((x, y) => (x as Comparable).compareTo(y));
      expect(keys, sorted, reason: '$s ascending');
    }
    // Numeric: 9999 comes before 10000 (text order would not).
    final byReceipt = await list(null, CutSort.receipt, true);
    expect(byReceipt.map((r) => r.receiptNumber), ['9999', '10000', '10001']);
  });

  test('price 15000 to 20000 settled: share follows the copied rule, one '
      'payment of +5000 dated today, history holds old and new', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    // The barber's rule changes later: the cut keeps its own copy.
    clock.now = DateTime(2026, 5, 12, 10);
    await staff.setPayRule(barber, PercentRule(10));

    final res = await ok(
      repo.edit(
        id,
        ed(price: 20000),
        reason: 'wrong price',
        settled: true,
        newReceipt: false,
      ),
    );
    expect(res.newReceiptNumber, isNull);

    final cut = await (db.select(
      db.cuts,
    )..where((c) => c.id.equals(id))).getSingle();
    expect(cut.price, 20000);
    expect(cut.share, 8000); // 40 percent of 20000, not 10 percent
    expect(PayRule.fromJson(cut.ruleJson), PercentRule(40));
    expect(cut.edited, isTrue);
    expect(cut.date, '2026-05-10');

    final pays = await payments(paid.saleId);
    expect(pays.length, 2);
    expect(pays[0].amount, 15000);
    expect(pays[0].date, '2026-05-10');
    expect(pays[1].amount, 5000);
    expect(pays[1].date, '2026-05-12');
    expect(pays[1].method, 'cash');
    expect((await saleOf(paid.saleId)).total, 20000);
    final item = await db.select(db.saleItems).getSingle();
    expect(item.price, 20000);

    final hist = await repo.history(id);
    expect(hist.length, 1);
    expect(hist.single.reason, 'wrong price');
    final oldJson = jsonDecode(hist.single.oldJson) as Map;
    final newJson = jsonDecode(hist.single.newJson) as Map;
    expect([oldJson['price'], oldJson['share']], [15000, 6000]);
    expect([newJson['price'], newJson['share']], [20000, 8000]);
  });

  test('same edit not settled: no payment, receipt shows owed 5000', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    clock.now = DateTime(2026, 5, 12, 10);
    await ok(
      repo.edit(
        id,
        ed(price: 20000),
        reason: 'wrong price',
        settled: false,
        newReceipt: false,
      ),
    );
    expect((await payments(paid.saleId)).length, 1);
    expect((await saleOf(paid.saleId)).total, 20000);
    final r = await sales.receipt(paid.receiptId);
    expect(r.total, 20000);
    expect(r.owed, 5000);
    expect(r.change, 0);
    expect(r.lines.single.amount, 20000);
  });

  test('receipt after edits shows owed or change correctly', () async {
    // Original change is kept: 20000 handed over for 15000.
    final paid = await pay([service(cutService, 15000)], given: 20000);
    var r = await sales.receipt(paid.receiptId);
    expect([r.given, r.change, r.owed], [20000, 5000, 0]);
    final id = await cutIdOf(paid);

    clock.now = DateTime(2026, 5, 12, 10);
    // Settled increase: nothing owed after the extra payment.
    await ok(
      repo.edit(
        id,
        ed(price: 18000),
        reason: 'more work',
        settled: true,
        newReceipt: false,
      ),
    );
    r = await sales.receipt(paid.receiptId);
    expect([r.total, r.owed], [18000, 0]);
    expect([r.given, r.change], [18000, 0]);

    // Settled decrease: money went back, nothing owed.
    await ok(
      repo.edit(
        id,
        ed(price: 10000),
        reason: 'less work',
        settled: true,
        newReceipt: false,
      ),
    );
    r = await sales.receipt(paid.receiptId);
    expect([r.total, r.owed], [10000, 0]);
    expect(r.given - r.total, r.change);

    // Not settled decrease: the customer is owed money, shown as change.
    final second = await pay([service(cutService, 15000)]);
    await ok(
      repo.edit(
        await cutIdOf(second),
        ed(price: 9000),
        reason: 'less work',
        settled: false,
        newReceipt: false,
      ),
    );
    r = await sales.receipt(second.receiptId);
    expect([r.total, r.owed, r.change], [9000, 0, 6000]);
  });

  test("changing the barber uses the new barber's rule from today and "
      'stores it in the cut', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    clock.now = DateTime(2026, 5, 12, 10);
    await staff.setPayRule(barber2, PercentRule(70));

    await ok(
      repo.edit(
        id,
        ed(staffId: barber2),
        reason: 'wrong barber',
        settled: true,
        newReceipt: false,
      ),
    );
    final cut = await db.select(db.cuts).getSingle();
    expect(cut.staffId, barber2);
    expect(PayRule.fromJson(cut.ruleJson), PercentRule(70));
    expect(cut.share, 10500);
    expect((await db.select(db.saleItems).getSingle()).staffId, barber2);
    // No price change: no payment.
    expect((await payments(paid.saleId)).length, 1);
    final old = jsonDecode((await repo.history(id)).single.oldJson) as Map;
    expect(old['staffId'], barber);
  });

  test('changing cash to card adds minus amount cash and plus amount card '
      'dated today; old rows are unchanged', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    final before = await payments(paid.saleId);
    clock.now = DateTime(2026, 5, 12, 10);
    await ok(
      repo.edit(
        id,
        ed(method: 'card'),
        reason: 'paid by card',
        settled: true,
        newReceipt: false,
      ),
    );
    final after = await payments(paid.saleId);
    expect(after.length, 3);
    expect(after[0].id, before[0].id);
    expect(after[0].amount, 15000);
    expect(after[0].method, 'cash');
    expect(after[0].date, '2026-05-10');
    expect(
      [after[1].method, after[1].amount, after[1].date],
      ['cash', -15000, '2026-05-12'],
    );
    expect(
      [after[2].method, after[2].amount, after[2].date],
      ['card', 15000, '2026-05-12'],
    );
    expect((await list()).single.method, 'card');
    expect((await sales.receipt(paid.receiptId)).total, 15000);
  });

  test('method and price changed together settled: cash out, card in with '
      'the new amount', () async {
    final paid = await pay([service(cutService, 15000)]);
    clock.now = DateTime(2026, 5, 12, 10);
    await ok(
      repo.edit(
        await cutIdOf(paid),
        ed(method: 'card', price: 20000),
        reason: 'both',
        settled: true,
        newReceipt: false,
      ),
    );
    final p = await payments(paid.saleId);
    expect(p.map((x) => '${x.method}:${x.amount}').toList(), [
      'cash:15000',
      'cash:-15000',
      'card:20000',
    ]);
    expect(p.fold<int>(0, (a, x) => a + x.amount), 20000);
  });

  test('editing customer name, service, date and time', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    clock.now = DateTime(2026, 5, 12, 10);
    await ok(
      repo.edit(
        id,
        ed(
          customerName: 'Hany',
          serviceId: shaveService,
          date: '2026-05-09',
          minuteOfDay: 60, // 1 AM belongs to the next calendar day
        ),
        reason: 'fix details',
        settled: true,
        newReceipt: false,
      ),
    );
    final row = (await list()).single;
    expect(row.customerName, 'Hany');
    expect(row.serviceName, 'shave');
    expect(row.date, '2026-05-09');
    final local = row.at.toLocal();
    expect(
      [local.year, local.month, local.day, local.hour, local.minute],
      [2026, 5, 10, 1, 0],
    );
    final item = await db.select(db.saleItems).getSingle();
    expect(item.refId, shaveService);
    expect(item.name, 'shave');
    expect((await payments(paid.saleId)).length, 1);
  });

  test(
    'newReceipt gives a new number whose replaces is the old number',
    () async {
      final paid = await pay([service(cutService, 15000)]);
      final other = await pay([service(cutService, 9000)]);
      clock.now = DateTime(2026, 5, 12, 10);
      final res = await ok(
        repo.edit(
          await cutIdOf(paid),
          ed(price: 16000),
          reason: 'new price',
          settled: true,
          newReceipt: true,
        ),
      );
      expect(paid.receiptNumber, '0001');
      expect(other.receiptNumber, '0002');
      expect(res.newReceiptNumber, '0003');
      final rows = await (db.select(
        db.receipts,
      )..where((r) => r.saleId.equals(paid.saleId))).get();
      expect(rows.length, 2);
      final fresh = rows.firstWhere((r) => r.number == '0003');
      expect(fresh.replaces, '0001');
      expect(rows.firstWhere((r) => r.number == '0001').replaces, isNull);
      expect(res.newReceiptId, fresh.id);
      expect((await sales.receipt(fresh.id)).replaces, '0001');
      // A second edit with a new receipt replaces the latest one.
      final again = await ok(
        repo.edit(
          await cutIdOf(paid),
          ed(price: 17000),
          reason: 'again',
          settled: true,
          newReceipt: true,
        ),
      );
      expect(again.newReceiptNumber, '0004');
      expect(
        (await db.select(db.receipts).get())
            .firstWhere((r) => r.number == '0004')
            .replaces,
        '0003',
      );
      // The shared counter keeps going for the next sale.
      expect((await pay([service(cutService, 1000)])).receiptNumber, '0005');
      // Without newReceipt no row is added.
      final n = await rowCount(db, 'receipts');
      await ok(
        repo.edit(
          await cutIdOf(paid),
          ed(price: 18000),
          reason: 'quiet',
          settled: true,
          newReceipt: false,
        ),
      );
      expect(await rowCount(db, 'receipts'), n);
    },
  );

  test('preview returns what would change and writes nothing', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    final before = await snapshot();
    final p = await repo.preview(id, ed(price: 20000, staffId: barber2));
    expect(p.totalDiff, 5000);
    expect(p.shareDiff, 10000 - 6000);
    expect(p.changes.map((c) => c.field).toSet(), {'price', 'staffId'});
    final price = p.changes.firstWhere((c) => c.field == 'price');
    expect([price.oldValue, price.newValue], [15000, 20000]);
    expect(await snapshot(), before);
    // An edit that cannot be made previews as empty.
    final none = await repo.preview(id, ed());
    expect([none.changes, none.totalDiff, none.shareDiff], [isEmpty, 0, 0]);
  });

  test('cancel: status cancelled, refund payment dated today, sale total '
      'lower, row still listed', () async {
    final paid = await pay([
      service(cutService, 15000),
      service(shaveService, 8000),
    ]);
    final id = await cutIdOf(paid, price: 15000);
    clock.now = DateTime(2026, 5, 12, 10);
    await ok(repo.cancel(id, reason: 'customer left'));

    final cut = await (db.select(
      db.cuts,
    )..where((c) => c.id.equals(id))).getSingle();
    expect(cut.status, 'cancelled');
    expect(await rowCount(db, 'cuts'), 2);
    final pays = await payments(paid.saleId);
    expect(pays.length, 2);
    expect(
      [pays[1].amount, pays[1].date, pays[1].method],
      [-15000, '2026-05-12', 'cash'],
    );
    expect((await saleOf(paid.saleId)).total, 8000);
    expect((await list()).length, 2);
    expect((await list(CutFilter(status: 'cancelled'))).single.id, id);
    final hist = await repo.history(id);
    expect(jsonDecode(hist.single.newJson)['status'], 'cancelled');
    expect(jsonDecode(hist.single.oldJson)['status'], 'saved');
    expect((await sales.receipt(paid.receiptId)).lines.length, 1);
    // A cancelled cut is never edited or cancelled again.
    final again = await repo.cancel(id, reason: 'twice');
    expect(again, isA<NotEdited>());
    expect(await rowCount(db, 'payments'), 2);
  });

  test('cancelling a cut in a discounted sale splits the discount and '
      'refunds old total minus new total', () async {
    final paid = await pay([
      service(cutService, 10000),
      service(shaveService, 10000),
    ], discount: 5000);
    await ok(repo.cancel(await cutIdOf(paid), reason: 'one less'));
    // Half the discount goes with the cancelled line: the line left costs
    // 10000 - 2500, not 10000 - 5000. Total 15000 becomes 7500.
    expect((await saleOf(paid.saleId)).total, 7500);
    expect((await payments(paid.saleId)).last.amount, -7500);

    final big = await pay([
      service(cutService, 10000),
      service(shaveService, 10000),
    ], discount: 15000);
    expect((await saleOf(big.saleId)).total, 5000);
    await ok(repo.cancel(await cutIdOf(big), reason: 'one less'));
    // 15000 of discount, half of it stays with the line that is left.
    final s = await saleOf(big.saleId);
    expect(s.total, 2500);
    expect(s.discount, 15000, reason: 'the agreed discount is kept');
    expect((await payments(big.saleId)).last.amount, -2500);
    final net = (await payments(
      big.saleId,
    )).fold<int>(0, (a, p) => a + p.amount);
    expect(net, 2500);
  });

  test(
    'refunding a product returns 1 to stock, adds a refund payment dated '
    'today and lowers the sale total; a second refund of it is refused',
    () async {
      final paid = await pay([
        service(cutService, 15000),
        CartItem(kind: 'product', refId: product, name: 'shampoo', price: 8000),
      ]);
      final item = await (db.select(
        db.saleItems,
      )..where((i) => i.kind.equals('product'))).getSingle();
      clock.now = DateTime(2026, 5, 12, 10);
      await ok(repo.refundProduct(item.id, reason: 'bad bottle'));

      final moves =
          await (db.select(db.stockMoves)..orderBy([
                (m) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
              ]))
              .get();
      expect(moves.map((m) => m.qty).toList(), [-1, 1]);
      expect(moves.last.productId, product);
      expect(moves.last.date, '2026-05-12');
      final pays = await payments(paid.saleId);
      expect([pays.last.amount, pays.last.date], [-8000, '2026-05-12']);
      expect((await saleOf(paid.saleId)).total, 15000);

      final before = await snapshot();
      final again = await repo.refundProduct(item.id, reason: 'bad bottle');
      expect(again, isA<NotEdited>());
      expect(await snapshot(), before);
      expect(await rowCount(db, 'stockMoves'), 2);
      // Not a product, short reason and unknown ids are refused too.
      final svc = await (db.select(
        db.saleItems,
      )..where((i) => i.kind.equals('service'))).getSingle();
      expect(
        await repo.refundProduct(svc.id, reason: 'bad bottle'),
        isA<NotEdited>(),
      );
      expect(await repo.refundProduct(item.id, reason: 'x'), isA<NotEdited>());
      expect(
        await repo.refundProduct('nope', reason: 'bad bottle'),
        isA<NotEdited>(),
      );
    },
  );

  test('each NotEdited case changes nothing', () async {
    final paid = await pay([service(cutService, 15000)]);
    final id = await cutIdOf(paid);
    final before = await snapshot();

    Future<void> refused(Future<EditResult> r, String why) async {
      final res = await r;
      expect(res, isA<NotEdited>(), reason: why);
      expect((res as NotEdited).message, isNotEmpty);
      expect(await snapshot(), before, reason: why);
    }

    Future<EditResult> go(CutEdit e, {String reason = 'valid reason'}) =>
        repo.edit(id, e, reason: reason, settled: true, newReceipt: true);

    await refused(go(ed(price: 20000), reason: 'ab'), 'reason of 2 letters');
    await refused(go(ed(price: 20000), reason: '  a  '), 'reason with spaces');
    await refused(go(ed(price: 20000), reason: ''), 'no reason');
    await refused(go(ed()), 'no change at all');
    await refused(go(ed(price: -1)), 'negative price');
    await refused(go(ed(minuteOfDay: 1440)), 'time too big');
    await refused(go(ed(minuteOfDay: -1, price: 1)), 'time below 0');
    await refused(go(ed(method: 'cheque')), 'unknown method');
    await refused(go(ed(staffId: 'nobody')), 'unknown barber');
    await refused(go(ed(serviceId: 'nothing')), 'unknown service');
    await refused(go(ed(customerName: '   ')), 'empty customer');
    await refused(go(ed(date: '10/05/2026')), 'bad date');
    await refused(repo.cancel(id, reason: 'no'), 'cancel with short reason');
    await refused(
      repo.edit(
        'missing',
        ed(price: 1),
        reason: 'valid reason',
        settled: true,
        newReceipt: false,
      ),
      'unknown cut',
    );

    await ok(repo.cancel(id, reason: 'valid reason'));
    final after = await snapshot();
    final res = await go(ed(price: 20000));
    expect(res, isA<NotEdited>());
    expect(await snapshot(), after, reason: 'cancelled cut cannot be edited');
    expect(await rowCount(db, 'cutHistory'), 1);
  });

  test('watch emits again when data changes', () async {
    final paid = await pay([service(cutService, 15000)]);
    final seen = repo
        .watch(const CutFilter(), CutSort.date, ascending: false)
        .map((rows) => rows.map((r) => r.price).toList())
        .take(2)
        .toList();
    await pumpEventQueue();
    clock.now = DateTime(2026, 5, 12, 10);
    await ok(
      repo.edit(
        await cutIdOf(paid),
        ed(price: 17000),
        reason: 'new price',
        settled: true,
        newReceipt: false,
      ),
    );
    expect(await seen.timeout(const Duration(seconds: 5)), [
      [15000],
      [17000],
    ]);
  });

  group('fix round 1', () {
    Future<int> net(String saleId) async =>
        (await payments(saleId)).fold<int>(0, (a, p) => a + p.amount);

    test('unsettled raise then cancel refunds only what was paid', () async {
      final paid = await pay([service(cutService, 15000)]);
      final id = await cutIdOf(paid);
      await ok(
        repo.edit(
          id,
          ed(price: 20000),
          reason: 'raise',
          settled: false,
          newReceipt: false,
        ),
      );
      await ok(repo.cancel(id, reason: 'cancel it'));
      expect((await payments(paid.saleId)).last.amount, -15000);
      expect(await net(paid.saleId), 0);
      expect((await saleOf(paid.saleId)).total, 0);
      final r = await sales.receipt(paid.receiptId);
      expect([r.owed, r.change, r.given], [0, 0, 0]);
    });

    test('product refund never pays back money not received', () async {
      final paid = await pay([
        service(cutService, 10000),
        CartItem(kind: 'product', refId: product, name: 'shampoo', price: 5000),
      ]);
      final id = await cutIdOf(paid, price: 10000);
      await ok(
        repo.edit(
          id,
          ed(price: 20000),
          reason: 'raise',
          settled: false,
          newReceipt: false,
        ),
      );
      final item = await (db.select(
        db.saleItems,
      )..where((i) => i.kind.equals('product'))).getSingle();
      await ok(repo.refundProduct(item.id, reason: 'bad bottle'));
      // total 25000 -> 20000, paid 15000: nothing is paid back, 5000 still owed.
      expect(await net(paid.saleId), 15000);
      expect((await saleOf(paid.saleId)).total, 20000);
      expect((await sales.receipt(paid.receiptId)).owed, 5000);
      expect(
        (await db.select(db.stockMoves).get()).map((m) => m.qty).toList()
          ..sort(),
        [-1, 1],
      );
      final move = (await db.select(db.stockMoves).get()).firstWhere(
        (m) => m.qty == 1,
      );
      expect(move.reason, 'refund: bad bottle');
    });

    test(
      'settled drop after an unsettled debt pays back only what was paid',
      () async {
        final paid = await pay([service(cutService, 15000)]);
        final id = await cutIdOf(paid);
        await ok(
          repo.edit(
            id,
            ed(price: 20000),
            reason: 'raise',
            settled: false,
            newReceipt: false,
          ),
        );
        await ok(
          repo.edit(
            id,
            ed(price: 12000),
            reason: 'drop',
            settled: true,
            newReceipt: false,
          ),
        );
        expect((await payments(paid.saleId)).last.amount, -3000);
        expect(await net(paid.saleId), 12000);
        expect((await sales.receipt(paid.receiptId)).owed, 0);
      },
    );

    test(
      'settled raise after an unsettled raise pays the price difference',
      () async {
        final paid = await pay([service(cutService, 15000)]);
        final id = await cutIdOf(paid);
        await ok(
          repo.edit(
            id,
            ed(price: 20000),
            reason: 'raise',
            settled: false,
            newReceipt: false,
          ),
        );
        await ok(
          repo.edit(
            id,
            ed(price: 25000),
            reason: 'raise',
            settled: true,
            newReceipt: false,
          ),
        );
        expect(await net(paid.saleId), 20000);
        expect((await sales.receipt(paid.receiptId)).owed, 5000);
      },
    );

    test('an edit never lowers the agreed discount for good', () async {
      final paid = await pay([service(cutService, 10000)], discount: 3000);
      final id = await cutIdOf(paid);
      await ok(
        repo.edit(
          id,
          ed(price: 2000),
          reason: 'went down',
          settled: true,
          newReceipt: false,
        ),
      );
      var s = await saleOf(paid.saleId);
      expect([s.total, s.discount], [0, 3000]);
      expect((await sales.receipt(paid.receiptId)).discount, 2000);
      await ok(
        repo.edit(
          id,
          ed(price: 10000),
          reason: 'went up',
          settled: true,
          newReceipt: false,
        ),
      );
      s = await saleOf(paid.saleId);
      expect([s.total, s.discount], [7000, 3000]);
      expect(await net(paid.saleId), 7000);
    });

    test(
      'receipt math with given above total and later payment rows',
      () async {
        final a = await pay([service(cutService, 15000)], given: 20000);
        final ida = await cutIdOf(a);
        await ok(
          repo.edit(
            ida,
            ed(price: 10000),
            reason: 'drop',
            settled: false,
            newReceipt: false,
          ),
        );
        var r = await sales.receipt(a.receiptId);
        expect([r.given, r.change, r.owed], [15000, 5000, 0]);

        final b = await pay([service(cutService, 15000)], given: 20000);
        final idb = await cutIdOf(b);
        await ok(
          repo.edit(
            idb,
            ed(price: 20000, method: 'card'),
            reason: 'both',
            settled: false,
            newReceipt: false,
          ),
        );
        r = await sales.receipt(b.receiptId);
        expect([r.total, r.given, r.change, r.owed], [20000, 15000, 0, 5000]);
        expect(
          r.methodLabel,
          isNot(equals((await sales.receipt(a.receiptId)).methodLabel)),
        );

        await ok(repo.cancel(idb, reason: 'cancel it'));
        r = await sales.receipt(b.receiptId);
        expect([r.given, r.change, r.owed], [0, 0, 0]);
      },
    );

    test('unsettled edit with a method change moves the money paid', () async {
      final paid = await pay([service(cutService, 15000)]);
      await ok(
        repo.edit(
          await cutIdOf(paid),
          ed(method: 'card'),
          reason: 'card',
          settled: false,
          newReceipt: false,
        ),
      );
      final p = await payments(paid.saleId);
      expect(p.map((x) => '${x.method}:${x.amount}').toList(), [
        'cash:15000',
        'cash:-15000',
        'card:15000',
      ]);
      expect((await list()).single.method, 'card');
    });

    test('a refund at 00:30 belongs to the previous work day', () async {
      final paid = await pay([service(cutService, 15000)]);
      clock.now = DateTime(2026, 5, 12, 0, 30);
      await ok(repo.cancel(await cutIdOf(paid), reason: 'late night'));
      expect((await payments(paid.saleId)).last.date, '2026-05-11');
    });

    test('the same edit twice: the second is NotEdited', () async {
      final paid = await pay([service(cutService, 15000)]);
      final id = await cutIdOf(paid);
      await ok(
        repo.edit(
          id,
          ed(price: 20000),
          reason: 'once',
          settled: true,
          newReceipt: false,
        ),
      );
      final before = await snapshot();
      final again = await repo.edit(
        id,
        ed(price: 20000),
        reason: 'twice',
        settled: true,
        newReceipt: false,
      );
      expect(again, isA<NotEdited>());
      expect(await snapshot(), before);
    });

    test('digits search matches a receipt number exactly', () async {
      await writeSetting(db, 'receiptCounter', '9');
      for (var i = 0; i < 3; i++) {
        await pay([service(cutService, 1000)], name: 'Name$i');
      }
      Future<int> n(String q) async =>
          (await list(CutFilter(search: q))).length;
      expect(await n('1'), 0);
      expect(await n('10'), 1);
      expect(await n('0011'), 1);
      expect(await n('012'), 1);
      expect(await n('name'), 3);
    });

    test('list reads once what watch emits, and the edited filter splits '
        'untouched cuts from changed ones', () async {
      final a = await pay([service(cutService, 15000)], name: 'A');
      await pay([service(cutService, 15000)], name: 'B');
      await ok(
        repo.edit(
          await cutIdOf(a),
          ed(customerName: 'A', price: 16000),
          reason: 'fix',
          settled: true,
          newReceipt: false,
        ),
      );
      Future<List<String>> names(CutFilter f) async => [
        for (final r in await repo.list(f, CutSort.customer)) r.customerName,
      ];
      expect(await names(const CutFilter()), ['A', 'B']);
      expect(await names(const CutFilter(edited: true)), ['A']);
      expect(await names(const CutFilter(edited: false)), ['B']);
      expect(
        [
          for (final r in await repo.list(const CutFilter(), CutSort.customer))
            r.id,
        ],
        [for (final r in await list(const CutFilter(), CutSort.customer)) r.id],
      );
    });
  });

  group('D1: a cancelled line takes its part of the discount with it', () {
    Future<int> net(String saleId) async =>
        (await payments(saleId)).fold<int>(0, (a, p) => a + p.amount);

    test('two 100 cuts, discount 50, cancel one: the rest costs 75 and 75 '
        'comes back', () async {
      final paid = await pay([
        service(cutService, 10000),
        service(shaveService, 10000),
      ], discount: 5000);
      final id = await cutIdOf(paid);
      final keptShare =
          (await (db.select(db.cuts)..where(
                    (c) => c.saleId.equals(paid.saleId) & c.id.equals(id).not(),
                  ))
                  .get())
              .single
              .share;
      await ok(repo.cancel(id, reason: 'one less'));
      final s = await saleOf(paid.saleId);
      expect(s.total, 7500);
      expect(await net(paid.saleId), 7500);
      expect((await payments(paid.saleId)).last.amount, -7500);
      // The receipt shows the discount of the line that is left.
      final r = await sales.receipt(paid.receiptId);
      expect([r.total, r.discount, r.owed], [7500, 2500, 0]);
      // The barber's share is on the price before discount and not touched.
      final kept =
          await (db.select(db.cuts)..where(
                (c) => c.saleId.equals(paid.saleId) & c.id.equals(id).not(),
              ))
              .get();
      expect(kept.single.share, keptShare);
      expect(kept.single.price, 10000);
    });

    test(
      '3 lines, discount 100: nothing is lost or invented on odd sums',
      () async {
        final a = service(cutService, 10000);
        final paid = await pay([
          a,
          service(shaveService, 10000),
          service(cutService, 10000),
        ], discount: 10000);
        final saleId = paid.saleId;
        final ids = [
          for (final c
              in await (db.select(db.cuts)
                    ..where((c) => c.saleId.equals(saleId))
                    ..orderBy([
                      (c) => OrderingTerm.asc(
                        const CustomExpression<int>('rowid'),
                      ),
                    ]))
                  .get())
            c.id,
        ];
        expect((await saleOf(saleId)).total, 20000);
        final totals = <int>[];
        for (final id in ids) {
          await ok(repo.cancel(id, reason: 'cancel one'));
          totals.add((await saleOf(saleId)).total);
        }
        // 100 off three lines of 100: two left cost 200 - 66.66, one costs
        // 100 - 33.33 (rounded down in piastres), none costs nothing.
        expect(totals, [13334, 6667, 0]);
        // Every piastre that was paid came back, no more and no less.
        expect(await net(saleId), 0);
        final refunds = [
          for (final p in (await payments(saleId)).skip(1)) p.amount,
        ];
        expect(refunds, [-6666, -6667, -6667]);
        expect(refunds.fold<int>(0, (a, b) => a + b), -20000);
      },
    );

    test(
      'cancelling two of three leaves the same total in any order',
      () async {
        Future<int> afterOrder(List<int> order) async {
          final paid = await pay([
            service(cutService, 10000),
            service(shaveService, 15000),
            service(cutService, 20000),
          ], discount: 9999);
          final prices = [10000, 15000, 20000];
          for (final i in order) {
            await ok(
              repo.cancel(
                await cutIdOf(paid, price: prices[i]),
                reason: 'not wanted',
              ),
            );
          }
          final s = await saleOf(paid.saleId);
          expect(await net(paid.saleId), s.total);
          return s.total;
        }

        final a = await afterOrder([0, 1]);
        final b = await afterOrder([1, 0]);
        expect(a, b);
        // Only the 200 line is left: 200 - floor(99.99 * 200 / 450).
        expect(a, 20000 - (9999 * 20000) ~/ 45000);
      },
    );

    test(
      'a price edit after a cancel works from the lines that are left',
      () async {
        final paid = await pay([
          service(cutService, 10000),
          service(shaveService, 10000),
        ], discount: 5000);
        await ok(
          repo.cancel(await cutIdOf(paid, price: 10000), reason: 'one less'),
        );
        expect((await saleOf(paid.saleId)).total, 7500);
        final left =
            await (db.select(db.cuts)..where(
                  (c) =>
                      c.saleId.equals(paid.saleId) & c.status.equals('saved'),
                ))
                .getSingle();
        await ok(
          repo.edit(
            left.id,
            ed(price: 12000, serviceId: left.serviceId, staffId: left.staffId),
            reason: 'raised',
            settled: true,
            newReceipt: false,
          ),
        );
        // The cancelled line still counts for the split: 12000 + 10000 = 22000
        // in all, 12000 of it is active.
        final expected = 12000 - (5000 * 12000) ~/ 22000;
        final s = await saleOf(paid.saleId);
        expect(s.total, expected);
        expect(await net(paid.saleId), expected);
        final preview = await repo.preview(
          left.id,
          ed(price: 9000, serviceId: left.serviceId, staffId: left.staffId),
        );
        expect(preview.totalDiff, (9000 - (5000 * 9000) ~/ 19000) - expected);
      },
    );

    test('a refund never exceeds what was really paid', () async {
      for (final discount in [0, 1, 3333, 5000, 19999, 20000]) {
        final paid = await pay([
          service(cutService, 10000),
          service(shaveService, 10000),
        ], discount: discount);
        final saleId = paid.saleId;
        var last = await net(saleId);
        expect(last, 20000 - discount);
        for (var n = 0; n < 2; n++) {
          final id =
              (await (db.select(db.cuts)..where(
                        (c) =>
                            c.saleId.equals(saleId) & c.status.equals('saved'),
                      ))
                      .get())
                  .first
                  .id;
          await ok(repo.cancel(id, reason: 'not wanted'));
          final now = await net(saleId);
          expect(now, greaterThanOrEqualTo(0), reason: '$discount');
          expect(now, lessThanOrEqualTo(last), reason: '$discount');
          expect(now, (await saleOf(saleId)).total, reason: '$discount');
          last = now;
        }
        expect(last, 0, reason: '$discount');
      }
    });

    test('a sale with no cancelled line behaves as before', () async {
      final paid = await pay([service(cutService, 10000)], discount: 3000);
      final id = await cutIdOf(paid);
      await ok(
        repo.edit(
          id,
          ed(price: 2000),
          reason: 'went down',
          settled: true,
          newReceipt: false,
        ),
      );
      final s = await saleOf(paid.saleId);
      expect([s.total, s.discount], [0, 3000]);
    });

    test('refunding a product takes its part of the discount too', () async {
      final paid = await pay([
        service(cutService, 10000),
        CartItem(
          kind: 'product',
          refId: product,
          name: 'shampoo',
          price: 10000,
        ),
      ], discount: 4000);
      final item = await (db.select(
        db.saleItems,
      )..where((i) => i.kind.equals('product'))).getSingle();
      await ok(repo.refundProduct(item.id, reason: 'bad bottle'));
      // 4000 of discount over 20000: the cut that is left keeps 2000.
      expect((await saleOf(paid.saleId)).total, 8000);
      expect(await net(paid.saleId), 8000);
    });
  });

  group('D2: totals show both before and after the discount', () {
    test('a discounted sale: before, after, shares untouched', () async {
      await pay([
        service(cutService, 10000),
        service(shaveService, 10000),
      ], discount: 5000);
      final t = await repo.totals(const CutFilter());
      expect(t.count, 2);
      expect(t.income, 20000);
      expect(t.incomeNet, 15000);
      // The barbers' shares use the price before discount.
      expect(t.salon, 20000 - t.shares);
      expect(t.salonNet, 15000 - t.shares);
    });

    test('odd sums: the parts add up to exactly the sale discount', () async {
      final paid = await pay([
        service(cutService, 10000),
        service(shaveService, 10000),
        service(cutService, 10000),
      ], discount: 10000);
      final t = await repo.totals(const CutFilter());
      expect(t.incomeNet, (await saleOf(paid.saleId)).total);
      expect(t.income - t.incomeNet, 10000);
    });

    test(
      'a cancelled cut leaves the totals with its part of the discount',
      () async {
        final paid = await pay([
          service(cutService, 10000),
          service(shaveService, 10000),
        ], discount: 5000);
        await ok(repo.cancel(await cutIdOf(paid), reason: 'one less'));
        final t = await repo.totals(const CutFilter());
        expect(t.count, 1);
        expect(t.income, 10000);
        // Same as what the sale really costs now.
        expect(t.incomeNet, (await saleOf(paid.saleId)).total);
        expect(t.incomeNet, 7500);
        final rows = await list();
        expect(rows.map((r) => r.discount).toList()..sort(), [0, 2500]);
      },
    );

    test('with no discount both totals are the same', () async {
      await pay([service(cutService, 12000)]);
      final t = await repo.totals(const CutFilter());
      expect(
        [t.income, t.incomeNet, t.salon, t.salonNet],
        [12000, 12000, 12000 - t.shares, 12000 - t.shares],
      );
    });
  });
}
