import 'package:flutter/material.dart';

import '../strings.dart';
import 'theme.dart';

/// Shown when the database (or the setup state) cannot be read. It never
/// touches the data.
class StartFailed extends StatelessWidget {
  const StartFailed({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final t = SignTheme.of('signboard');
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: t.toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: Center(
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
                '$error',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: t.ink, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
