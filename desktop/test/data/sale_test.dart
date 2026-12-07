import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/strings.dart';

import '../db/helpers.dart';

void main() {
  late AppDb db;
  late FakeClock clock;
  late StaffRepo staff;
  late SaleRepo repo;
  late String barber;
  late String cutService;
  late String shaveService;
  late String product;

  Future<String> addBarber(PayRule rule, {String name = 'Barber'}) => staff.add(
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

  CartItem service(String id, int price, {String? by, String name = 'cut'}) =>
      CartItem(
        kind: 'service',
        refId: id,
        name: name,
        price: price,
        staffId: by ?? barber,
      );

  CartItem prod(int price, {String? id}) => CartItem(
    kind: 'product',
    refId: id ?? product,
    name: 'shampoo',
    price: price,
  );

  var seq = 0;
  Future<PaidSale> pay(
    List<CartItem> items, {
    String? requestId,
    String? bookingId,
    int discount = 0,
    String method = 'cash',
    int? given,
    SaleRepo? using,
    String customerName = 'Ali',
  }) {
    final total = items.fold<int>(0, (a, i) => a + i.price) - discount;
    return (using ?? repo).pay(
      requestId: requestId ?? 'req-${seq++}',
      bookingId: bookingId,
      customerName: customerName,
      items: items,
      discount: discount,
      method: method,
      given: given ?? total,
    );
  }

  Future<List<String>> counts() async => [
    for (final t in [
      'sales',
      'saleItems',
      'cuts',
      'payments',
      'stockMoves',
      'receipts',
      'customers',
    ])
      '$t=${await rowCount(db, t)}',
  ];

  setUp(() async {
    db = AppDb.memory();
    clock = FakeClock(DateTime(2026, 5, 10, 14));
    staff = StaffRepo(db, clock);
    repo = SaleRepo(db, clock, staff);
    barber = await addBarber(PercentRule(40));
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

  test('2 services + 1 product make 1 sale, 2 cuts, 1 stock move of -1, '
      '1 payment, 1 receipt, and the booking is done', () async {
    final booked =
        await BookingRepo(db, clock, staff).book(
              customerName: 'Ali',
              staffId: barber,
              date: '2026-05-10',
              window: 1,
              serviceIds: [cutService, shaveService],
              walkIn: false,
            )
            as Booked;
    final paid = await pay([
      service(cutService, 12000),
      service(shaveService, 6000, name: 'shave'),
      prod(8000),
    ], bookingId: booked.booking.id);

    expect(paid.receiptNumber, '0001');
    expect(paid.clockWentBack, isFalse);
    expect(await rowCount(db, 'sales'), 1);
    expect(await rowCount(db, 'saleItems'), 3);
    expect(await rowCount(db, 'cuts'), 2);
    expect(await rowCount(db, 'stockMoves'), 1);
    expect(await rowCount(db, 'payments'), 1);
    expect(await rowCount(db, 'receipts'), 1);

    final sale = await db.select(db.sales).getSingle();
    expect(sale.id, paid.saleId);
    expect(sale.bookingId, booked.booking.id);
    expect(sale.total, 26000);
    expect(sale.date, '2026-05-10');
    expect(sale.customerId, booked.booking.customerId);
    final move = await db.select(db.stockMoves).getSingle();
    expect(move.qty, -1);
    expect(move.productId, product);
    expect(move.saleId, paid.saleId);
    final pay1 = await db.select(db.payments).getSingle();
    expect(pay1.amount, 26000);
    expect(pay1.method, 'cash');
    final b = await db.select(db.bookings).getSingle();
    expect(b.status, 'done');
  });

  test('calling pay twice with the same requestId makes one sale and '
      'returns the same number', () async {
    final items = [service(cutService, 12000), prod(8000)];
    final a = await pay(items, requestId: 'same');
    final before = await counts();
    final b = await pay(items, requestId: 'same');
    expect(b.saleId, 'same');
    expect(b.saleId, a.saleId);
    expect(b.receiptNumber, a.receiptNumber);
    expect(b.receiptId, a.receiptId);
    expect(await counts(), before);
  });

  test(
    'a walk-in with no name pays: a default-named customer is used, and a '
    'failed walk-in payment leaves no customer and no counter change',
    () async {
      await pay([service(cutService, 1000)], customerName: '  ');
      final c = await db.select(db.customers).getSingle();
      expect(c.name, S.rcWalkIn);

      final customers = await rowCount(db, 'customers');
      await expectLater(
        pay([prod(8000, id: 'no-such-product')], customerName: ''),
        failsWith('FOREIGN KEY'),
      );
      expect(await rowCount(db, 'customers'), customers);
      expect(await rowCount(db, 'sales'), 1);
      expect(await rowCount(db, 'receipts'), 1);
      expect((await pay([service(cutService, 1000)])).receiptNumber, '0002');
    },
  );

  test(
    'a card, instapay or wallet payment must be for the exact total',
    () async {
      for (final m in ['card', 'instapay', 'wallet']) {
        await expectLater(
          pay([service(cutService, 1000)], method: m, given: 1500),
          throwsA(
            isA<PaymentRefused>().having(
              (e) => e.problem,
              'problem',
              PayProblem.givenNotExact,
            ),
          ),
        );
        final ok = await pay([service(cutService, 1000)], method: m);
        expect(ok.receiptId, isNotEmpty);
      }
      expect(await rowCount(db, 'sales'), 3);
      // Cash may give more than the total (change).
      await pay([service(cutService, 1000)], given: 1500);
      expect(await rowCount(db, 'sales'), 4);
    },
  );

  test('an odd-piastre share inside a sale rounds half up', () async {
    final b33 = await addBarber(PercentRule(33), name: 'Thirty');
    await pay([service(cutService, 12345, by: b33)]);
    expect((await db.select(db.cuts).getSingle()).share, 4074);
  });

  test('two sales at the same time give clockWentBack false', () async {
    final a = await pay([service(cutService, 1000)]);
    final b = await pay([service(cutService, 1000)]);
    expect(a.clockWentBack, isFalse);
    expect(b.clockWentBack, isFalse);
  });

  test(
    'markPrinted on an unknown id returns false and changes nothing',
    () async {
      final paid = await pay([service(cutService, 1000)]);
      expect(await repo.markPrinted('nope'), isFalse);
      expect((await db.select(db.receipts).getSingle()).printedAt, isNull);
      expect(await repo.markPrinted(paid.receiptId), isTrue);
    },
  );

  test(
    'two calls at the same moment with one requestId make one sale',
    () async {
      final items = [service(cutService, 12000)];
      final both = await Future.wait([
        pay(items, requestId: 'twin'),
        pay(items, requestId: 'twin'),
      ]);
      expect(both[0].receiptNumber, both[1].receiptNumber);
      expect(await rowCount(db, 'sales'), 1);
      expect(await rowCount(db, 'cuts'), 1);
      expect(await rowCount(db, 'payments'), 1);
      expect(await rowCount(db, 'receipts'), 1);
    },
  );

  test('an error thrown after the cuts are written leaves no sale, cut, '
      'payment, stock move or receipt', () async {
    final booked =
        await BookingRepo(db, clock, staff).book(
              customerName: 'Sara',
              staffId: barber,
              date: '2026-05-10',
              window: 1,
              serviceIds: [cutService],
              walkIn: false,
            )
            as Booked;
    final customersBefore = await rowCount(db, 'customers');
    // The product does not exist: the stock move fails after the cuts.
    await expectLater(
      pay([
        service(cutService, 12000),
        service(shaveService, 6000),
        prod(8000, id: 'no-such-product'),
      ], bookingId: booked.booking.id),
      failsWith('FOREIGN KEY'),
    );
    expect(await rowCount(db, 'sales'), 0);
    expect(await rowCount(db, 'saleItems'), 0);
    expect(await rowCount(db, 'cuts'), 0);
    expect(await rowCount(db, 'payments'), 0);
    expect(await rowCount(db, 'stockMoves'), 0);
    expect(await rowCount(db, 'receipts'), 0);
    expect(await rowCount(db, 'customers'), customersBefore);
    expect((await db.select(db.bookings).getSingle()).status, 'open');
    // The counter did not move either: the next sale is number 0001.
    final ok = await pay([service(cutService, 12000)]);
    expect(ok.receiptNumber, '0001');
  });

  test(
    'receipt numbers are 0001, 0002 ... and 9999 is followed by 10000',
    () async {
      expect((await pay([service(cutService, 1000)])).receiptNumber, '0001');
      expect((await pay([service(cutService, 1000)])).receiptNumber, '0002');
      await writeSetting(db, 'receiptCounter', '9998');
      expect((await pay([service(cutService, 1000)])).receiptNumber, '9999');
      expect((await pay([service(cutService, 1000)])).receiptNumber, '10000');
      expect((await pay([service(cutService, 1000)])).receiptNumber, '10001');
    },
  );

  test('price 12000 with discount 2000 at 40% saves share 4800', () async {
    await pay([service(cutService, 12000)], discount: 2000);
    final cut = await db.select(db.cuts).getSingle();
    expect(cut.price, 12000);
    expect(cut.share, 4800);
    expect(cut.staffId, barber);
    expect(cut.serviceId, cutService);
    expect(cut.status, 'saved');
    expect(cut.date, '2026-05-10');
    expect(cut.edited, isFalse);
    final sale = await db.select(db.sales).getSingle();
    expect(sale.discount, 2000);
    expect(sale.total, 10000);
    final p = await db.select(db.payments).getSingle();
    expect(p.amount, 10000);
  });

  test("each cut holds a copy of the barber's rule; changing the rule later "
      'does not change it', () async {
    await pay([service(cutService, 10000)]);
    clock.now = DateTime(2026, 5, 11, 14);
    await staff.setPayRule(barber, PercentRule(70));
    final cut = await db.select(db.cuts).getSingle();
    expect(PayRule.fromJson(cut.ruleJson), PercentRule(40));
    expect(cut.share, 4000);
    await pay([service(cutService, 10000)]);
    final shares = (await db.select(db.cuts).get()).map((c) => c.share).toList()
      ..sort();
    expect(shares, [4000, 7000]);
  });

  test('a salaried barber has share 0 but the cut is saved; a product has '
      'no cut', () async {
    final salaried = await addBarber(SalaryRule(500000), name: 'Sal');
    await pay([service(cutService, 12000, by: salaried), prod(8000)]);
    final cut = await db.select(db.cuts).getSingle();
    expect(cut.staffId, salaried);
    expect(cut.share, 0);
    expect(cut.price, 12000);
    expect(PayRule.fromJson(cut.ruleJson), SalaryRule(500000));
    expect(await rowCount(db, 'cuts'), 1);
  });

  group('refused', () {
    Future<void> refuses(Future<PaidSale> call, PayProblem problem) async {
      await expectLater(
        call,
        throwsA(
          isA<PaymentRefused>().having((e) => e.problem, 'problem', problem),
        ),
      );
      expect(await rowCount(db, 'sales'), 0);
      expect(await rowCount(db, 'payments'), 0);
      expect(await rowCount(db, 'receipts'), 0);
      expect(await rowCount(db, 'customers'), 0);
    }

    test('an empty cart', () {
      return refuses(pay([], given: 0), PayProblem.emptyCart);
    });

    test('given less than the total after discount', () {
      return refuses(
        pay([service(cutService, 12000)], discount: 2000, given: 9999),
        PayProblem.givenTooLow,
      );
    });

    test('a negative discount', () {
      return refuses(
        pay([service(cutService, 12000)], discount: -1, given: 12000),
        PayProblem.badDiscount,
      );
    });

    test('a discount above the subtotal', () {
      return refuses(
        pay([service(cutService, 12000)], discount: 12001, given: 0),
        PayProblem.badDiscount,
      );
    });

    test('a negative price', () {
      return refuses(
        pay([service(cutService, -5)], given: 0),
        PayProblem.badPrice,
      );
    });

    test('an unknown method', () {
      return refuses(
        pay([service(cutService, 12000)], method: 'bitcoin'),
        PayProblem.badMethod,
      );
    });

    test('a service with no barber', () {
      return refuses(
        pay([
          const CartItem(kind: 'service', refId: 'x', name: 'cut', price: 100),
        ]),
        PayProblem.missingBarber,
      );
    });

    test('a negative given', () {
      return refuses(
        pay([service(cutService, 12000)], given: -1),
        PayProblem.givenTooLow,
      );
    });

    test('a booking that is cancelled', () async {
      final booked =
          await BookingRepo(db, clock, staff).book(
                customerName: 'Z',
                staffId: barber,
                date: '2026-05-10',
                window: 1,
                serviceIds: [cutService],
                walkIn: false,
              )
              as Booked;
      await BookingRepo(db, clock, staff).cancel(booked.booking.id);
      final customers = await rowCount(db, 'customers');
      await expectLater(
        pay([service(cutService, 100)], bookingId: booked.booking.id),
        throwsA(
          isA<PaymentRefused>().having(
            (e) => e.problem,
            'problem',
            PayProblem.bookingNotOpen,
          ),
        ),
      );
      expect(await rowCount(db, 'sales'), 0);
      expect(await rowCount(db, 'customers'), customers);
    });

    test('a discount equal to the subtotal is allowed (free visit)', () async {
      final p = await pay([service(cutService, 500)], discount: 500, given: 0);
      expect(p.receiptNumber, '0001');
      expect((await db.select(db.sales).getSingle()).total, 0);
    });
  });

  test('when the PC clock is earlier than the last sale, clockWentBack is '
      'true and the number still goes up', () async {
    final first = await pay([service(cutService, 1000)]);
    expect(first.clockWentBack, isFalse);
    clock.now = DateTime(2026, 5, 10, 9);
    final second = await pay([service(cutService, 1000)]);
    expect(second.clockWentBack, isTrue);
    expect(second.receiptNumber, '0002');
    // Asking again with the same request keeps the answer.
    final again = await pay([
      service(cutService, 1000),
    ], requestId: second.saleId);
    expect(again.clockWentBack, isTrue);
    clock.now = DateTime(2026, 5, 10, 15);
    final third = await pay([service(cutService, 1000)]);
    expect(third.clockWentBack, isFalse);
    expect(third.receiptNumber, '0003');
  });

  test('a sale at 12:30 AM has the day before as its date', () async {
    clock.now = DateTime(2026, 5, 11, 0, 30);
    await pay([service(cutService, 1000), prod(500)]);
    expect((await db.select(db.sales).getSingle()).date, '2026-05-10');
    expect((await db.select(db.cuts).getSingle()).date, '2026-05-10');
    expect((await db.select(db.payments).getSingle()).date, '2026-05-10');
    expect((await db.select(db.stockMoves).getSingle()).date, '2026-05-10');
  });

  test('the salon can choose not to print the receipt number; it is still '
      'saved', () async {
    final s = SalonSettings(tenantId: 'x', name: 'Salon', phone: '0100')
      ..printReceiptNumber = false;
    await SettingsRepo(db).save(s);
    expect((await SettingsRepo(db).load()).printReceiptNumber, isFalse);
    final paid = await pay([service(cutService, 12000)]);
    final data = await repo.receipt(paid.receiptId);
    expect(data.showNumber, isFalse);
    expect(data.number, paid.receiptNumber);
    expect(data.number, isNotEmpty);
  });

  test('the day start from settings is used', () async {
    await writeSetting(db, 'dayStartMinute', '120');
    clock.now = DateTime(2026, 5, 11, 1, 30);
    await pay([service(cutService, 1000)]);
    expect((await db.select(db.sales).getSingle()).date, '2026-05-10');
    clock.now = DateTime(2026, 5, 11, 2, 30);
    await pay([service(cutService, 1000)]);
    final dates = (await db.select(db.sales).get()).map((s) => s.date).toSet();
    expect(dates, {'2026-05-10', '2026-05-11'});
  });

  test('receipt() returns the data for the receipt widget and markPrinted '
      'sets the printed time without deleting anything', () async {
    await SettingsRepo(
      db,
    ).save(SalonSettings(tenantId: 'x', name: 'Salon', phone: '0100'));
    final paid = await pay(
      [service(cutService, 12000), prod(8000)],
      discount: 2000,
      given: 20000,
    );
    expect((await db.select(db.receipts).getSingle()).printedAt, isNull);
    final data = await repo.receipt(paid.receiptId);
    expect(data.methodLabel, S.methodCash);
    expect(data.bookingRef, isNull);
    expect(data.number, paid.receiptNumber);
    expect(data.salonName, 'Salon');
    expect(data.phone, '0100');
    expect(data.customer, 'Ali');
    expect(data.lines.length, 2);
    expect(data.lines.first.amount, 12000);
    expect(data.lines.first.barber, 'Barber');
    expect(data.lines.last.barber, isNull);
    expect(data.discount, 2000);
    expect(data.total, 18000);
    expect(data.given, 20000);
    expect(data.change, 2000);
    expect(data.owed, 0);
    expect(data.replaces, isNull);
    expect(data.at, DateTime(2026, 5, 10, 14));
    // Printed by default.
    expect(data.showNumber, isTrue);

    expect(await repo.markPrinted(paid.receiptId), isTrue);
    final after = await db.select(db.receipts).getSingle();
    expect(after.printedAt, DateTime(2026, 5, 10, 14).toUtc());
    expect(await rowCount(db, 'receipts'), 1);
  });

  test('receipt() of a card payment on a booking has the method label and '
      'the booking number', () async {
    final booked =
        await BookingRepo(db, clock, staff).book(
              customerName: 'Sara',
              staffId: barber,
              date: '2026-05-10',
              window: 1,
              serviceIds: [cutService],
              walkIn: false,
            )
            as Booked;
    final paid = await pay(
      [service(cutService, 5000)],
      method: 'card',
      bookingId: booked.booking.id,
    );
    final data = await repo.receipt(paid.receiptId);
    expect(data.methodLabel, S.methodCard);
    expect(data.bookingRef, booked.booking.ref);
    expect(data.customer, 'Sara');
    expect(data.change, 0);
  });
}
