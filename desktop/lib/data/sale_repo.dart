import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../core/payout.dart';
import '../core/sale_math.dart';
import '../db/app_db.dart' hide PayRule;
import '../printing/receipt_data.dart';
import '../strings.dart';
import 'customer_repo.dart';
import 'settings_repo.dart';
import 'staff_repo.dart';

/// One line of the cart: a service (with its barber) or a product.
/// [price] is in piastres, before any discount.
class CartItem {
  const CartItem({
    required this.kind,
    required this.refId,
    required this.name,
    required this.price,
    this.staffId,
  });

  /// `service` or `product`.
  final String kind;

  /// Id of the service or product.
  final String refId;
  final String name;
  final int price;

  /// The barber of a service. Null for a product.
  final String? staffId;
}

/// What a finished payment gives back.
class PaidSale {
  const PaidSale({
    required this.saleId,
    required this.receiptNumber,
    required this.receiptId,
    required this.clockWentBack,
  });

  final String saleId;
  final String receiptNumber;

  /// Id of the receipt row, the key for [SaleRepo.receipt] and
  /// [SaleRepo.markPrinted].
  final String receiptId;

  /// True when the PC clock showed a time before an earlier sale. The number
  /// still went up.
  final bool clockWentBack;
}

/// Why a payment was refused. Nothing is written when one of these happens.
enum PayProblem {
  emptyCart,
  badItem,
  badPrice,
  missingBarber,
  badDiscount,
  badMethod,
  givenTooLow,

  /// Card, instapay and wallet take exactly the total (only cash gives change).
  givenNotExact,
  bookingNotFound,
  bookingNotOpen,
}

/// Thrown by [SaleRepo.pay] when the request is refused (a typed error, not
/// a result). Other errors (a missing product, a full disk) also roll the
/// whole payment back and reach the caller as they are.
class PaymentRefused implements Exception {
  const PaymentRefused(this.problem);

  final PayProblem problem;

  @override
  String toString() => 'PaymentRefused($problem)';
}

const _methodLabels = {
  'cash': S.methodCash,
  'card': S.methodCard,
  'instapay': S.methodInstapay,
  'wallet': S.methodWallet,
};

const _counterKey = 'receiptCounter';

/// Payments: one sale, its cuts, stock, payment and receipt, in one step.
class SaleRepo {
  SaleRepo(this._db, this._clock, this._staff);

  final AppDb _db;
  final Clock _clock;
  final StaffRepo _staff;

  /// Takes a payment. [requestId] is made once when the payment screen opens
  /// and becomes the sale id, so asking again (a double tap, a retry, two
  /// calls at the same moment) returns the first answer and writes nothing.
  ///
  /// Everything is one database transaction. A refusal throws
  /// [PaymentRefused]; any other error also leaves nothing behind.
  ///
  /// When [bookingId] is given the sale belongs to the booking's customer:
  /// [customerName] and [phone] are ignored. Without a booking an empty name
  /// is a walk-in and gets the default name [S.rcWalkIn].
  Future<PaidSale> pay({
    required String requestId,
    String? bookingId,
    required String customerName,
    String? phone,
    required List<CartItem> items,
    required int discount,
    required String method,
    required int given,
  }) => _db.transaction<PaidSale>(() async {
    // The check for an earlier call is inside the transaction: calls on one
    // database run one after the other, so the second one sees the first.
    final earlier = await _paidSale(requestId);
    if (earlier != null) return earlier;

    final totals = _validate(items, discount, method, given);

    Booking? booking;
    if (bookingId != null) {
      booking = await (_db.select(
        _db.bookings,
      )..where((b) => b.id.equals(bookingId))).getSingleOrNull();
      if (booking == null) {
        throw const PaymentRefused(PayProblem.bookingNotFound);
      }
      if (booking.status != 'open') {
        throw const PaymentRefused(PayProblem.bookingNotOpen);
      }
    }

    final now = _clock.nowUtc();
    final dayStart =
        int.tryParse(await readSetting(_db, 'dayStartMinute') ?? '') ?? 360;
    final day = businessDate(now.toLocal(), dayStartMinute: dayStart);

    final customerId =
        booking?.customerId ??
        (await CustomerRepo(_db).findOrCreate(
          name: customerName.trim().isEmpty ? S.rcWalkIn : customerName,
          phone: phone,
        )).id;

    await _db
        .into(_db.sales)
        .insert(
          SalesCompanion.insert(
            id: Value(requestId),
            customerId: customerId,
            bookingId: Value(bookingId),
            date: day,
            at: now,
            discount: Value(totals.discount),
            total: totals.total,
          ),
        );

    final rules = <String, PayRule>{};
    for (final item in items) {
      final saleItem = await _db
          .into(_db.saleItems)
          .insertReturning(
            SaleItemsCompanion.insert(
              saleId: requestId,
              kind: item.kind,
              refId: item.refId,
              name: item.name,
              price: item.price,
              staffId: Value(item.staffId),
            ),
          );
      if (item.kind != 'service') continue;
      final barberId = item.staffId!;
      final rule = rules[barberId] ??= await _staff.ruleOn(barberId, day);
      await _db
          .into(_db.cuts)
          .insert(
            CutsCompanion.insert(
              saleId: requestId,
              saleItemId: saleItem.id,
              customerId: customerId,
              staffId: barberId,
              serviceId: item.refId,
              price: item.price,
              // On the price before discount.
              share: shareOf(rule, item.price),
              ruleJson: rule.toJson(),
              date: day,
              at: now,
            ),
          );
    }

    for (final item in items.where((i) => i.kind == 'product')) {
      await _db
          .into(_db.stockMoves)
          .insert(
            StockMovesCompanion.insert(
              productId: item.refId,
              qty: -1,
              reason: 'sale',
              saleId: Value(requestId),
              date: day,
            ),
          );
    }

    await _db
        .into(_db.payments)
        .insert(
          PaymentsCompanion.insert(
            saleId: requestId,
            date: day,
            method: method,
            amount: totals.total,
            given: Value(given),
          ),
        );

    final number = await nextReceiptNumber(_db);
    final receipt = await _db
        .into(_db.receipts)
        .insertReturning(
          ReceiptsCompanion.insert(number: number, saleId: requestId),
        );

    if (bookingId != null) {
      await (_db.update(_db.bookings)..where((b) => b.id.equals(bookingId)))
          .write(const BookingsCompanion(status: Value('done')));
    }

    return PaidSale(
      saleId: requestId,
      receiptNumber: number,
      receiptId: receipt.id,
      clockWentBack: await _wentBack(now, number),
    );
  });

  /// Everything the receipt widget shows for one receipt row.
  Future<ReceiptData> receipt(String receiptId) async {
    final rec = await (_db.select(
      _db.receipts,
    )..where((r) => r.id.equals(receiptId))).getSingle();
    final sale = await (_db.select(
      _db.sales,
    )..where((s) => s.id.equals(rec.saleId))).getSingle();
    final customer = await (_db.select(
      _db.customers,
    )..where((c) => c.id.equals(sale.customerId))).getSingle();
    final booking = sale.bookingId == null
        ? null
        : await (_db.select(
            _db.bookings,
          )..where((b) => b.id.equals(sale.bookingId!))).getSingleOrNull();
    final items =
        await (_db.select(_db.saleItems)
              ..where((i) => i.saleId.equals(sale.id) & i.active.equals(true))
              ..orderBy([
                (i) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
              ]))
            .get();
    final names = <String, String>{};
    for (final s in await _db.select(_db.staff).get()) {
      names[s.id] = s.name;
    }
    final pays =
        await (_db.select(_db.payments)
              ..where((p) => p.saleId.equals(sale.id))
              ..orderBy([
                (p) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
              ]))
            .get();
    // The first payment is the sale itself. Later rows are edits and
    // refunds (see CutRepo): they move what was handed over and what was
    // paid, so given minus total is the change and total minus paid is owed.
    final first = pays.first;
    final paid = pays.fold<int>(0, (a, p) => a + p.amount);
    // A sale as first paid shows what was handed over and its change. Once
    // edits or refunds changed the sale, the money paid is what counts.
    final untouched = pays.length == 1 && sale.total == first.amount;
    final given = untouched ? first.given : paid;
    final method = pays
        .lastWhere((p) => p.amount > 0, orElse: () => first)
        .method;
    final settings = await SettingsRepo(_db).load();
    // The discount of the lines that are left: what they cost before
    // discount minus the sale total (a cancelled line took its part of it).
    final linesSum = items.fold<int>(0, (a, i) => a + i.price);
    final shown = linesSum > sale.total ? linesSum - sale.total : 0;
    return ReceiptData(
      salonName: settings.name,
      logo: settings.logo,
      phone: settings.phone,
      number: rec.number,
      replaces: rec.replaces,
      at: sale.at.toLocal(),
      customer: customer.name,
      bookingRef: booking?.ref,
      lines: [
        for (final i in items)
          ReceiptLine(
            name: i.name,
            amount: i.price,
            barber: i.kind == 'service' ? names[i.staffId] : null,
          ),
      ],
      discount: shown,
      total: sale.total,
      methodLabel: _methodLabels[method] ?? method,
      given: given,
      change: given > sale.total ? given - sale.total : 0,
      owed: sale.total > paid ? sale.total - paid : 0,
      showNumber: settings.printReceiptNumber,
    );
  }

  /// Saves the time this receipt was sent to the printer. The row stays.
  /// Returns false (and changes nothing) when no receipt has this id.
  Future<bool> markPrinted(String receiptId) async {
    final changed =
        await (_db.update(_db.receipts)..where((r) => r.id.equals(receiptId)))
            .write(ReceiptsCompanion(printedAt: Value(_clock.nowUtc())));
    return changed > 0;
  }

  SaleTotals _validate(
    List<CartItem> items,
    int discount,
    String method,
    int given,
  ) {
    if (items.isEmpty) throw const PaymentRefused(PayProblem.emptyCart);
    for (final i in items) {
      if (i.kind != 'service' && i.kind != 'product') {
        throw const PaymentRefused(PayProblem.badItem);
      }
      if (i.price < 0) throw const PaymentRefused(PayProblem.badPrice);
      if (i.kind == 'service' && i.staffId == null) {
        throw const PaymentRefused(PayProblem.missingBarber);
      }
    }
    final subtotal = items.fold<int>(0, (a, i) => a + i.price);
    if (discount < 0 || discount > subtotal) {
      throw const PaymentRefused(PayProblem.badDiscount);
    }
    if (!_methodLabels.containsKey(method)) {
      throw const PaymentRefused(PayProblem.badMethod);
    }
    final total = subtotal - discount;
    if (given < 0 || given < total) {
      throw const PaymentRefused(PayProblem.givenTooLow);
    }
    if (method != 'cash' && given != total) {
      throw const PaymentRefused(PayProblem.givenNotExact);
    }
    return totalsOf(
      [for (final i in items) i.price],
      discount: discount,
      given: given,
    );
  }

  /// The answer of an earlier call with this id, or null.
  Future<PaidSale?> _paidSale(String saleId) async {
    final sale = await (_db.select(
      _db.sales,
    )..where((s) => s.id.equals(saleId))).getSingleOrNull();
    if (sale == null) return null;
    // The first receipt only: a replacement receipt (replaces set, Task 9)
    // also belongs to this sale.
    final rec = await (_db.select(
      _db.receipts,
    )..where((r) => r.saleId.equals(saleId) & r.replaces.isNull())).getSingle();
    return PaidSale(
      saleId: saleId,
      receiptNumber: rec.number,
      receiptId: rec.id,
      clockWentBack: await _wentBack(sale.at, rec.number),
    );
  }

  /// True when a sale with a smaller receipt number has a later time.
  Future<bool> _wentBack(DateTime at, String number) async {
    final mine = int.parse(number);
    final rows =
        await (_db.select(_db.sales).join([
              innerJoin(
                _db.receipts,
                _db.receipts.saleId.equalsExp(_db.sales.id),
              ),
            ])..where(
              _db.sales.at.isBiggerThanValue(at.toUtc().millisecondsSinceEpoch),
            ))
            .get();
    return rows.any((r) {
      final other = int.tryParse(r.readTable(_db.receipts).number);
      return other != null && other < mine;
    });
  }
}

/// Raises the receipt counter row and returns the new number, at least 4
/// digits. Runs inside the caller's transaction, so a failed payment or edit
/// gives the number back. The one place numbers are made: [SaleRepo.pay] and
/// the cut edits both use it.
Future<String> nextReceiptNumber(AppDb db) async {
  final last = await receiptCounterOf(db);
  final next = last + 1;
  await writeSetting(db, _counterKey, '$next');
  return next.toString().padLeft(4, '0');
}

/// The last receipt number issued in [db] (the saved counter, or the number
/// of receipts when no counter was saved yet).
Future<int> receiptCounterOf(AppDb db) async {
  final saved = int.tryParse(await readSetting(db, _counterKey) ?? '');
  return saved ?? await _receiptRows(db);
}

/// Raises the saved counter of [db] to at least [floor]; never lowers it.
/// A restore uses it so receipt numbers are not issued twice.
Future<void> raiseReceiptCounter(AppDb db, int floor) async {
  if (await receiptCounterOf(db) < floor) {
    await writeSetting(db, _counterKey, '$floor');
  }
}

Future<int> _receiptRows(AppDb db) async {
  final n = db.receipts.id.count();
  final row = await (db.selectOnly(db.receipts)..addColumns([n])).getSingle();
  return row.read(n) ?? 0;
}
