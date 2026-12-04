import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show SimplePublicKey;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../security/license.dart';
import '../../strings.dart';
import '../money/money_widgets.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/sign_button.dart';

/// Asks Windows for a license file and returns its text, or null when the
/// person cancels. Throws when the file cannot be read as text.
Future<String?> pickLicenseText() async {
  const files = XTypeGroup(label: 'license', extensions: ['json', 'txt']);
  final file = await openFile(acceptedTypeGroups: [files]);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  // A license file is tiny; anything big is not one (checked again later).
  if (bytes.length > 64 * 1024) return '';
  return utf8.decode(bytes);
}

/// The first thing the app runs: the license check.
///
/// With a good license for this PC it calls [openApp] (which opens the
/// database and builds the real app) and shows what that returns. Without
/// one it shows ONLY the license screen: nothing else of the app is built, so
/// nothing else can be reached. A license chosen or pasted there is copied
/// into place only after it passes the same check.
class LicenseGate extends StatefulWidget {
  const LicenseGate({
    super.key,
    required this.licenseFile,
    required this.machineId,
    required this.openApp,
    required this.failed,
    this.pickText = pickLicenseText,
    this.publicKey,
    this.theme = 'signboard',
  });

  /// Where the license lives (`license.json` in the app's folder).
  final File licenseFile;

  /// This PC's number.
  final String machineId;

  /// Builds the app for a good [License]. An error becomes [failed].
  final Future<Widget> Function(License license) openApp;

  /// What to show when [openApp] fails.
  final Widget Function(Object error) failed;

  /// Lets the person choose a license file: its text, null when cancelled.
  final Future<String?> Function() pickText;

  /// The owner's public key (the built-in one when null).
  final SimplePublicKey? publicKey;

  /// Colors of the license screen (it has no saved settings to read).
  final String theme;

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  Widget? _app;
  LicenseCheck? _check;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final r = await inspectLicense(
      widget.licenseFile,
      widget.machineId,
      publicKey: widget.publicKey,
    );
    if (!mounted) return;
    final license = r.license;
    if (license != null) return _open(license);
    setState(() => _check = r.check);
  }

  Future<void> _open(License license) async {
    Widget app;
    try {
      app = await widget.openApp(license);
    } catch (e) {
      app = widget.failed(e);
    }
    if (!mounted) return;
    setState(() => _app = app);
  }

  /// Checks [text] and, only when it is good, puts it in place and opens the
  /// app. Returns the check so the screen can say why not.
  Future<LicenseCheck> _install(String text) async {
    final r = await installLicenseText(
      text,
      widget.licenseFile,
      widget.machineId,
      publicKey: widget.publicKey,
    );
    if (r != LicenseCheck.ok) return r;
    final again = await inspectLicense(
      widget.licenseFile,
      widget.machineId,
      publicKey: widget.publicKey,
    );
    final license = again.license;
    if (license == null) return LicenseCheck.broken;
    _open(license);
    return LicenseCheck.ok;
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null) return app;
    final check = _check;
    // Still checking the file: nothing to show yet.
    if (check == null) return const SizedBox.shrink();
    final t = SignTheme.of(widget.theme);
    return MaterialApp(
      title: S.appName,
      debugShowCheckedModeBanner: false,
      theme: t.toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: LicenseScreen(
        machineId: widget.machineId,
        first: check,
        pickText: widget.pickText,
        onInstall: _install,
      ),
    );
  }
}

/// The license screen: this PC's number with a copy button, a way to choose
/// or paste the license file, and why the last one was not taken.
class LicenseScreen extends StatefulWidget {
  const LicenseScreen({
    super.key,
    required this.machineId,
    required this.first,
    required this.pickText,
    required this.onInstall,
  });

  final String machineId;

  /// Why the screen is shown (no license, another PC's, or a broken one).
  final LicenseCheck first;
  final Future<String?> Function() pickText;
  final Future<LicenseCheck> Function(String text) onInstall;

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  final _paste = TextEditingController();
  late String _message = _words(widget.first);
  bool _copied = false;

  /// Set before the first await of a pick or an install.
  bool _busy = false;

  @override
  void dispose() {
    _paste.dispose();
    super.dispose();
  }

  String _words(LicenseCheck c) => switch (c) {
    LicenseCheck.missing => S.liMissing,
    LicenseCheck.wrongPc => S.liWrongPc,
    LicenseCheck.broken => S.liBroken,
    LicenseCheck.ok => '',
  };

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.machineId));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _pick() async {
    if (_busy) return;
    final pick = widget.pickText;
    setState(() => _busy = true);
    String? text;
    String? error;
    try {
      text = await pick();
    } catch (_) {
      error = S.liReadFailed;
    }
    if (!mounted) return;
    if (text == null) {
      setState(() {
        _busy = false;
        if (error != null) _message = error;
      });
      return;
    }
    await _install(text);
  }

  Future<void> _use() async {
    if (_busy) return;
    final text = _paste.text.trim();
    if (text.isEmpty) {
      setState(() => _message = S.liNeedText);
      return;
    }
    setState(() => _busy = true);
    await _install(text);
  }

  /// [_busy] is already set.
  Future<void> _install(String text) async {
    final install = widget.onInstall;
    var message = S.liSaveFailed;
    try {
      message = _words(await install(text));
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.sign;
    return Scaffold(
      key: const ValueKey('license-screen'),
      backgroundColor: t.gd,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Container(
              color: t.pa,
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(S.liTitle, style: displayStyle(t.ink, 48)),
                  const SizedBox(height: 6),
                  Text(S.liHint, style: boldStyle(t.ink, 19)),
                  const SizedBox(height: 18),
                  Container(
                    color: t.b1,
                    padding: const EdgeInsets.all(18),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: t.bt),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(S.liMachine, style: boldStyle(t.bt, 17)),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 14,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                widget.machineId,
                                key: const ValueKey('li-machine'),
                                textDirection: TextDirection.ltr,
                                style: displayStyle(t.bt, 40),
                              ),
                              SignButton(
                                key: const ValueKey('li-copy'),
                                label: S.copy,
                                icon: Icons.copy,
                                kind: SignKind.soft,
                                onPressed: _copy,
                              ),
                              if (_copied)
                                Text(S.copied, style: boldStyle(t.bt, 18)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SignButton(
                      key: const ValueKey('li-pick'),
                      label: S.liPick,
                      icon: Icons.folder_open,
                      kind: SignKind.dark,
                      onPressed: _busy ? null : _pick,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Field(
                    key: const ValueKey('li-paste'),
                    label: S.liPaste,
                    controller: _paste,
                    enabled: !_busy,
                    onChanged: (_) => setState(() => _message = ''),
                    onSubmitted: (_) => _use(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SignButton(
                        key: const ValueKey('li-use'),
                        label: S.liUse,
                        icon: Icons.check,
                        kind: SignKind.main,
                        onPressed: _busy ? null : _use,
                      ),
                      const SizedBox(width: 12),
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
                  if (_message.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    ErrorBanner(_message, key: const ValueKey('li-message')),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
