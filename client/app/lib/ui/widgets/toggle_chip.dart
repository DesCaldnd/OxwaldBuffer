import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'app_switch.dart';
import 'hotkey_chip.dart';

/// Header chip «Автоотправка по ⌘C [switch]» (`.chipsw`, S05 desktop).
class ToggleChip extends StatelessWidget {
  const ToggleChip(
      {super.key, required this.label, required this.value, this.hotkey, this.onChanged});

  final String label;
  final String? hotkey;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Container(
        height: 30,
        padding: const EdgeInsets.only(left: 12, right: 6),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Radii.full),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          Text(label,
              style: context.texts.label
                  .copyWith(fontSize: 12.5, height: 1.2, color: c.text2)),
          if (hotkey != null) HotkeyChip(hotkey!, small: true),
          AppSwitch(value: value, onChanged: onChanged, small: true, semanticLabel: label),
        ]),
      ),
    );
  }
}
