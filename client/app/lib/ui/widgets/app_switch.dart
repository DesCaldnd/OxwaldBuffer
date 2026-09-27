import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Toggle switch (`.sw` / `.sw.lg`).
class AppSwitch extends StatelessWidget {
  const AppSwitch(
      {super.key, required this.value, this.onChanged, this.small = false, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 30×18 (chips) instead of 40×24.
  final bool small;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final w = small ? 30.0 : 40.0, h = small ? 18.0 : 24.0, k = small ? 14.0 : 20.0;
    return Semantics(
      toggled: value,
      enabled: onChanged != null,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: MouseRegion(
          cursor: onChanged == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: Motion.hover,
            width: w,
            height: h,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
                color: value ? c.primary : c.border,
                borderRadius: BorderRadius.circular(Radii.full)),
            child: AnimatedAlign(
              duration: Motion.hover,
              curve: Curves.easeOut,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: k,
                height: k,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 2, offset: Offset(0, 1))],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
