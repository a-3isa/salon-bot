import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backup/backup_service.dart';
import '../../security/admin_lock.dart';
import '../../strings.dart';
import '../format.dart';
import '../money/money_widgets.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/dialog_frame.dart';
import '../widgets/field.dart';
import '../widgets/lock_dialog.dart';
import '../widgets/sign_button.dart';
import '../widgets/toast.dart';

/// `4 ديسمبر 2026 - 3:40 م` for a backup time.
String backupTime(DateTime when) {
  final l = when.toLocal();
  final mark = l.hour >= 12 ? S.pm : S.am;
  return '${shortDate(isoDay(l))} ${l.year} - ${clockText(l)} $mark';
}

String _backupProblem(BackupOutcome o) => switch (o) {
  BackupOutcome.ok => '',
  BackupOutcome.noFolder => S.bkNoFolder,
  BackupOutcome.folderMissing => S.bkFolderMissing,
  BackupOutcome.folderFull => S.bkFolderFull,
  BackupOutcome.folderNotWritable => S.bkFolderLocked,
  BackupOutcome.noKey => S.bkNoKey,
  BackupOutcome.busy => S.bkBusy,
  BackupOutcome.failed => S.bkFailed,
};

String _restoreProblem(RestoreResult r) => switch (r) {
  RestoreResult.wrongCode => S.bkWrongCode,
  RestoreResult.damaged => S.bkDamaged,
  RestoreResult.newerSchema => S.bkNewer,
  RestoreResult.wrongTenant => S.bkWrongSalon,
  RestoreResult.notAFile => S.bkNotFile,
  RestoreResult.busy => S.bkBusy,
  RestoreResult.cannotSaveCurrent => S.bkCantSaveCurrent,
  _ => S.bkRestoreFailed,
};

/// The backup box of the settings page: when the last good backup was made, a
/// button to make one now, and the restore.
///
/// A backup that fails (folder gone, disk full) says why here, and the last
/// good date stays: it is the date of the last backup that really exists. The
/// restore asks for a backup file (a picker that tests replace), then the
/// recovery code, then the admin password at the very press that confirms; it
/// then closes the database and asks the person to start the app again.
class BackupPanel extends ConsumerStatefulWidget {
  const BackupPanel({super.key});

  @override
  ConsumerState<BackupPanel> createState() => _BackupPanelState();
}

class _BackupPanelState extends ConsumerState<BackupPanel> {
  late final BackupService _service = ref.read(backupServiceProvider);

  DateTime? _last;

  /// Set before the first await of a backup or a restore.
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await _service.refresh();
    } catch (_) {}
    if (mounted) setState(() => _last = _service.lastGood);
  }

  Future<void> _backupNow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    BackupResult? r;
    try {
      r = await _service.backupNow();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _busy = false;
      _last = _service.lastGood;
      _problem = r == null
          ? S.bkFailed
          : (r.ok ? null : _backupProblem(r.outcome));
    });
    if (r != null && r.ok) showToast(context, S.bkMade);
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    // Everything from `ref` before the first await.
    final pick = ref.read(backupFilePickerProvider);
    final exit = ref.read(appExitProvider);
    final service = _service;
    try {
      final ok = await askAdmin(
        context,
        action: S.actionRestore,
        scope: AdminScope.settings,
      );
      if (!ok || !mounted) return;
      final path = await pick();
      if (path == null || !mounted) return;
      final result = await showDialog<RestoreResult>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RestoreDialog(file: File(path), service: service),
      );
      if (!mounted) return;
      if (result == RestoreResult.ok ||
          result == RestoreResult.failedRestartNeeded) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _RestartDialog(
            failed: result == RestoreResult.failedRestartNeeded,
            onExit: exit,
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _problem = S.bkRestoreFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    final last = _last;
    return Container(
      key: const ValueKey('backup-section'),
      color: t.pa,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(S.bkTitle, style: displayStyle(t.ink, 34)),
          const SizedBox(height: 6),
          Text(S.bkHint, style: TextStyle(color: t.ink, fontSize: 16)),
          const SizedBox(height: 12),
          Text(
            last == null ? S.bkNone : S.bkLast(backupTime(last)),
            key: const ValueKey('bk-last'),
            style: boldStyle(t.ink, 20),
          ),
          if (_problem != null) ...[
            const SizedBox(height: 10),
            ErrorBanner(_problem!, key: const ValueKey('bk-problem')),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SignButton(
                key: const ValueKey('bk-now'),
                label: S.bkNow,
                icon: Icons.save,
                kind: SignKind.dark,
                onPressed: _busy ? null : _backupNow,
              ),
              SignButton(
                key: const ValueKey('bk-restore'),
                label: S.bkRestore,
                icon: Icons.restore,
                kind: SignKind.outline,
                onPressed: _busy ? null : _restore,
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
    );
  }
}

/// Takes the recovery code for [file], asks the admin password at the
/// confirming press, and runs the restore. Pops with the result when the
/// database was closed ([RestoreResult.ok], [RestoreResult.failedRestartNeeded]);
/// any other answer is shown here and the box stays.
class _RestoreDialog extends StatefulWidget {
  const _RestoreDialog({required this.file, required this.service});

  final File file;
  final BackupService service;

  @override
  State<_RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends State<_RestoreDialog> {
  final _code = TextEditingController();

  /// Set before the first await of the confirming press.
  bool _busy = false;
  String? _error;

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
    setState(() {
      _busy = true;
      _error = null;
    });
    final service = widget.service;
    final file = widget.file;
    final code = _code.text;
    RestoreResult? result;
    try {
      // The password is asked again here, whatever was opened before.
      final ok = await askAdmin(context, action: S.actionRestore);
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
      Navigator.of(context).pop(result);
      return;
    }
    setState(() {
      _busy = false;
      _error = _restoreProblem(result!);
    });
  }

  @override
  Widget build(BuildContext context) {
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
            Text(S.bkRestoreWarn, style: boldStyle(t.ink, 17)),
            const SizedBox(height: 12),
            Field(
              key: const ValueKey('bk-code'),
              label: S.bkCode,
              controller: _code,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _confirm(),
            ),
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
                  label: S.bkRestoreGo,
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
