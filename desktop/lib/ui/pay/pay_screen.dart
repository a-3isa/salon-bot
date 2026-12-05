import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/sale_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';
import 'item_picker.dart';
import 'receipt_view.dart';

/// Payment methods in the order of the mockup: key saved in the payment,
/// then its label.
const _methods = [
  ('cash', S.methodCash),
  ('card', S.methodCard),
  ('instapay', S.methodInstapay),
  ('wallet', S.methodWallet),
];

/// One line of the cart. [price] is null for a service with no price (the
/// payment is held back until the price is set).
class _Line {
  _Line({
    required this.kind,
    required this.refId,
    required this.name,
    required this.price,
    this.staffId,
  });

  final String kind;
  final String refId;
  final String name;
  final int? price;
  String? staffId;

  bool get isService => kind == 'service';
}

String _refusal(PayProblem p) => switch (p) {
  PayProblem.emptyCart => S.payEmptyCartRefused,
  PayProblem.badItem => S.payBadItem,
  PayProblem.badPrice => S.payBadPrice,
  PayProblem.missingBarber => S.payMissingBarber,
  PayProblem.badDiscount => S.payBadDiscount,
  PayProblem.badMethod => S.payBadMethod,
  PayProblem.givenTooLow => S.payGivenTooLow,
  PayProblem.bookingNotFound => S.bookNotFound,
  PayProblem.bookingNotOpen => S.bookNotOpen,
  // The screen fixes the amount of a non-cash payment, so this one is a
  // bug if it ever comes. Say the payment was not saved, nothing more.
  PayProblem.givenNotExact => S.payFailed,
};

/// The payment screen: services and products, discount, method, amount
/// given, and the two ways to finish.
///
/// With a [booking] it starts with the booking's services and its barber.
/// The booking is read again when the screen opens (the row passed in may be
/// seconds old); one that is no longer open cannot be paid. Without one it
/// is a walk-in sale.
///
/// One request id is made when the screen opens and goes with every payment
/// call, so a double press or a retry can never make a second sale.
/// [onClose] is called when the person leaves (default: pop the route).
/// [onBusy] tells the shell when a payment is being saved (true before the
/// first await of the save, false when it ends or this screen goes away), so
/// the shell does not switch tabs or lock in the middle of it.
class PayScreen extends ConsumerStatefulWidget {
  const PayScreen({super.key, this.booking, this.onClose, this.onBusy});

  final Booking? booking;
  final VoidCallback? onClose;
  final ValueChanged<bool>? onBusy;

  @override
  ConsumerState<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends ConsumerState<PayScreen> {
  final String _requestId = const Uuid().v4();
  final _customer = TextEditingController();
  final _given = TextEditingController();
  final _lines = <_Line>[];

  List<StaffData> _barbers = const [];
  bool _loaded = false;
  bool _loadFailed = false;
  bool _closed = false; // the booking is no longer open
  Booking? _booking; // the re-read row
  String _bookingName = '';

  String _method = 'cash';
  int _discount = 0;

  /// Set before the first await of a payment and never cleared once the sale
  /// is saved.
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // Going away never leaves the shell thinking a save is running.
    widget.onBusy?.call(false);
    _customer.dispose();
    _given.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(dbProvider);
    try {
      final given = widget.booking;
      Booking? fresh;
      if (given != null) {
        fresh = await (db.select(
          db.bookings,
        )..where((b) => b.id.equals(given.id))).getSingleOrNull();
      }
      final barbers =
          await (db.select(db.staff)
                ..where((s) => s.kind.equals('barber'))
                ..orderBy([(s) => OrderingTerm.asc(s.name)]))
              .get();
      final lines = <_Line>[];
      var name = '';
      var closed = false;
      if (given != null) {
        if (fresh != null) {
          final c = await (db.select(
            db.customers,
          )..where((c) => c.id.equals(fresh!.customerId))).getSingleOrNull();
          name = c?.name ?? '';
        }
        if (fresh == null || fresh.status != 'open') {
          closed = true;
        } else {
          // Every service of the booking, hidden ones too.
          final ids = (jsonDecode(fresh.serviceIds) as List).cast<String>();
          final rows = await (db.select(
            db.services,
          )..where((s) => s.id.isIn(ids))).get();
          final byId = {for (final s in rows) s.id: s};
          for (final id in ids) {
            final s = byId[id];
            if (s == null) continue;
            lines.add(
              _Line(
                kind: 'service',
                refId: s.id,
                name: s.name,
                price: s.price,
                staffId: fresh.staffId,
              ),
            );
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _booking = fresh;
        _bookingName = name;
        _closed = closed;
        // Working barbers, and the booking's own barber even if he left.
        _barbers = [
          for (final b in barbers)
            if (b.active || b.id == fresh?.staffId) b,
        ];
        _lines
          ..clear()
          ..addAll(lines);
        _loaded = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _loadFailed = true;
        });
      }
    }
  }

  // ---- numbers ----

  int get _subtotal => _lines.fold(0, (a, l) => a + (l.price ?? 0));
  int get _total => _subtotal - _discount;
  bool get _hasUnpriced => _lines.any((l) => l.price == null);

  /// What is handed over: for cash what was typed (empty means exactly the
  /// total), otherwise always the total. Null when the text is not a number.
  int? get _givenAmount {
    if (_method != 'cash') return _total;
    final text = _given.text.trim();
    if (text.isEmpty) return _total;
    return parsePounds(text);
  }

  bool get _canPay {
    if (!_loaded || _loadFailed || _closed || _busy) return false;
    if (_lines.isEmpty || _hasUnpriced) return false;
    if (_lines.any((l) => l.isService && l.staffId == null)) return false;
    final given = _givenAmount;
    return given != null && given >= _total;
  }

  bool get _canEdit => _loaded && !_loadFailed && !_closed && !_busy;

  // ---- cart ----

  Future<void> _addService() async {
    if (_barbers.isEmpty) {
      showToast(context, S.payNoBarbers);
      return;
    }
    final s = await pickService(context);
    if (s == null || !mounted) return;
    setState(() {
      _lines.add(
        _Line(
          kind: 'service',
          refId: s.id,
          name: s.name,
          price: s.price,
          // The booking's barber, else the first one.
          staffId: _booking?.staffId ?? _barbers.first.id,
        ),
      );
    });
  }

  Future<void> _addProduct() async {
    final inCart = <String, int>{};
    for (final l in _lines.where((l) => !l.isService)) {
      inCart[l.refId] = (inCart[l.refId] ?? 0) + 1;
    }
    final p = await pickProduct(context, inCart: inCart);
    if (p == null || !mounted) return;
    setState(() {
      _lines.add(
        _Line(kind: 'product', refId: p.id, name: p.name, price: p.sellPrice),
      );
    });
  }

  void _remove(int i) {
    setState(() {
      _lines.removeAt(i);
      // A discount that no longer fits goes away; a new one asks for the
      // password again.
      if (_discount > _subtotal) {
        _discount = 0;
        showToast(context, S.payDiscountReset);
      }
    });
  }

  Future<void> _askDiscount() async {
    if (!_canEdit || _subtotal == 0) return;
    final ok = await askAdmin(context, action: S.actionDiscount);
    if (!ok || !mounted) return;
    final value = await showDialog<int>(
      context: context,
      builder: (_) => _DiscountDialog(subtotal: _subtotal, current: _discount),
    );
    if (value == null || !mounted) return;
    setState(() => _discount = value);
  }

  // ---- payment ----

  Future<void> _confirm({required bool print}) async {
    if (!_canPay) return; // also false while a payment runs
    final given = _givenAmount!;
    // Before the first await, so a second press in the same moment sees it.
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.onBusy?.call(true);
    final items = [
      for (final l in _lines)
        CartItem(
          kind: l.kind,
          refId: l.refId,
          name: l.name,
          price: l.price!,
          staffId: l.isService ? l.staffId : null,
        ),
    ];
    final PaidSale paid;
    try {
      paid = await ref
          .read(saleRepoProvider)
          .pay(
            requestId: _requestId,
            bookingId: _booking?.id,
            customerName: _customer.text,
            items: items,
            discount: _discount,
            method: _method,
            given: given,
          );
    } on PaymentRefused catch (e) {
      _failed(_refusal(e.problem));
      return;
    } catch (_) {
      _failed(S.payFailed);
      return;
    }
    // The save is over: the receipt window below is a dialog, which blocks
    // the tabs by itself.
    widget.onBusy?.call(false);
    // The sale is saved: from here this screen can never pay again.
    if (!mounted) return;
    if (print) {
      await showReceipt(
        context,
        paid.receiptId,
        print: true,
        clockWentBack: paid.clockWentBack,
      );
    } else {
      showToast(context, S.payDoneNoReceipt(paid.receiptNumber));
    }
    if (mounted) _leave();
  }

  /// The payment did not happen. The cart stays as it was.
  void _failed(String message) {
    widget.onBusy?.call(false);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  void _leave() {
    final close = widget.onClose;
    if (close != null) {
      close();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  // ---- screen ----

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final title = _booking != null
        ? S.payTitle(_bookingName)
        : widget.booking != null
        ? S.payTitle('')
        : S.payNewSale;
    return Material(
      key: const ValueKey('pay-screen'),
      color: t.pa,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: t.ln, width: 3)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: SignTheme.display,
                      fontSize: 38,
                      height: 1.1,
                      color: t.ink,
                    ),
                  ),
                ),
                SignButton(
                  key: const ValueKey('pay-back'),
                  label: S.back,
                  kind: SignKind.outline,
                  onPressed: _busy ? null : _leave,
                ),
              ],
            ),
          ),
          Expanded(
            child: !_loaded
                ? const SizedBox.expand()
                : _loadFailed
                ? Center(
                    child: Text(
                      S.payLoadFailed,
                      style: TextStyle(
                        color: t.ink,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 13, child: _cartBlock(t)),
                      Expanded(flex: 10, child: _payBlock(t)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _cartBlock(SignTheme t) {
    final booking = _booking;
    return Container(
      color: t.b2,
      padding: const EdgeInsets.fromLTRB(28, 18, 28, 18),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: t.bt),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (booking != null)
              Text(
                '${S.fBookingRef} ${booking.ref}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              )
            else
              Field(
                key: const ValueKey('pay-customer'),
                label: S.fCustomer,
                controller: _customer,
                enabled: _canEdit,
              ),
            const SizedBox(height: 8),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_lines.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          S.payEmptyCart,
                          style: const TextStyle(fontSize: 20),
                        ),
                      ),
                    for (var i = 0; i < _lines.length; i++) _lineRow(t, i),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: t.bt, width: 3)),
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _ghostButton(
                    t,
                    const ValueKey('pay-add-service'),
                    S.payAddService,
                    Icons.add,
                    _canEdit ? _addService : null,
                  ),
                  _ghostButton(
                    t,
                    const ValueKey('pay-add-product'),
                    S.payAddProduct,
                    Icons.add,
                    _canEdit ? _addProduct : null,
                  ),
                  _ghostButton(
                    t,
                    const ValueKey('pay-discount'),
                    S.payDiscount,
                    Icons.lock_outline,
                    _canEdit && _subtotal > 0 ? _askDiscount : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// An outline button that stays readable on the colored cart block.
  Widget _ghostButton(
    SignTheme t,
    Key key,
    String label,
    IconData icon,
    VoidCallback? onPressed,
  ) => SignButton(
    key: key,
    label: label,
    icon: icon,
    kind: SignKind.dark,
    onPressed: onPressed,
  );

  Widget _lineRow(SignTheme t, int i) {
    final l = _lines[i];
    final price = l.price;
    return Container(
      key: ValueKey('line-$i'),
      constraints: const BoxConstraints(minHeight: 72),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.bt, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: SignTheme.display,
                    fontSize: 27,
                    height: 1.2,
                    color: t.bt,
                  ),
                ),
                if (l.isService)
                  _barberPicker(t, i, l)
                else
                  Text(
                    S.payProductTag,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            price == null ? '-' : formatPounds(price),
            style: TextStyle(
              fontFamily: SignTheme.display,
              fontSize: 30,
              color: t.bt,
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            key: ValueKey('remove-$i'),
            tooltip: S.payRemove(l.name),
            color: t.bt,
            onPressed: _canEdit ? () => _remove(i) : null,
            icon: const Icon(Icons.close),
            style: IconButton.styleFrom(
              shape: const RoundedRectangleBorder(),
              minimumSize: const Size(44, 44),
            ),
          ),
        ],
      ),
    );
  }

  Widget _barberPicker(SignTheme t, int i, _Line l) {
    final inList = _barbers.any((b) => b.id == l.staffId);
    return DropdownButton<String>(
      key: ValueKey('barber-$i'),
      value: inList ? l.staffId : null,
      isDense: true,
      dropdownColor: t.pa,
      iconEnabledColor: t.bt,
      underline: Container(height: 2, color: t.bt),
      style: TextStyle(
        fontFamily: SignTheme.body,
        fontWeight: FontWeight.w700,
        fontSize: 18,
        color: t.ink,
      ),
      selectedItemBuilder: (_) => [
        for (final b in _barbers)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(b.name, style: TextStyle(color: t.bt)),
          ),
      ],
      items: [
        for (final b in _barbers)
          DropdownMenuItem(value: b.id, child: Text(b.name)),
      ],
      onChanged: _canEdit ? (v) => setState(() => l.staffId = v) : null,
    );
  }

  Widget _payBlock(SignTheme t) {
    final given = _givenAmount;
    final cash = _method == 'cash';
    return Container(
      color: t.pa,
      padding: const EdgeInsets.fromLTRB(28, 18, 28, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    S.payNeeded,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      S.payPounds(formatPounds(_total)),
                      key: const ValueKey('pay-total'),
                      style: TextStyle(
                        fontFamily: SignTheme.display,
                        fontSize: 60,
                        height: 1.1,
                        color: t.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in _methods)
                        Semantics(
                          inMutuallyExclusiveGroup: true,
                          selected: _method == m.$1,
                          child: SignButton(
                            key: ValueKey('method-${m.$1}'),
                            label: m.$2,
                            kind: _method == m.$1
                                ? SignKind.dark
                                : SignKind.soft,
                            onPressed: _canEdit
                                ? () => setState(() => _method = m.$1)
                                : null,
                          ),
                        ),
                    ],
                  ),
                  if (cash) ...[
                    const SizedBox(height: 12),
                    Field(
                      key: const ValueKey('pay-given'),
                      label: S.payGiven,
                      controller: _given,
                      enabled: _canEdit,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(
                            '[0-9\u0660-\u0669\u06F0-\u06F9.,\u066B\u066C]',
                          ),
                        ),
                      ],
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: t.ink, width: 3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _kv(
                          S.rcDiscount,
                          Text(
                            formatPounds(_discount),
                            key: const ValueKey('pay-discount-value'),
                            style: _valueStyle,
                          ),
                        ),
                        if (cash && given == null)
                          _alert(t, S.payBadGiven, 'pay-given-error')
                        else if (cash && given! < _total)
                          _alert(
                            t,
                            S.payShort(formatPounds(_total - given)),
                            'pay-short',
                          )
                        else if (cash)
                          _kv(
                            S.payChange,
                            Text(
                              S.payPounds(formatPounds(given! - _total)),
                              key: const ValueKey('pay-change'),
                              style: _valueStyle,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_closed) _alert(t, S.payBookingClosed, 'pay-booking-closed'),
          if (_hasUnpriced) _alert(t, S.payNoPrice, 'pay-no-price'),
          if (_error != null) _alert(t, _error!, 'pay-error'),
          const SizedBox(height: 10),
          SignButton(
            label: S.payConfirm,
            kind: SignKind.main,
            big: true,
            onPressed: _canPay ? () => _confirm(print: true) : null,
          ),
          const SizedBox(height: 8),
          SignButton(
            label: S.payConfirmNoReceipt,
            kind: SignKind.outline,
            onPressed: _canPay ? () => _confirm(print: false) : null,
          ),
        ],
      ),
    );
  }

  static const _valueStyle = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
  );

  Widget _kv(String label, Widget value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        value,
      ],
    ),
  );

  Widget _alert(SignTheme t, String text, String key) => Semantics(
    liveRegion: true,
    child: Container(
      key: ValueKey(key),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: t.act,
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

/// Asks for the discount in pounds. Returns it in piastres, from 0 to the
/// subtotal.
class _DiscountDialog extends StatefulWidget {
  const _DiscountDialog({required this.subtotal, required this.current});

  final int subtotal;
  final int current;

  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  late final _controller = TextEditingController(
    text: widget.current > 0 ? formatPounds(widget.current) : '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    final value = text.isEmpty ? 0 : parsePounds(text);
    if (value == null || value < 0 || value > widget.subtotal) {
      setState(() => _error = S.discountRange(formatPounds(widget.subtotal)));
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return DialogFrame(
      key: const ValueKey('discount-dialog'),
      title: S.discountTitle,
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Field(
            key: const ValueKey('discount-field'),
            label: S.discountLabel,
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Container(
                color: t.act,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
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
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SignButton(
                key: const ValueKey('discount-ok'),
                label: S.save,
                onPressed: _submit,
              ),
              SignButton(
                label: S.back,
                kind: SignKind.outline,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
