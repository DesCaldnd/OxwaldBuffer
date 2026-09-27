import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Hotkey label `⇧⌘C` / `Ctrl+Shift+C` (DESIGN.md §4 HotkeyChip).
class HotkeyChip extends StatelessWidget {
  const HotkeyChip(this.label,
      {super.key, this.inverted = false, this.small = false, this.recording = false});

  final String label;

  /// On a primary background (ActionButton primary).
  final bool inverted;

  /// Inside the ActionButton hint line.
  final bool small;

  /// «Нажмите сочетание…» state in S12.
  final bool recording;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = inverted
        ? DefaultTextStyle.of(context).style.color ?? c.onPrimary
        : (recording ? c.primary : c.text2);
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: small ? 5 : 6, vertical: small ? 1 : 2),
      decoration: BoxDecoration(
        color: inverted
            ? Colors.white.withValues(alpha: .16)
            : (recording ? c.primarySoft : c.surface2),
        borderRadius: BorderRadius.circular(Radii.xs),
        border: Border.all(
            color: inverted
                ? Colors.white.withValues(alpha: .25)
                : (recording ? c.primary : c.border),
            width: recording ? 2 : 1),
      ),
      child: Text(label,
          maxLines: 1,
          style: context.texts.mono
              .copyWith(fontSize: small ? 10.5 : 12, height: 1.3, color: fg)),
    );
  }
}
