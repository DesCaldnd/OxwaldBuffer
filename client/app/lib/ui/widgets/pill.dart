import 'package:flutter/material.dart';

import '../theme/theme.dart';

enum Tone { success, warning, danger, muted, primary }

extension ToneColors on Tone {
  Color fg(BufferColors c) => switch (this) {
        Tone.success => c.success,
        Tone.warning => c.warning,
        Tone.danger => c.danger,
        Tone.muted => c.text2,
        Tone.primary => c.onPrimarySoft,
      };

  Color bg(BufferColors c) => switch (this) {
        Tone.success => c.successSoft,
        Tone.warning => c.warningSoft,
        Tone.danger => c.dangerSoft,
        Tone.muted => c.surface2,
        Tone.primary => c.primarySoft,
      };
}

/// Rounded pill with a leading widget and a label (`.pill`).
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.tone,
    this.leading,
    this.label,
    this.height = 24,
  });

  final Tone tone;
  final Widget? leading;
  final String? label;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = tone.fg(c);
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: label == null ? 8 : 10),
      decoration: BoxDecoration(
          color: tone.bg(c), borderRadius: BorderRadius.circular(Radii.full)),
      child: IconTheme(
        data: IconThemeData(color: fg, size: 14),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: fg),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            ?leading,
            if (label != null)
              Text(label!,
                  maxLines: 1,
                  style: context.texts.label
                      .copyWith(fontSize: 12, height: 1.2, color: fg)),
          ]),
        ),
      ),
    );
  }
}

/// Square tone-colored icon badge (welcome bullets, dialog icons).
class ToneIconBox extends StatelessWidget {
  const ToneIconBox(
      {super.key, required this.icon, required this.tone, this.size = 48, this.iconSize = 24, this.radius = 14});

  final IconData icon;
  final Tone tone;
  final double size, iconSize, radius;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          color: tone.bg(c), borderRadius: BorderRadius.circular(radius)),
      child: Icon(icon, size: iconSize, color: tone.fg(c)),
    );
  }
}
