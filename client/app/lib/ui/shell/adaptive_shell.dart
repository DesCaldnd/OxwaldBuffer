import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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
class AdaptiveShell extends StatelessWidget {
  const AdaptiveShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tab = navTabOf(location);
    void select(NavTab t) => context.go(t.path);
    final Widget body = switch (context.widthClass) {
      WidthClass.compact => Column(children: [
          Expanded(child: SafeArea(bottom: false, child: child)),
          BottomNav(current: tab, onSelect: select),
        ]),
      WidthClass.medium => Row(children: [
          NavRail(current: tab, onSelect: select),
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
    return ShellListeners(child: Scaffold(backgroundColor: c.bg, body: body));
  }
}
