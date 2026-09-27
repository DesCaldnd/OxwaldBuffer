import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'pill.dart';

/// Small rectangular badge: kind badge (`.badge`), «Это устройство» (`.me`),
/// «Не подтверждено паролем» (`.bad`), «Сейчас в общем» (`.cur`).
class AppBadge extends StatelessWidget {
  const AppBadge(this.label,
      {super.key, this.icon, this.tone = Tone.muted, this.small = false});

  final String label;
  final IconData? icon;
  final Tone tone;

  /// 10.5 px bold variant (`.me`, `.bad`, `.cur`).
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = tone.fg(c);
    return Container(
      height: small ? null : 22,
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 0),
      decoration: BoxDecoration(
          color: tone.bg(c), borderRadius: BorderRadius.circular(small ? 5 : Radii.xs)),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: [
        if (icon != null) Icon(icon, size: 14, color: fg),
        Text(label,
            maxLines: 1,
            style: context.texts.label.copyWith(
                fontSize: small ? 10.5 : 12,
                height: small ? 1.25 : 1.2,
                fontWeight: FontWeight.w600,
                color: fg)),
      ]),
    );
  }
}
