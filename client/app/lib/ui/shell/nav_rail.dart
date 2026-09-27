import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../screens/namespace_switcher/namespace_switcher_sheet.dart';
import '../theme/theme.dart';
import '../util/format.dart';
import '../widgets/app_logo.dart';
import '../widgets/hover_builder.dart';
import '../widgets/namespace_avatar.dart';
import 'bottom_nav.dart' show CountBadge;
import 'nav_destinations.dart';

/// Medium navigation rail (72 px): logo, active namespace avatar (opens the
/// switcher), the destinations (dot badge on «Файлы» with new files).
class NavRail extends ConsumerWidget {
  const NavRail({
    super.key,
    required this.current,
    required this.onSelect,
    this.tabs = NavTab.values,
    this.badges = const {},
  });

  final NavTab current;
  final ValueChanged<NavTab> onSelect;
  final List<NavTab> tabs;
  final Map<NavTab, int> badges;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final l = context.l10n;
    final ns = ref.watch(activeNamespaceProvider);
    final status = ref.watch(uiStatusProvider);
    return Container(
      width: 72,
      decoration: BoxDecoration(
          color: c.surface, border: Border(right: BorderSide(color: c.border))),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(spacing: 14, children: [
        const AppLogo(),
        if (ns != null)
          Tooltip(
            message: ns.label,
            child: HoverBuilder(
              onTap: () => NamespaceSwitcherSheet.show(context),
              builder: (_, _, _) => NamespaceAvatar.of(ns,
                  badge: status == UiStatus.online
                      ? AvatarBadge.online
                      : (status == UiStatus.needsLogin
                          ? AvatarBadge.needsLogin
                          : AvatarBadge.warning)),
            ),
          ),
        const SizedBox(height: 2),
        for (final tab in tabs)
          Tooltip(
            message: tab.label(l),
            child: Semantics(
              selected: tab == current,
              button: true,
              label: tab.label(l),
              child: HoverBuilder(
                onTap: () => onSelect(tab),
                builder: (_, hover, _) => Stack(clipBehavior: Clip.none, children: [
                  AnimatedContainer(
                    duration: Motion.hover,
                    width: 48,
                    height: 36,
                    decoration: BoxDecoration(
                      color: tab == current
                          ? c.primarySoft
                          : (hover ? c.surface2 : null),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(tab.icon,
                        size: 20,
                        color: tab == current ? c.onPrimarySoft : c.text2),
                  ),
                  if ((badges[tab] ?? 0) > 0)
                    Positioned(
                        top: 4, right: 8, child: CountBadge(badges[tab]!, dot: true)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
