import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../strings.dart';
import 'providers.dart';
import 'shell.dart';
import 'theme.dart';

export 'providers.dart';

/// The app: theme from the saved settings, right to left, one window.
class SalonApp extends ConsumerWidget {
  const SalonApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(settingsProvider).value?.theme ?? 'signboard';
    return MaterialApp(
      title: S.appName,
      debugShowCheckedModeBanner: false,
      theme: SignTheme.of(name).toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const AppShell(),
    );
  }
}
