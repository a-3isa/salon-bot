import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/booking_repo.dart';
import '../../db/app_db.dart' hide PayRule;
import '../../strings.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/sign_button.dart';
import 'booking_dialog.dart';

/// What the details window asks the screen to do.
enum DetailsAction { pay, move, cancelled }

/// Everything the details window shows, already as text.
class BookingDetailsArgs {
  const BookingDetailsArgs({
    required this.booking,
    required this.customer,
    required this.phone,
    required this.barber,
    required this.services,
    required this.when,
  });

  final Booking booking;
  final String customer;
  final String? phone;
  final String barber;

  /// Names joined with ` + `, hidden services included.
  final String services;

  /// Day and window.
  final String when;
}

Future<DetailsAction?> showBookingDetails(
  BuildContext context,
  BookingDetailsArgs args,
) => showDialog<DetailsAction>(
  context: context,
  builder: (_) => BookingDetails(args: args),
);

/// One booking: its facts, and for an open one: pay, move, cancel.
class BookingDetails extends ConsumerStatefulWidget {
  const BookingDetails({super.key, required this.args});

  final BookingDetailsArgs args;

  @override
  ConsumerState<BookingDetails> createState() => _BookingDetailsState();
}

class _BookingDetailsState extends ConsumerState<BookingDetails> {
  String? _error;

  BookingDetailsArgs get _a => widget.args;

  Future<void> _cancel() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => _AskCancel(name: _a.customer),
    );
    if (yes != true || !mounted) return;
    final r = await ref.read(bookingRepoProvider).cancel(_a.booking.id);
    if (!mounted) return;
    switch (r) {
      case CancelResult.ok:
        Navigator.of(context).pop(DetailsAction.cancelled);
      case CancelResult.notOpen:
        setState(() => _error = S.bookNotOpen);
      case CancelResult.notFound:
        setState(() => _error = S.bookNotFound);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final open = _a.booking.status == 'open';
    final source = _a.booking.source == 'bot' ? S.bySourceBot : S.bySourceDesk;
    return DialogFrame(
      title: shortName(_a.customer),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_a.customer.runes.length > 20) _Row(S.rcCustomer, _a.customer),
          _Row(S.fWindow, _a.when),
          _Row(S.fBarber, _a.barber),
          _Row(S.fServices, _a.services),
          _Row(S.fPhone, _a.phone ?? '-', ltr: true),
          _Row(S.fBookingRef, _a.booking.ref, ltr: true),
          _Row(S.fBookedBy, source),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Container(
              color: t.act,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                _error!,
                style: TextStyle(
                  color: t.at,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (open) ...[
                SignButton(
                  key: const ValueKey('details-pay'),
                  label: S.bookDone,
                  icon: Icons.check,
                  onPressed: () => Navigator.of(context).pop(DetailsAction.pay),
                ),
                SignButton(
                  key: const ValueKey('details-move'),
                  label: S.bookChange,
                  kind: SignKind.soft,
                  onPressed: () =>
                      Navigator.of(context).pop(DetailsAction.move),
                ),
                SignButton(
                  key: const ValueKey('details-cancel'),
                  label: S.bookCancel,
                  kind: SignKind.outline,
                  onPressed: _cancel,
                ),
              ],
              SignButton(
                key: const ValueKey('details-close'),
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

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.ltr = false});

  final String label;
  final String value;
  final bool ltr;

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.ln.withValues(alpha: 0.25))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              textDirection: ltr ? TextDirection.ltr : null,
              style: const TextStyle(fontSize: 18),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Cancel this booking?" Asked before anything is changed.
class _AskCancel extends StatelessWidget {
  const _AskCancel({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return DialogFrame(
      title: S.bookCancelTitle(shortName(name, 16)),
      width: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(S.bookCancelText, style: TextStyle(fontSize: 18)),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: SignButton(
                  key: const ValueKey('ask-yes'),
                  label: S.bookCancelYes,
                  big: true,
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ),
              const SizedBox(width: 12),
              SignButton(
                key: const ValueKey('ask-no'),
                label: S.back,
                kind: SignKind.outline,
                big: true,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
