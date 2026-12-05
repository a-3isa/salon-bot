import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../core/clock.dart';
import '../core/windows.dart';
import '../db/app_db.dart' hide PayRule;
import '../strings.dart';
import 'customer_repo.dart';
import 'settings_repo.dart';
import 'staff_repo.dart';

/// Makes a booking number such as `BK-123456`.
typedef RefGenerator = String Function();

final Random _secure = Random.secure();

/// `BK-` plus six random digits.
String randomBookingRef() =>
    'BK-${(_secure.nextInt(900000) + 100000).toString()}';

sealed class BookResult {
  const BookResult();
}

class Booked extends BookResult {
  const Booked(this.booking);
  final Booking booking;
}

/// The barber's window already holds [count] of [capacity] places.
class Full extends BookResult {
  const Full(this.count, this.capacity);
  final int count;
  final int capacity;
}

class BarberOff extends BookResult {
  const BarberOff();
}

class Invalid extends BookResult {
  const Invalid(this.message);
  final String message;
}

enum CancelResult { ok, notOpen, notFound }

/// A barber, date and window holding more bookings than places.
class Clash {
  const Clash({
    required this.staffId,
    required this.date,
    required this.window,
    required this.count,
    required this.capacity,
  });

  final String staffId;
  final String date;
  final int window;
  final int count;
  final int capacity;
}

String _dayText(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Desk bookings. Bot rows share the same table (source 'bot').
class BookingRepo {
  BookingRepo(
    this._db,
    this._clock,
    this._staff, {
    RefGenerator? refGenerator,
    CustomerRepo? customers,
  }) : _refs = refGenerator ?? randomBookingRef,
       _customers = customers ?? CustomerRepo(_db);

  final AppDb _db;
  final Clock _clock;
  final StaffRepo _staff;
  final RefGenerator _refs;
  final CustomerRepo _customers;

  /// Every booking of one work day (cancelled ones too, check `status`),
  /// by window then by time of entry.
  Stream<List<Booking>> watchDay(String date) =>
      (_db.select(_db.bookings)
            ..where((b) => b.date.equals(date))
            ..orderBy([
              (b) => OrderingTerm.asc(b.window),
              (b) => OrderingTerm.asc(b.createdAt),
            ]))
          .watch();

  /// Open and done bookings of a barber in one window.
  Future<int> count(String staffId, String date, int window) async {
    final n = _db.bookings.id.count();
    final row =
        await (_db.selectOnly(_db.bookings)
              ..addColumns([n])
              ..where(
                _db.bookings.staffId.equals(staffId) &
                    _db.bookings.date.equals(date) &
                    _db.bookings.window.equals(window) &
                    _db.bookings.status.isIn(const ['open', 'done']),
              ))
            .getSingle();
    return row.read(n) ?? 0;
  }

  /// Open bookings of every barber from [fromDate] (a work day) on. A done
  /// booking is left out: it cannot be cancelled, so it must not hold back a
  /// change of hours.
  Future<int> countFrom(String fromDate) async {
    final n = _db.bookings.id.count();
    final row =
        await (_db.selectOnly(_db.bookings)
              ..addColumns([n])
              ..where(
                _db.bookings.date.isBiggerOrEqualValue(fromDate) &
                    _db.bookings.status.equals('open'),
              ))
            .getSingle();
    return row.read(n) ?? 0;
  }

  /// Every barber, date and window from [fromDate] on that holds more
  /// bookings than the salon's places.
  Future<List<Clash>> clashes(String fromDate) async {
    final capacity = (await SettingsRepo(_db).load()).capacity;
    final n = _db.bookings.id.count();
    final b = _db.bookings;
    final rows =
        await (_db.selectOnly(b)
              ..addColumns([b.staffId, b.date, b.window, n])
              ..where(
                b.date.isBiggerOrEqualValue(fromDate) &
                    b.status.isIn(const ['open', 'done']),
              )
              ..groupBy([b.staffId, b.date, b.window])
              ..orderBy([
                OrderingTerm.asc(b.date),
                OrderingTerm.asc(b.window),
                OrderingTerm.asc(b.staffId),
              ]))
            .get();
    return [
      for (final r in rows)
        if (r.read(n)! > capacity)
          Clash(
            staffId: r.read(b.staffId)!,
            date: r.read(b.date)!,
            window: r.read(b.window)!,
            count: r.read(n)!,
            capacity: capacity,
          ),
    ];
  }

  /// Books a desk booking. [date] defaults to today's work day and [window]
  /// to the window holding the time now. The check and the insert are one
  /// transaction. A full window gives [Full] unless [allowExtra]; a day off
  /// gives [BarberOff] always.
  ///
  /// A [window] is needed whenever [date] is given: with a date and no
  /// window the answer is [Invalid], because the clock's window belongs to
  /// today only. A past [date] is allowed on purpose: the desk may record
  /// late entries.
  Future<BookResult> book({
    required String customerName,
    String? phone,
    required String staffId,
    String? date,
    int? window,
    required List<String> serviceIds,
    required bool walkIn,
    bool allowExtra = false,
  }) => _db.transaction<BookResult>(() async {
    final name = customerName.trim();
    if (name.isEmpty) return const Invalid(S.bookNeedName);
    if (serviceIds.isEmpty) return const Invalid(S.bookNeedService);
    final known = await (_db.select(
      _db.services,
    )..where((s) => s.id.isIn(serviceIds))).get();
    if (known.map((s) => s.id).toSet().length != serviceIds.toSet().length) {
      return const Invalid(S.bookBadService);
    }

    final settings = await SettingsRepo(_db).load();
    if (date != null && window == null) {
      return const Invalid(S.bookBadWindow);
    }
    final day =
        date ??
        businessDate(
          _clock.nowUtc().toLocal(),
          dayStartMinute: settings.dayStartMinute,
        );
    final slot =
        window ??
        currentWindow(
          _windows(settings),
          _clock.nowUtc().toLocal(),
          dayStartMinute: settings.dayStartMinute,
        );
    if (slot == null) return const Invalid(S.bookBadWindow);

    final blocked = await _gate(
      settings: settings,
      staffId: staffId,
      date: day,
      window: slot,
      allowExtra: allowExtra,
    );
    if (blocked != null) return blocked;

    final customer = await _customers.findOrCreate(name: name, phone: phone);
    final ref = await _freeRef();
    final row = await _db
        .into(_db.bookings)
        .insertReturning(
          BookingsCompanion.insert(
            ref: ref,
            customerId: customer.id,
            staffId: staffId,
            date: day,
            window: slot,
            serviceIds: jsonEncode(serviceIds),
            source: 'desk',
            walkIn: Value(walkIn),
          ),
        );
    return Booked(row);
  });

  /// Moves an open booking. Inside the same barber, date and window it is
  /// never [Full]. Elsewhere the same rules as [book] apply.
  Future<BookResult> move(
    String id, {
    required String staffId,
    required String date,
    required int window,
    bool allowExtra = false,
  }) => _db.transaction<BookResult>(() async {
    final b = await (_db.select(
      _db.bookings,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (b == null) return const Invalid(S.bookNotFound);
    if (b.status != 'open') return const Invalid(S.bookNotOpen);
    if (b.staffId == staffId && b.date == date && b.window == window) {
      return Booked(b);
    }
    final settings = await SettingsRepo(_db).load();
    final blocked = await _gate(
      settings: settings,
      staffId: staffId,
      date: date,
      window: window,
      allowExtra: allowExtra,
    );
    if (blocked != null) return blocked;
    await (_db.update(_db.bookings)..where((t) => t.id.equals(id))).write(
      BookingsCompanion(
        staffId: Value(staffId),
        date: Value(date),
        window: Value(window),
      ),
    );
    final row = await (_db.select(
      _db.bookings,
    )..where((t) => t.id.equals(id))).getSingle();
    return Booked(row);
  });

  /// Sets an open booking to cancelled. The row stays. A done or already
  /// cancelled booking is left as it is ([CancelResult.notOpen]).
  Future<CancelResult> cancel(String id) => _db.transaction(() async {
    final b = await (_db.select(
      _db.bookings,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (b == null) return CancelResult.notFound;
    if (b.status != 'open') return CancelResult.notOpen;
    await (_db.update(_db.bookings)..where((t) => t.id.equals(id))).write(
      const BookingsCompanion(status: Value('cancelled')),
    );
    return CancelResult.ok;
  });

  List<BookingWindow> _windows(SalonSettings s) => buildWindows(
    open: s.openMinute,
    close: s.closeMinute,
    length: s.windowLength,
  );

  /// Null when the place may be taken, else the answer to give.
  Future<BookResult?> _gate({
    required SalonSettings settings,
    required String staffId,
    required String date,
    required int window,
    required bool allowExtra,
  }) async {
    final target = DateTime.tryParse(date);
    if (target == null || _dayText(target) != date) {
      return const Invalid(S.bookBadDate);
    }
    final today = DateTime.parse(
      businessDate(
        _clock.nowUtc().toLocal(),
        dayStartMinute: settings.dayStartMinute,
      ),
    );
    final last = _dayText(
      DateTime.utc(today.year, today.month, today.day + settings.daysAhead),
    );
    if (date.compareTo(last) > 0) return const Invalid(S.bookBadDate);
    if (window < 0 || window >= _windows(settings).length) {
      return const Invalid(S.bookBadWindow);
    }
    final barber =
        await (_db.select(_db.staff)..where(
              (s) =>
                  s.id.equals(staffId) &
                  s.kind.equals('barber') &
                  s.active.equals(true),
            ))
            .getSingleOrNull();
    if (barber == null) return const Invalid(S.bookBadBarber);
    if (await _staff.isOff(barber, date)) return const BarberOff();
    final n = await count(staffId, date, window);
    if (n >= settings.capacity && !allowExtra) {
      return Full(n, settings.capacity);
    }
    return null;
  }

  /// A booking number nobody has yet. A random clash just draws again.
  Future<String> _freeRef() async {
    for (var i = 0; i < 50; i++) {
      final ref = _refs();
      final used =
          await (_db.select(_db.bookings)
                ..where((b) => b.ref.equals(ref))
                ..limit(1))
              .get();
      if (used.isEmpty) return ref;
    }
    throw StateError('no free booking number');
  }
}
