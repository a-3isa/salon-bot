import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/clock.dart';
import 'package:salon_desk/core/payout.dart';
import 'package:salon_desk/data/booking_repo.dart';
import 'package:salon_desk/data/customer_repo.dart';
import 'package:salon_desk/data/settings_repo.dart';
import 'package:salon_desk/data/staff_repo.dart';
import 'package:salon_desk/db/app_db.dart' hide PayRule;

void main() {
  late AppDb db;
  late FakeClock clock;
  late StaffRepo staff;
  late BookingRepo repo;
  late String barber;
  late String cut;

  // 2026-05-10 is a Sunday. The barber's weekly day off is Friday.
  const today = '2026-05-10';

  Future<String> addBarber() => staff.add(
    kind: 'barber',
    name: 'Barber',
    role: 'barber',
    workHours: '9-5',
    weeklyOff: 5,
    rule: PercentRule(40),
  );

  Future<String> addService(String name) async =>
      (await db
              .into(db.services)
              .insertReturning(ServicesCompanion.insert(name: name)))
          .id;

  BookingRepo makeRepo({RefGenerator? refs}) =>
      BookingRepo(db, clock, staff, refGenerator: refs);

  setUp(() async {
    db = AppDb.memory();
    clock = FakeClock(DateTime.utc(2026, 5, 10, 12));
    staff = StaffRepo(db, clock);
    repo = makeRepo();
    barber = await addBarber();
    cut = await addService('cut');
  });

  tearDown(() => db.close());

  Future<BookResult> bookOne({
    String name = 'Ali',
    String? phone,
    String? staffId,
    String date = today,
    int window = 1,
    List<String>? services,
    bool allowExtra = false,
    BookingRepo? using,
  }) => (using ?? repo).book(
    customerName: name,
    phone: phone,
    staffId: staffId ?? barber,
    date: date,
    window: window,
    serviceIds: services ?? [cut],
    walkIn: false,
    allowExtra: allowExtra,
  );

  group('customers', () {
    test('the same phone gives the same customer, Arabic digits included; '
        'no phone always makes a new one', () async {
      final c = CustomerRepo(db);
      final a = await c.findOrCreate(name: 'A', phone: '01012345678');
      final b = await c.findOrCreate(name: 'B', phone: '٠١٠١٢٣٤٥٦٧٨');
      final d = await c.findOrCreate(name: 'D', phone: '0101 234-5678');
      expect(b.id, a.id);
      expect(d.id, a.id);
      final e = await c.findOrCreate(name: 'E');
      final f = await c.findOrCreate(name: 'E');
      expect(e.id, isNot(f.id));
      final g = await c.findOrCreate(name: 'G', phone: '  ');
      expect(g.id, isNot(a.id));
      expect(g.phone, isNull);
    });
  });

  group('capacity', () {
    test('4th booking returns Full(3, 3); with allowExtra it is Booked and '
        'clashes() lists 4 of 3', () async {
      for (var i = 0; i < 3; i++) {
        expect(await bookOne(name: 'c$i'), isA<Booked>());
      }
      final full = await bookOne(name: 'c3');
      expect(full, isA<Full>());
      expect((full as Full).count, 3);
      expect(full.capacity, 3);
      expect(await repo.count(barber, today, 1), 3);

      final extra = await bookOne(name: 'c3', allowExtra: true);
      expect(extra, isA<Booked>());
      final clashes = await repo.clashes(today);
      expect(clashes, hasLength(1));
      expect(clashes.single.staffId, barber);
      expect(clashes.single.date, today);
      expect(clashes.single.window, 1);
      expect(clashes.single.count, 4);
      expect(clashes.single.capacity, 3);
      expect(await repo.clashes('2026-05-11'), isEmpty);
    });

    test(
      'a done booking still uses a place; a cancelled one does not',
      () async {
        final ids = <String>[];
        for (var i = 0; i < 3; i++) {
          final r = await bookOne(name: 'c$i') as Booked;
          ids.add(r.booking.id);
        }
        await (db.update(db.bookings)..where((b) => b.id.equals(ids[0]))).write(
          const BookingsCompanion(status: Value('done')),
        );
        expect(await repo.count(barber, today, 1), 3);
        expect(await bookOne(name: 'x'), isA<Full>());

        await repo.cancel(ids[1]);
        expect(await repo.count(barber, today, 1), 2);
        expect(await bookOne(name: 'x'), isA<Booked>());
        // The cancelled row is kept, not deleted.
        final row = await (db.select(
          db.bookings,
        )..where((b) => b.id.equals(ids[1]))).getSingle();
        expect(row.status, 'cancelled');
      },
    );

    test(
      'two bookings started at once cannot both take the last place',
      () async {
        for (var i = 0; i < 2; i++) {
          await bookOne(name: 'c$i');
        }
        final results = await Future.wait([
          bookOne(name: 'a'),
          bookOne(name: 'b'),
        ]);
        expect(results.whereType<Booked>(), hasLength(1));
        expect(results.whereType<Full>(), hasLength(1));
        expect(await repo.count(barber, today, 1), 3);
      },
    );
  });

  group('days off', () {
    test('a weekly day off or a marked day off returns BarberOff, even with '
        'allowExtra', () async {
      // 2026-05-15 is a Friday, the barber's weekly day off.
      expect(await bookOne(date: '2026-05-15'), isA<BarberOff>());
      expect(
        await bookOne(date: '2026-05-15', allowExtra: true),
        isA<BarberOff>(),
      );
      await staff.setOff(barber, '2026-05-12', true);
      expect(await bookOne(date: '2026-05-12'), isA<BarberOff>());
      expect(
        await bookOne(date: '2026-05-12', allowExtra: true),
        isA<BarberOff>(),
      );
      // Unmarked again: bookable.
      await staff.setOff(barber, '2026-05-12', false);
      expect(await bookOne(date: '2026-05-12'), isA<Booked>());
    });
  });

  group('default date and window', () {
    test('at 12:30 AM the default date is the day before and window 5 is '
        'bookable', () async {
      // Local 12:30 AM on the 11th still belongs to work day the 10th.
      clock.now = DateTime(2026, 5, 11, 0, 30);
      final r = await repo.book(
        customerName: 'Late',
        staffId: barber,
        serviceIds: [cut],
        walkIn: true,
      );
      expect(r, isA<Booked>());
      final b = (r as Booked).booking;
      expect(b.date, '2026-05-10');
      expect(b.window, 5);
      expect(b.walkIn, isTrue);
      expect(b.source, 'desk');
    });
  });

  group('invalid', () {
    test(
      'empty name, no services, or more than daysAhead returns Invalid',
      () async {
        expect(await bookOne(name: '  '), isA<Invalid>());
        expect(await bookOne(services: []), isA<Invalid>());
        expect(await bookOne(date: '2026-05-17'), isA<Booked>());
        expect(await bookOne(date: '2026-05-18'), isA<Invalid>());
        expect(await bookOne(services: ['nope']), isA<Invalid>());
        expect(await bookOne(staffId: 'nope'), isA<Invalid>());
        expect(await bookOne(window: 6), isA<Invalid>());
        final msg = (await bookOne(name: '')) as Invalid;
        expect(msg.message, isNotEmpty);
        // Nothing was saved for the invalid ones except the one good booking.
        expect(await db.select(db.bookings).get(), hasLength(1));
      },
    );
  });

  group('move', () {
    test('moving inside the same window is never Full', () async {
      final ids = <String>[];
      for (var i = 0; i < 3; i++) {
        ids.add(((await bookOne(name: 'c$i')) as Booked).booking.id);
      }
      final r = await repo.move(
        ids[0],
        staffId: barber,
        date: today,
        window: 1,
        allowExtra: false,
      );
      expect(r, isA<Booked>());
    });

    test('moving elsewhere applies Full, BarberOff and allowExtra', () async {
      final ids = <String>[];
      for (var i = 0; i < 3; i++) {
        await bookOne(name: 'f$i', window: 2);
      }
      ids.add(((await bookOne(name: 'm')) as Booked).booking.id);

      final full = await repo.move(
        ids[0],
        staffId: barber,
        date: today,
        window: 2,
        allowExtra: false,
      );
      expect(full, isA<Full>());
      expect(await repo.count(barber, today, 1), 1);

      final off = await repo.move(
        ids[0],
        staffId: barber,
        date: '2026-05-15',
        window: 2,
        allowExtra: true,
      );
      expect(off, isA<BarberOff>());

      final extra = await repo.move(
        ids[0],
        staffId: barber,
        date: today,
        window: 2,
        allowExtra: true,
      );
      expect(extra, isA<Booked>());
      expect(await repo.count(barber, today, 2), 4);
      expect(await repo.count(barber, today, 1), 0);
    });
  });

  group('refs', () {
    test('two bookings whose random refs clash both save with different BK- '
        'numbers', () async {
      final seq = ['BK-111111', 'BK-111111', 'BK-222222'];
      final forced = makeRepo(refs: () => seq.removeAt(0));
      final a = await bookOne(name: 'a', using: forced) as Booked;
      final b = await bookOne(name: 'b', using: forced) as Booked;
      expect(a.booking.ref, 'BK-111111');
      expect(b.booking.ref, 'BK-222222');
    });

    test('the default generator makes BK- plus digits', () async {
      final a = await bookOne() as Booked;
      expect(a.booking.ref, matches(RegExp(r'^BK-\d{6}$')));
    });
  });

  group('cancel guard', () {
    test('a done booking stays done and returns notOpen; twice returns '
        'notOpen; unknown id returns notFound', () async {
      final id = ((await bookOne()) as Booked).booking.id;
      await (db.update(db.bookings)..where((b) => b.id.equals(id))).write(
        const BookingsCompanion(status: Value('done')),
      );
      expect(await repo.cancel(id), CancelResult.notOpen);
      final row = await (db.select(
        db.bookings,
      )..where((b) => b.id.equals(id))).getSingle();
      expect(row.status, 'done');

      final id2 = ((await bookOne(name: 'b')) as Booked).booking.id;
      expect(await repo.cancel(id2), CancelResult.ok);
      expect(await repo.cancel(id2), CancelResult.notOpen);
      expect(await repo.cancel('nope'), CancelResult.notFound);
    });
  });

  group('book defaults and late entries', () {
    test('an explicit date with no window is Invalid', () async {
      final r = await repo.book(
        customerName: 'a',
        staffId: barber,
        date: today,
        serviceIds: [cut],
        walkIn: true,
      );
      expect(r, isA<Invalid>());
    });

    test('the work day changes between 5:59 and 6:00 AM', () async {
      clock.now = DateTime(2026, 5, 11, 5, 59);
      expect(await workDayNow(db, clock), '2026-05-10');
      clock.now = DateTime(2026, 5, 11, 6, 0);
      expect(await workDayNow(db, clock), '2026-05-11');
    });

    test('walk-in with no window open now (before opening or after '
        'closing) is Invalid', () async {
      Future<BookResult> walk(DateTime local) {
        clock.now = local;
        return repo.book(
          customerName: 'w',
          staffId: barber,
          serviceIds: [cut],
          walkIn: true,
        );
      }

      expect(await walk(DateTime(2026, 5, 11, 10, 0)), isA<Invalid>());
      expect(await walk(DateTime(2026, 5, 11, 2, 0)), isA<Invalid>());
      expect(await walk(DateTime(2026, 5, 11, 13, 0)), isA<Booked>());
    });

    test('a past date books fine (late entries are allowed)', () async {
      // 2026-05-01 is a Friday (the barber's day off), so use the 2nd.
      expect(await bookOne(date: '2026-05-02'), isA<Booked>());
    });

    test('a Persian-digit phone matches the same customer', () async {
      final c = CustomerRepo(db);
      final a = await c.findOrCreate(name: 'A', phone: '01012345678');
      final b = await c.findOrCreate(name: 'B', phone: '۰۱۰۱۲۳۴۵۶۷۸');
      expect(b.id, a.id);
    });
  });

  group('move guards', () {
    test('a done booking cannot be moved', () async {
      final id = ((await bookOne()) as Booked).booking.id;
      await (db.update(db.bookings)..where((b) => b.id.equals(id))).write(
        const BookingsCompanion(status: Value('done')),
      );
      final r = await repo.move(id, staffId: barber, date: today, window: 3);
      expect(r, isA<Invalid>());
    });

    test('moving to a barber who is off gives BarberOff', () async {
      final other = await staff.add(
        kind: 'barber',
        name: 'Other',
        role: 'barber',
        workHours: '9-5',
        weeklyOff: 5,
        rule: PercentRule(40),
      );
      await staff.setOff(other, today, true);
      final id = ((await bookOne()) as Booked).booking.id;
      final r = await repo.move(
        id,
        staffId: other,
        date: today,
        window: 1,
        allowExtra: true,
      );
      expect(r, isA<BarberOff>());
    });

    test('moving to a full window gives Full', () async {
      for (var i = 0; i < 3; i++) {
        await bookOne(name: 'f$i', window: 4);
      }
      final id = ((await bookOne()) as Booked).booking.id;
      final r = await repo.move(id, staffId: barber, date: today, window: 4);
      expect(r, isA<Full>());
    });
  });

  test('watchDay lists the bookings of that day', () async {
    await bookOne(window: 2);
    await bookOne(name: 'z', window: 0);
    await bookOne(date: '2026-05-11');
    final rows = await repo.watchDay(today).first;
    expect(rows.map((b) => b.window), [0, 2]);
    expect(await SettingsRepo(db).load().then((s) => s.capacity), 3);
  });

  group('countFrom', () {
    test('counts only open bookings: a done one cannot be cancelled, so it '
        'must not block a change of hours', () async {
      final open = (await bookOne(name: 'a') as Booked).booking.id;
      final done = (await bookOne(name: 'b') as Booked).booking.id;
      final gone = (await bookOne(name: 'c') as Booked).booking.id;
      await (db.update(db.bookings)..where((b) => b.id.equals(done))).write(
        const BookingsCompanion(status: Value('done')),
      );
      await repo.cancel(gone);
      expect(await repo.countFrom(today), 1);
      await repo.cancel(open);
      expect(await repo.countFrom(today), 0);
    });
  });
}
