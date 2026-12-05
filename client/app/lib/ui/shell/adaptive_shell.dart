import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ecosystem/buffer_account.dart';
import '../../state/providers.dart';
import '../screens/files/file_drop_area.dart';
import '../screens/history/history_panel.dart';
import '../theme/theme.dart';
import 'bottom_nav.dart';
import 'nav_destinations.dart';
import 'nav_rail.dart';
import 'shell_listeners.dart';
import 'sidebar.dart';

/// Adaptive frame of DESIGN.md §3 around the in-shell routes:
/// * compact (<600): content + bottom navigation;
/// * medium (600–1023): 72 px navigation rail + content;
/// * expanded (≥1024): 248 px sidebar + content (+ 320 px history panel on
///   the home route).
///
/// «Файлы» (S16) is shown only when the server supports files; on desktop
/// the whole shell accepts dropped files (S17, [FileDropArea]).
class AdaptiveShell extends ConsumerWidget {
  const AdaptiveShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final tab = navTabOf(location);
    final tabs = visibleTabs(files: ref.watch(filesSupportedProvider),
        account: ref.watch(bufferAccountProvider) != null);
    final badges = {NavTab.files: ref.watch(newFilesCountProvider)};
    void select(NavTab t) => context.go(t.path);
    final Widget body = switch (context.widthClass) {
      WidthClass.compact => Column(children: [
          Expanded(child: SafeArea(bottom: false, child: child)),
          BottomNav(
              current: tab, onSelect: select, tabs: tabs, badges: badges),
        ]),
      WidthClass.medium => Row(children: [
          NavRail(current: tab, onSelect: select, tabs: tabs, badges: badges),
          Expanded(child: child),
        ]),
      WidthClass.expanded => Row(children: [
          Sidebar(current: tab),
          Expanded(child: child),
          if (tab == NavTab.buffer)
            Container(
              width: 320,
              decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: c.border))),
              child: const HistoryPanel(),
            ),
        ]),
    };
    return ShellListeners(
        child: Scaffold(
            backgroundColor: c.bg, body: FileDropArea(child: body)));
  }
}
