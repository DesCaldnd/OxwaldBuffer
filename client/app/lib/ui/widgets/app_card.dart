import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Surface card (`.card`): radius 12, 1 px border, e1 shadow (light).
class AppCard extends StatelessWidget {
  const AppCard(
      {super.key, required this.child, this.padding, this.color, this.onTap});

  final Widget child;
  final EdgeInsets? padding;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget body = Padding(padding: padding ?? EdgeInsets.zero, child: child);
    if (onTap != null) {
      body = InkWell(onTap: onTap, child: body);
    }
    return AnimatedContainer(
      duration: Motion.newHighlight,
      curve: Curves.easeOut,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: c.border),
        boxShadow: c.e1,
      ),
      child: Material(type: MaterialType.transparency, child: body),
    );
  }
}
