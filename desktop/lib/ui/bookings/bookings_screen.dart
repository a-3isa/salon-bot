import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/windows.dart';
import '../../data/settings_repo.dart';
import '../../data/staff_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';
import 'booking_details.dart';
import 'booking_dialog.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _plusDays(String iso, int n) {
  final d = DateTime.parse(iso);
  return _iso(DateTime.utc(d.year, d.month, d.day + n));
}

String _clockText(DateTime local) {
  final h = (local.hour + 11) % 12 + 1;
  return '$h:${local.minute.toString().padLeft(2, '0')}';
}

/// The bookings tab: the day bar, one block per barber for the chosen
/// window, and the strip of all windows. No password.
class BookingsScreen extends ConsumerStatefulWidget {
  const BookingsScreen({super.key, required this.onPay});

  /// Called with an open booking when staff press تم.
  final void Function(Booking) onPay;

  @override
  ConsumerState<BookingsScreen> createState() => _BookingsScreenState();
}

class _BookingsScreenState extends ConsumerState<BookingsScreen> {
  String? _date;
  int? _window;

  List<StaffData> _barbers = const [];
  List<Service> _services = const [];
  List<Booking> _day = const [];
  Map<String, Customer> _customers = {};
  Map<String, bool> _off = {};

  String? _loadedDate;
  Timer? _tick;
  int _loadToken = 0;
  int _offToken = 0;
  int _customerToken = 0;

  @override
  void initState() {
    super.initState();
    // Plain reads, not streams: the list is read again after every change
    // made here and every few seconds for bookings that arrive from outside.
    _tick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      setState(() {});
      _reload().catchError((Object _) {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _watchDay(String date) {
    if (_loadedDate == date) return;
    _loadedDate = date;
    _day = const [];
    _reload().catchError((Object _) {});
  }

  /// Reads barbers, services and the shown day again.
  Future<void> _reload() async {
    final date = _loadedDate;
    if (date == null) return;
    final token = ++_loadToken;
    // Read once: ref cannot be used after this screen is gone.
    final db = ref.read(dbProvider);
    final catalog = ref.read(catalogRepoProvider);
    final staff = ref.read(staffRepoProvider);
    await catalog.seedDefaults();
    final barbers =
        await (db.select(db.staff)
              ..where((x) => x.kind.equals('barber') & x.active.equals(true))
              ..orderBy([(x) => OrderingTerm.asc(x.name)]))
            .get();
    final services =
        await (db.select(db.services)..orderBy([
              (x) => OrderingTerm.asc(x.sort),
              (x) => OrderingTerm.asc(x.createdAt),
            ]))
            .get();
    final day =
        await (db.select(db.bookings)
              ..where((x) => x.date.equals(date))
              ..orderBy([
                (x) => OrderingTerm.asc(x.window),
                (x) => OrderingTerm.asc(x.createdAt),
              ]))
            .get();
    if (!mounted || token != _loadToken || date != _loadedDate) return;
    setState(() {
      _barbers = barbers;
      _services = services;
      _day = day;
    });
    await _loadCustomers(db, day);
    if (!mounted) return;
    await _loadOff(staff);
  }

  Future<void> _loadCustomers(AppDb db, List<Booking> list) async {
    final missing = {
      for (final b in list)
        if (!_customers.containsKey(b.customerId)) b.customerId,
    };
    if (missing.isEmpty) return;
    final token = ++_customerToken;
    final rows = await (db.select(
      db.customers,
    )..where((c) => c.id.isIn(missing))).get();
    if (!mounted || token != _customerToken) return;
    setState(() => _customers = {..._customers, for (final c in rows) c.id: c});
  }

  Future<void> _loadOff(StaffRepo staff) async {
    final date = _loadedDate;
    if (date == null) return;
    final token = ++_offToken;
    final out = <String, bool>{};
    for (final b in _barbers) {
      out[b.id] = await staff.isOff(b, date);
    }
    if (!mounted || token != _offToken || date != _loadedDate) return;
    setState(() => _off = out);
  }

  String _today(SalonSettings s) => businessDate(
    ref.read(clockProvider).nowUtc().toLocal(),
    dayStartMinute: s.dayStartMinute,
  );

  List<BookingWindow> _windows(SalonSettings s) => buildWindows(
    open: s.openMinute,
    close: s.closeMinute,
    length: s.windowLength,
  );

  // ---- actions ----------------------------------------------------------

  void _goDay(String date) {
    setState(() {
      _date = date;
      _window = null;
    });
  }

  List<String> _choosableDays(SalonSettings s) {
    final today = _today(s);
    return [for (var i = 0; i <= s.daysAhead; i++) _plusDays(today, i)];
  }

  Future<void> _openForm(
    SalonSettings s, {
    required String date,
    required int window,
    String? barberId,
    Booking? move,
    String moveName = '',
  }) async {
    final days = _choosableDays(s);
    final args = BookingFormArgs(
      barbers: _barbers,
      services: [
        for (final v in _services)
          if (v.showInApp) v,
      ],
      windows: _windows(s),
      dates: days,
      capacity: s.capacity,
      date: date,
      window: window,
      barberId: barberId,
      move: move,
      moveName: moveName,
    );
    final r = await showBookingDialog(context, args);
    if (!mounted) return;
    if (r == null) {
      _reload().catchError((Object _) {});
      return;
    }
    _loadedDate = null;
    setState(() {
      _date = r.date;
      _window = r.window;
    });
    showToast(context, r.message);
  }

  Future<void> _openDetails(SalonSettings s, Booking b, String name) async {
    final customer = _customers[b.customerId];
    final names = {for (final v in _services) v.id: v.name};
    final ids = _serviceIds(b);
    final barber = _barbers.where((x) => x.id == b.staffId);
    final ws = _windows(s);
    final label = b.window < ws.length ? windowLabel(ws[b.window]) : '-';
    final action = await showBookingDetails(
      context,
      BookingDetailsArgs(
        booking: b,
        customer: name,
        phone: customer?.phone,
        barber: barber.isEmpty ? '-' : barber.first.name,
        services: [
          for (final id in ids)
            if (names[id] != null) names[id]!,
        ].join(' + '),
        when: '${dayLabel(b.date)}، $label',
      ),
    );
    if (!mounted) return;
    _reload();
    if (action == null) return;
    switch (action) {
      case DetailsAction.pay:
        widget.onPay(b);
      case DetailsAction.move:
        await _openForm(
          s,
          date: b.date,
          window: b.window,
          barberId: b.staffId,
          move: b,
          moveName: name,
        );
      case DetailsAction.cancelled:
        showToast(context, S.bookCancelled);
    }
  }

  List<String> _serviceIds(Booking b) {
    try {
      final v = jsonDecode(b.serviceIds);
      return v is List ? [for (final x in v) x.toString()] : const [];
    } on FormatException {
      return const [];
    }
  }

  // ---- build ------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).value;
    final t = context.sign;
    if (s == null) {
      if (!ref.watch(settingsProvider).hasError) return const SizedBox.shrink();
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              S.settingsLoadFailed,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: t.ink,
                fontSize: 22,
              ),
            ),
            const SizedBox(height: 14),
            SignButton(
              key: const ValueKey('settings-retry'),
              label: S.refresh,
              onPressed: () => ref.invalidate(settingsProvider),
            ),
          ],
        ),
      );
    }
    final today = _today(s);
    final date = _date ?? today;
    _watchDay(date);
    final ws = _windows(s);
    final local = ref.read(clockProvider).nowUtc().toLocal();
    final isToday = date == today;
    final now = isToday
        ? currentWindow(ws, local, dayStartMinute: s.dayStartMinute)
        : null;
    final win = ws.isEmpty ? 0 : (_window ?? now ?? 0).clamp(0, ws.length - 1);

    final live = [
      for (final b in _day)
        if (b.status != 'cancelled') b,
    ];
    int count(String staffId, int w) =>
        live.where((b) => b.staffId == staffId && b.window == w).length;
    final over = <(StaffData, int, int)>[
      for (final b in _barbers)
        for (final w in ws)
          if (count(b.id, w.index) > s.capacity)
            (b, w.index, count(b.id, w.index)),
    ];
    final lastDay = _plusDays(today, s.daysAhead);

    return ColoredBox(
      color: t.pa,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DayBar(
            title: '${isToday ? S.todayComma : ''}${dayLabel(date)}',
            isToday: isToday,
            clock: _clockText(local),
            canNext: date.compareTo(lastDay) < 0,
            onPrev: () => _goDay(_plusDays(date, -1)),
            onNext: () => _goDay(_plusDays(date, 1)),
            onToday: () => _goDay(today),
            onNew: () => _openForm(
              s,
              date: date,
              window: win,
              barberId: _barbers.isEmpty ? null : _barbers.first.id,
            ),
          ),
          if (over.isNotEmpty)
            _ClashStrip(
              lines: [
                for (final (b, w, n) in over)
                  S.bookOverLine(b.name, windowLabel(ws[w]), n, s.capacity),
              ],
            ),
          Expanded(
            child: SingleChildScrollView(
              child: _Blocks(
                barbers: _barbers,
                window: ws.isEmpty ? null : ws[win],
                capacity: s.capacity,
                bookings: live,
                off: _off,
                nameOf: (b) => _customers[b.customerId]?.name ?? '',
                servicesOf: (b) {
                  final names = {for (final v in _services) v.id: v.name};
                  return [
                    for (final id in _serviceIds(b))
                      if (names[id] != null) names[id]!,
                  ].join(' + ');
                },
                onOpen: (b) =>
                    _openDetails(s, b, _customers[b.customerId]?.name ?? ''),
                onPay: widget.onPay,
                onFree: (staffId) =>
                    _openForm(s, date: date, window: win, barberId: staffId),
              ),
            ),
          ),
          _Windows(
            windows: ws,
            selected: win,
            now: now,
            isToday: isToday,
            barbers: _barbers,
            capacity: s.capacity,
            off: _off,
            count: count,
            onSelect: (i) => setState(() => _window = i),
          ),
        ],
      ),
    );
  }
}

// ---- day bar -----------------------------------------------------------

class _DayBar extends StatelessWidget {
  const _DayBar({
    required this.title,
    required this.isToday,
    required this.clock,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
    required this.onToday,
    required this.onNew,
  });

  final String title;
  final bool isToday;
  final String clock;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.ln, width: 3)),
      ),
      child: Row(
        children: [
          Flexible(
            flex: 100,
            child: Text(
              title,
              key: const ValueKey('day-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: SignTheme.display,
                fontSize: 40,
                height: 1.1,
                color: t.ink,
              ),
            ),
          ),
          const SizedBox(width: 14),
          _ArrowButton(
            key: const ValueKey('day-prev'),
            icon: Icons.chevron_right,
            label: S.prevDay,
            onTap: onPrev,
          ),
          const SizedBox(width: 6),
          _ArrowButton(
            key: const ValueKey('day-next'),
            icon: Icons.chevron_left,
            label: S.nextDay,
            onTap: canNext ? onNext : null,
          ),
          if (!isToday) ...[
            const SizedBox(width: 10),
            SignButton(
              key: const ValueKey('day-today'),
              label: S.backToToday,
              kind: SignKind.outline,
              onPressed: onToday,
            ),
          ],
          const Expanded(flex: 1, child: SizedBox(width: 12)),
          Text(
            '${S.clockAt} $clock',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 20,
              color: t.ink,
            ),
          ),
          const SizedBox(width: 16),
          SignButton(
            key: const ValueKey('new-booking'),
            label: S.bookNew,
            icon: Icons.add,
            onPressed: onNew,
          ),
        ],
      ),
    );
  }
}

class _ArrowButton extends StatefulWidget {
  const _ArrowButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  State<_ArrowButton> createState() => _ArrowButtonState();
}

class _ArrowButtonState extends State<_ArrowButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label: widget.label,
      excludeSemantics: true,
      child: Opacity(
        opacity: widget.onTap == null ? 0.4 : 1,
        child: Material(
          color: t.soft,
          shape: const RoundedRectangleBorder(),
          child: InkWell(
            onTap: widget.onTap,
            onFocusChange: (v) => setState(() => _focused = v),
            focusColor: Colors.transparent,
            child: Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: _focused ? Border.all(color: t.tag, width: 3) : null,
              ),
              child: Icon(widget.icon, size: 34, color: t.ink),
            ),
          ),
        ),
      ),
    );
  }
}

// ---- clash strip -------------------------------------------------------

class _ClashStrip extends StatelessWidget {
  const _ClashStrip({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Container(
      key: const ValueKey('clash-strip'),
      color: t.act,
      constraints: const BoxConstraints(maxHeight: 110),
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 7),
      child: SingleChildScrollView(
        child: Semantics(
          liveRegion: true,
          child: Wrap(
            spacing: 22,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                S.bookOver,
                style: TextStyle(
                  fontFamily: SignTheme.display,
                  fontSize: 27,
                  height: 1.2,
                  color: t.at,
                ),
              ),
              for (final l in lines)
                Text(
                  l,
                  style: TextStyle(fontWeight: FontWeight.w700, color: t.at),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- barber blocks -----------------------------------------------------

class _Blocks extends StatelessWidget {
  const _Blocks({
    required this.barbers,
    required this.window,
    required this.capacity,
    required this.bookings,
    required this.off,
    required this.nameOf,
    required this.servicesOf,
    required this.onOpen,
    required this.onPay,
    required this.onFree,
  });

  final List<StaffData> barbers;
  final BookingWindow? window;
  final int capacity;
  final List<Booking> bookings;
  final Map<String, bool> off;
  final String Function(Booking) nameOf;
  final String Function(Booking) servicesOf;
  final void Function(Booking) onOpen;
  final void Function(Booking) onPay;
  final void Function(String staffId) onFree;

  @override
  Widget build(BuildContext context) {
    final w = window;
    if (w == null || barbers.isEmpty) return const SizedBox(height: 120);
    return LayoutBuilder(
      builder: (context, box) {
        final cols = (box.maxWidth ~/ 380).clamp(1, barbers.length);
        final many = barbers.length > 2;
        final rows = <Widget>[];
        for (var start = 0; start < barbers.length; start += cols) {
          final end = (start + cols).clamp(0, barbers.length);
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = start; i < start + cols; i++)
                    Expanded(
                      child: i < end
                          ? _Block(
                              index: i,
                              barber: barbers[i],
                              window: w,
                              capacity: capacity,
                              many: many,
                              isOff: off[barbers[i].id] ?? false,
                              rows: [
                                for (final b in bookings)
                                  if (b.staffId == barbers[i].id &&
                                      b.window == w.index)
                                    b,
                              ],
                              nameOf: nameOf,
                              servicesOf: servicesOf,
                              onOpen: onOpen,
                              onPay: onPay,
                              onFree: onFree,
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({
    required this.index,
    required this.barber,
    required this.window,
    required this.capacity,
    required this.many,
    required this.isOff,
    required this.rows,
    required this.nameOf,
    required this.servicesOf,
    required this.onOpen,
    required this.onPay,
    required this.onFree,
  });

  final int index;
  final StaffData barber;
  final BookingWindow window;
  final int capacity;
  final bool many;
  final bool isOff;
  final List<Booking> rows;
  final String Function(Booking) nameOf;
  final String Function(Booking) servicesOf;
  final void Function(Booking) onOpen;
  final void Function(Booking) onPay;
  final void Function(String) onFree;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final plain = isOff && rows.isEmpty;
    final bg = plain ? t.pa : ((index + index ~/ 3) % 2 == 0 ? t.b1 : t.b2);
    final fg = plain ? t.ink : t.bt;
    final n = rows.length;
    final free = isOff ? 0 : (capacity - n).clamp(0, 99);
    return Container(
      key: ValueKey('barber-${barber.id}'),
      color: bg,
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    barber.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: SignTheme.display,
                      fontSize: many ? 30 : 36,
                      height: 1.15,
                      color: fg,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      windowLabel(window),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Container(
                      color: n > capacity ? t.act : null,
                      padding: n > capacity
                          ? const EdgeInsets.symmetric(horizontal: 10)
                          : null,
                      child: Text(
                        S.bookCount(n, capacity),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: n > capacity ? t.at : fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (isOff)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  S.bookOffDay,
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            for (final b in rows)
              _BookingRow(
                booking: b,
                name: nameOf(b),
                services: servicesOf(b),
                many: many,
                color: fg,
                onOpen: () => onOpen(b),
                onPay: () => onPay(b),
              ),
            for (var i = 0; i < free; i++)
              _FreeRow(
                key: ValueKey('free-${barber.id}-$i'),
                color: fg,
                onTap: () => onFree(barber.id),
              ),
          ],
        ),
      ),
    );
  }
}

class _BookingRow extends StatelessWidget {
  const _BookingRow({
    required this.booking,
    required this.name,
    required this.services,
    required this.many,
    required this.color,
    required this.onOpen,
    required this.onPay,
  });

  final Booking booking;
  final String name;
  final String services;
  final bool many;
  final Color color;
  final VoidCallback onOpen;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    final done = booking.status == 'done';
    final sub = '$services${booking.walkIn ? S.bookWalkInTag : ''}';
    return Container(
      constraints: BoxConstraints(minHeight: many ? 62 : 88),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _Tap(
              key: ValueKey('booking-${booking.id}'),
              ring: color,
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: SignTheme.display,
                        fontSize: many ? 24 : 30,
                        height: 1.15,
                        color: color,
                        decoration: done ? TextDecoration.lineThrough : null,
                        decorationColor: color,
                      ),
                    ),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (done)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check, color: color),
                const SizedBox(width: 4),
                Text(
                  S.bookDone,
                  style: TextStyle(fontWeight: FontWeight.w700, color: color),
                ),
              ],
            )
          else
            SignButton(
              key: ValueKey('pay-${booking.id}'),
              label: S.bookDone,
              icon: Icons.check,
              kind: SignKind.dark,
              onPressed: onPay,
            ),
        ],
      ),
    );
  }
}

class _FreeRow extends StatelessWidget {
  const _FreeRow({super.key, required this.color, required this.onTap});

  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: color, width: 3)),
      ),
      child: _Tap(
        ring: color,
        onTap: onTap,
        child: Row(
          children: [
            Icon(Icons.add, size: 22, color: color),
            const SizedBox(width: 6),
            Text(
              S.bookFree,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 18,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A flat tappable area with a thick ring while it has the keyboard focus.
class _Tap extends StatefulWidget {
  const _Tap({
    super.key,
    required this.ring,
    required this.onTap,
    required this.child,
  });

  final Color ring;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_Tap> createState() => _TapState();
}

class _TapState extends State<_Tap> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onTap,
      onFocusChange: (v) => setState(() => _focused = v),
      focusColor: Colors.transparent,
      hoverColor: widget.ring.withValues(alpha: 0.08),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          border: _focused ? Border.all(color: widget.ring, width: 3) : null,
        ),
        child: widget.child,
      ),
    );
  }
}

// ---- window strip ------------------------------------------------------

class _Windows extends StatelessWidget {
  const _Windows({
    required this.windows,
    required this.selected,
    required this.now,
    required this.isToday,
    required this.barbers,
    required this.capacity,
    required this.off,
    required this.count,
    required this.onSelect,
  });

  final List<BookingWindow> windows;
  final int selected;
  final int? now;
  final bool isToday;
  final List<StaffData> barbers;
  final int capacity;
  final Map<String, bool> off;
  final int Function(String staffId, int window) count;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    if (windows.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: t.pa,
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final cell = (box.maxWidth / windows.length).clamp(170.0, 1000.0);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final w in windows)
                    SizedBox(
                      width: cell,
                      child: _WindowCell(
                        key: ValueKey('win-${w.index}'),
                        window: w,
                        selected: w.index == selected,
                        note: !isToday || now == null
                            ? null
                            : (w.index == now
                                  ? S.bookNow
                                  : (w.index < now! ? S.bookPast : null)),
                        barbers: barbers,
                        capacity: capacity,
                        off: off,
                        count: count,
                        onTap: () => onSelect(w.index),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _WindowCell extends StatefulWidget {
  const _WindowCell({
    super.key,
    required this.window,
    required this.selected,
    required this.note,
    required this.barbers,
    required this.capacity,
    required this.off,
    required this.count,
    required this.onTap,
  });

  final BookingWindow window;
  final bool selected;
  final String? note;
  final List<StaffData> barbers;
  final int capacity;
  final Map<String, bool> off;
  final int Function(String, int) count;
  final VoidCallback onTap;

  @override
  State<_WindowCell> createState() => _WindowCellState();
}

class _WindowCellState extends State<_WindowCell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final small = TextStyle(fontSize: 14, color: t.ink);
    return Semantics(
      button: true,
      selected: widget.selected,
      child: Material(
        color: widget.selected ? t.soft : Colors.transparent,
        shape: const RoundedRectangleBorder(),
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (v) => setState(() => _focused = v),
          focusColor: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(minHeight: 104),
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            decoration: BoxDecoration(
              border: _focused
                  ? Border.all(color: t.tag, width: 3)
                  : BorderDirectional(start: BorderSide(color: t.ln, width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  windowLabel(widget.window),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: SignTheme.display,
                    fontSize: 22,
                    color: t.ink,
                  ),
                ),
                for (final b in widget.barbers) _line(t, small, b),
                if (widget.note != null)
                  Text(
                    widget.note!,
                    style: small.copyWith(fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(SignTheme t, TextStyle small, StaffData b) {
    final f = widget.capacity - widget.count(b.id, widget.window.index);
    final isOff = widget.off[b.id] ?? false;
    final state = isOff
        ? S.bookOffDay
        : f > 0
        ? S.bookFreeN(f)
        : (f == 0 ? S.bookFull : S.bookOverN(-f));
    final over = !isOff && f < 0;
    return Row(
      children: [
        Expanded(
          child: Text(
            b.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
        ),
        const SizedBox(width: 6),
        Container(
          color: over ? t.act : null,
          padding: over ? const EdgeInsets.symmetric(horizontal: 6) : null,
          child: Text(
            state,
            maxLines: 1,
            style: small.copyWith(
              fontWeight: FontWeight.w700,
              color: over ? t.at : t.tag,
            ),
          ),
        ),
      ],
    );
  }
}
