import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../core/payout.dart';
import '../core/sale_math.dart';
import '../db/app_db.dart' hide PayRule;
import 'customer_repo.dart';
import 'sale_repo.dart';
import 'settings_repo.dart';
import 'staff_repo.dart';

/// What the cuts list is narrowed to. Every field is optional, and all the
/// ones that are set must match. Dates are work days (`YYYY-MM-DD`), both
/// ends included. [status] is `saved` or `cancelled`. [search] looks in the
/// customer name and in every receipt number of the sale. [edited] keeps only
/// cuts that were changed (true) or never changed (false). Prices are
/// piastres.
class CutFilter {
  const CutFilter({
    this.fromDate,
    this.toDate,
    this.staffId,
    this.serviceId,
    this.method,
    this.status,
    this.search,
    this.minPrice,
    this.maxPrice,
    this.edited,
  });

  final String? fromDate, toDate, staffId, serviceId, method, status, search;
  final int? minPrice, maxPrice;
  final bool? edited;
}

enum CutSort {
  date,
  time,
  customer,
  barber,
  service,
  price,
  share,
  method,
  receipt,
}

/// One line of the cuts list.
class CutRow {
  const CutRow({
    required this.id,
    required this.saleId,
    required this.saleItemId,
    required this.date,
    required this.at,
    required this.customerName,
    required this.staffId,
    required this.staffName,
    required this.serviceId,
    required this.serviceName,
    required this.price,
    required this.share,
    required this.method,
    required this.receiptNumber,
    required this.status,
    required this.edited,
    this.discount = 0,
  });

  final String id, saleId, saleItemId;

  /// Work day.
  final String date;

  /// When the cut was made (UTC).
  final DateTime at;
  final String customerName;
  final String staffId, staffName;
  final String serviceId, serviceName;

  /// Price before discount, and the barber's share of it (piastres).
  final int price, share;

  /// This cut's part of the sale's discount (by price, rounded down). The
  /// price after discount is `price - discount`. The share does not use it.
  final int discount;

  /// How the sale is paid now (after any method change).
  final String method;

  /// The newest receipt of the sale, text such as `0042`.
  final String receiptNumber;

  /// `saved` or `cancelled`.
  final String status;
  final bool edited;
}

/// Totals of the cuts that match a filter. Cancelled cuts are never counted.
/// [income] adds the cut prices before discount, [shares] the barbers'
/// shares, and [salon] is the difference. [incomeNet] and [salonNet] are the
/// same after each cut's part of the discount (the shares stay as they are).
class CutTotals {
  const CutTotals({
    required this.count,
    required this.income,
    required this.shares,
    required this.salon,
    this.incomeNet = 0,
    this.salonNet = 0,
  });

  final int count, income, shares, salon, incomeNet, salonNet;
}

/// The new values of a cut. Every field is given, so a field the user did
/// not touch is passed as it is now. [date] is a work day, [minuteOfDay] is
/// local time from 0 to 1439 (an hour before the day start belongs to the
/// next calendar day).
class CutEdit {
  const CutEdit({
    required this.customerName,
    required this.staffId,
    required this.serviceId,
    required this.date,
    required this.method,
    required this.price,
    required this.minuteOfDay,
  });

  final String customerName, staffId, serviceId, date, method;
  final int price, minuteOfDay;
}

/// One field that an edit changes. [field] is the key of the [CutEdit] field
/// (`customerName`, `staffId`, `serviceId`, `date`, `method`, `price`,
/// `minuteOfDay`). The screen maps it to Arabic.
class FieldChange {
  const FieldChange(this.field, this.oldValue, this.newValue);

  final String field;
  final Object? oldValue, newValue;
}

/// What an edit would do. [totalDiff] is the change of the sale total,
/// [shareDiff] the change of the barber's share (both piastres, may be
/// negative).
class EditPreview {
  const EditPreview({
    required this.changes,
    required this.totalDiff,
    required this.shareDiff,
  });

  final List<FieldChange> changes;
  final int totalDiff, shareDiff;
}

sealed class EditResult {
  const EditResult();
}

/// The change was saved. [newReceiptNumber] and [newReceiptId] are set only
/// when a replacement receipt was made.
final class Edited extends EditResult {
  const Edited(this.newReceiptNumber, {this.newReceiptId});

  final String? newReceiptNumber;
  final String? newReceiptId;
}

/// Nothing was changed. [message] is one of the [EditProblem] keys (the
/// screen turns it into Arabic).
final class NotEdited extends EditResult {
  const NotEdited(this.message);

  final String message;
}

/// The [NotEdited.message] keys.
abstract final class EditProblem {
  static const reasonTooShort = 'reasonTooShort';
  static const noChange = 'noChange';
  static const cutCancelled = 'cutCancelled';
  static const badPrice = 'badPrice';
  static const badTime = 'badTime';
  static const badValue = 'badValue';
  static const notFound = 'notFound';
  static const notAProduct = 'notAProduct';
  static const alreadyRefunded = 'alreadyRefunded';
}

const _methods = {'cash', 'card', 'instapay', 'wallet'};
final _allDigits = RegExp(r'^\d+$');
String _noZeros(String n) => n.replaceFirst(RegExp(r'^0+'), '');
final _dayText = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// The cuts list, and edits, cancels and product refunds.
///
/// Nothing is ever deleted or overwritten in the money rows: an edit adds
/// payment rows dated today, writes the old and new values to `cutHistory`
/// and changes the cut. The admin password is checked by the screen, not here.
class CutRepo {
  CutRepo(this._db, this._clock, this._staff);

  final AppDb _db;
  final Clock _clock;
  final StaffRepo _staff;

  /// The cuts that match [filter], newest data first or last as [sort] and
  /// [ascending] say. Emits again whenever a cut, sale, payment, receipt,
  /// customer, barber or service changes. Cancelled cuts are listed.
  Stream<List<CutRow>> watch(
    CutFilter filter,
    CutSort sort, {
    bool ascending = true,
  }) => _db
      .customSelect(
        'SELECT 1',
        readsFrom: {
          _db.cuts,
          _db.sales,
          _db.customers,
          _db.staff,
          _db.services,
          _db.payments,
          _db.receipts,
        },
      )
      .watch()
      .asyncMap((_) => _load(filter, sort, ascending));

  /// The same list as [watch] gives first, read once. Screens use it so no
  /// database stream is left running.
  Future<List<CutRow>> list(
    CutFilter filter,
    CutSort sort, {
    bool ascending = true,
  }) => _load(filter, sort, ascending);

  /// Totals of the matching cuts, skipping cancelled ones whatever [filter]
  /// says. A Future: it reads the database.
  Future<CutTotals> totals(CutFilter filter) async {
    final rows = await _load(filter, CutSort.date, true);
    var count = 0, income = 0, shares = 0, discount = 0;
    for (final r in rows) {
      if (r.status == 'cancelled') continue;
      count++;
      income += r.price;
      shares += r.share;
      discount += r.discount;
    }
    return CutTotals(
      count: count,
      income: income,
      shares: shares,
      salon: income - shares,
      incomeNet: income - discount,
      salonNet: income - discount - shares,
    );
  }

  /// What [edit] would change. Writes nothing. Empty (no changes, both
  /// differences 0) when the edit could not be made.
  Future<EditPreview> preview(String id, CutEdit e) async {
    final plan = await _plan(id, e);
    if (plan is! _Plan) {
      return const EditPreview(changes: [], totalDiff: 0, shareDiff: 0);
    }
    return EditPreview(
      changes: plan.changes,
      totalDiff: plan.newTotal - plan.sale.total,
      shareDiff: plan.newShare - plan.cut.share,
    );
  }

  /// Changes a cut. One transaction: the cut, its sale line and total, the
  /// history row, the payment rows and the optional receipt all happen, or
  /// none does.
  ///
  /// [settled] true: the customer pays or is paid back the difference now
  /// (a payment row dated today). False: no payment, the receipt shows what
  /// is owed. A change of [CutEdit.method] always moves the money already
  /// paid (minus it in the old method, plus it in the new one).
  /// [newReceipt] adds a receipt that replaces the sale's latest one. The
  /// sale's own time (sale.at) is never changed, so a replacement receipt
  /// prints the sale's original time.
  Future<EditResult> edit(
    String id,
    CutEdit e, {
    required String reason,
    required bool settled,
    required bool newReceipt,
  }) => _db.transaction<EditResult>(() async {
    if (!_reasonOk(reason)) return const NotEdited(EditProblem.reasonTooShort);
    final plan = await _plan(id, e);
    if (plan is! _Plan) return NotEdited(plan as String);

    final today = await workDayNow(_db, _clock);
    final cut = plan.cut;
    final sale = plan.sale;

    var customerId = cut.customerId;
    if (plan.customerChanged) {
      customerId = (await CustomerRepo(
        _db,
      ).findOrCreate(name: e.customerName.trim())).id;
    }

    await (_db.update(_db.cuts)..where((c) => c.id.equals(id))).write(
      CutsCompanion(
        customerId: Value(customerId),
        staffId: Value(e.staffId),
        serviceId: Value(e.serviceId),
        price: Value(e.price),
        share: Value(plan.newShare),
        ruleJson: Value(plan.newRuleJson),
        date: Value(e.date),
        at: Value(plan.newAt),
        edited: const Value(true),
      ),
    );
    await (_db.update(
      _db.saleItems,
    )..where((i) => i.id.equals(cut.saleItemId))).write(
      SaleItemsCompanion(
        refId: Value(e.serviceId),
        name: Value(plan.newServiceName),
        price: Value(e.price),
        staffId: Value(e.staffId),
      ),
    );
    await _writeSale(
      sale.id,
      total: plan.newTotal,
      customerId: plan.customerChanged ? customerId : null,
    );
    if (plan.customerChanged) {
      await (_db.update(_db.cuts)..where((c) => c.saleId.equals(sale.id)))
          .write(CutsCompanion(customerId: Value(customerId)));
    }

    final diff = plan.newTotal - sale.total;
    final pays = await _payments(sale.id);
    final heldBy = _held(pays);
    final oldMethod = _currentMethod(pays);
    if (e.method != oldMethod) {
      var net = 0;
      for (final m in heldBy.entries) {
        if (m.value == 0) continue;
        net += m.value;
        await _addPayment(sale.id, today, m.key, -m.value);
      }
      final into =
          net + (settled ? _settleAmount(diff, net, plan.newTotal) : 0);
      if (into != 0) await _addPayment(sale.id, today, e.method, into);
    } else if (settled) {
      final amount = _settleAmount(diff, _sum(pays), plan.newTotal);
      if (amount != 0) await _addPayment(sale.id, today, oldMethod, amount);
    }

    await _writeHistory(
      id,
      reason,
      plan.oldSnapshot,
      _snapshot(
        customerName: e.customerName.trim(),
        staffId: e.staffId,
        serviceId: e.serviceId,
        date: e.date,
        method: e.method,
        price: e.price,
        minuteOfDay: e.minuteOfDay,
        share: plan.newShare,
        status: 'saved',
      ),
    );

    if (!newReceipt) return const Edited(null);
    final last = await _latestReceipt(sale.id);
    final number = await nextReceiptNumber(_db);
    final fresh = await _db
        .into(_db.receipts)
        .insertReturning(
          ReceiptsCompanion.insert(
            number: number,
            saleId: sale.id,
            replaces: Value(last?.number),
          ),
        );
    return Edited(number, newReceiptId: fresh.id);
  });

  /// Cancels a cut. The row stays (status `cancelled`) and its history keeps
  /// the old values. The sale total goes down by the cut's price minus its
  /// part of the discount (split by price, so the total never goes below 0)
  /// and the drop is paid back as a refund row dated today in the sale's
  /// current method.
  Future<EditResult> cancel(String id, {required String reason}) =>
      _db.transaction<EditResult>(() async {
        if (!_reasonOk(reason)) {
          return const NotEdited(EditProblem.reasonTooShort);
        }
        final cut = await _cut(id);
        if (cut == null) return const NotEdited(EditProblem.notFound);
        if (cut.status == 'cancelled') {
          return const NotEdited(EditProblem.cutCancelled);
        }
        final item = await _item(cut.saleItemId);
        final sale = await _sale(cut.saleId);
        final old = await _snapshotOf(cut, sale);

        final refund = await _removeLine(sale, item!);
        await (_db.update(_db.cuts)..where((c) => c.id.equals(id))).write(
          const CutsCompanion(status: Value('cancelled'), edited: Value(true)),
        );
        await _writeHistory(id, reason, old, {...old, 'status': 'cancelled'});
        await _refundPayment(sale.id, refund);
        return const Edited(null);
      });

  /// Every change made to the cut, oldest first.
  Future<List<CutHistoryData>> history(String id) =>
      (_db.select(_db.cutHistory)
            ..where((h) => h.cutId.equals(id))
            ..orderBy([
              (h) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
          .get();

  /// Takes a sold product back: 1 returns to stock, the sale loses the line
  /// (its total drops, with the discount split as in [cancel]) and the drop
  /// is paid back as a refund row dated today. The line is switched off, so a
  /// second refund of the same item is [NotEdited].
  Future<EditResult> refundProduct(
    String saleItemId, {
    required String reason,
  }) => _db.transaction<EditResult>(() async {
    if (!_reasonOk(reason)) {
      return const NotEdited(EditProblem.reasonTooShort);
    }
    final item = await _item(saleItemId);
    if (item == null) return const NotEdited(EditProblem.notFound);
    if (item.kind != 'product') {
      return const NotEdited(EditProblem.notAProduct);
    }
    if (!item.active) return const NotEdited(EditProblem.alreadyRefunded);
    final sale = await _sale(item.saleId);
    final today = await workDayNow(_db, _clock);

    final refund = await _removeLine(sale, item);
    await _db
        .into(_db.stockMoves)
        .insert(
          StockMovesCompanion.insert(
            productId: item.refId,
            qty: 1,
            reason: 'refund: ${reason.trim()}',
            saleId: Value(sale.id),
            date: today,
          ),
        );
    await _refundPayment(sale.id, refund);
    return const Edited(null);
  });

  // ---- reading --------------------------------------------------------

  Future<List<CutRow>> _load(CutFilter f, CutSort sort, bool ascending) async {
    final c = _db.cuts;
    final q = _db.select(c).join([
      innerJoin(_db.customers, _db.customers.id.equalsExp(c.customerId)),
      innerJoin(_db.staff, _db.staff.id.equalsExp(c.staffId)),
      innerJoin(_db.services, _db.services.id.equalsExp(c.serviceId)),
    ]);
    final w = <Expression<bool>>[];
    if (f.fromDate != null) w.add(c.date.isBiggerOrEqualValue(f.fromDate!));
    if (f.toDate != null) w.add(c.date.isSmallerOrEqualValue(f.toDate!));
    if (f.staffId != null) w.add(c.staffId.equals(f.staffId!));
    if (f.serviceId != null) w.add(c.serviceId.equals(f.serviceId!));
    if (f.status != null) w.add(c.status.equals(f.status!));
    if (f.edited != null) w.add(c.edited.equals(f.edited!));
    if (f.minPrice != null) w.add(c.price.isBiggerOrEqualValue(f.minPrice!));
    if (f.maxPrice != null) w.add(c.price.isSmallerOrEqualValue(f.maxPrice!));
    if (w.isNotEmpty) q.where(w.reduce((a, b) => a & b));
    final found = await q.get();

    final receipts = <String, List<String>>{};
    for (final r
        in await (_db.select(_db.receipts)..orderBy([
              (r) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
            .get()) {
      (receipts[r.saleId] ??= []).add(r.number);
    }
    final methods = <String, String>{};
    final payRows =
        await (_db.select(_db.payments)..orderBy([
              (p) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
            .get();
    final bySale = <String, List<Payment>>{};
    for (final p in payRows) {
      (bySale[p.saleId] ??= []).add(p);
    }
    bySale.forEach((k, v) => methods[k] = _currentMethod(v));

    final lineDiscount = await _lineDiscounts();

    final needle = f.search?.trim().toLowerCase();
    final rows = <CutRow>[];
    for (final r in found) {
      final cut = r.readTable(c);
      final name = r.readTable(_db.customers).name;
      final numbers = receipts[cut.saleId] ?? const <String>[];
      final method = methods[cut.saleId] ?? 'cash';
      if (f.method != null && f.method != method) continue;
      if (needle != null && needle.isNotEmpty) {
        // Digits find a receipt number exactly (leading zeros ignored),
        // anything else finds a customer name.
        final hit = _allDigits.hasMatch(needle)
            ? numbers.any((n) => _noZeros(n) == _noZeros(needle))
            : name.toLowerCase().contains(needle);
        if (!hit) continue;
      }
      rows.add(
        CutRow(
          id: cut.id,
          saleId: cut.saleId,
          saleItemId: cut.saleItemId,
          date: cut.date,
          at: cut.at,
          customerName: name,
          staffId: cut.staffId,
          staffName: r.readTable(_db.staff).name,
          serviceId: cut.serviceId,
          serviceName: r.readTable(_db.services).name,
          price: cut.price,
          share: cut.share,
          method: method,
          receiptNumber: numbers.isEmpty ? '' : numbers.last,
          status: cut.status,
          edited: cut.edited,
          discount: lineDiscount[cut.saleItemId] ?? 0,
        ),
      );
    }

    final dayStart =
        int.tryParse(await readSetting(_db, 'dayStartMinute') ?? '') ?? 360;
    int minuteKey(CutRow r) {
      final l = r.at.toLocal();
      final m = l.hour * 60 + l.minute;
      return m < dayStart ? m + 1440 : m;
    }

    int cmp(CutRow a, CutRow b) {
      final by = switch (sort) {
        CutSort.date => a.date.compareTo(b.date),
        CutSort.time => minuteKey(a).compareTo(minuteKey(b)),
        CutSort.customer => a.customerName.toLowerCase().compareTo(
          b.customerName.toLowerCase(),
        ),
        CutSort.barber => a.staffName.toLowerCase().compareTo(
          b.staffName.toLowerCase(),
        ),
        CutSort.service => a.serviceName.toLowerCase().compareTo(
          b.serviceName.toLowerCase(),
        ),
        CutSort.price => a.price.compareTo(b.price),
        CutSort.share => a.share.compareTo(b.share),
        CutSort.method => a.method.compareTo(b.method),
        // Numbers are text: compare as numbers (10000 after 9999).
        CutSort.receipt => _num(
          a.receiptNumber,
        ).compareTo(_num(b.receiptNumber)),
      };
      if (by != 0) return by;
      final byAt = a.at.compareTo(b.at);
      return byAt != 0 ? byAt : a.id.compareTo(b.id);
    }

    rows.sort((a, b) => ascending ? cmp(a, b) : cmp(b, a));
    return rows;
  }

  int _num(String n) => int.tryParse(n) ?? -1;

  // ---- planning an edit ----------------------------------------------

  /// A [_Plan], or a [EditProblem] key (String) when the edit cannot be
  /// made. Reads only.
  Future<Object> _plan(String id, CutEdit e) async {
    final cut = await _cut(id);
    if (cut == null) return EditProblem.notFound;
    if (cut.status == 'cancelled') return EditProblem.cutCancelled;
    if (e.price < 0) return EditProblem.badPrice;
    if (e.minuteOfDay < 0 || e.minuteOfDay > 1439) return EditProblem.badTime;
    if (e.customerName.trim().isEmpty ||
        !_methods.contains(e.method) ||
        !_validDay(e.date)) {
      return EditProblem.badValue;
    }
    final staff = await (_db.select(
      _db.staff,
    )..where((s) => s.id.equals(e.staffId))).getSingleOrNull();
    final service = await (_db.select(
      _db.services,
    )..where((s) => s.id.equals(e.serviceId))).getSingleOrNull();
    if (staff == null || service == null) return EditProblem.badValue;

    final sale = await _sale(cut.saleId);
    final item = (await _item(cut.saleItemId))!;
    final customer = await (_db.select(
      _db.customers,
    )..where((c) => c.id.equals(cut.customerId))).getSingle();
    final method = _currentMethod(await _payments(sale.id));
    final dayStart =
        int.tryParse(await readSetting(_db, 'dayStartMinute') ?? '') ?? 360;
    final oldLocal = cut.at.toLocal();
    final oldMinute = oldLocal.hour * 60 + oldLocal.minute;

    final changes = <FieldChange>[
      if (customer.name != e.customerName.trim())
        FieldChange('customerName', customer.name, e.customerName.trim()),
      if (cut.staffId != e.staffId)
        FieldChange('staffId', cut.staffId, e.staffId),
      if (cut.serviceId != e.serviceId)
        FieldChange('serviceId', cut.serviceId, e.serviceId),
      if (cut.date != e.date) FieldChange('date', cut.date, e.date),
      if (method != e.method) FieldChange('method', method, e.method),
      if (cut.price != e.price) FieldChange('price', cut.price, e.price),
      if (oldMinute != e.minuteOfDay)
        FieldChange('minuteOfDay', oldMinute, e.minuteOfDay),
    ];
    if (changes.isEmpty) return EditProblem.noChange;

    final staffChanged = cut.staffId != e.staffId;
    final today = await workDayNow(_db, _clock);
    // A new barber is paid by his rule from today; the same barber keeps the
    // rule copied into the cut.
    final rule = staffChanged
        ? await _staff.ruleOn(e.staffId, today)
        : PayRule.fromJson(cut.ruleJson);
    final newRuleJson = staffChanged ? rule.toJson() : cut.ruleJson;
    final newShare = staffChanged || cut.price != e.price
        ? shareOf(rule, e.price)
        : cut.share;

    final subtotal = await _subtotal(sale.id) - item.price + e.price;
    final applied = discountOnActive(
      discount: sale.discount,
      active: subtotal,
      all: await _allSubtotal(sale.id) - item.price + e.price,
    );

    var newAt = cut.at;
    if (cut.date != e.date || oldMinute != e.minuteOfDay) {
      final d = DateTime.parse(e.date);
      final extraDay = e.minuteOfDay < dayStart ? 1 : 0;
      newAt = DateTime(
        d.year,
        d.month,
        d.day + extraDay,
        e.minuteOfDay ~/ 60,
        e.minuteOfDay % 60,
      ).toUtc();
    }

    return _Plan(
      cut: cut,
      sale: sale,
      changes: changes,
      customerChanged: customer.name != e.customerName.trim(),
      newShare: newShare,
      newRuleJson: newRuleJson,
      newTotal: subtotal - applied,
      newAt: newAt,
      newServiceName: service.name,
      oldSnapshot: _snapshot(
        customerName: customer.name,
        staffId: cut.staffId,
        serviceId: cut.serviceId,
        date: cut.date,
        method: method,
        price: cut.price,
        minuteOfDay: oldMinute,
        share: cut.share,
        status: cut.status,
      ),
    );
  }

  bool _validDay(String d) {
    if (!_dayText.hasMatch(d)) return false;
    final p = DateTime.tryParse(d);
    return p != null && p.toIso8601String().startsWith(d);
  }

  bool _reasonOk(String r) => r.trim().length >= 3;

  // ---- writing helpers ------------------------------------------------

  Map<String, Object?> _snapshot({
    required String customerName,
    required String staffId,
    required String serviceId,
    required String date,
    required String method,
    required int price,
    required int minuteOfDay,
    required int share,
    required String status,
  }) => {
    'customerName': customerName,
    'staffId': staffId,
    'serviceId': serviceId,
    'date': date,
    'method': method,
    'price': price,
    'minuteOfDay': minuteOfDay,
    'share': share,
    'status': status,
  };

  Future<Map<String, Object?>> _snapshotOf(Cut cut, Sale sale) async {
    final customer = await (_db.select(
      _db.customers,
    )..where((c) => c.id.equals(cut.customerId))).getSingle();
    final l = cut.at.toLocal();
    return _snapshot(
      customerName: customer.name,
      staffId: cut.staffId,
      serviceId: cut.serviceId,
      date: cut.date,
      method: _currentMethod(await _payments(sale.id)),
      price: cut.price,
      minuteOfDay: l.hour * 60 + l.minute,
      share: cut.share,
      status: cut.status,
    );
  }

  Future<void> _writeHistory(
    String cutId,
    String reason,
    Map<String, Object?> oldValues,
    Map<String, Object?> newValues,
  ) => _db
      .into(_db.cutHistory)
      .insert(
        CutHistoryCompanion.insert(
          cutId: cutId,
          at: _clock.nowUtc(),
          reason: reason.trim(),
          oldJson: jsonEncode(oldValues),
          newJson: jsonEncode(newValues),
        ),
      );

  Future<void> _writeSale(
    String saleId, {
    required int total,
    String? customerId,
  }) => (_db.update(_db.sales)..where((s) => s.id.equals(saleId))).write(
    SalesCompanion(
      total: Value(total),
      customerId: customerId == null ? const Value.absent() : Value(customerId),
    ),
  );

  /// Switches the sale line off and lowers the sale total. The agreed
  /// discount stays on the sale; the line takes its part of it along (the
  /// discount is split by line price, see [discountOnActive]). Returns the amount to pay back: old total minus new total, but
  /// never more than what was really paid beyond the new total.
  Future<int> _removeLine(Sale sale, SaleItem item) async {
    await (_db.update(_db.saleItems)..where((i) => i.id.equals(item.id))).write(
      const SaleItemsCompanion(active: Value(false)),
    );
    final subtotal = await _subtotal(sale.id);
    final applied = discountOnActive(
      discount: sale.discount,
      active: subtotal,
      all: await _allSubtotal(sale.id),
    );
    final total = subtotal - applied;
    await _writeSale(sale.id, total: total);
    final paid = _sum(await _payments(sale.id));
    return _settleAmount(total - sale.total, paid, total).abs();
  }

  int _sum(List<Payment> pays) => pays.fold<int>(0, (a, p) => a + p.amount);

  /// The payment that settles a total change of [diff] now. A rise is the
  /// whole rise. A drop pays back only the money really received beyond the
  /// new total ([paid] is the net of all payment rows), so an earlier unpaid
  /// debt is never refunded.
  int _settleAmount(int diff, int paid, int newTotal) {
    if (diff >= 0) return diff;
    final back = paid - newTotal;
    final cap = back > 0 ? back : 0;
    return -(-diff < cap ? -diff : cap);
  }

  Future<void> _refundPayment(String saleId, int amount) async {
    if (amount <= 0) return;
    final today = await workDayNow(_db, _clock);
    await _addPayment(
      saleId,
      today,
      _currentMethod(await _payments(saleId)),
      -amount,
    );
  }

  Future<void> _addPayment(
    String saleId,
    String date,
    String method,
    int amount,
  ) => _db
      .into(_db.payments)
      .insert(
        PaymentsCompanion.insert(
          saleId: saleId,
          date: date,
          method: method,
          amount: amount,
          given: Value(amount > 0 ? amount : 0),
        ),
      );

  // ---- small reads ----------------------------------------------------

  Future<Cut?> _cut(String id) =>
      (_db.select(_db.cuts)..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<Sale> _sale(String id) =>
      (_db.select(_db.sales)..where((s) => s.id.equals(id))).getSingle();

  Future<SaleItem?> _item(String id) => (_db.select(
    _db.saleItems,
  )..where((i) => i.id.equals(id))).getSingleOrNull();

  Future<int> _subtotal(String saleId) async {
    final items = await (_db.select(
      _db.saleItems,
    )..where((i) => i.saleId.equals(saleId) & i.active.equals(true))).get();
    return items.fold<int>(0, (a, i) => a + i.price);
  }

  /// The part of the sale discount each line carries, by sale item id.
  /// A sale's discount that applies now (see [discountOnActive]) is handed
  /// out over its lines that are left, by price, with the rounding spread so
  /// the parts add up to exactly that discount. Cancelled lines carry 0.
  Future<Map<String, int>> _lineDiscounts() async {
    final discounts = <String, int>{
      for (final s in await _db.select(_db.sales).get()) s.id: s.discount,
    };
    final bySale = <String, List<SaleItem>>{};
    for (final i
        in await (_db.select(_db.saleItems)..orderBy([
              (i) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
            .get()) {
      (bySale[i.saleId] ??= []).add(i);
    }
    final out = <String, int>{};
    bySale.forEach((saleId, items) {
      final all = items.fold<int>(0, (a, i) => a + i.price);
      final active = items.where((i) => i.active).toList();
      final left = active.fold<int>(0, (a, i) => a + i.price);
      final applied = discountOnActive(
        discount: discounts[saleId] ?? 0,
        active: left,
        all: all,
      );
      var before = 0, prefix = 0;
      for (final i in active) {
        prefix += i.price;
        final upTo = left <= 0 ? 0 : applied * prefix ~/ left;
        out[i.id] = upTo - before;
        before = upTo;
      }
    });
    return out;
  }

  /// Every line of the sale before discount, cancelled ones too.
  Future<int> _allSubtotal(String saleId) async {
    final items = await (_db.select(
      _db.saleItems,
    )..where((i) => i.saleId.equals(saleId))).get();
    return items.fold<int>(0, (a, i) => a + i.price);
  }

  Future<List<Payment>> _payments(String saleId) =>
      (_db.select(_db.payments)
            ..where((p) => p.saleId.equals(saleId))
            ..orderBy([
              (p) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
          .get();

  /// The method of the latest payment that took money.
  String _currentMethod(List<Payment> pays) {
    for (final p in pays.reversed) {
      if (p.amount > 0) return p.method;
    }
    return pays.isEmpty ? 'cash' : pays.first.method;
  }

  /// Net money held per method.
  Map<String, int> _held(List<Payment> pays) {
    final out = <String, int>{};
    for (final p in pays) {
      out[p.method] = (out[p.method] ?? 0) + p.amount;
    }
    return out;
  }

  Future<Receipt?> _latestReceipt(String saleId) =>
      (_db.select(_db.receipts)
            ..where((r) => r.saleId.equals(saleId))
            ..orderBy([
              (r) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
            ])
            ..limit(1))
          .getSingleOrNull();
}

/// What an edit will do, worked out before anything is written.
class _Plan {
  const _Plan({
    required this.cut,
    required this.sale,
    required this.changes,
    required this.customerChanged,
    required this.newShare,
    required this.newRuleJson,
    required this.newTotal,
    required this.newAt,
    required this.newServiceName,
    required this.oldSnapshot,
  });

  final Cut cut;
  final Sale sale;
  final List<FieldChange> changes;
  final bool customerChanged;
  final int newShare, newTotal;
  final String newRuleJson, newServiceName;
  final DateTime newAt;
  final Map<String, Object?> oldSnapshot;
}
