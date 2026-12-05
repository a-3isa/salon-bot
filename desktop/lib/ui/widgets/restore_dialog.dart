import 'dart:io';

import 'package:flutter/material.dart';

import '../../backup/backup_service.dart';
import '../../strings.dart';
import '../format.dart';
import '../money/money_widgets.dart';
import '../theme.dart';
import 'dialog_frame.dart';
import 'field.dart';
import 'lock_dialog.dart';
import 'sign_button.dart';

/// How the confirming press of a restore is guarded.
enum RestoreGate {
  /// The admin password, asked at the very press (settings page).
  adminPassword,

  /// A plain "are you sure" that names what is replaced. For the places where
  /// no password can be asked: the database will not open, or first-run setup
  /// has not made one yet.
  plainConfirm,
}

/// The words for a restore that was refused.
String restoreProblem(RestoreResult r) => switch (r) {
  RestoreResult.wrongCode => S.bkWrongCode,
  RestoreResult.damaged => S.bkDamaged,
  RestoreResult.newerSchema => S.bkNewer,
  RestoreResult.wrongTenant => S.bkWrongSalon,
  RestoreResult.notAFile => S.bkNotFile,
  RestoreResult.busy => S.bkBusy,
  RestoreResult.cannotSaveCurrent => S.bkCantSaveCurrent,
  _ => S.bkRestoreFailed,
};

/// `4 ديسمبر 2026 - 3:40 م` for a backup time.
String backupTime(DateTime when) {
  final l = when.toLocal();
  final mark = l.hour >= 12 ? S.pm : S.am;
  return '${shortDate(isoDay(l))} ${l.year} - ${clockText(l)} $mark';
}

/// Picks a backup file with [pick], reads its date from the header, and opens
/// the restore box. Returns the words for a problem that stopped it before the
/// box (a file that is not a backup), or null (done, or cancelled).
///
/// [warning] makes the text of the box from the backup's date (the default
/// names what is lost); [gate] says how the confirming press is guarded.
Future<String?> openRestoreBox(
  BuildContext context, {
  required BackupService service,
  required Future<String?> Function() pick,
  required void Function() exit,
  required RestoreGate gate,
  String Function(String when) warning = S.bkRestoreWarn,
}) async {
  final path = await pick();
  if (path == null || !context.mounted) return null;
  // The backup's date, from its header, goes in the warning.
  final at = await service.backupDate(File(path));
  if (!context.mounted) return null;
  if (at == null) return S.bkDamaged;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => RestoreDialog(
      file: File(path),
      service: service,
      onExit: exit,
      madeAt: at,
      gate: gate,
      warning: warning,
    ),
  );
  return null;
}

/// Takes the recovery code for [file], guards the confirming press as
/// [gate] says, and runs the restore. When the database was closed
/// ([RestoreResult.ok], [RestoreResult.failedRestartNeeded]) the dialog
/// turns into the restart message itself (it is a route of its own, so it
/// shows even when the page behind it is gone); any other answer is shown
/// here and the box stays.
class RestoreDialog extends StatefulWidget {
  const RestoreDialog({
    super.key,
    required this.file,
    required this.service,
    required this.onExit,
    required this.madeAt,
    this.gate = RestoreGate.adminPassword,
    this.warning = S.bkRestoreWarn,
  });

  final File file;
  final BackupService service;
  final void Function() onExit;

  /// When the backup was made (from its header).
  final DateTime madeAt;
  final RestoreGate gate;
  final String Function(String when) warning;

  @override
  State<RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends State<RestoreDialog> {
  final _code = TextEditingController();

  /// Set before the first await of the confirming press.
  bool _busy = false;
  String? _error;

  /// With [RestoreGate.plainConfirm]: the first press was made, the box now
  /// asks "are you sure".
  bool _sure = false;

  /// Set when the database was closed: the restart message shows.
  RestoreResult? _closed;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    if (_code.text.trim().isEmpty) {
      setState(() => _error = S.bkNeedCode);
      return;
    }
    if (widget.gate == RestoreGate.plainConfirm && !_sure) {
      setState(() {
        _sure = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final service = widget.service;
    final file = widget.file;
    final code = _code.text;
    final gate = widget.gate;
    RestoreResult? result;
    try {
      // With the password gate it is asked again here, whatever was opened
      // before.
      final ok =
          gate == RestoreGate.plainConfirm ||
          await askAdmin(context, action: S.actionRestore);
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        return;
      }
      result = await service.restore(file, code);
    } catch (_) {
      result = RestoreResult.failed;
    }
    if (!mounted) return;
    if (result == RestoreResult.ok ||
        result == RestoreResult.failedRestartNeeded) {
      setState(() => _closed = result);
      return;
    }
    setState(() {
      _busy = false;
      _sure = false;
      _error = restoreProblem(result!);
    });
  }

  @override
  Widget build(BuildContext context) {
    final closed = _closed;
    if (closed != null) {
      return _RestartDialog(
        failed: closed == RestoreResult.failedRestartNeeded,
        onExit: widget.onExit,
      );
    }
    final t = context.sign;
    final name = widget.file.uri.pathSegments.isEmpty
        ? widget.file.path
        : widget.file.uri.pathSegments.last;
    return PopScope(
      canPop: !_busy,
      child: DialogFrame(
        key: const ValueKey('restore-dialog'),
        title: S.bkRestoreTitle,
        subtitle: S.bkRestoreFile(name),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.warning(backupTime(widget.madeAt)),
              key: const ValueKey('bk-warning'),
              style: boldStyle(t.ink, 17),
            ),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('bk-code'),
              label: S.bkCode,
              controller: _code,
              enabled: !_busy && !_sure,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _confirm(),
            ),
            if (_sure) ...[
              const SizedBox(height: 12),
              ErrorBanner(S.bkSureText, key: const ValueKey('bk-sure')),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              ErrorBanner(_error!, key: const ValueKey('bk-restore-error')),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SignButton(
                  key: const ValueKey('bk-confirm'),
                  label: _sure ? S.bkSureGo : S.bkRestoreGo,
                  icon: Icons.restore,
                  kind: SignKind.main,
                  onPressed: _busy ? null : _confirm,
                ),
                SignButton(
                  key: const ValueKey('bk-cancel'),
                  label: S.back,
                  kind: SignKind.outline,
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                ),
                if (_busy)
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 4,
                      color: t.tag,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The restore closed the database: the only way on is to close the app.
class _RestartDialog extends StatelessWidget {
  const _RestartDialog({required this.failed, required this.onExit});

  final bool failed;
  final void Function() onExit;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: DialogFrame(
        key: const ValueKey('restart-dialog'),
        title: failed ? S.bkRestartFailedTitle : S.bkRestartTitle,
        subtitle: failed ? S.bkRestartFailedText : S.bkRestartText,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: SignButton(
            key: const ValueKey('bk-exit'),
            label: S.bkExit,
            icon: Icons.power_settings_new,
            kind: SignKind.main,
            onPressed: onExit,
          ),
        ),
      ),
    );
  }
}
