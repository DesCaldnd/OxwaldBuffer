import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ecosystem/buffer_account.dart';
import '../ecosystem/push_registration.dart';
import '../l10n/gen/app_localizations.dart';
import '../state/connection_lifecycle.dart';
import '../state/providers.dart';
import 'app_router.dart';
import 'launch_intent_listener.dart';
import 'screens/files/share_intent_listener.dart';
import 'screens/lock/app_lock_gate.dart';
import 'theme/theme.dart';

/// Root widget: theme + locale from settings, go_router.
class BufferApp extends ConsumerWidget {
  const BufferApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final router = ref.watch(routerProvider);
    final ecosystem = ref.watch(bufferAccountProvider) != null;
    return MaterialApp.router(
      title: 'OxwaldBuffer',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, ecosystem: ecosystem),
      darkTheme: buildTheme(Brightness.dark, ecosystem: ecosystem),
      themeMode: settings.themeMode,
      locale: Locale(settings.language.name),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
      builder: (context, child) => AppLockGate(
        child: ShareIntentListener(
          navigatorKey: router.routerDelegate.navigatorKey,
          child: LaunchIntentListener(
            child: BufferPushRegistration(
              child: ConnectionLifecycle(child: child ?? const SizedBox.shrink())),
          ),
        ),
      ),
    );
  }
}
