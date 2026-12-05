import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/catalog_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../db/tables.dart' show newRowId;
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../money/money_widgets.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';

/// الخدمات والأسعار: every service with its price and two switches, "يظهر
/// في الحجز" and (Online edition only) "يظهر في البوت". Turning a service on
/// when it has no price opens a price box first: cancelling leaves it off,
/// saving turns it on. "خدمة جديدة" adds a service (off until switched on).
/// The password was asked when the settings page opened.
class ServicesSection extends ConsumerStatefulWidget {
  const ServicesSection({
    super.key,
    required this.online,
    this.askPassword = true,
  });

  /// The bot switch shows only when this is true.
  final bool online;

  /// False only in first-run setup, before any password exists. Otherwise a
  /// service box asks the password again before it writes (it may have stood
  /// open past the idle lock).
  final bool askPassword;

  @override
  ConsumerState<ServicesSection> createState() => _ServicesSectionState();
}

class _ServicesSectionState extends ConsumerState<ServicesSection> {
  List<Service> _services = const [];
  bool _loaded = false;
  bool _failed = false;
  int _token = 0;
  String? _error;

  /// Services with a change under way (a second press does nothing).
  final _busy = <String>{};
  bool _dialog = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final token = ++_token;
    final catalog = ref.read(catalogRepoProvider);
    try {
      // A plain read: a stream would leave a timer behind in tests.
      final rows = await catalog.watchServices().first;
      if (!mounted || token != _token) return;
      setState(() {
        _services = rows;
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _toggle(Service s, {required bool bot}) async {
    if (!_busy.add(s.id)) return;
    final catalog = ref.read(catalogRepoProvider);
    try {
      final turnOn = !(bot ? s.showInBot : s.showInApp);
      var next = s;
      if (turnOn && s.price == null) {
        final price = await showDialog<int>(
          context: context,
          builder: (_) => _PriceDialog(name: s.name),
        );
        if (price == null || !mounted) return;
        next = s.copyWith(price: Value(price));
      }
      next = bot
          ? next.copyWith(showInBot: turnOn)
          : next.copyWith(showInApp: turnOn);
      final r = await catalog.saveService(next);
      if (mounted) {
        setState(() => _error = r == SaveServiceResult.ok ? null : S.svFailed);
      }
    } catch (_) {
      if (mounted) setState(() => _error = S.svFailed);
    } finally {
      _busy.remove(s.id);
      if (mounted) _reload();
    }
  }

  Future<void> _edit({Service? service}) async {
    if (_dialog) return;
    _dialog = true;
    try {
      await showDialog<bool>(
        context: context,
        builder: (_) =>
            _ServiceDialog(service: service, askPassword: widget.askPassword),
      );
    } finally {
      _dialog = false;
    }
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Container(
      key: const ValueKey('services-section'),
      color: t.soft,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(S.svTitle, style: displayStyle(t.ink, 34)),
          const SizedBox(height: 10),
          if (_error != null) ...[
            ErrorBanner(_error!, key: const ValueKey('sv-error')),
            const SizedBox(height: 10),
          ],
          if (!_loaded)
            _failed ? const MoneyNote(S.mnLoadFailed) : const SizedBox()
          else
            for (final s in _services) _row(t, s),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SignButton(
              key: const ValueKey('sv-new'),
              label: S.svNew,
              icon: Icons.add,
              kind: SignKind.outline,
              onPressed: () => _edit(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(SignTheme t, Service s) {
    final price = s.price;
    return Container(
      key: ValueKey('sv-row-${s.id}'),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.name,
                  key: ValueKey('sv-name-${s.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: displayStyle(t.ink, 25),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                price == null ? S.svNoPrice : pounds(price),
                key: ValueKey('sv-price-${s.id}'),
                style: boldStyle(price == null ? t.tag : t.ink, 18),
              ),
              const SizedBox(width: 8),
              SignButton(
                key: ValueKey('sv-edit-${s.id}'),
                label: S.ctEdit,
                icon: Icons.edit,
                kind: SignKind.outline,
                onPressed: () => _edit(service: s),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 18,
            runSpacing: 2,
            children: [
              _SwitchLine(
                key: ValueKey('sv-app-${s.id}'),
                label: S.svShowApp,
                value: s.showInApp,
                onChanged: () => _toggle(s, bot: false),
              ),
              if (widget.online)
                _SwitchLine(
                  key: ValueKey('sv-bot-${s.id}'),
                  label: S.svShowBot,
                  value: s.showInBot,
                  onChanged: () => _toggle(s, bot: true),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A switch with its label; pressing the label also toggles it.
class _SwitchLine extends StatelessWidget {
  const _SwitchLine({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return InkWell(
      onTap: onChanged,
      canRequestFocus: false,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: value,
            onChanged: (_) => onChanged(),
            activeThumbColor: t.pa,
            activeTrackColor: t.tag,
            inactiveThumbColor: t.ink,
            inactiveTrackColor: t.pa,
            trackOutlineColor: WidgetStatePropertyAll(t.ink),
            overlayColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? t.tag.withValues(alpha: 0.35)
                  : null,
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: boldStyle(t.ink, 17)),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}

/// Asks the price of a service that has none. Pops the price in piastres, or
/// null when cancelled.
class _PriceDialog extends StatefulWidget {
  const _PriceDialog({required this.name});

  final String name;

  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  final _price = TextEditingController();
  bool _done = false;
  String? _error;

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  void _save() {
    if (_done) return;
    final p = parsePounds(_price.text);
    if (p == null || p <= 0) {
      setState(() => _error = S.svBadPrice);
      return;
    }
    _done = true;
    Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) {
    return DialogFrame(
      key: const ValueKey('price-dialog'),
      title: S.svPriceTitle(widget.name),
      width: 500,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Field(
            key: const ValueKey('price-field'),
            label: S.svPrice,
            controller: _price,
            autofocus: true,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ErrorBanner(_error!, key: const ValueKey('price-error')),
          ],
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SignButton(
                key: const ValueKey('price-save'),
                label: S.save,
                icon: Icons.check,
                kind: SignKind.main,
                onPressed: _save,
              ),
              SignButton(
                key: const ValueKey('price-cancel'),
                label: S.back,
                kind: SignKind.outline,
                onPressed: () {
                  if (_done) return;
                  _done = true;
                  Navigator.of(context).pop();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The new-service box ([service] null) or the change box of one service:
/// a name and a price.
class _ServiceDialog extends ConsumerStatefulWidget {
  const _ServiceDialog({this.service, required this.askPassword});

  final Service? service;
  final bool askPassword;

  @override
  ConsumerState<_ServiceDialog> createState() => _ServiceDialogState();
}

class _ServiceDialogState extends ConsumerState<_ServiceDialog> {
  final _name = TextEditingController();
  final _price = TextEditingController();

  /// Set before the first await of a save.
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = widget.service;
    if (s != null) {
      _name.text = s.name;
      _price.text = s.price == null ? '' : formatPounds(s.price!);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    super.dispose();
  }

  void _fail(String text) => setState(() {
    _busy = false;
    _error = text;
  });

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty) return _fail(S.svNeedName);
    final existing = widget.service;
    final price = parsePounds(_price.text);
    final emptyOk =
        existing != null &&
        existing.price == null &&
        !existing.showInApp &&
        !existing.showInBot &&
        _price.text.trim().isEmpty;
    if (!emptyOk && (price == null || price <= 0)) {
      return _fail(S.svBadPrice);
    }
    final catalog = ref.read(catalogRepoProvider);
    final db = ref.read(dbProvider);
    final now = ref.read(clockProvider).nowUtc();
    final service =
        existing?.copyWith(name: name, price: Value(emptyOk ? null : price)) ??
        Service(
          id: newRowId(),
          tenantId: db.tenantId,
          createdAt: now,
          updatedAt: now,
          name: name,
          price: price,
          showInApp: false,
          showInBot: false,
          sort: 0,
        );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The box may have stood open past the idle lock: the password again
      // before anything is written.
      final ok =
          !widget.askPassword ||
          await askAdmin(
            context,
            action: S.actionServiceSave,
            scope: AdminScope.settings,
          );
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        return;
      }
      final r = await catalog.saveService(service);
      if (!mounted) return;
      switch (r) {
        case SaveServiceResult.ok:
          Navigator.of(context).pop(true);
        case SaveServiceResult.noName:
          _fail(S.svNeedName);
        case SaveServiceResult.needsPrice:
          _fail(S.svBadPrice);
      }
    } catch (_) {
      if (!mounted) return;
      _fail(S.svFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('service-dialog'),
        title: widget.service == null ? S.svNew : S.svEditTitle,
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(
              key: const ValueKey('svd-name'),
              label: S.svName,
              controller: _name,
              autofocus: true,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('svd-price'),
              label: S.svPrice,
              controller: _price,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ErrorBanner(_error!, key: const ValueKey('svd-error')),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SignButton(
                  key: const ValueKey('svd-save'),
                  label: S.save,
                  icon: Icons.check,
                  kind: SignKind.main,
                  onPressed: _save,
                ),
                SignButton(
                  key: const ValueKey('svd-cancel'),
                  label: S.back,
                  kind: SignKind.outline,
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
