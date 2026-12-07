import 'package:flutter/material.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import '../backup/backup_service.dart';
import '../db/app_db.dart' show WrongKey;
import '../db/key_store.dart' show KeyUnreadable;
import '../strings.dart';
import 'money/money_widgets.dart';
import 'theme.dart';
import 'widgets/restore_dialog.dart';
import 'widgets/sign_button.dart';

/// What the start-failed screen needs to restore a backup when the database
/// cannot be opened: a service that works without an open database, the file
/// picker and the way to close the app.
class StartRestore {
  const StartRestore({
    required this.service,
    required this.pick,
    required this.exit,
  });

  final BackupService service;
  final Future<String?> Function() pick;
  final void Function() exit;
}

/// True for the errors where restoring a backup is the way out: the key does
/// not open the file (a new PC, a changed Windows password), the key file
/// cannot be unlocked, or the file is damaged. Not for a newer app's file
/// (update the app) or another salon's file (put the right license in). Of
/// the SQLite errors only "not a database" (26) and "corrupt" (11) count:
/// a full disk, a busy or read-only file, an I/O error or a failed migration
/// is not mended by replacing the data, so those get the plain failure screen.
bool offersRestore(Object error) =>
    error is WrongKey ||
    error is KeyUnreadable ||
    (error is raw.SqliteException &&
        (error.resultCode == 26 || error.resultCode == 11));

/// Shown when the database (or the setup state) cannot be read. It never
/// touches the data. With a [restore] and an error that a backup can mend, it
/// also offers "restore from a backup" (a plain confirm names what is
/// replaced: no admin password can be asked, the database is unreadable).
class StartFailed extends StatefulWidget {
  const StartFailed({super.key, required this.error, this.restore});

  final Object error;
  final StartRestore? restore;

  @override
  State<StartFailed> createState() => _StartFailedState();
}

class _StartFailedState extends State<StartFailed> {
  /// Set before the first await of the restore press.
  bool _busy = false;
  String? _problem;

  // The box needs the Navigator of the app below, so it is opened from a
  // context under the MaterialApp.
  Future<void> _restore(BuildContext context) async {
    final r = widget.restore;
    if (_busy || r == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? problem;
    try {
      problem = await openRestoreBox(
        context,
        service: r.service,
        pick: r.pick,
        exit: r.exit,
        gate: RestoreGate.plainConfirm,
        warning: S.bkRestoreWarnUnreadable,
      );
    } catch (_) {
      problem = S.bkRestoreFailed;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = SignTheme.of('signboard');
    final offer = widget.restore != null && offersRestore(widget.error);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: t.toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      S.startFailed,
                      style: TextStyle(
                        fontFamily: SignTheme.display,
                        fontSize: 48,
                        color: t.ink,
                      ),
                    ),
                    Text(S.startFailedHint),
                    Text(
                      '${widget.error}',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(color: t.ink, fontSize: 14),
                    ),
                    if (offer) ...[
                      const SizedBox(height: 24),
                      Text(
                        S.startRestoreHint,
                        textAlign: TextAlign.center,
                        style: boldStyle(t.ink, 17),
                      ),
                      const SizedBox(height: 10),
                      SignButton(
                        key: const ValueKey('start-restore'),
                        label: S.startRestore,
                        icon: Icons.restore,
                        kind: SignKind.main,
                        onPressed: _busy ? null : () => _restore(context),
                      ),
                      if (_problem != null) ...[
                        const SizedBox(height: 12),
                        ErrorBanner(
                          _problem!,
                          key: const ValueKey('start-restore-error'),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
