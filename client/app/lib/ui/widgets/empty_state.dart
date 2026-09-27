import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Icon in a 64 px circle + title + text (+ action). Used for «Общий буфер
/// пуст», «История пуста», S07 (with [iconTone] warning and [pulse]).
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.action,
    this.children = const [],
    this.warning = false,
    this.iconSize = 64,
  });

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  /// Extra content under the body (fingerprint, links).
  final List<Widget> children;

  /// warningSoft circle with warning icon (S07).
  final bool warning;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 14,
        children: [
          Container(
            width: iconSize,
            height: iconSize,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: warning ? c.warningSoft : c.surface2),
            child: Icon(icon, size: 24, color: warning ? c.warning : c.text3),
          ),
          Text(title,
              textAlign: TextAlign.center,
              style: t.titleSm.copyWith(fontSize: warning ? 18 : 16)),
          if (body != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Text(body!,
                  textAlign: TextAlign.center,
                  style: t.body.copyWith(fontSize: 14, height: 20 / 14, color: c.text2)),
            ),
          ...children,
          ?action,
        ],
      ),
    );
  }
}
