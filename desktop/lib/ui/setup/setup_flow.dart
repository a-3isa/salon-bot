import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backup/backup_service.dart' show recoverySavedSettingKey;
import '../../data/settings_repo.dart';
import '../../data/setup_state.dart';
import '../../db/app_db.dart' show StaffData;
import '../../strings.dart';
import '../format.dart';
import '../../printing/slip_sheet.dart';
import '../money/money_widgets.dart';
import '../money/slips.dart' show printSlip;
import '../providers.dart';
import '../settings/logo_picker.dart';
import '../settings/services_section.dart';
import '../staff/staff_form.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';
import '../widgets/sign_select.dart';
import '../widgets/theme_button.dart';

/// First-run setup: name and logo, colors, hours and places, staff, services
/// and prices, printer, admin password, backup folder.
///
/// Every step saves into the real repositories when the person goes on, and
/// the step it stands on is saved in the settings ([setupStepKey]). Closing
/// the app halfway therefore brings the person back to the same step with the
/// earlier answers in place. The last step marks setup done; the app then
/// opens the shell ([SalonApp] watches [setupStateProvider]). Setup asks
/// nothing about the bot: the Online edition's bot switches are in the
/// settings.
class SetupFlow extends ConsumerStatefulWidget {
  const SetupFlow({super.key, required this.initial});

  /// The step to open on (the saved one).
  final SetupStep initial;

  @override
  ConsumerState<SetupFlow> createState() => _SetupFlowState();
}

class _SetupFlowState extends ConsumerState<SetupFlow> {
  late SetupStep _step = widget.initial;

  /// Set before the first await of a move.
  bool _moving = false;

  Future<void> _move(SetupStep to) async {
    if (_moving) return;
    _moving = true;
    final db = ref.read(dbProvider);
    try {
      await writeSetupStep(db, to);
      if (mounted) setState(() => _step = to);
    } finally {
      _moving = false;
    }
  }

  Future<void> _next() async {
    final i = _step.index;
    if (i + 1 < SetupStep.values.length) return _move(SetupStep.values[i + 1]);
    if (_moving) return;
    _moving = true;
    final db = ref.read(dbProvider);
    final container = ProviderScope.containerOf(context);
    try {
      await markSetupDone(db);
      // The app watches this: it swaps the setup for the shell.
      container.invalidate(setupStateProvider);
    } finally {
      _moving = false;
    }
  }

  Future<void> _back() async {
    final i = _step.index;
    if (i > 0) await _move(SetupStep.values[i - 1]);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final total = SetupStep.values.length;
    final step = _step;
    final first = step.index == 0;
    final onBack = first ? null : _back;
    final body = switch (step) {
      SetupStep.name => _NameStep(onNext: _next),
      SetupStep.theme => _ThemeStep(onNext: _next, onBack: onBack),
      SetupStep.hours => _HoursStep(onNext: _next, onBack: onBack),
      SetupStep.staff => _StaffStep(onNext: _next, onBack: onBack),
      SetupStep.services => _ServicesStep(onNext: _next, onBack: onBack),
      SetupStep.printer => _PrinterStep(onNext: _next, onBack: onBack),
      SetupStep.password => _PasswordStep(onNext: _next, onBack: onBack),
      SetupStep.code => _CodeStep(onNext: _next, onBack: onBack),
      SetupStep.backup => _BackupStep(onNext: _next, onBack: onBack),
    };
    return Scaffold(
      key: const ValueKey('setup-flow'),
      backgroundColor: t.gd,
      body: Column(
        children: [
          Container(
            color: t.head,
            padding: const EdgeInsets.fromLTRB(28, 14, 28, 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    S.suTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: SignTheme.display,
                      fontSize: 40,
                      height: 1.1,
                      color: t.ht,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Text(
                  S.suStepOf(step.index + 1, total),
                  key: const ValueKey('setup-counter'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                    color: t.ht,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: KeyedSubtree(
                    key: ValueKey('setup-step-${step.name}'),
                    child: Container(
                      color: t.pa,
                      padding: const EdgeInsets.all(28),
                      child: body,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What every step shares: the busy flag (set before the first await of a
/// save, so a second press does nothing), the error line, and the saving
/// buttons.
mixin _StepRunner<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  String? error;

  /// Runs [save] (null means it worked, otherwise the error to show) and,
  /// when it worked, [then] (the move to the next step). Everything from
  /// `ref` must be read before calling this.
  Future<void> advance(
    Future<String?> Function() save,
    Future<void> Function() then,
  ) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    String? err;
    try {
      err = await save();
      if (err == null) await then();
    } catch (_) {
      err = S.seFailed;
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      error = err;
    });
  }

  void fail(String text) => setState(() => error = text);

  Widget frame(
    BuildContext context, {
    required String title,
    String? hint,
    required List<Widget> children,
    required VoidCallback? onNext,
    Future<void> Function()? onBack,
    String? nextLabel,
  }) {
    final t = context.sign;
    // The page scrolls; the error line and the buttons stay in view.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: displayStyle(t.ink, 44)),
                if (hint != null) ...[
                  const SizedBox(height: 4),
                  Text(hint, style: boldStyle(t.ink, 18)),
                ],
                const SizedBox(height: 16),
                ...children,
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          ErrorBanner(error!, key: const ValueKey('setup-error')),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SignButton(
              key: const ValueKey('setup-next'),
              label: nextLabel ?? S.adminContinue,
              icon: Icons.check,
              kind: SignKind.main,
              onPressed: busy ? null : onNext,
            ),
            if (onBack != null)
              SignButton(
                key: const ValueKey('setup-back'),
                label: S.back,
                kind: SignKind.outline,
                onPressed: busy ? null : () => onBack(),
              ),
            if (busy)
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 4, color: t.tag),
              ),
          ],
        ),
      ],
    );
  }
}

/// Step 1: the salon's name and logo.
class _NameStep extends ConsumerStatefulWidget {
  const _NameStep({required this.onNext});

  final Future<void> Function() onNext;

  @override
  ConsumerState<_NameStep> createState() => _NameStepState();
}

class _NameStepState extends ConsumerState<_NameStep> with _StepRunner {
  final _name = TextEditingController();
  Uint8List? _logo;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    final licensed = ref.read(licenseProvider)?.salonName ?? '';
    try {
      final s = await SettingsRepo(db).load();
      if (!mounted) return;
      setState(() {
        // The name on the license is the first suggestion.
        _name.text = s.name.isNotEmpty ? s.name : licensed;
        _logo = s.logo;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => error = S.seFailed);
    }
  }

  Future<void> _pickLogo() async {
    if (busy) return;
    final pick = ref.read(logoPickerProvider);
    setState(() {
      busy = true;
      error = null;
    });
    String? err;
    Uint8List? bytes;
    try {
      bytes = await pick();
      if (bytes != null && bytes.length > maxLogoBytes) {
        bytes = null;
        err = S.seLogoBig;
      }
    } catch (_) {
      err = S.seLogoFailed;
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      error = err;
      if (bytes != null) _logo = bytes;
    });
  }

  Future<void> _next() async {
    final name = _name.text.trim();
    if (name.isEmpty) return fail(S.seNeedName);
    final container = ProviderScope.containerOf(context);
    final db = ref.read(dbProvider);
    final logo = _logo;
    final then = widget.onNext;
    await advance(() async {
      final s = await SettingsRepo(db).load();
      s
        ..name = name
        ..logo = logo;
      await saveSettings(container, s);
      return null;
    }, then);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return frame(
      context,
      title: S.suNameTitle,
      onNext: _loaded ? _next : null,
      children: [
        Field(
          key: const ValueKey('su-name'),
          label: S.seName,
          controller: _name,
          autofocus: true,
          enabled: _loaded && !busy,
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => _next(),
        ),
        const SizedBox(height: 14),
        Text(S.seLogo, style: boldStyle(t.ink, 17)),
        const SizedBox(height: 4),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_logo != null)
              Container(
                key: const ValueKey('su-logo-preview'),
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
              key: const ValueKey('su-logo-pick'),
              label: S.sePickLogo,
              icon: Icons.image,
              kind: SignKind.outline,
              onPressed: busy ? null : _pickLogo,
            ),
            if (_logo != null)
              SignButton(
                key: const ValueKey('su-logo-remove'),
                label: S.seRemoveLogo,
                kind: SignKind.outline,
                onPressed: busy ? null : () => setState(() => _logo = null),
              ),
          ],
        ),
      ],
    );
  }
}

/// Step 2: the color set, saved the moment it is chosen (the app changes
/// colors at once).
class _ThemeStep extends ConsumerStatefulWidget {
  const _ThemeStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_ThemeStep> createState() => _ThemeStepState();
}

class _ThemeStepState extends ConsumerState<_ThemeStep> with _StepRunner {
  Future<void> _choose(String name) async {
    if (busy) return;
    final container = ProviderScope.containerOf(context);
    final db = ref.read(dbProvider);
    setState(() {
      busy = true;
      error = null;
    });
    String? err;
    try {
      final s = await SettingsRepo(db).load();
      s.theme = name;
      await saveSettings(container, s);
    } catch (_) {
      err = S.seFailed;
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(settingsProvider).value?.theme ?? 'signboard';
    return frame(
      context,
      title: S.seColors,
      onBack: widget.onBack,
      onNext: () => advance(() async => null, widget.onNext),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < SignTheme.names.length; i++)
              ThemeButton(
                key: ValueKey('su-theme-${SignTheme.names[i]}'),
                theme: SignTheme.of(SignTheme.names[i]),
                label: S.seThemeNames[i],
                selected: current == SignTheme.names[i],
                onPressed: () => _choose(SignTheme.names[i]),
              ),
          ],
        ),
      ],
    );
  }
}

/// Step 3: opening and closing hour, length of a booking window and places
/// per window.
class _HoursStep extends ConsumerStatefulWidget {
  const _HoursStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_HoursStep> createState() => _HoursStepState();
}

class _HoursStepState extends ConsumerState<_HoursStep> with _StepRunner {
  final _open = TextEditingController();
  final _close = TextEditingController();
  final _length = TextEditingController();
  final _capacity = TextEditingController();
  int _dayStart = 360;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _open.dispose();
    _close.dispose();
    _length.dispose();
    _capacity.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    try {
      final s = await SettingsRepo(db).load();
      if (!mounted) return;
      setState(() {
        _open.text = hmText(s.openMinute);
        _close.text = hmText(s.closeMinute);
        _length.text = '${s.windowLength}';
        _capacity.text = '${s.capacity}';
        _dayStart = s.dayStartMinute;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => error = S.seFailed);
    }
  }

  ({int open, int close, int length})? _hours() =>
      typedHours(_open.text, _close.text, _length.text, dayStart: _dayStart);

  int get _windowCount => windowCountOf(_hours());

  Future<void> _next() async {
    if (parseHm(_open.text) == null || parseHm(_close.text) == null) {
      return fail(S.seBadHours);
    }
    final hours = _hours();
    if (hours == null || hours.length < 1) return fail(S.seBadLength);
    if (_windowCount < 1) return fail(S.seNoWindow);
    final capacity = int.tryParse(latinDigits(_capacity.text.trim()));
    if (capacity == null || capacity < 1) return fail(S.seBadCapacity);
    final container = ProviderScope.containerOf(context);
    final db = ref.read(dbProvider);
    final then = widget.onNext;
    await advance(() async {
      final s = await SettingsRepo(db).load();
      s
        ..openMinute = hours.open
        ..closeMinute = hours.close
        ..windowLength = hours.length
        ..capacity = capacity;
      await saveSettings(container, s);
      return null;
    }, then);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    void clear(String _) => setState(() => error = null);
    return frame(
      context,
      title: S.seHours,
      hint: S.seHoursHint,
      onBack: widget.onBack,
      onNext: _loaded ? _next : null,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Field(
                key: const ValueKey('su-open'),
                label: S.seOpen,
                controller: _open,
                enabled: _loaded && !busy,
                onChanged: clear,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Field(
                key: const ValueKey('su-close'),
                label: S.seClose,
                controller: _close,
                enabled: _loaded && !busy,
                onChanged: clear,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Field(
                key: const ValueKey('su-length'),
                label: S.seLength,
                controller: _length,
                enabled: _loaded && !busy,
                keyboardType: TextInputType.number,
                onChanged: clear,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Field(
                key: const ValueKey('su-capacity'),
                label: S.seCapacity,
                controller: _capacity,
                enabled: _loaded && !busy,
                keyboardType: TextInputType.number,
                onChanged: clear,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          S.seWindowsCount(_windowCount),
          key: const ValueKey('su-windows-count'),
          style: boldStyle(t.ink, 22),
        ),
      ],
    );
  }
}

/// Step 4: barbers and workers, at least one barber.
class _StaffStep extends ConsumerStatefulWidget {
  const _StaffStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_StaffStep> createState() => _StaffStepState();
}

class _StaffStepState extends ConsumerState<_StaffStep> with _StepRunner {
  List<StaffData> _barbers = const [];
  List<StaffData> _workers = const [];
  bool _dialog = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// A plain read: a stream would leave a timer behind in tests.
  Future<void> _reload() async {
    final repo = ref.read(staffRepoProvider);
    try {
      final barbers = await repo.watch('barber').first;
      final workers = await repo.watch('worker').first;
      if (!mounted) return;
      setState(() {
        _barbers = barbers;
        _workers = workers;
      });
    } catch (_) {
      if (mounted) setState(() => error = S.seFailed);
    }
  }

  Future<void> _form(String kind, {StaffData? staff}) async {
    if (_dialog || busy) return;
    _dialog = true;
    try {
      await showStaffForm(context, kind: kind, staff: staff);
    } finally {
      _dialog = false;
    }
    if (mounted) {
      setState(() => error = null);
      await _reload();
    }
  }

  Future<void> _next() async {
    final repo = ref.read(staffRepoProvider);
    final then = widget.onNext;
    await advance(() async {
      final barbers = await repo.watch('barber').first;
      return barbers.isEmpty ? S.suNeedBarber : null;
    }, then);
  }

  Widget _row(SignTheme t, StaffData s, String kind) => Container(
    key: ValueKey('su-staff-${s.id}'),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: t.ln, width: 3)),
    ),
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            s.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: displayStyle(t.ink, 25),
          ),
        ),
        const SizedBox(width: 8),
        SignButton(
          key: ValueKey('su-edit-${s.id}'),
          label: S.ctEdit,
          icon: Icons.edit,
          kind: SignKind.outline,
          onPressed: () => _form(kind, staff: s),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return frame(
      context,
      title: S.tabTeam,
      hint: S.suStaffHint,
      onBack: widget.onBack,
      onNext: _next,
      children: [
        for (final s in _barbers) _row(t, s, 'barber'),
        for (final s in _workers) _row(t, s, 'worker'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            SignButton(
              key: const ValueKey('su-add-barber'),
              label: S.sfNewBarber,
              icon: Icons.add,
              kind: SignKind.outline,
              onPressed: () => _form('barber'),
            ),
            SignButton(
              key: const ValueKey('su-add-worker'),
              label: S.sfNewWorker,
              icon: Icons.add,
              kind: SignKind.outline,
              onPressed: () => _form('worker'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Step 5: the services (the 8 defaults, all off) with a price for every one
/// turned on, and own services. The same list as in the settings, without the
/// bot switch.
class _ServicesStep extends ConsumerStatefulWidget {
  const _ServicesStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_ServicesStep> createState() => _ServicesStepState();
}

class _ServicesStepState extends ConsumerState<_ServicesStep> with _StepRunner {
  Future<void> _next() async {
    final catalog = ref.read(catalogRepoProvider);
    final then = widget.onNext;
    await advance(() async {
      final on = await catalog.watchServices(shownInApp: true).first;
      return on.isEmpty ? S.suNeedService : null;
    }, then);
  }

  @override
  Widget build(BuildContext context) {
    return frame(
      context,
      title: S.svTitle,
      hint: S.suServicesHint,
      onBack: widget.onBack,
      onNext: _next,
      children: const [ServicesSection(online: false)],
    );
  }
}

/// Step 6: the printer (may be left for later).
class _PrinterStep extends ConsumerStatefulWidget {
  const _PrinterStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_PrinterStep> createState() => _PrinterStepState();
}

class _PrinterStepState extends ConsumerState<_PrinterStep> with _StepRunner {
  List<String> _printers = const [];
  String _printer = '';
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    final api = ref.read(receiptPrinterProvider);
    try {
      final s = await SettingsRepo(db).load();
      var printers = const <String>[];
      try {
        printers = await api.printers();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _printer = s.printer;
        _printers = printers;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => error = S.seFailed);
    }
  }

  Future<void> _next() async {
    final container = ProviderScope.containerOf(context);
    final db = ref.read(dbProvider);
    final printer = _printer;
    final then = widget.onNext;
    await advance(() async {
      final s = await SettingsRepo(db).load();
      s.printer = printer;
      await saveSettings(container, s);
      return null;
    }, then);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final shown = {..._printers, if (_printer.isNotEmpty) _printer}.toList();
    return frame(
      context,
      title: S.printer,
      hint: S.suPrinterHint,
      onBack: widget.onBack,
      onNext: _loaded ? _next : null,
      children: [
        SignSelect<String>(
          key: const ValueKey('su-printer'),
          label: S.printer,
          value: _printer,
          items: [('', S.sePickPrinter), for (final p in shown) (p, p)],
          onChanged: busy ? null : (v) => setState(() => _printer = v),
        ),
        if (_loaded && _printers.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(S.noPrinters, style: TextStyle(color: t.ink)),
          ),
      ],
    );
  }
}

/// Step 7: the admin password, typed twice. The only way a first password is
/// set. When one is already saved (the person came back to this step) empty
/// boxes keep it.
class _PasswordStep extends ConsumerStatefulWidget {
  const _PasswordStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_PasswordStep> createState() => _PasswordStepState();
}

class _PasswordStepState extends ConsumerState<_PasswordStep> with _StepRunner {
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _has = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    try {
      final hash = await readSetting(db, 'adminHash');
      if (mounted) setState(() => _has = hash != null && hash.isNotEmpty);
    } catch (_) {}
  }

  Future<void> _next() async {
    final next = _new.text;
    if (_has && next.isEmpty && _confirm.text.isEmpty) {
      return advance(() async => null, widget.onNext);
    }
    if (next.length < 4) return fail(S.pwShort);
    if (next != _confirm.text) return fail(S.pwMismatch);
    final lock = ref.read(adminLockProvider);
    final then = widget.onNext;
    await advance(() async {
      await lock.setPassword(next);
      return null;
    }, then);
  }

  @override
  Widget build(BuildContext context) {
    void clear(String _) => setState(() => error = null);
    return frame(
      context,
      title: S.pwTitle,
      hint: _has ? S.suPasswordKept : S.suPasswordHint,
      onBack: widget.onBack,
      onNext: _next,
      children: [
        Field(
          key: const ValueKey('su-pw-new'),
          label: S.pwNew,
          controller: _new,
          obscure: true,
          enabled: !busy,
          onChanged: clear,
        ),
        const SizedBox(height: 12),
        Field(
          key: const ValueKey('su-pw-confirm'),
          label: S.pwConfirm,
          controller: _confirm,
          obscure: true,
          enabled: !busy,
          onChanged: clear,
          onSubmitted: (_) => _next(),
        ),
      ],
    );
  }
}

/// Step 8: the recovery code that opens the backups on any PC.
///
/// A new code is made when the step opens, saved (as a key, never as the
/// code) on this PC, and shown large with a copy button and a print button.
/// The only way on is the "I saved it" press, which writes
/// [recoverySavedSettingKey]. Opening the step again after that (going back
/// and forward) shows a note and never makes or shows another code. Closing
/// the app before the press leaves no mark, so the next start makes a NEW
/// code: the unsaved one is of no use to anybody. The code lives only in this
/// widget's memory, and is not logged.
class _CodeStep extends ConsumerStatefulWidget {
  const _CodeStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_CodeStep> createState() => _CodeStepState();
}

class _CodeStepState extends ConsumerState<_CodeStep> with _StepRunner {
  /// The code on screen, null once saved or while there is none to show.
  String? _code;

  /// The step has decided what to show (a code, or the note).
  bool _ready = false;
  bool _copied = false;
  bool _printing = false;
  String? _printNote;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _code = null;
    super.dispose();
  }

  Future<void> _prepare() async {
    final db = ref.read(dbProvider);
    final service = ref.read(backupServiceProvider);
    try {
      final saved = await readSetting(db, recoverySavedSettingKey);
      final kept = saved == '1' && await service.hasRecoveryKey();
      if (kept) {
        if (mounted) setState(() => _ready = true);
        return;
      }
      final code = service.newRecoveryCode();
      await service.enableWithCode(code);
      if (!mounted) return;
      setState(() {
        _code = code;
        _ready = true;
      });
    } catch (_) {
      if (mounted) setState(() => error = S.suCodeFailed);
    }
  }

  /// `ABCDE-FGHJK-LMNPQ-RSTUV`.
  String _grouped(String c) => [
    for (var i = 0; i < c.length; i += 5)
      c.substring(i, i + 5 > c.length ? c.length : i + 5),
  ].join('-');

  Future<void> _copy() async {
    final c = _code;
    if (c == null) return;
    await Clipboard.setData(ClipboardData(text: _grouped(c)));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _print() async {
    final c = _code;
    if (c == null || _printing) return;
    _printing = true;
    final db = ref.read(dbProvider);
    final printer = ref.read(receiptPrinterProvider);
    final render = ref.read(slipRendererProvider);
    setState(() => _printNote = null);
    var ok = false;
    try {
      final s = await SettingsRepo(db).load();
      final g = _grouped(c).split('-');
      final half = (g.length + 1) ~/ 2;
      ok = await printSlip(
        slip: SlipData(
          salonName: s.name,
          phone: s.phone,
          title: S.bkSlipTitle,
          lines: [
            SlipLine('', g.take(half).join('-'), bold: true),
            SlipLine('', g.skip(half).join('-'), bold: true),
          ],
          signLine: S.bkSlipNote,
        ),
        printer: printer,
        printerName: s.printer,
        render: render,
      );
    } catch (_) {
      ok = false;
    }
    _printing = false;
    if (!mounted) return;
    setState(() {
      _printNote = ok ? S.suCodePrinted : S.suCodePrintFailed;
    });
  }

  Future<void> _saved() async {
    final db = ref.read(dbProvider);
    final then = widget.onNext;
    final showing = _code != null;
    await advance(() async {
      if (showing) await writeSetting(db, recoverySavedSettingKey, '1');
      return null;
    }, then);
    // The code goes from memory with the press.
    if (mounted && error == null && showing) setState(() => _code = null);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final c = _code;
    return frame(
      context,
      title: S.suCodeTitle,
      hint: c != null ? S.suCodeHint : (_ready ? S.suCodeShown : null),
      onBack: widget.onBack,
      nextLabel: c != null ? S.suCodeSaved : null,
      onNext: _ready ? _saved : null,
      children: [
        if (c != null) ...[
          Container(
            key: const ValueKey('su-code-box'),
            color: t.head,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SelectableText(
                _grouped(c),
                key: const ValueKey('su-code'),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                  fontSize: 44,
                  letterSpacing: 2,
                  color: t.ht,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SignButton(
                key: const ValueKey('su-code-copy'),
                label: _copied ? S.copied : S.copy,
                icon: Icons.copy,
                kind: SignKind.outline,
                onPressed: busy ? null : _copy,
              ),
              SignButton(
                key: const ValueKey('su-code-print'),
                label: S.suCodePrint,
                icon: Icons.print,
                kind: SignKind.outline,
                onPressed: busy ? null : _print,
              ),
            ],
          ),
          if (_printNote != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _printNote!,
                key: const ValueKey('su-code-print-note'),
                style: boldStyle(t.ink, 17),
              ),
            ),
        ],
      ],
    );
  }
}

/// Step 9: the folder the backups go to. The last step: its button says تم.
class _BackupStep extends ConsumerStatefulWidget {
  const _BackupStep({required this.onNext, required this.onBack});

  final Future<void> Function() onNext;
  final Future<void> Function()? onBack;

  @override
  ConsumerState<_BackupStep> createState() => _BackupStepState();
}

class _BackupStepState extends ConsumerState<_BackupStep> with _StepRunner {
  final _folder = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    try {
      final s = await SettingsRepo(db).load();
      if (!mounted) return;
      setState(() {
        _folder.text = s.backupFolder;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => error = S.seFailed);
    }
  }

  Future<void> _pick() async {
    if (busy) return;
    final pick = ref.read(folderPickerProvider);
    setState(() {
      busy = true;
      error = null;
    });
    String? path;
    try {
      path = await pick();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      busy = false;
      if (path != null && path.isNotEmpty) _folder.text = path;
    });
  }

  Future<void> _next() async {
    final path = _folder.text.trim();
    if (path.isEmpty) return fail(S.suNeedFolder);
    final container = ProviderScope.containerOf(context);
    final db = ref.read(dbProvider);
    final then = widget.onNext;
    await advance(() async {
      if (!await Directory(path).exists()) return S.suBadFolder;
      final s = await SettingsRepo(db).load();
      s.backupFolder = path;
      await saveSettings(container, s);
      return null;
    }, then);
  }

  @override
  Widget build(BuildContext context) {
    return frame(
      context,
      title: S.suBackupTitle,
      hint: S.suBackupHint,
      onBack: widget.onBack,
      nextLabel: S.done,
      onNext: _loaded ? _next : null,
      children: [
        Field(
          key: const ValueKey('su-folder'),
          label: S.suBackupFolder,
          controller: _folder,
          enabled: _loaded && !busy,
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => _next(),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SignButton(
            key: const ValueKey('su-folder-pick'),
            label: S.suPickFolder,
            icon: Icons.folder_open,
            kind: SignKind.outline,
            onPressed: busy ? null : _pick,
          ),
        ),
      ],
    );
  }
}
