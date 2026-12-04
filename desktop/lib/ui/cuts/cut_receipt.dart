import 'dart:ui' as ui;

import 'package:drift/drift.dart'
    show BooleanExpressionOperators, CustomExpression, OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/cut_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../printing/receipt_data.dart';
import '../../printing/receipt_widget.dart';
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';

/// Shows the newest receipt of a sale with the sale's products under it.
/// Each product that is still sold has a refund button, which asks for a
/// reason and the password. A refunded product stays listed and is marked.
Future<void> showCutReceipt(BuildContext context, {required String saleId}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CutReceiptDialog(saleId: saleId),
    );

class _CutReceiptDialog extends ConsumerStatefulWidget {
  const _CutReceiptDialog({required this.saleId});

  final String saleId;

  @override
  ConsumerState<_CutReceiptDialog> createState() => _CutReceiptDialogState();
}

class _CutReceiptDialogState extends ConsumerState<_CutReceiptDialog> {
  ReceiptData? _data;
  ui.Image? _logo;
  List<SaleItem> _products = const [];
  bool _failed = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _logo?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ++_token;
    final db = ref.read(dbProvider);
    final sales = ref.read(saleRepoProvider);
    try {
      final receipts =
          await (db.select(db.receipts)
                ..where((r) => r.saleId.equals(widget.saleId))
                ..orderBy([
                  (r) =>
                      OrderingTerm.desc(const CustomExpression<int>('rowid')),
                ])
                ..limit(1))
              .get();
      final products =
          await (db.select(db.saleItems)
                ..where(
                  (i) =>
                      i.saleId.equals(widget.saleId) & i.kind.equals('product'),
                )
                ..orderBy([
                  (i) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
                ]))
              .get();
      final data = await sales.receipt(receipts.single.id);
      ui.Image? logo;
      if (data.logo != null) {
        try {
          final codec = await ui.instantiateImageCodec(data.logo!);
          logo = (await codec.getNextFrame()).image;
        } catch (_) {
          logo = null; // a bad logo: show the receipt without it
        }
      }
      if (!mounted || token != _token) {
        logo?.dispose();
        return;
      }
      setState(() {
        _logo?.dispose();
        _logo = logo;
        _data = data;
        _products = products;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _refund(SaleItem item) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => _RefundDialog(item: item),
    );
    // Whatever way it closed, what the receipt shows is read again.
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final data = _data;
    return Dialog(
      key: const ValueKey('cut-receipt-dialog'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      shape: const RoundedRectangleBorder(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          color: t.soft,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: data != null
                            ? ReceiptWidget(data, logoImage: _logo)
                            : _failed
                            ? Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  S.rvLoadFailed,
                                  style: TextStyle(
                                    color: t.ink,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 20,
                                  ),
                                ),
                              )
                            : const SizedBox(height: 120),
                      ),
                      if (data != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          S.crProducts,
                          style: TextStyle(
                            fontFamily: SignTheme.display,
                            fontSize: 30,
                            color: t.ink,
                          ),
                        ),
                        if (_products.isEmpty)
                          Text(
                            S.crNoProducts,
                            style: TextStyle(
                              color: t.ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 17,
                            ),
                          ),
                        for (final p in _products) _line(t, p),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SignButton(
                  key: const ValueKey('receipt-close'),
                  label: S.rvClose,
                  kind: SignKind.outline,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(SignTheme t, SaleItem p) {
    return Container(
      key: ValueKey('product-line-${p.id}'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ln, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: t.ink,
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ),
          Text(
            '${formatPounds(p.price)} ${S.rcPound}',
            style: TextStyle(color: t.ink, fontSize: 17),
          ),
          const SizedBox(width: 10),
          if (p.active)
            SignButton(
              key: ValueKey('refund-${p.id}'),
              label: S.crRefund,
              kind: SignKind.outline,
              onPressed: () => _refund(p),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              color: t.bd,
              child: Text(
                S.crRefunded,
                style: TextStyle(
                  color: t.bdt,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks why a product comes back, then the password, then refunds it. Pops
/// true when the refund was saved.
class _RefundDialog extends ConsumerStatefulWidget {
  const _RefundDialog({required this.item});

  final SaleItem item;

  @override
  ConsumerState<_RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends ConsumerState<_RefundDialog> {
  final _reason = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final reason = _reason.text.trim();
    if (reason.length < 3) {
      setState(() => _error = S.crNeedReason);
      return;
    }
    final repo = ref.read(cutRepoProvider);
    final id = widget.item.id;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await askAdmin(
        context,
        action: S.actionRefund,
        scope: AdminScope.cuts,
      );
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        return;
      }
      final r = await repo.refundProduct(id, reason: reason);
      if (!mounted) return;
      switch (r) {
        case Edited():
          showToast(context, S.crDone);
          Navigator.of(context).pop(true);
        case NotEdited(:final message):
          setState(() {
            _busy = false;
            _error = message == EditProblem.alreadyRefunded
                ? S.crAlready
                : message == EditProblem.reasonTooShort
                ? S.crNeedReason
                : S.crFailed;
          });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.crFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    // While the refund is being saved the window cannot be closed (Escape, a
    // click outside and the back button all do nothing).
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('refund-dialog'),
        title: S.crReasonTitle(widget.item.name),
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(
              key: const ValueKey('refund-reason'),
              label: S.crReasonLabel,
              controller: _reason,
              autofocus: true,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _confirm(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Container(
                  key: const ValueKey('refund-error'),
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
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SignButton(
                  key: const ValueKey('refund-confirm'),
                  label: S.bookDone,
                  kind: SignKind.main,
                  onPressed: _confirm,
                ),
                SignButton(
                  key: const ValueKey('refund-back'),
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
