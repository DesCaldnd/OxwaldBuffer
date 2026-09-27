import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Monospace fingerprint block (`.fp`): certificate (S03, 2–4 lines of
/// 4-char groups) or device fingerprint (S07, [dense]). Selectable.
class FingerprintBox extends StatelessWidget {
  const FingerprintBox(
      {super.key, required this.lines, this.label, this.dense = false});

  /// Display lines; each is already grouped (`A1F3 9C0E …`).
  final List<String> lines;

  /// Caption above (e.g. `SHA-256`).
  final String? label;

  /// Smaller padding/font (S07).
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final box = Container(
      padding: dense
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
          color: c.surface2, borderRadius: BorderRadius.circular(10)),
      child: SelectableText(
        lines.map((l) => l.replaceAll(' ', '  ')).join('\n'),
        style: context.texts.mono.copyWith(
            fontSize: dense ? 13 : 14,
            height: dense ? 18 / 13 : 24 / 14,
            letterSpacing: .3,
            color: c.text),
      ),
    );
    if (label == null) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Text(label!,
            style: context.texts.label.copyWith(fontSize: 12, color: c.text3)),
        box,
      ],
    );
  }
}
