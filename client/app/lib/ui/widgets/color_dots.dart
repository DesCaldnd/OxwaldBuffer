import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// 8 namespace color circles (S02 «Цвет», S11).
class ColorDots extends StatelessWidget {
  const ColorDots(
      {super.key, required this.value, this.onChanged, this.size = 26});

  final NamespaceColor value;
  final ValueChanged<NamespaceColor>? onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      for (final nc in NamespaceColor.values)
        Semantics(
          selected: nc == value,
          button: true,
          label: nc.name,
          child: GestureDetector(
            onTap: onChanged == null ? null : () => onChanged!(nc),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: c.namespace(nc),
                  shape: BoxShape.circle,
                  boxShadow: nc == value
                      ? [
                          BoxShadow(color: c.surface, spreadRadius: 2),
                          BoxShadow(color: c.namespace(nc), spreadRadius: 4),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}
