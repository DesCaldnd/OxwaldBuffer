import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../ecosystem/buffer_account.dart';
import '../state/providers.dart';
import 'routes.dart';
import 'screens/account/account_screen.dart';
import 'screens/add_namespace/add_namespace_screen.dart';
import 'screens/app_settings/app_settings_screen.dart';
import 'screens/clip_view/clip_view_screen.dart';
import 'screens/devices/devices_screen.dart';
import 'screens/files/files_screen.dart';
import 'screens/history/history_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/namespace_settings/namespace_settings_screen.dart';
import 'screens/welcome/welcome_screen.dart';
import 'shell/adaptive_shell.dart';
import 'shell/dialog_page.dart';
import 'theme/tokens.dart';

/// Initial location (tests start on a specific screen).
final initialLocationProvider = Provider<String>((ref) => Routes.home);

/// Page that is full-screen on compact and a modal dialog otherwise.
Page<void> _adaptivePage(BuildContext context, GoRouterState s, Widget child) {
  final compact =
      widthClassOf(MediaQuery.sizeOf(context).width) == WidthClass.compact;
  return compact
      ? MaterialPage<void>(key: s.pageKey, child: child)
      : DialogPage<void>(key: s.pageKey, child: child);
}

NoTransitionPage<void> _tab(GoRouterState s, Widget child) =>
    NoTransitionPage<void>(key: s.pageKey, child: child);

/// App router; redirects to S01 while there are no namespaces.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(hasNamespacesProvider, (_, _) => refresh.value++);
  ref.listen(filesSupportedProvider, (_, _) => refresh.value++);
  ref.listen(bufferAccountProvider.select((a) => a?.principal),
      (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: ref.read(initialLocationProvider),
    refreshListenable: refresh,
    redirect: (context, state) {
      final s = ref.read(clientStateProvider);
      if (!s.initialized) return null;
      final loc = state.matchedLocation;
      final account = ref.read(bufferAccountProvider);
      if (account != null) {
        if (account.principal == null) {
          return loc == Routes.login ? null : Routes.login;
        }
        if (loc == Routes.login || loc == Routes.welcome ||
            loc == Routes.namespaceSettings) {
          return Routes.home;
        }
      }
      final open = loc == Routes.welcome || loc == Routes.add;
      if (!s.hasNamespaces && !open) return Routes.welcome;
      if (s.hasNamespaces && loc == Routes.welcome) return Routes.home;
      if (loc == Routes.files && !ref.read(filesSupportedProvider)) {
        return Routes.home;
      }
      return null;
    },
    routes: [
      GoRoute(path: Routes.login, builder: (_, _) => const AccountLoginScreen()),
      GoRoute(
          path: Routes.welcome,
          name: 'welcome',
          builder: (_, _) => const WelcomeScreen()),
      GoRoute(
          path: Routes.add,
          name: 'add',
          pageBuilder: (c, s) =>
              _adaptivePage(c, s, ref.read(bufferAccountProvider) == null
                  ? const AddNamespaceScreen()
                  : const AddAccountSpaceScreen())),
      GoRoute(path: Routes.account, redirect: (_, _) => Routes.settings),
      GoRoute(
          path: Routes.clip,
          name: 'clip',
          pageBuilder: (c, s) => _adaptivePage(
              c, s, ClipViewScreen(clipId: s.pathParameters['id']!))),
      ShellRoute(
        builder: (context, state, child) =>
            AdaptiveShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(
              path: Routes.home,
              name: 'home',
              pageBuilder: (_, s) => _tab(s, const HomeScreen())),
          GoRoute(
              path: Routes.files,
              name: 'files',
              pageBuilder: (_, s) => _tab(s, const FilesScreen())),
          GoRoute(
              path: Routes.history,
              name: 'history',
              pageBuilder: (_, s) => _tab(s, const HistoryScreen())),
          GoRoute(
              path: Routes.devices,
              name: 'devices',
              pageBuilder: (_, s) => _tab(s, const DevicesScreen())),
          GoRoute(
              path: Routes.settings,
              name: 'settings',
              pageBuilder: (_, s) => _tab(s, const AppSettingsScreen())),
          GoRoute(
              path: Routes.namespaceSettings,
              name: 'namespaceSettings',
              pageBuilder: (_, s) => _tab(s,
                  NamespaceSettingsScreen(namespaceId: s.pathParameters['id']!))),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
