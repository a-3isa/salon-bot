// ignore_for_file: recursive_getters (drift reads the column in its own check)

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'app_db.dart';

const _uuid = Uuid();

/// A fresh random (v4) row id.
String newRowId() => _uuid.v4();

/// A UTC time kept as integer milliseconds since 1970, read back as UTC.
class UtcMillis extends TypeConverter<DateTime, int> {
  const UtcMillis();

  @override
  DateTime fromSql(int fromDb) =>
      DateTime.fromMillisecondsSinceEpoch(fromDb, isUtc: true);

  @override
  int toSql(DateTime value) => value.toUtc().millisecondsSinceEpoch;
}

/// Now as UTC milliseconds since 1970.
int nowMillis() => DateTime.now().toUtc().millisecondsSinceEpoch;

/// The four columns every table has. The tenant comes from the one salon the
/// process works for. `updatedAt` is also moved by a trigger (see AppDb).
mixin CommonColumns on Table {
  TextColumn get id => text().clientDefault(newRowId)();
  TextColumn get tenantId => text().clientDefault(() => AppDb.currentTenant)();
  IntColumn get createdAt =>
      integer().clientDefault(nowMillis).map(const UtcMillis())();
  IntColumn get updatedAt =>
      integer().clientDefault(nowMillis).map(const UtcMillis())();

  @override
  Set<Column<Object>>? get primaryKey => {id};
}

class Settings extends Table with CommonColumns {
  @override
  String get tableName => 'settings';

  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {tenantId, key},
  ];
}

class Staff extends Table with CommonColumns {
  @override
  String get tableName => 'staff';

  TextColumn get kind => text().check(kind.isIn(const ['barber', 'worker']))();
  TextColumn get name => text()();
  TextColumn get role => text()();
  TextColumn get workHours => text()();

  /// 0 = Sunday.
  IntColumn get weeklyOff => integer().check(weeklyOff.isBetweenValues(0, 6))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  TextColumn get hiredMonth => text()();
  TextColumn get leftMonth => text().nullable()();
}

class StaffDays extends Table with CommonColumns {
  @override
  String get tableName => 'staffDays';

  TextColumn get staffId => text().references(Staff, #id)();
  TextColumn get date => text()();

  /// Unmarking a day sets this, the row is never deleted.
  BoolColumn get off => boolean().withDefault(const Constant(false))();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {tenantId, staffId, date},
  ];
}

class PayRules extends Table with CommonColumns {
  @override
  String get tableName => 'payRules';

  TextColumn get staffId => text().references(Staff, #id)();
  TextColumn get fromDate => text()();
  TextColumn get json => text()();
}

class Services extends Table with CommonColumns {
  @override
  String get tableName => 'services';

  TextColumn get name => text()();
  IntColumn get price => integer().nullable()();
  BoolColumn get showInApp => boolean().withDefault(const Constant(true))();
  BoolColumn get showInBot => boolean().withDefault(const Constant(true))();
  IntColumn get sort => integer().withDefault(const Constant(0))();
}

class Products extends Table with CommonColumns {
  @override
  String get tableName => 'products';

  TextColumn get name => text()();
  IntColumn get minQty => integer().withDefault(const Constant(0))();
  IntColumn get buyPrice => integer()();
  IntColumn get sellPrice => integer()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

class Customers extends Table with CommonColumns {
  @override
  String get tableName => 'customers';

  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get whatsappId => text().nullable()();
}

class StockMoves extends Table with CommonColumns {
  @override
  String get tableName => 'stockMoves';

  TextColumn get productId => text().references(Products, #id)();
  IntColumn get qty => integer()();
  TextColumn get reason => text()();
  TextColumn get saleId => text().nullable().references(Sales, #id)();
  TextColumn get date => text()();
}

class Bookings extends Table with CommonColumns {
  @override
  String get tableName => 'bookings';

  TextColumn get ref => text()();
  TextColumn get customerId => text().references(Customers, #id)();
  TextColumn get staffId => text().references(Staff, #id)();
  TextColumn get date => text()();

  /// Index of the booking window of that day.
  IntColumn get window => integer()();

  /// JSON list of service ids.
  TextColumn get serviceIds => text()();
  TextColumn get source => text().check(source.isIn(const ['bot', 'desk']))();
  BoolColumn get walkIn => boolean().withDefault(const Constant(false))();
  TextColumn get status => text()
      .withDefault(const Constant('open'))
      .check(status.isIn(const ['open', 'done', 'cancelled']))();
  IntColumn get remindedAt => integer().nullable().map(const UtcMillis())();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {tenantId, ref},
  ];
}

class Sales extends Table with CommonColumns {
  @override
  String get tableName => 'sales';

  TextColumn get customerId => text().references(Customers, #id)();
  TextColumn get bookingId =>
      text().nullable().unique().references(Bookings, #id)();
  TextColumn get date => text()();
  IntColumn get at => integer().map(const UtcMillis())();
  IntColumn get discount => integer().withDefault(const Constant(0))();
  IntColumn get total => integer()();
}

class SaleItems extends Table with CommonColumns {
  @override
  String get tableName => 'saleItems';

  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get kind =>
      text().check(kind.isIn(const ['service', 'product']))();

  /// Id of the service or product (which table depends on [kind]).
  TextColumn get refId => text()();
  TextColumn get name => text()();
  IntColumn get price => integer()();
  TextColumn get staffId => text().nullable().references(Staff, #id)();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

class Payments extends Table with CommonColumns {
  @override
  String get tableName => 'payments';

  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get date => text()();
  TextColumn get method =>
      text().check(method.isIn(const ['cash', 'card', 'instapay', 'wallet']))();

  /// Plus for money taken, minus for money given back.
  IntColumn get amount => integer()();

  /// What the customer handed over (cash change is worked out from it).
  IntColumn get given => integer().withDefault(const Constant(0))();
}

class Cuts extends Table with CommonColumns {
  @override
  String get tableName => 'cuts';

  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get saleItemId => text().unique().references(SaleItems, #id)();
  TextColumn get customerId => text().references(Customers, #id)();
  TextColumn get staffId => text().references(Staff, #id)();
  TextColumn get serviceId => text().references(Services, #id)();
  IntColumn get price => integer()();
  IntColumn get share => integer()();
  TextColumn get ruleJson => text()();
  TextColumn get date => text()();
  IntColumn get at => integer().map(const UtcMillis())();
  TextColumn get status => text()
      .withDefault(const Constant('saved'))
      .check(status.isIn(const ['saved', 'cancelled']))();
  BoolColumn get edited => boolean().withDefault(const Constant(false))();
}

class CutHistory extends Table with CommonColumns {
  @override
  String get tableName => 'cutHistory';

  TextColumn get cutId => text().references(Cuts, #id)();
  IntColumn get at => integer().map(const UtcMillis())();
  TextColumn get reason => text()();
  TextColumn get oldJson => text()();
  TextColumn get newJson => text()();
}

class Receipts extends Table with CommonColumns {
  @override
  String get tableName => 'receipts';

  TextColumn get number => text()();
  TextColumn get saleId => text().references(Sales, #id)();

  /// Number of the receipt this one replaces.
  TextColumn get replaces => text().nullable()();
  IntColumn get printedAt => integer().nullable().map(const UtcMillis())();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {tenantId, number},
  ];
}

class Expenses extends Table with CommonColumns {
  @override
  String get tableName => 'expenses';

  TextColumn get date => text()();
  TextColumn get name => text()();
  IntColumn get amount => integer()();
  TextColumn get note => text().nullable()();
}

class Advances extends Table with CommonColumns {
  @override
  String get tableName => 'advances';

  TextColumn get staffId => text().references(Staff, #id)();
  TextColumn get date => text()();
  IntColumn get amount => integer()();
}

class SalaryPayments extends Table with CommonColumns {
  @override
  String get tableName => 'salaryPayments';

  TextColumn get staffId => text().references(Staff, #id)();
  TextColumn get month => text()();
  TextColumn get date => text()();
  IntColumn get amount => integer()();
}

class DayCloses extends Table with CommonColumns {
  @override
  String get tableName => 'dayCloses';

  TextColumn get date => text()();
  IntColumn get at => integer().map(const UtcMillis())();
  IntColumn get expected => integer()();
  IntColumn get counted => integer()();
  IntColumn get difference => integer()();
}

class AuditLog extends Table with CommonColumns {
  @override
  String get tableName => 'auditLog';

  IntColumn get at => integer().map(const UtcMillis())();
  TextColumn get action => text()();
  BoolColumn get ok => boolean()();
}
