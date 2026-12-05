import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../backup/backup_health.dart';
import '../backup/backup_service.dart' show BackupService;
import '../db/app_db.dart' hide PayRule;
import '../security/admin_lock.dart';
import '../strings.dart';
import 'bookings/bookings_screen.dart';
import 'cuts/cuts_screen.dart';
import 'money/money_screen.dart';
import 'pay/pay_screen.dart';
import 'providers.dart';
import 'settings/settings_screen.dart';
import 'staff/staff_screen.dart';
import 'theme.dart';
import 'widgets/lock_dialog.dart';

enum _Tab { bookings, cuts, team, money, settings }

String _title(_Tab t) => switch (t) {
  _Tab.bookings => S.tabBookings,
  _Tab.cuts => S.tabCuts,
  _Tab.team => S.tabTeam,
  _Tab.money => S.tabMoney,
  _Tab.settings => S.settings,
};

String? _scopeOf(_Tab t) => switch (t) {
  _Tab.cuts => AdminScope.cuts,
  _Tab.money => AdminScope.money,
  _Tab.settings => AdminScope.settings,
  _ => null,
};

const _allScopes = [
  AdminScope.cuts,
  AdminScope.money,
  AdminScope.settings,
  AdminScope.staff,
];

/// Header with the salon name, the four tabs and the settings icon, and the
/// body of the open tab. After [AdminLock.idleMinutes] without use it goes
/// back to الحجوزات and closes every opened password scope.
///
/// Tabs القصات and الحسابات and the settings page ask for the password to
/// open, and ask again every time they were left. The bookings tab is the
/// bookings screen; its تم button opens the payment screen in place of the
/// tab body.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  _Tab _tab = _Tab.bookings;

  /// True while the payment screen replaces the body. [_payBooking] is the
  /// booking being paid (null for a walk-in sale).
  bool _paying = false;
  Booking? _payBooking;

  /// True while a payment or a cut edit is being saved. Tab clicks are
  /// ignored then, and the idle lock waits: leaving the screen in the middle
  /// of a save would lose the receipt window. The screens set it (before
  /// their first await) and clear it when the save ends or they go away.
  bool _saving = false;
  late DateTime _lastUse;
  Timer? _idleTimer;

  /// What the warning strip says (it never blocks anything).
  BackupHealth _health = BackupHealth.fine;
  late final BackupService _backup = ref.read(backupServiceProvider);

  @override
  void initState() {
    super.initState();
    // The daily backup runs on its own and never blocks the screens: it
    // reports problems to the settings page, not here.
    _backup.startDaily();
    _lastUse = ref.read(clockProvider).nowUtc();
    // Any click or key anywhere (dialogs included) counts as use.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _idleTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _checkBackupHealth();
      _checkIdle();
    });
  }

  /// Judges the backups again (every few seconds): a failed daily backup or
  /// an old last good one shows in the strip under the header, no password.
  void _checkBackupHealth() {
    final h = backupHealth(
      nowUtc: ref.read(clockProvider).nowUtc(),
      lastGood: _backup.lastGood,
      lastOutcome: _backup.lastOutcome,
      dayStartMinute: ref.read(settingsProvider).value?.dayStartMinute ?? 360,
    );
    if (h != _health && mounted) setState(() => _health = h);
  }

  @override
  void dispose() {
    unawaited(_backup.stop());
    _idleTimer?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent || e is PointerScrollEvent) _used();
  }

  bool _onKey(KeyEvent e) {
    _used();
    return false;
  }

  void _used() {
    _lastUse = ref.read(clockProvider).nowUtc();
    final lock = ref.read(adminLockProvider);
    for (final s in _allScopes) {
      lock.touch(s);
    }
  }

  void _checkIdle() {
    final now = ref.read(clockProvider).nowUtc();
    if (now.difference(_lastUse) <
        const Duration(minutes: AdminLock.idleMinutes)) {
      return;
    }
    // A save in progress finishes first (a few milliseconds): the next check
    // locks. Leaving now would lose the receipt window of a payment.
    if (_saving) return;
    _lastUse = now;
    final lock = ref.read(adminLockProvider);
    for (final s in _allScopes) {
      lock.close(s);
    }
    if (_tab == _Tab.cuts) ref.invalidate(cutsViewProvider);
    // Every box still open over the shell goes too (salary question, close
    // day, service and staff forms, a receipt): none may keep amounts on the
    // screen or save after the lock.
    // A restore that is running keeps its box: its end shows the restart
    // message, and the box holds no amounts. After a restore closed the
    // database the restart message stays too: it is the only way forward.
    if (!_backup.restoring && !_backup.dbClosed) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
    // The payment screen goes too, or it would show again over the lock.
    if (_tab != _Tab.bookings || _paying) {
      setState(() {
        _tab = _Tab.bookings;
        _paying = false;
        _payBooking = null;
        _saving = false;
      });
    }
  }

  void _closePay() {
    if (_paying) setState(() => _paying = false);
  }

  /// The save flag the payment and cut edit screens report.
  void _setSaving(bool saving) => _saving = saving;

  Future<void> _select(_Tab next) async {
    // A payment or an edit is being saved: stay where we are.
    if (_saving) return;
    if (next == _tab) {
      // The open tab button also leaves the payment screen.
      _closePay();
      return;
    }
    final scope = _scopeOf(next);
    if (scope != null) {
      final action = switch (next) {
        _Tab.cuts => S.actionOpenCuts,
        _Tab.money => S.actionOpenMoney,
        _ => S.actionOpenSettings,
      };
      final ok = await askAdmin(context, action: action, scope: scope);
      if (!ok || !mounted) return;
    }
    if (_saving) return;
    // Leaving a locked screen closes it: coming back asks again.
    final left = _scopeOf(_tab);
    if (left != null) ref.read(adminLockProvider).close(left);
    // The cuts tab starts clean the next time.
    if (_tab == _Tab.cuts) ref.invalidate(cutsViewProvider);
    setState(() {
      _tab = next;
      _paying = false;
    });
  }

  Widget _body() {
    if (_paying) {
      return PayScreen(
        key: ValueKey('payscreen-${_payBooking?.id ?? 'new'}'),
        booking: _payBooking,
        onClose: _closePay,
        onBusy: _setSaving,
      );
    }
    if (_tab == _Tab.bookings) {
      return KeyedSubtree(
        key: const ValueKey('body-bookings'),
        child: BookingsScreen(
          onPay: (b) => setState(() {
            _payBooking = b;
            _paying = true;
          }),
        ),
      );
    }
    if (_tab == _Tab.cuts) {
      return KeyedSubtree(
        key: const ValueKey('body-cuts'),
        child: CutsScreen(
          onBusy: _setSaving,
          onNewSale: () => setState(() {
            _payBooking = null;
            _paying = true;
          }),
        ),
      );
    }
    if (_tab == _Tab.team) {
      return const KeyedSubtree(
        key: ValueKey('body-team'),
        child: StaffScreen(),
      );
    }
    if (_tab == _Tab.money) {
      return const KeyedSubtree(
        key: ValueKey('body-money'),
        child: MoneyScreen(),
      );
    }
    return const KeyedSubtree(
      key: ValueKey('body-settings'),
      child: SettingsScreen(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final name = ref.watch(settingsProvider).value?.name ?? '';
    return Scaffold(
      backgroundColor: t.gd,
      body: Column(
        children: [
          _Header(
            salonName: name.isEmpty ? S.appName : name,
            current: _tab,
            onSelect: _select,
          ),
          if (_health != BackupHealth.fine)
            _BackupStrip(
              text: _health == BackupHealth.failed
                  ? S.bkWarnFailed
                  : S.bkWarnOld,
            ),
          Expanded(
            child: ColoredBox(color: t.pa, child: _body()),
          ),
        ],
      ),
    );
  }
}

/// One line under the header when the backups are not working.
class _BackupStrip extends StatelessWidget {
  const _BackupStrip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('backup-warning'),
        width: double.infinity,
        color: t.act,
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
        child: Text(
          text,
          style: TextStyle(
            color: t.at,
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.salonName,
    required this.current,
    required this.onSelect,
  });

  final String salonName;
  final _Tab current;
  final ValueChanged<_Tab> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    const tabs = [_Tab.bookings, _Tab.cuts, _Tab.team, _Tab.money];
    return Container(
      color: t.head,
      padding: const EdgeInsets.fromLTRB(28, 14, 28, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      salonName,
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
                  const SizedBox(width: 12),
                  IconButton(
                    key: const ValueKey('settings-button'),
                    tooltip: S.settings,
                    onPressed: () => onSelect(_Tab.settings),
                    iconSize: 28,
                    color: t.ht,
                    isSelected: current == _Tab.settings,
                    icon: const Icon(Icons.settings),
                    style: IconButton.styleFrom(
                      shape: const RoundedRectangleBorder(),
                      minimumSize: const Size(44, 44),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 24),
          for (final tab in tabs)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: _NavButton(
                label: _title(tab),
                selected: current == tab,
                onTap: () => onSelect(tab),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavButton extends StatefulWidget {
  const _NavButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavButton> createState() => _NavButtonState();
}

class _NavButtonState extends State<_NavButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final fg = widget.selected ? t.ink : t.ht;
    // The ring sits on the header (unselected) or on the page color
    // (selected); the text color of each contrasts with its own ground.
    final ringColor = fg;
    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: widget.label,
      child: Material(
        color: widget.selected ? t.gd : Colors.transparent,
        shape: const RoundedRectangleBorder(),
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (v) => setState(() => _focused = v),
          focusColor: Colors.transparent,
          hoverColor: fg.withValues(alpha: 0.1),
          child: Container(
            key: _focused ? const ValueKey('nav-focus-ring') : null,
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: _focused ? Border.all(color: ringColor, width: 3) : null,
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontFamily: SignTheme.display,
                fontSize: 25,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
