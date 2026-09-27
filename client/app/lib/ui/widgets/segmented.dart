import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Segmented control (`.seg`): theme, prefer image/text, pause.
class Segmented<T> extends StatelessWidget {
  const Segmented(
      {super.key, required this.options, required this.value, this.onChanged});

  /// Value → label, in display order.
  final List<(T, String)> options;

  /// Selected value; null → nothing selected (pause presets).
  final T? value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
          color: c.surface2, borderRadius: BorderRadius.circular(Radii.sm)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (v, label) in options)
          Semantics(
            selected: v == value,
            button: true,
            child: GestureDetector(
              onTap: onChanged == null ? null : () => onChanged!(v),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: Motion.hover,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: v == value ? c.surface : null,
                    borderRadius: BorderRadius.circular(Radii.xs),
                    boxShadow: v == value ? c.e1 : null,
                  ),
                  child: Text(label,
                      style: context.texts.label.copyWith(
                          fontSize: 12.5,
                          height: 1.3,
                          color: v == value ? c.text : c.text2)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
