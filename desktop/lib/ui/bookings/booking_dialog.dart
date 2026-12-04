import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/windows.dart';
import '../../data/booking_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';

/// Weekday and date such as `الجمعة 4 ديسمبر` for a `YYYY-MM-DD` day.
String dayLabel(String iso) {
  final d = DateTime.parse(iso);
  return '${S.weekdays[d.weekday % 7]} ${d.day} ${S.months[d.month - 1]}';
}

/// A long name cut for a title; the whole name is shown elsewhere.
String shortName(String name, [int max = 20]) {
  final runes = name.runes.toList();
  if (runes.length <= max) return name;
  return '${String.fromCharCodes(runes.take(max))}…';
}

/// What the new booking window needs from the screen.
class BookingFormArgs {
  const BookingFormArgs({
    required this.barbers,
    required this.services,
    required this.windows,
    required this.dates,
    required this.capacity,
    required this.date,
    required this.window,
    this.barberId,
    this.move,
    this.moveName = '',
  });

  /// Active barbers, by name.
  final List<StaffData> barbers;

  /// Only the services shown in the app.
  final List<Service> services;
  final List<BookingWindow> windows;

  /// The days that can be chosen, today first.
  final List<String> dates;
  final int capacity;
  final String date;
  final int window;
  final String? barberId;

  /// Set to change the day, window or barber of this booking.
  final Booking? move;
  final String moveName;
}

/// What a saved window tells the screen.
class BookingFormResult {
  const BookingFormResult(this.message, this.date, this.window);

  final String message;
  final String date;
  final int window;
}

Future<BookingFormResult?> showBookingDialog(
  BuildContext context,
  BookingFormArgs args,
) => showDialog<BookingFormResult>(
  context: context,
  builder: (_) => BookingDialog(args: args),
);

/// The new booking window, also used to move a booking. Enter saves, Esc
/// closes.
class BookingDialog extends ConsumerStatefulWidget {
  const BookingDialog({super.key, required this.args});

  final BookingFormArgs args;

  @override
  ConsumerState<BookingDialog> createState() => _BookingDialogState();
}

class _BookingDialogState extends ConsumerState<BookingDialog> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _chosen = <String>{};
  late String? _barber;
  late String _date;
  late int _window;
  bool _walk = false;
  bool _warn = false;
  bool _busy = false;
  bool _off = false;
  int _places = 0;
  String? _error;
  int _token = 0;
  DateTime? _warnAt;
  late final Clock _clock = ref.read(clockProvider);

  /// How long the full-window warning stays before it can be confirmed.
  static const _readTime = Duration(milliseconds: 800);

  BookingFormArgs get _a => widget.args;
  bool get _moving => _a.move != null;

  @override
  void initState() {
    super.initState();
    _barber = _a.barberId ?? (_a.barbers.isEmpty ? null : _a.barbers.first.id);
    _date = _a.date;
    _window = _a.window;
    _refresh();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  /// Reads how many places the chosen barber and window hold, and whether
  /// the barber is off that day.
  Future<void> _refresh() async {
    final id = _barber;
    if (id == null) return;
    final token = ++_token;
    final barber = _a.barbers.firstWhere((b) => b.id == id);
    // Read once: ref cannot be used after the dialog is gone.
    final staff = ref.read(staffRepoProvider);
    final bookings = ref.read(bookingRepoProvider);
    final date = _date;
    final window = _window;
    bool off;
    int n;
    try {
      off = await staff.isOff(barber, date);
      n = await bookings.count(id, date, window);
    } on Object {
      return;
    }
    final m = _a.move;
    if (m != null &&
        m.status == 'open' &&
        m.staffId == id &&
        m.date == date &&
        m.window == window) {
      n -= 1;
    }
    if (!mounted || token != _token) return;
    setState(() {
      _off = off;
      _places = n;
    });
  }

  /// A field changed: old answers no longer hold.
  void _changed() {
    setState(() {
      _error = null;
      _warn = false;
    });
    _refresh();
  }

  Future<void> _save() async {
    if (_busy) return;
    // After the full-window warning the owner needs time to read it, so a
    // double click or a held Enter must not confirm the extra place.
    final shown = _warnAt;
    if (_warn &&
        shown != null &&
        _clock.nowUtc().difference(shown) < _readTime) {
      return;
    }
    final barber = _barber;
    if (barber == null) {
      setState(() => _error = S.bookBadBarber);
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(bookingRepoProvider);
    final BookResult r;
    try {
      final move = _a.move;
      if (move != null) {
        r = await repo.move(
          move.id,
          staffId: barber,
          date: _date,
          window: _window,
          allowExtra: _warn,
        );
      } else {
        final phone = _phone.text.trim();
        r = await repo.book(
          customerName: _name.text,
          phone: phone.isEmpty ? null : phone,
          staffId: barber,
          date: _date,
          window: _window,
          serviceIds: [
            for (final s in _a.services)
              if (_chosen.contains(s.id)) s.id,
          ],
          walkIn: _walk,
          allowExtra: _warn,
        );
      }
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.bookSaveFailed;
      });
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case Booked():
        Navigator.of(context).pop(
          BookingFormResult(
            _moving ? S.bookMoved : S.bookSaved,
            _date,
            _window,
          ),
        );
      case Full():
        setState(() {
          _error = S.bookFullWarn;
          _warn = true;
          _warnAt = _clock.nowUtc();
        });
      case BarberOff():
        setState(() => _error = S.bookBarberOff);
      case Invalid(:final message):
        setState(() => _error = message);
    }
  }

  String _dateName(int i, String d) => switch (i) {
    0 => S.today,
    1 => S.tomorrow,
    _ => dayLabel(d),
  };

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final dates = [
      for (var i = 0; i < _a.dates.length; i++)
        (_a.dates[i], _dateName(i, _a.dates[i])),
      if (!_a.dates.contains(_date)) (_date, dayLabel(_date)),
    ];
    return DialogFrame(
      title: _moving ? S.bookChange : S.bookNew,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_moving)
            Text(
              _a.moveName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19),
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Field(
                    key: const ValueKey('bk-name'),
                    label: S.fCustomer,
                    controller: _name,
                    autofocus: true,
                    onChanged: (_) => _changed(),
                    onSubmitted: (_) => _save(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Field(
                    key: const ValueKey('bk-phone'),
                    label: S.fPhone,
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    onChanged: (_) => _changed(),
                    onSubmitted: (_) => _save(),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Pick<String>(
                  fieldKey: const ValueKey('bk-barber'),
                  label: S.fBarber,
                  value: _barber,
                  items: [for (final b in _a.barbers) (b.id, b.name)],
                  onChanged: (v) {
                    _barber = v;
                    _changed();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Pick<String>(
                  fieldKey: const ValueKey('bk-date'),
                  label: S.fDay,
                  value: _date,
                  items: dates,
                  onChanged: (v) {
                    _date = v!;
                    _changed();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Pick<int>(
                  fieldKey: const ValueKey('bk-window'),
                  label: S.fWindow,
                  value: _window,
                  items: [
                    for (final w in _a.windows) (w.index, windowLabel(w)),
                  ],
                  onChanged: (v) {
                    _window = v!;
                    _changed();
                  },
                ),
              ),
            ],
          ),
          if (_barber == null) ...[
            const SizedBox(height: 10),
            const Text(
              S.bookNoBarbers,
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
          if (!_moving) ...[
            const SizedBox(height: 14),
            const Text(
              S.fServices,
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            if (_a.services.isEmpty)
              const Text(
                S.bookNoServices,
                key: ValueKey('bk-no-services'),
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
              )
            else
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final s in _a.services)
                    _Chip(
                      key: ValueKey('svc-${s.id}'),
                      label: s.name,
                      selected: _chosen.contains(s.id),
                      onTap: () {
                        if (!_chosen.remove(s.id)) _chosen.add(s.id);
                        _changed();
                      },
                    ),
                ],
              ),
            const SizedBox(height: 10),
            _WalkIn(
              key: const ValueKey('bk-walk'),
              value: _walk,
              onChanged: (v) {
                _walk = v;
                _changed();
              },
            ),
          ],
          const SizedBox(height: 12),
          Text(
            _off ? S.bookBarberOffNote : S.bookCount(_places, _a.capacity),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Container(
                key: const ValueKey('bk-error'),
                color: t.act,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Text(
                  _error!,
                  style: TextStyle(
                    color: t.at,
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SignButton(
                  key: const ValueKey('bk-save'),
                  label: _warn ? S.bookAnyway : S.save,
                  big: true,
                  onPressed: _busy ? null : _save,
                ),
              ),
              const SizedBox(width: 12),
              SignButton(
                key: const ValueKey('bk-close'),
                label: S.back,
                kind: SignKind.outline,
                big: true,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A labelled drop-down with the thick border of [Field].
class _Pick<T> extends StatefulWidget {
  const _Pick({
    required this.fieldKey,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final Key fieldKey;
  final String label;
  final T? value;
  final List<(T, String)> items;
  final ValueChanged<T?> onChanged;

  @override
  State<_Pick<T>> createState() => _PickState<T>();
}

class _PickState<T> extends State<_Pick<T>> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final ok = widget.items.any((e) => e.$1 == widget.value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.label,
          style: TextStyle(fontWeight: FontWeight.w700, color: t.ink),
        ),
        const SizedBox(height: 5),
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (v) => setState(() => _focused = v),
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: t.pa,
              border: Border.all(color: _focused ? t.tag : t.ln, width: 3),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                key: widget.fieldKey,
                isExpanded: true,
                value: ok ? widget.value : null,
                dropdownColor: t.pa,
                focusColor: Colors.transparent,
                iconEnabledColor: t.ink,
                style: TextStyle(
                  fontFamily: SignTheme.body,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: t.ink,
                ),
                items: [
                  for (final e in widget.items)
                    DropdownMenuItem<T>(
                      value: e.$1,
                      child: Text(
                        e.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: widget.items.isEmpty ? null : widget.onChanged,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A service button that stays pressed when chosen.
class _Chip extends StatefulWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final bg = widget.selected ? t.btn : t.soft;
    final fg = widget.selected ? t.btt : t.ink;
    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: widget.label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Material(
          color: bg,
          shape: const RoundedRectangleBorder(),
          child: InkWell(
            onTap: widget.onTap,
            onFocusChange: (v) => setState(() => _focused = v),
            focusColor: Colors.transparent,
            hoverColor: fg.withValues(alpha: 0.08),
            child: Container(
              constraints: const BoxConstraints(minHeight: 46),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: _focused ? Border.all(color: t.tag, width: 3) : null,
              ),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WalkIn extends StatelessWidget {
  const _WalkIn({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return InkWell(
      onTap: () => onChanged(!value),
      focusColor: t.soft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                side: BorderSide(color: t.ln, width: 3),
                activeColor: t.btn,
                checkColor: t.btt,
                shape: const RoundedRectangleBorder(),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                S.fWalkIn,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
