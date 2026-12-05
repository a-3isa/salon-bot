import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show SimplePublicKey;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/owner_contact.dart';
import '../../db/app_db.dart' show WrongTenant;
import '../../security/license.dart';
import '../../strings.dart';
import '../money/money_widgets.dart';
import '../theme.dart';
import '../widgets/field.dart';
import '../widgets/maqas_logo.dart';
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

/// The words for a license that did not pass the check.
String licenseMessage(LicenseCheck c) => switch (c) {
  LicenseCheck.missing => S.liMissing,
  LicenseCheck.wrongPc => S.liWrongPc,
  LicenseCheck.broken => S.liBroken,
  LicenseCheck.ok => '',
};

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
    this.contact,
    this.fallback,
  });

  /// The license to run on when there is no good signed license file (a free
  /// build). Null in a normal build: then only the license screen shows. A
  /// good signed file always wins over it.
  final License? fallback;

  /// Where the license lives (`license.json` in the app's folder).
  final File licenseFile;

  /// This PC's number.
  final String machineId;

  /// Builds the app for a good [License]. An error becomes [failed].
  final Future<Widget> Function(License license) openApp;

  /// What to show when [openApp] fails, with the license it was opened for
  /// (its salon is the one a backup must belong to).
  final Widget Function(Object error, License license) failed;

  /// Lets the person choose a license file: its text, null when cancelled.
  final Future<String?> Function() pickText;

  /// The owner's public key (the built-in one when null).
  final SimplePublicKey? publicKey;

  /// Colors of the license screen (it has no saved settings to read).
  final String theme;

  /// The owner's contact lines, shown under the PC number. The ones built
  /// into the program (`MAQAS_CONTACT`) when null; tests give their own.
  final List<String>? contact;

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  Widget? _app;

  /// The contact lines to show.
  late final List<String> _contact =
      widget.contact ?? contactLines(ownerContact);

  /// Why the license screen shows (null while the file is still checked).
  String? _message;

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
    final license = r.license ?? widget.fallback;
    if (license != null) {
      final why = await _open(license);
      if (why != null && mounted) setState(() => _message = why);
      return;
    }
    setState(() => _message = licenseMessage(r.check));
  }

  /// Builds the app for [license]. Returns null when it opened, or the words
  /// for the license screen when the database belongs to another salon than
  /// the license (nothing was changed: a right license can still be put in).
  Future<String?> _open(License license) async {
    Widget app;
    try {
      app = await widget.openApp(license);
    } on WrongTenant {
      return '${S.liWrongSalon}\n${S.liWrongSalonHint}';
    } catch (e) {
      app = widget.failed(e, license);
    }
    if (!mounted) return null;
    setState(() => _app = app);
    return null;
  }

  /// Checks [text] and, only when it is good, puts it in place and opens the
  /// app. Returns the words for the screen when it did not open (null when
  /// it did).
  Future<String?> _install(String text) async {
    final r = await installLicenseText(
      text,
      widget.licenseFile,
      widget.machineId,
      publicKey: widget.publicKey,
    );
    if (r != LicenseCheck.ok) return licenseMessage(r);
    final again = await inspectLicense(
      widget.licenseFile,
      widget.machineId,
      publicKey: widget.publicKey,
    );
    final license = again.license;
    if (license == null) return S.liBroken;
    return _open(license);
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null) return app;
    final message = _message;
    // Still checking the file: nothing to show yet.
    if (message == null) return const SizedBox.shrink();
    final t = SignTheme.of(widget.theme);
    return MaterialApp(
      title: S.appName,
      debugShowCheckedModeBanner: false,
      theme: t.toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: LicenseScreen(
        machineId: widget.machineId,
        first: message,
        contact: _contact,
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
    this.contact = const [],
  });

  final String machineId;

  /// The owner's contact lines, shown as plain selectable text under the PC
  /// number (nothing when empty).
  final List<String> contact;

  /// Why the screen is shown (no license, another PC's, a broken one, or one
  /// of another salon).
  final String first;
  final Future<String?> Function() pickText;

  /// Tries the license [text]: null when it was taken and the app opens,
  /// otherwise the words to show.
  final Future<String?> Function(String text) onInstall;

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  final _paste = TextEditingController();
  late String _message = widget.first;
  bool _copied = false;

  /// Set before the first await of a pick or an install.
  bool _busy = false;

  @override
  void dispose() {
    _paste.dispose();
    super.dispose();
  }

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
      message = await install(text) ?? '';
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
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: MaqasLogo(key: ValueKey('li-logo'), size: 88),
                  ),
                  const SizedBox(height: 14),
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
                          if (widget.contact.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              S.liContact,
                              key: const ValueKey('li-contact-label'),
                              style: boldStyle(t.bt, 17),
                            ),
                            const SizedBox(height: 2),
                            for (var i = 0; i < widget.contact.length; i++)
                              SelectableText(
                                widget.contact[i],
                                key: ValueKey('li-contact-$i'),
                                style: boldStyle(t.bt, 18),
                              ),
                          ],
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
