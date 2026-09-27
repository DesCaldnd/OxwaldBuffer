import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';

/// «1 Сервер — 2 Пароль» (S02/S04). [current] is 1-based.
class StepIndicator extends StatelessWidget {
  const StepIndicator({super.key, required this.labels, required this.current});

  final List<String> labels;
  final int current;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final items = <Widget>[];
    for (var i = 0; i < labels.length; i++) {
      final n = i + 1;
      final done = n < current, on = n == current;
      if (i > 0) {
        items.add(Container(width: 28, height: 2, color: c.border));
      }
      items.add(Semantics(
        selected: on,
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? c.successSoft : (on ? c.primary : c.surface2),
            ),
            child: done
                ? Icon(LucideIcons.check, size: 14, color: c.success)
                : Text('$n',
                    style: context.texts.label.copyWith(
                        fontSize: 12,
                        height: 1,
                        color: on ? c.onPrimary : c.text3)),
          ),
          Text(labels[i],
              style: context.texts.label
                  .copyWith(color: on || done ? c.text : c.text3)),
        ]),
      ));
    }
    return Row(mainAxisSize: MainAxisSize.min, spacing: 10, children: items);
  }
}
