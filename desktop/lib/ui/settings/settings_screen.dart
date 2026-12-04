import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../core/windows.dart';
import '../../data/booking_repo.dart';
import '../../data/settings_repo.dart';
import '../../db/app_db.dart' show AppDb;
import '../../strings.dart';
import '../format.dart';
import '../money/money_widgets.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';
import '../widgets/sign_select.dart';
import '../widgets/toast.dart';
import 'logo_picker.dart';
import 'password_section.dart';
import 'services_section.dart';

/// `13:00` for minutes counted from midnight of the work day (1500 is 1:00).
String _hm(int minute) {
  final m = minute % 1440;
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
}

/// Minutes of a typed `H` or `H:MM` (0 to 23 hours), or null.
int? _parseHm(String text) {
  final m = RegExp(
    r'^(\d{1,2})(?::(\d{2}))?$',
  ).firstMatch(latinDigits(text.trim()));
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2) ?? '0');
  if (h > 23 || min > 59) return null;
  return h * 60 + min;
}

/// The salon's settings page: name, logo, phone, colors, printer, working
/// hours and booking windows, places per window, days ahead, opening cash,
/// the services, the admin password and the log of its use.
///
/// The password was asked when the page opened. Colors change at once; every
/// other field saves with احفظ. Every save goes through [saveSettings], so
/// the name in the header and the colors refresh. Lowering the places below
/// the bookings already made is allowed: a red strip lists those windows.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _capacity = TextEditingController();
  final _open = TextEditingController();
  final _close = TextEditingController();
  final _length = TextEditingController();
  final _days = TextEditingController();
  final _cash = TextEditingController();

  Uint8List? _logo;
  String _theme = 'signboard';
  String _printer = '';
  bool _online = false;
  int _dayStart = 360;
  List<String> _printers = const [];
  List<String> _clash = const [];

  bool _loaded = false;
  bool _failed = false;

  /// Set before the first await of a save, a color change or a logo pick.
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _phone,
      _capacity,
      _open,
      _close,
      _length,
      _days,
      _cash,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    final clock = ref.read(clockProvider);
    final bookings = ref.read(bookingRepoProvider);
    final printerApi = ref.read(receiptPrinterProvider);
    try {
      final s = await SettingsRepo(db).load();
      var printers = const <String>[];
      try {
        printers = await printerApi.printers();
      } catch (_) {
        printers = const [];
      }
      var clash = const <String>[];
      try {
        clash = await _clashLines(s, db, clock, bookings);
      } catch (_) {
        clash = const [];
      }
      if (!mounted) return;
      setState(() {
        _name.text = s.name;
        _phone.text = s.phone;
        _capacity.text = '${s.capacity}';
        _open.text = _hm(s.openMinute);
        _close.text = _hm(s.closeMinute);
        _length.text = '${s.windowLength}';
        _days.text = '${s.daysAhead}';
        _cash.text = formatPounds(s.openingCash);
        _logo = s.logo;
        _theme = s.theme;
        _printer = s.printer;
        _online = s.edition == 'online';
        _dayStart = s.dayStartMinute;
        _printers = printers;
        _clash = clash;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  /// One line for every window holding more bookings than the places, from
  /// today on, using the windows of [s].
  Future<List<String>> _clashLines(
    SalonSettings s,
    AppDb db,
    Clock clock,
    BookingRepo bookings,
  ) async {
    final today = await workDayNow(db, clock);
    final clashes = await bookings.clashes(today);
    if (clashes.isEmpty) return const [];
    final names = {
      for (final r in await db.select(db.staff).get()) r.id: r.name,
    };
    final ws = buildWindows(
      open: s.openMinute,
      close: s.closeMinute,
      length: s.windowLength,
    );
    return [
      for (final c in clashes)
        S.bookOverLine(
          names[c.staffId] ?? '',
          '${shortDate(c.date)} '
          '${c.window < ws.length ? windowLabel(ws[c.window]) : '${c.window + 1}'}',
          c.count,
          c.capacity,
        ),
    ];
  }

  /// The windows the typed hours and length make, or null when the hours or
  /// the length cannot be read.
  ({int open, int close, int length})? _typedHours() {
    final o = _parseHm(_open.text);
    final c = _parseHm(_close.text);
    final length = int.tryParse(latinDigits(_length.text.trim()));
    if (o == null || c == null || length == null) return null;
    final open = o < _dayStart ? o + 1440 : o;
    // A closing time before the opening one is after midnight.
    final close = c < open ? c + 1440 : c;
    return (open: open, close: close, length: length);
  }

  int get _windowCount {
    final h = _typedHours();
    if (h == null) return 0;
    return buildWindows(open: h.open, close: h.close, length: h.length).length;
  }

  void _fail(String text) => setState(() => _error = text);

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty) return _fail(S.seNeedName);
    final capacity = int.tryParse(latinDigits(_capacity.text.trim()));
    if (capacity == null || capacity < 1) return _fail(S.seBadCapacity);
    if (_parseHm(_open.text) == null || _parseHm(_close.text) == null) {
      return _fail(S.seBadHours);
    }
    final length = int.tryParse(latinDigits(_length.text.trim()));
    if (length == null || length < 1) return _fail(S.seBadLength);
    final hours = _typedHours()!;
    if (_windowCount < 1) return _fail(S.seNoWindow);
    final days = int.tryParse(latinDigits(_days.text.trim()));
    if (days == null || days < 1 || days > 60) return _fail(S.seBadDays);
    final cash = parsePounds(_cash.text);
    if (cash == null) return _fail(S.seBadCash);

    // Everything from `ref` is taken now: nothing is read after an await.
    final container = ProviderScope.containerOf(context);
    final db = container.read(dbProvider);
    final clock = container.read(clockProvider);
    final bookings = container.read(bookingRepoProvider);
    final phone = _phone.text.trim();
    final logo = _logo;
    final printer = _printer;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The saved copy is changed, so what this page does not own (edition,
      // day start) stays as it is.
      final s = await SettingsRepo(db).load();
      // Bookings keep only a window number: new hours or a new window length
      // would move every one of them. Refused while any is still to come.
      if (hours.open != s.openMinute ||
          hours.close != s.closeMinute ||
          hours.length != s.windowLength) {
        final today = await workDayNow(db, clock);
        final ahead = await bookings.countFrom(today);
        if (ahead > 0) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = S.seHoursLocked(ahead);
          });
          return;
        }
      }
      s
        ..name = name
        ..phone = phone
        ..logo = logo
        ..printer = printer
        ..capacity = capacity
        ..openMinute = hours.open
        ..closeMinute = hours.close
        ..windowLength = hours.length
        ..daysAhead = days
        ..openingCash = cash;
      await saveSettings(container, s);
      // The save is done. Only the clash strip can fail from here: the old
      // strip stays and the save is still reported.
      var clash = _clash;
      try {
        clash = await _clashLines(s, db, clock, bookings);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _busy = false;
        _clash = clash;
      });
      showToast(context, S.seSaved);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.seFailed;
      });
    }
  }

  Future<void> _setTheme(String name) async {
    if (_busy || name == _theme) return;
    final container = ProviderScope.containerOf(context);
    final db = container.read(dbProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await SettingsRepo(db).load();
      s.theme = name;
      await saveSettings(container, s);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _theme = name;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.seFailed;
      });
    }
  }

  Future<void> _pickLogo() async {
    if (_busy) return;
    final pick = ref.read(logoPickerProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    Uint8List? bytes;
    try {
      bytes = await pick();
      if (bytes != null && bytes.length > maxLogoBytes) {
        bytes = null;
        error = S.seLogoBig;
      }
    } catch (_) {
      error = S.seLogoFailed;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      if (bytes != null) _logo = bytes;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Column(
      key: const ValueKey('settings-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Row(
            children: [
              Text(S.settings, style: displayStyle(t.ink, 44)),
              const Spacer(),
              SignButton(
                key: const ValueKey('set-save'),
                label: S.save,
                icon: Icons.check,
                kind: SignKind.main,
                onPressed: _loaded ? _save : null,
              ),
            ],
          ),
        ),
        if (_clash.isNotEmpty) _ClashStrip(lines: _clash),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: ErrorBanner(_error!, key: const ValueKey('set-error')),
          ),
        Expanded(
          child: !_loaded
              ? Center(
                  child: _failed
                      ? const MoneyNote(S.settingsLoadFailed)
                      : const SizedBox(),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final services = ServicesSection(online: _online);
                      const password = PasswordSection();
                      if (box.maxWidth >= 1200) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _salon(t),
                                  const SizedBox(height: 16),
                                  _hours(t),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(child: services),
                            const SizedBox(width: 16),
                            const Expanded(child: password),
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _salon(t),
                                const SizedBox(height: 16),
                                _hours(t),
                                const SizedBox(height: 16),
                                password,
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(child: services),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _salon(SignTheme t) {
    final shown = {..._printers, if (_printer.isNotEmpty) _printer}.toList();
    return Container(
      key: const ValueKey('salon-section'),
      color: t.pa,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(S.seSalon, style: displayStyle(t.ink, 34)),
          const SizedBox(height: 10),
          Field(
            key: const ValueKey('set-name'),
            label: S.seName,
            controller: _name,
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 10),
          Field(
            key: const ValueKey('set-phone'),
            label: S.sePhone,
            controller: _phone,
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 12),
          Text(S.seLogo, style: boldStyle(t.ink, 17)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_logo != null)
                Container(
                  key: const ValueKey('set-logo-preview'),
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: t.ln, width: 3),
                  ),
                  child: Image.memory(
                    _logo!,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox(),
                  ),
                ),
              SignButton(
                key: const ValueKey('set-logo-pick'),
                label: S.sePickLogo,
                icon: Icons.image,
                kind: SignKind.outline,
                onPressed: _pickLogo,
              ),
              if (_logo != null)
                SignButton(
                  key: const ValueKey('set-logo-remove'),
                  label: S.seRemoveLogo,
                  kind: SignKind.outline,
                  onPressed: () => setState(() => _logo = null),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(S.seColors, style: boldStyle(t.ink, 17)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < SignTheme.names.length; i++)
                _ThemeButton(
                  key: ValueKey('set-theme-${SignTheme.names[i]}'),
                  theme: SignTheme.of(SignTheme.names[i]),
                  label: S.seThemeNames[i],
                  selected: _theme == SignTheme.names[i],
                  onPressed: () => _setTheme(SignTheme.names[i]),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SignSelect<String>(
            key: const ValueKey('set-printer'),
            label: S.printer,
            value: _printer,
            items: [('', S.sePickPrinter), for (final p in shown) (p, p)],
            onChanged: (v) => setState(() => _printer = v),
          ),
          if (_printers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(S.noPrinters, style: TextStyle(color: t.ink)),
            ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Field(
                  key: const ValueKey('set-days'),
                  label: S.seDays,
                  controller: _days,
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Field(
                  key: const ValueKey('set-cash'),
                  label: S.seCash,
                  controller: _cash,
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hours(SignTheme t) {
    return Container(
      key: const ValueKey('hours-section'),
      color: t.b1,
      padding: const EdgeInsets.all(20),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: t.bt),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(S.seHours, style: displayStyle(t.bt, 34)),
            const SizedBox(height: 4),
            Text(S.seHoursHint),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Field(
                    key: const ValueKey('set-open'),
                    label: S.seOpen,
                    controller: _open,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Field(
                    key: const ValueKey('set-close'),
                    label: S.seClose,
                    controller: _close,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Field(
                    key: const ValueKey('set-length'),
                    label: S.seLength,
                    controller: _length,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Field(
                    key: const ValueKey('set-capacity'),
                    label: S.seCapacity,
                    controller: _capacity,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              S.seWindowsCount(_windowCount),
              key: const ValueKey('set-windows-count'),
              style: boldStyle(t.bt, 22),
            ),
          ],
        ),
      ),
    );
  }
}

/// The red strip of windows holding more bookings than the places (the same
/// words as on the bookings screen).
class _ClashStrip extends StatelessWidget {
  const _ClashStrip({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Container(
      key: const ValueKey('set-clash-strip'),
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
              Text(S.bookOver, style: displayStyle(t.at, 27)),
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

/// A color-set button: three swatches and the name; thick border, and the
/// accent border while it has the keyboard focus.
class _ThemeButton extends StatefulWidget {
  const _ThemeButton({
    super.key,
    required this.theme,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final SignTheme theme;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  State<_ThemeButton> createState() => _ThemeButtonState();
}

class _ThemeButtonState extends State<_ThemeButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    Widget swatch(Color c) => Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: c,
        border: Border.all(color: t.ink, width: 1),
      ),
    );
    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: widget.label,
      child: Material(
        color: widget.selected ? t.soft : Colors.transparent,
        shape: const RoundedRectangleBorder(),
        child: InkWell(
          onTap: widget.onPressed,
          onFocusChange: (v) => setState(() => _focused = v),
          focusColor: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border.all(color: _focused ? t.tag : t.ink, width: 3),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                swatch(widget.theme.head),
                const SizedBox(width: 4),
                swatch(widget.theme.b1),
                const SizedBox(width: 4),
                swatch(widget.theme.b2),
                const SizedBox(width: 8),
                Text(widget.label, style: boldStyle(t.ink, 17)),
                if (widget.selected) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.check, size: 18, color: t.ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
