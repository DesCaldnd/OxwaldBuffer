import 'package:flutter/material.dart';

import '../theme/theme.dart';
import '../util/format.dart';
import 'nav_destinations.dart';

/// Compact bottom navigation (`.bnav`, 66 px).
class BottomNav extends StatelessWidget {
  const BottomNav({super.key, required this.current, required this.onSelect});

  final NavTab current;
  final ValueChanged<NavTab> onSelect;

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
            for (final tab in NavTab.values)
              Expanded(
                child: Semantics(
                  selected: tab == current,
                  button: true,
                  label: tab.label(l),
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => onSelect(tab),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 4,
                      children: [
                        AnimatedContainer(
                          duration: Motion.hover,
                          width: 56,
                          height: 30,
                          decoration: BoxDecoration(
                            color: tab == current ? c.primarySoft : null,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(tab.icon,
                              size: 20,
                              color: tab == current ? c.onPrimarySoft : c.text3),
                        ),
                        Text(tab.label(l),
                            style: context.texts.label.copyWith(
                                fontSize: 11.5,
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
