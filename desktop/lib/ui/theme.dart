import 'package:flutter/material.dart';

/// The look "Signboard": flat blocks, sharp corners, thick lines, big
/// headings. Four color sets share the same 17 names (the mockup's `TK`):
///
/// ink text, head header, ht header text, b1/b2 blocks, bt block text,
/// act alert/main button, at its text, gd page background, pa panel,
/// soft soft fill, tag accent text, ln lines, bd badge, bdt its text,
/// btn dark button, btt its text.
class SignTheme extends ThemeExtension<SignTheme> {
  const SignTheme._(
    this.name,
    this.brightness,
    this.ink,
    this.head,
    this.ht,
    this.b1,
    this.b2,
    this.bt,
    this.act,
    this.at,
    this.gd,
    this.pa,
    this.soft,
    this.tag,
    this.ln,
    this.bd,
    this.bdt,
    this.btn,
    this.btt,
  );

  final String name;
  final Brightness brightness;
  final Color ink,
      head,
      ht,
      b1,
      b2,
      bt,
      act,
      at,
      gd,
      pa,
      soft,
      tag,
      ln,
      bd,
      bdt,
      btn,
      btt;

  /// The 17 colors in the mockup's order.
  List<Color> get colors => [
    ink,
    head,
    ht,
    b1,
    b2,
    bt,
    act,
    at,
    gd,
    pa,
    soft,
    tag,
    ln,
    bd,
    bdt,
    btn,
    btt,
  ];

  /// Theme names as saved in the settings.
  static const names = ['signboard', 'mint', 'rose', 'night'];

  static const _signboard = SignTheme._(
    'signboard',
    Brightness.light,
    Color(0xFF0E1A3D),
    Color(0xFF1B3FAB),
    Color(0xFFFFFFFF),
    Color(0xFFFFC53D),
    Color(0xFFBFE0FF),
    Color(0xFF0E1A3D),
    Color(0xFFC42B1C),
    Color(0xFFFFFFFF),
    Color(0xFFFAFBFF),
    Color(0xFFFFFFFF),
    Color(0xFFE6ECFB),
    Color(0xFF1B3FAB),
    Color(0xFF0E1A3D),
    Color(0xFFFFC53D),
    Color(0xFF0E1A3D),
    Color(0xFF0E1A3D),
    Color(0xFFFFFFFF),
  );

  static const _mint = SignTheme._(
    'mint',
    Brightness.light,
    Color(0xFF0B2E26),
    Color(0xFF0B5345),
    Color(0xFFFFFFFF),
    Color(0xFFA5E5C0),
    Color(0xFFFFCBA6),
    Color(0xFF0B2E26),
    Color(0xFFB3261E),
    Color(0xFFFFFFFF),
    Color(0xFFF7FBF9),
    Color(0xFFFFFFFF),
    Color(0xFFDFF0E7),
    Color(0xFF0B5345),
    Color(0xFF0B2E26),
    Color(0xFFFFCBA6),
    Color(0xFF0B2E26),
    Color(0xFF0B2E26),
    Color(0xFFFFFFFF),
  );

  static const _rose = SignTheme._(
    'rose',
    Brightness.light,
    Color(0xFF3A0A22),
    Color(0xFF8E1B4F),
    Color(0xFFFFFFFF),
    Color(0xFFFFB5C9),
    Color(0xFFFFE28F),
    Color(0xFF3A0A22),
    Color(0xFF1D3F8F),
    Color(0xFFFFFFFF),
    Color(0xFFFFF9FB),
    Color(0xFFFFFFFF),
    Color(0xFFFBE3EB),
    Color(0xFF8E1B4F),
    Color(0xFF3A0A22),
    Color(0xFFFFE28F),
    Color(0xFF3A0A22),
    Color(0xFF3A0A22),
    Color(0xFFFFFFFF),
  );

  static const _night = SignTheme._(
    'night',
    Brightness.dark,
    Color(0xFFEAF0FF),
    Color(0xFF0A1226),
    Color(0xFFEAF0FF),
    Color(0xFF0F6A66),
    Color(0xFF6A2C63),
    Color(0xFFFFFFFF),
    Color(0xFFFFC53D),
    Color(0xFF1A1503),
    Color(0xFF121C36),
    Color(0xFF17223F),
    Color(0xFF24325A),
    Color(0xFF9DB8FF),
    Color(0xFF3A4A78),
    Color(0xFFFFC53D),
    Color(0xFF1A1503),
    Color(0xFFFFFFFF),
    Color(0xFF121C36),
  );

  /// The theme called [name]; an unknown name gives Signboard.
  static SignTheme of(String name) => switch (name) {
    'mint' => _mint,
    'rose' => _rose,
    'night' => _night,
    _ => _signboard,
  };

  /// Heading font (big titles, tabs, main buttons).
  static const display = 'Lalezar';

  /// Body font.
  static const body = 'Tajawal';

  ThemeData toThemeData() {
    final scheme = ColorScheme.fromSeed(seedColor: head, brightness: brightness)
        .copyWith(
          primary: btn,
          onPrimary: btt,
          secondary: act,
          onSecondary: at,
          surface: pa,
          onSurface: ink,
          error: act,
          onError: at,
        );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: body,
      scaffoldBackgroundColor: gd,
      canvasColor: pa,
      dividerColor: ln,
      extensions: [this],
    );
    return base.copyWith(
      textTheme: base.textTheme
          .apply(fontFamily: body, bodyColor: ink, displayColor: ink)
          .copyWith(
            bodyMedium: TextStyle(
              fontFamily: body,
              fontSize: 18,
              fontWeight: FontWeight.w500,
              height: 1.45,
              color: ink,
            ),
          ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: ink,
        selectionColor: tag.withValues(alpha: 0.35),
      ),
      focusColor: tag,
      splashFactory: NoSplash.splashFactory,
    );
  }

  @override
  SignTheme copyWith() => this;

  @override
  SignTheme lerp(ThemeExtension<SignTheme>? other, double t) =>
      t < 0.5 || other is! SignTheme ? this : other;
}

extension SignThemeContext on BuildContext {
  /// The current Signboard colors.
  SignTheme get sign =>
      Theme.of(this).extension<SignTheme>() ?? SignTheme.of('signboard');
}
