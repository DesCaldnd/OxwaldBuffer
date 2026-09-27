import 'package:flutter/material.dart';

import '../theme/theme.dart';
import '../util/format.dart';
import 'nav_destinations.dart';

/// Compact bottom navigation (`.bnav`, 66 px): up to five tabs, a count
/// badge on «Файлы» (new files).
class BottomNav extends StatelessWidget {
  const BottomNav({
    super.key,
    required this.current,
    required this.onSelect,
    this.tabs = NavTab.values,
    this.badges = const {},
  });

  final NavTab current;
  final ValueChanged<NavTab> onSelect;
  final List<NavTab> tabs;

  /// Count badges by tab (0 = none).
  final Map<NavTab, int> badges;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l = context.l10n;
    return Container(
      decoration: BoxDecoration(
          color: c.surface, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 66,
          child: Row(children: [
            for (final tab in tabs)
              Expanded(
                child: Semantics(
                  selected: tab == current,
                  button: true,
                  label: (badges[tab] ?? 0) > 0
                      ? '${tab.label(l)}, ${l.navFilesNew(badges[tab]!)}'
                      : tab.label(l),
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => onSelect(tab),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 4,
                      children: [
                        Stack(clipBehavior: Clip.none, children: [
                          AnimatedContainer(
                            duration: Motion.hover,
                            width: 52,
                            height: 30,
                            decoration: BoxDecoration(
                              color: tab == current ? c.primarySoft : null,
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Icon(tab.icon,
                                size: 20,
                                color: tab == current
                                    ? c.onPrimarySoft
                                    : c.text3),
                          ),
                          if ((badges[tab] ?? 0) > 0)
                            Positioned(
                                top: -3,
                                right: 4,
                                child: CountBadge(badges[tab]!)),
                        ]),
                        Text(tab.label(l),
                            style: context.texts.label.copyWith(
                                fontSize: tabs.length > 4 ? 11 : 11.5,
                                height: 1.2,
                                color: tab == current ? c.text : c.text3)),
                      ],
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Primary count badge (16 px, surface ring) on a navigation icon.
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key, this.dot = false});
  final int count;

  /// Just a dot (navigation rail).
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      constraints: BoxConstraints(minWidth: dot ? 10 : 20, minHeight: dot ? 10 : 20),
      padding: dot ? null : const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: c.primary,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.surface, width: 2),
      ),
      alignment: Alignment.center,
      child: dot
          ? null
          : Text(count > 99 ? '99+' : '$count',
              style: context.texts.label.copyWith(
                  fontSize: 10,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: c.onPrimary)),
    );
  }
}
