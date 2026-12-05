import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../strings.dart';
import 'providers.dart';
import 'setup/setup_flow.dart';
import 'shell.dart';
import 'start_failed.dart';
import 'theme.dart';

export 'providers.dart';

/// The app: theme from the saved settings, right to left, one window.
///
/// A salon that has not finished first-run setup (or has no admin password)
/// gets the setup flow and nothing else; the shell opens only after it.
class SalonApp extends ConsumerWidget {
  const SalonApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(settingsProvider).value?.theme ?? 'signboard';
    final setupAsync = ref.watch(setupStateProvider);
    // The setup state could not be read: say so, never an empty window.
    if (setupAsync.hasError && !setupAsync.hasValue) {
      return StartFailed(error: setupAsync.error!);
    }
    final setup = setupAsync.value;
    return MaterialApp(
      title: S.appName,
      debugShowCheckedModeBanner: false,
      theme: SignTheme.of(name).toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      // While it is still being read nothing is shown: neither the shell nor
      // the setup may flash by.
      home: setup == null
          ? const SizedBox.shrink()
          : setup.done
          ? const AppShell()
          : SetupFlow(initial: setup.step),
    );
  }
}
