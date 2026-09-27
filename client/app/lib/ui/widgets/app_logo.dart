import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';

/// Logo mark: clipboard icon in a primary rounded square (+ «Buffer»).
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 30, this.showName = false});

  final double size;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final mark = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          color: c.primary, borderRadius: BorderRadius.circular(size * .3)),
      child: Icon(LucideIcons.clipboard,
          size: size >= 48 ? 24 : 16, color: c.onPrimary),
    );
    if (!showName) return mark;
    return Row(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
      mark,
      Text('Buffer',
          style: context.texts.titleSm.copyWith(fontWeight: FontWeight.w700)),
    ]);
  }
}
