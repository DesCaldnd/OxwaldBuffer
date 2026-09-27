import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'hover_builder.dart';

/// 32×32 icon button (`.ibtn`); [bordered] = `.ibtn.b`.
class IconBtn extends StatelessWidget {
  const IconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.bordered = false,
    this.size = 32,
    this.iconSize = 16,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool bordered;
  final double size, iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: HoverBuilder(
          onTap: onPressed,
          builder: (context, hover, _) => AnimatedContainer(
            duration: Motion.hover,
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: bordered ? c.surface : (hover ? c.surface2 : null),
              borderRadius: BorderRadius.circular(Radii.sm),
              border: bordered ? Border.all(color: c.border) : null,
            ),
            child: Icon(icon, size: iconSize, color: color ?? c.text2),
          ),
        ),
      ),
    );
  }
}
