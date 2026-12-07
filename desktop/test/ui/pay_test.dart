import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/catalog_repo.dart';
import 'package:salon_desk/data/sale_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;
import 'package:salon_desk/printing/receipt_data.dart';
import 'package:salon_desk/printing/receipt_printer.dart';
import 'package:salon_desk/printing/safe_print.dart';
import 'package:salon_desk/security/admin_lock.dart';
import 'package:salon_desk/ui/pay/pay_screen.dart';
import 'package:salon_desk/ui/providers.dart';
import 'package:salon_desk/ui/theme.dart';

import 'helpers.dart';

const _today = '2026-12-04';

/// Counts how many times the screen asks to take a payment.
class _CountingSaleRepo extends SaleRepo {
  _CountingSaleRepo(super.db, super.clock, super.staff);

  int payCalls = 0;

  @override
  Future<PaidSale> pay({
    required String requestId,
    String? bookingId,
    required String customerName,
    String? phone,
    required List<CartItem> items,
    required int discount,
    required String method,
    required int given,
  }) {
    payCalls++;
    return super.pay(
      requestId: requestId,
      bookingId: bookingId,
      customerName: customerName,
      phone: phone,
      items: items,
      discount: discount,
      method: method,
      given: given,
    );
  }
}

/// A printer that answers from a list (the last answer repeats). Nothing
/// reaches a real printer.
class _FakePrinter implements ReceiptPrinter {
  _FakePrinter([this.results = const [PrintResult.ok]]);

  final List<PrintResult> results;
  int calls = 0;

  @override
  Future<List<String>> printers() async => ['P1'];

  @override
  Future<PrintResult> printPng(Uint8List png, String printer) async {
    final i = calls < results.length ? calls : results.length - 1;
    calls++;
    return results[i];
  }
}

class _H {
  _H({
    required this.db,
    required this.clock,
    required this.repo,
    required this.printer,
    required this.barbers,
    required this.services,
    required this.products,
    required this.staff,
    required this.bookings,
    required this.closed,
  });

  final AppDb db;
  final FakeClock clock;
  final _CountingSaleRepo repo;
  final _FakePrinter printer;
  final List<String> barbers; // ids: أحمد, بلال
  final Map<String, String> services; // name to id
  final Map<String, String> products; // name to id
  final StaffRepo staff;
  final BookingRepo bookings;
  final List<int> closed;

  /// Id of the booking made by `booked:` (null when none).
  String? bookingId;

  Future<T> run<T>(WidgetTester tester, Future<T> Function() f) async =>
      (await tester.runAsync(f)) as T;
}

/// Opens [PayScreen] on a memory salon with two barbers, services (haircut
/// 170 and beard 40 shown, mask 25 hidden) and products (gel 2 in stock,
/// shampoo none).
///
/// With [booked] a booking with those services is made and passed to the
/// screen. [beforeOpen] runs after the booking row was read and before the
/// screen is built (a test uses it to change the database in between).
Future<_H> _pump(
  WidgetTester tester, {
  Size size = const Size(1366, 768),
  String theme = 'signboard',
  List<PrintResult> printResults = const [PrintResult.ok],
  Future<Uint8List?> Function(ReceiptData)? renderer,
  List<String>? booked,
  Future<void> Function(_H h)? beforeOpen,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final fake = FakeClock(DateTime(2026, 12, 4, 15).toUtc());
  final db = AppDb.memory();
  addTearDown(() => tester.runAsync(db.close));
  final staff = StaffRepo(db, fake);
  final catalog = CatalogRepo(db, fake);
  final lock = AdminLock(db, fake);
  final repo = _CountingSaleRepo(db, fake, staff);
  final printer = _FakePrinter(printResults);
  final bookings = BookingRepo(db, fake, staff);
  final barbers = <String>[];
  final services = <String, String>{};
  final products = <String, String>{};
  await tester.runAsync(() async {
    await SettingsRepo(db).save(
      SalonSettings(
        tenantId: db.tenantId,
        name: 'صالون',
        theme: theme,
        printer: 'P1',
      ),
    );
    await lock.setPassword(testPassword);
    for (final n in ['أحمد', 'بلال']) {
      barbers.add(
        await staff.add(
          kind: 'barber',
          name: n,
          role: 'حلاق',
          workHours: '1-1',
          weeklyOff: 0,
          rule: PercentRule(40),
        ),
      );
    }
    await catalog.seedDefaults();
    const prices = {'قص الشعر': 17000, 'قص اللحية': 4000, 'ماسك': 2500};
    for (final s in await db.select(db.services).get()) {
      services[s.name] = s.id;
      final price = prices[s.name];
      await (db.update(db.services)..where((t) => t.id.equals(s.id))).write(
        ServicesCompanion(
          price: price == null ? const Value.absent() : Value(price),
          showInApp: Value(price != null && s.name != 'ماسك'),
        ),
      );
    }
    for (final p in [('جل', 3000, 2), ('شامبو', 4000, 0)]) {
      final id = 'p-${p.$1}';
      products[p.$1] = id;
      await catalog.saveProduct(
        Product(
          id: id,
          tenantId: db.tenantId,
          createdAt: fake.nowUtc(),
          updatedAt: fake.nowUtc(),
          name: p.$1,
          minQty: 0,
          buyPrice: 1000,
          sellPrice: p.$2,
          active: true,
        ),
      );
      if (p.$3 > 0) await catalog.addStock(id, p.$3);
    }
  });

  final h = _H(
    db: db,
    clock: fake,
    repo: repo,
    printer: printer,
    barbers: barbers,
    services: services,
    products: products,
    staff: staff,
    bookings: bookings,
    closed: [],
  );
  Booking? booking;
  if (booked != null) {
    h.bookingId = await _book(tester, h, services: booked);
    booking = await h.run(
      tester,
      () => (db.select(
        db.bookings,
      )..where((b) => b.id.equals(h.bookingId!))).getSingle(),
    );
  }
  if (beforeOpen != null) await tester.runAsync(() => beforeOpen(h));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(fake),
        adminLockProvider.overrideWithValue(lock),
        saleRepoProvider.overrideWithValue(repo),
        receiptPrinterProvider.overrideWithValue(printer),
        receiptRendererProvider.overrideWithValue(
          renderer ?? (d) async => Uint8List.fromList([1, 2, 3]),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: SignTheme.of(theme).toThemeData(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: PayScreen(booking: booking, onClose: () => h.closed.add(1)),
        ),
      ),
    ),
  );
  await settleApp(tester);
  _current = h;
  return h;
}

Future<String> _book(
  WidgetTester tester,
  _H h, {
  List<String> services = const ['قص الشعر'],
  int barber = 0,
}) async {
  final r = await h.run(
    tester,
    () => h.bookings.book(
      customerName: 'محمد علي',
      staffId: h.barbers[barber],
      date: _today,
      window: 1,
      serviceIds: [for (final s in services) h.services[s]!],
      walkIn: false,
    ),
  );
  expect(r, isA<Booked>());
  return (r as Booked).booking.id;
}

/// The salon of the test that is running (set by [_pump]).
late _H _current;

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _input(String k) =>
    find.descendant(of: _key(k), matching: find.byType(TextField));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await settleApp(tester);
}

/// Opens the service picker and picks [name].
Future<void> _addService(WidgetTester tester, String name) async {
  await _tap(tester, _key('pay-add-service'));
  await _tap(tester, _key('pick-${_current.services[name]}'));
}

Future<void> _addProduct(WidgetTester tester, String name) async {
  await _tap(tester, _key('pay-add-product'));
  await _tap(tester, _key('pick-${_current.products[name]}'));
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.ensureVisible(find.text('تم واطبع الإيصال'));
  await tester.tap(find.text('تم واطبع الإيصال'));
  await tester.pump();
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!;

bool _disabled(WidgetTester tester, Finder f) {
  final inside = find.descendant(of: f, matching: find.byType(InkWell));
  final ink = inside.evaluate().isNotEmpty
      ? inside
      : find.ancestor(of: f, matching: find.byType(InkWell)).first;
  return tester.widget<InkWell>(ink).onTap == null;
}

void main() {
  testWidgets('discount asks for the password; a wrong password leaves the '
      'discount at 0', (tester) async {
    await _pump(tester);
    await _addService(tester, 'قص الشعر');
    expect(_text(tester, 'pay-discount-value'), '0');
    expect(_text(tester, 'pay-total'), '170 جنيه');

    await _tap(tester, _key('pay-discount'));
    final dialog = _key('admin-dialog');
    await pumpUntilFound(tester, dialog);
    expect(dialog, findsOneWidget);

    await tester.enterText(_key('admin-password'), 'nope');
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilFound(tester, find.textContaining('كلمة السر غلط'));
    // Cancel with the back button of the password dialog.
    await _tap(
      tester,
      find.descendant(of: dialog, matching: find.text('رجوع')),
    );
    await pumpUntilGone(tester, dialog);

    expect(_text(tester, 'pay-discount-value'), '0');
    expect(_text(tester, 'pay-total'), '170 جنيه');
    expect(_key('discount-field'), findsNothing);

    // The right password opens the discount box; 20 makes the total 150.
    await _tap(tester, _key('pay-discount'));
    await pumpUntilFound(tester, dialog);
    await tester.enterText(_key('admin-password'), testPassword);
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilGone(tester, dialog);
    await pumpUntilFound(tester, _key('discount-field'));
    await tester.enterText(_input('discount-field'), '20');
    await _tap(tester, _key('discount-ok'));
    expect(_text(tester, 'pay-discount-value'), '20');
    expect(_text(tester, 'pay-total'), '150 جنيه');
  });

  testWidgets('a discount above the subtotal is refused in the box', (
    tester,
  ) async {
    await _pump(tester);
    await _addService(tester, 'قص الشعر');
    await _tap(tester, _key('pay-discount'));
    await pumpUntilFound(tester, _key('admin-dialog'));
    await tester.enterText(_key('admin-password'), testPassword);
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilFound(tester, _key('discount-field'));
    await tester.enterText(_input('discount-field'), '171');
    await _tap(tester, _key('discount-ok'));
    expect(find.text('اكتب رقم من 0 إلى 170'), findsOneWidget);
    expect(_text(tester, 'pay-discount-value'), '0');
  });

  testWidgets('removing a line drops a discount that no longer fits', (
    tester,
  ) async {
    await _pump(tester);
    await _addService(tester, 'قص الشعر'); // 170
    await _addService(tester, 'قص اللحية'); // 40
    await _tap(tester, _key('pay-discount'));
    await pumpUntilFound(tester, _key('admin-dialog'));
    await tester.enterText(_key('admin-password'), testPassword);
    await tester.tap(_key('admin-submit'));
    await tester.pump();
    await pumpUntilFound(tester, _key('discount-field'));
    await tester.enterText(_input('discount-field'), '100');
    await _tap(tester, _key('discount-ok'));
    expect(_text(tester, 'pay-total'), '110 جنيه');

    // Removing the haircut leaves a subtotal of 40: the discount of 100 goes.
    await _tap(tester, _key('remove-0'));
    expect(_text(tester, 'pay-discount-value'), '0');
    expect(_text(tester, 'pay-total'), '40 جنيه');
    await tester.pump(const Duration(seconds: 4)); // the toast goes away
  });

  testWidgets('pressing "تم واطبع الإيصال" twice quickly makes one sale', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _addService(tester, 'قص الشعر');

    await tester.ensureVisible(find.text('تم واطبع الإيصال'));
    await tester.tap(find.text('تم واطبع الإيصال'));
    await tester.tap(find.text('تم واطبع الإيصال'));
    await tester.pump();
    await pumpUntilFound(tester, _key('receipt-dialog'));

    expect(h.repo.payCalls, 1);
    final counts = await h.run(
      tester,
      () async => [
        (await h.db.select(h.db.sales).get()).length,
        (await h.db.select(h.db.receipts).get()).length,
        (await h.db.select(h.db.cuts).get()).length,
      ],
    );
    expect(counts, [1, 1, 1]);
  });

  testWidgets('a printer that fails shows "الإيصال ماتطبعش. القصة اتحفظت." and '
      'a button to print again; the sale is saved', (tester) async {
    final h = await _pump(
      tester,
      printResults: [PrintResult.failed, PrintResult.ok],
    );
    await _addService(tester, 'قص الشعر');
    await _confirm(tester);
    await pumpUntilFound(tester, find.text('الإيصال ماتطبعش. القصة اتحفظت.'));

    expect(find.text('الإيصال ماتطبعش. القصة اتحفظت.'), findsOneWidget);
    expect(h.printer.calls, 1);
    var rows = await h.run(tester, () async {
      return [
        (await h.db.select(h.db.sales).get()).length,
        (await h.db.select(h.db.receipts).get()).single.printedAt,
      ];
    });
    expect(rows[0], 1);
    expect(rows[1], isNull, reason: 'a failed print is not marked printed');

    await tester.tap(_key('receipt-print'));
    await tester.pump();
    await pumpUntilGone(tester, find.text('الإيصال ماتطبعش. القصة اتحفظت.'));
    await pumpUntilFound(tester, find.text('تمت الطباعة'));

    expect(h.printer.calls, 2);
    expect(h.repo.payCalls, 1, reason: 'printing again must not pay again');
    rows = await h.run(tester, () async {
      return [
        (await h.db.select(h.db.sales).get()).length,
        (await h.db.select(h.db.receipts).get()).single.printedAt,
      ];
    });
    expect(rows[0], 1);
    expect(rows[1], isNotNull);
  });

  testWidgets('a picture maker that throws shows the same message', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      renderer: (_) async => throw StateError('no picture'),
    );
    await _addService(tester, 'قص الشعر');
    await _confirm(tester);
    await pumpUntilFound(tester, find.text('الإيصال ماتطبعش. القصة اتحفظت.'));
    expect(h.printer.calls, 0);
    expect(_key('receipt-print'), findsOneWidget);
    expect(h.repo.payCalls, 1);
  });

  test('printReceipt returns false instead of throwing', () async {
    final data = ReceiptData(
      salonName: 's',
      phone: '1',
      number: '0001',
      at: DateTime(2026),
      customer: 'c',
      lines: const [],
      total: 0,
      methodLabel: 'm',
      given: 0,
    );
    expect(
      await printReceipt(
        data: data,
        printer: _FakePrinter(),
        printerName: 'P1',
        render: (_) async => throw StateError('x'),
      ),
      isFalse,
    );
    expect(
      await printReceipt(
        data: data,
        printer: _ThrowingPrinter(),
        printerName: 'P1',
        render: (_) async => Uint8List(1),
      ),
      isFalse,
    );
    expect(
      await printReceipt(
        data: data,
        printer: _FakePrinter([PrintResult.noPrinter]),
        printerName: 'P1',
        render: (_) async => Uint8List(1),
      ),
      isFalse,
    );
    expect(
      await printReceipt(
        data: data,
        printer: _FakePrinter(),
        printerName: 'P1',
        render: (_) async => null,
      ),
      isFalse,
    );
    expect(
      await printReceipt(
        data: data,
        printer: _FakePrinter(),
        printerName: 'P1',
        render: (_) async => Uint8List(1),
      ),
      isTrue,
    );
  });

  testWidgets('given 200 for 170 shows change 30', (tester) async {
    await _pump(tester);
    await _addService(tester, 'قص الشعر');
    await tester.enterText(_input('pay-given'), '200');
    await tester.pump();
    expect(_text(tester, 'pay-change'), '30 جنيه');

    await tester.enterText(_input('pay-given'), '100');
    await tester.pump();
    expect(find.text('ناقص 70 جنيه'), findsOneWidget);
    expect(_disabled(tester, find.text('تم واطبع الإيصال')), isTrue);
  });

  testWidgets('cash given and change are saved with the payment', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _addService(tester, 'قص الشعر');
    await tester.enterText(_input('pay-given'), '200');
    await tester.pump();
    await _confirm(tester);
    await pumpUntilFound(tester, _key('receipt-dialog'));
    final pay = await h.run(
      tester,
      () async => (await h.db.select(h.db.payments).get()).single,
    );
    expect((pay.method, pay.amount, pay.given), ('cash', 17000, 20000));
  });

  testWidgets('a card payment takes exactly the total: no given box', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _addService(tester, 'قص الشعر');
    await tester.enterText(_input('pay-given'), '200');
    await _tap(tester, _key('method-card'));
    expect(_key('pay-given'), findsNothing);
    await _confirm(tester);
    await pumpUntilFound(tester, _key('receipt-dialog'));
    final pay = await h.run(
      tester,
      () async => (await h.db.select(h.db.payments).get()).single,
    );
    expect((pay.method, pay.amount, pay.given), ('card', 17000, 17000));
    expect(find.textContaining('givenNotExact'), findsNothing);
  });

  testWidgets('a product with no stock cannot be picked, and quantity stops '
      'at the stock', (tester) async {
    final h = await _pump(tester);
    await _tap(tester, _key('pay-add-product'));
    final empty = _key('pick-${h.products['شامبو']}');
    final gel = _key('pick-${h.products['جل']}');
    expect(empty, findsOneWidget);
    expect(_disabled(tester, empty), isTrue);
    expect(_disabled(tester, gel), isFalse);
    // Tapping the empty one adds nothing.
    await tester.tap(empty);
    await settleApp(tester);
    expect(_key('pick-${h.products['جل']}'), findsOneWidget);

    await _tap(tester, gel); // picks one gel, closes
    await _addProduct(tester, 'جل'); // the second
    expect(_key('line-0'), findsOneWidget);
    expect(_key('line-1'), findsOneWidget);
    await _tap(tester, _key('pay-add-product'));
    expect(_disabled(tester, _key('pick-${h.products['جل']}')), isTrue);
  });

  testWidgets('a hidden service is not in the picker, but a booking that has '
      'it opens with it and can be paid', (tester) async {
    final h = await _pump(tester, booked: ['قص الشعر', 'ماسك']);

    // The booking's lines: haircut 170 and the hidden mask 25.
    expect(find.text('ماسك'), findsOneWidget);
    expect(_text(tester, 'pay-total'), '195 جنيه');

    // The picker does not list the hidden service but lists the others.
    await _tap(tester, _key('pay-add-service'));
    expect(_key('pick-${h.services['ماسك']}'), findsNothing);
    expect(_key('pick-${h.services['قص اللحية']}'), findsOneWidget);
    await _tap(
      tester,
      find.descendant(of: _key('picker-dialog'), matching: find.text('رجوع')),
    );

    await _confirm(tester);
    await pumpUntilFound(tester, _key('receipt-dialog'));
    final done = await h.run(tester, () async {
      final items = await h.db.select(h.db.saleItems).get();
      final b = await (h.db.select(
        h.db.bookings,
      )..where((x) => x.id.equals(h.bookingId!))).getSingle();
      return (items.map((i) => i.name).toSet(), b.status);
    });
    expect(done.$1, {'قص الشعر', 'ماسك'});
    expect(done.$2, 'done');
  });
  testWidgets('a hidden service is not in the picker of a new sale', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _tap(tester, _key('pay-add-service'));
    expect(_key('pick-${h.services['قص الشعر']}'), findsOneWidget);
    expect(_key('pick-${h.services['قص اللحية']}'), findsOneWidget);
    expect(_key('pick-${h.services['ماسك']}'), findsNothing);
    expect(find.text('بخار'), findsNothing);
  });

  testWidgets('barber can be changed for each service', (tester) async {
    final h = await _pump(tester, booked: ['قص الشعر', 'قص اللحية']);

    // Both lines start with the booking's barber (أحمد).
    DropdownButton<String> drop(int i) =>
        tester.widget<DropdownButton<String>>(_key('barber-$i'));
    expect(drop(0).value, h.barbers[0]);
    expect(drop(1).value, h.barbers[0]);
    // Change only the second line to بلال.
    await _tap(tester, _key('barber-1'));
    await _tap(tester, find.text('بلال').last);
    expect(drop(0).value, h.barbers[0]);
    expect(drop(1).value, h.barbers[1]);

    await _confirm(tester);
    await pumpUntilFound(tester, _key('receipt-dialog'));
    final cuts = await h.run(tester, () async {
      final items = await h.db.select(h.db.saleItems).get();
      final cuts = await h.db.select(h.db.cuts).get();
      return {
        for (final c in cuts)
          items.firstWhere((i) => i.id == c.saleItemId).name: c.staffId,
      };
    });
    expect(cuts, {'قص الشعر': h.barbers[0], 'قص اللحية': h.barbers[1]});
  });

  testWidgets('a booking that was paid in the last seconds shows a message '
      'and cannot be paid', (tester) async {
    // The screen is given the booking as it was (open); by the time it opens
    // the booking is done.
    final h = await _pump(
      tester,
      booked: ['قص الشعر'],
      beforeOpen: (h) =>
          (h.db.update(h.db.bookings)..where((b) => b.id.equals(h.bookingId!)))
              .write(const BookingsCompanion(status: Value('done'))),
    );

    expect(_key('pay-booking-closed'), findsOneWidget);
    expect(_disabled(tester, find.text('تم واطبع الإيصال')), isTrue);
    expect(_disabled(tester, find.text('تم من غير إيصال')), isTrue);
    expect(_disabled(tester, _key('pay-add-service')), isTrue);
    expect(h.repo.payCalls, 0);
  });

  testWidgets('a refused payment shows a clear message and keeps the cart', (
    tester,
  ) async {
    final h = await _pump(tester, booked: ['قص الشعر']);
    expect(_key('line-0'), findsOneWidget);

    // Someone else pays the booking after this screen opened.
    await h.run(
      tester,
      () =>
          (h.db.update(h.db.bookings)..where((b) => b.id.equals(h.bookingId!)))
              .write(const BookingsCompanion(status: Value('done'))),
    );
    await _confirm(tester);
    await pumpUntilFound(tester, _key('pay-error'));
    expect(find.text('الحجز ده اتقفل أو اتلغى'), findsOneWidget);
    expect(_key('line-0'), findsOneWidget);
    expect(_key('receipt-dialog'), findsNothing);
    expect(await h.run(tester, () => h.db.select(h.db.sales).get()), isEmpty);
    expect(h.closed, isEmpty);
  });
  testWidgets('"تم من غير إيصال" saves the sale and prints nothing', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _addService(tester, 'قص الشعر');
    await tester.ensureVisible(find.text('تم من غير إيصال'));
    await tester.tap(find.text('تم من غير إيصال'));
    await tester.pump();
    await pumpUntilFound(tester, find.text('تم. إيصال 0001'));
    expect(h.printer.calls, 0);
    expect(h.repo.payCalls, 1);
    expect(h.closed, [1]);
    expect(_key('receipt-dialog'), findsNothing);
    await tester.pump(const Duration(seconds: 4)); // the toast goes away
  });

  testWidgets('a small warning shows when the PC clock went back', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      beforeOpen: (h) async {
        // An earlier sale at 16:00; the clock then goes back to 15:00.
        h.clock.now = DateTime(2026, 12, 4, 16).toUtc();
        await h.repo.pay(
          requestId: 'earlier',
          customerName: '',
          items: [
            CartItem(
              kind: 'service',
              refId: h.services['قص اللحية']!,
              name: 'قص اللحية',
              price: 4000,
              staffId: h.barbers[0],
            ),
          ],
          discount: 0,
          method: 'cash',
          given: 4000,
        );
        h.clock.now = DateTime(2026, 12, 4, 15).toUtc();
      },
    );
    await _addService(tester, 'قص اللحية');
    await _confirm(tester);
    await pumpUntilFound(tester, _key('receipt-dialog'));
    expect(find.byKey(const ValueKey('clock-warning')), findsOneWidget);
    await _tap(tester, _key('receipt-close'));
    expect(h.closed, [1]);
  });

  testWidgets('no clock warning on a normal sale', (tester) async {
    await _pump(tester);
    await _addService(tester, 'قص اللحية');
    await _confirm(tester);
    await pumpUntilFound(tester, _key('receipt-dialog'));
    expect(find.byKey(const ValueKey('clock-warning')), findsNothing);
  });
  for (final size in const [Size(1366, 768), Size(1440, 900)]) {
    for (final theme in const ['signboard', 'night']) {
      testWidgets('no overflow at ${size.width.toInt()}x${size.height.toInt()}'
          ' in $theme', (tester) async {
        final h = await _pump(
          tester,
          size: size,
          theme: theme,
          printResults: [PrintResult.failed],
        );
        await _addService(tester, 'قص الشعر');
        await _addService(tester, 'قص اللحية');
        await _addService(tester, 'قص الشعر');
        await _addProduct(tester, 'جل');
        await tester.enterText(_input('pay-given'), '1000');
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('method-instapay'));
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('method-cash'));
        await _confirm(tester);
        await pumpUntilFound(
          tester,
          find.text('الإيصال ماتطبعش. القصة اتحفظت.'),
        );
        expect(tester.takeException(), isNull);
        expect(h.repo.payCalls, 1);
      });
    }
  }

  testWidgets('the bookings tab opens the payment screen and رجوع comes back', (
    tester,
  ) async {
    final h = await pumpApp(
      tester,
      clock: FakeClock(DateTime(2026, 12, 4, 15).toUtc()),
    );
    final staff = StaffRepo(h.db, h.clock);
    final catalog = CatalogRepo(h.db, h.clock);
    final bookings = BookingRepo(h.db, h.clock, staff);
    late String id;
    await tester.runAsync(() async {
      final barber = await staff.add(
        kind: 'barber',
        name: 'أحمد',
        role: 'حلاق',
        workHours: '1-1',
        weeklyOff: 0,
        rule: PercentRule(40),
      );
      await catalog.seedDefaults();
      final s = (await h.db.select(h.db.services).get()).first;
      await (h.db.update(h.db.services)..where((t) => t.id.equals(s.id))).write(
        const ServicesCompanion(price: Value(5000), showInApp: Value(true)),
      );
      final r = await bookings.book(
        customerName: 'محمد علي',
        staffId: barber,
        date: _today,
        window: 1,
        serviceIds: [s.id],
        walkIn: false,
      );
      id = (r as Booked).booking.id;
    });
    await tester.pump(const Duration(seconds: 5));
    await settleApp(tester);

    await _tap(tester, _key('pay-$id'));
    await pumpUntilFound(tester, _key('pay-screen'));
    expect(_key('pay-screen'), findsOneWidget);
    expect(find.text('حساب محمد علي'), findsOneWidget);
    expect(_key('body-bookings'), findsNothing);

    await _tap(tester, _key('pay-back'));
    expect(_key('pay-screen'), findsNothing);
    expect(_key('body-bookings'), findsOneWidget);
  });
}

class _ThrowingPrinter implements ReceiptPrinter {
  @override
  Future<List<String>> printers() async => throw StateError('x');

  @override
  Future<PrintResult> printPng(Uint8List png, String printer) async =>
      throw StateError('x');
}
