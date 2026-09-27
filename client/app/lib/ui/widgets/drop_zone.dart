import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/file_kinds.dart';

/// A file chip inside the [DropZone].
class DropChip {
  const DropChip(
    this.label, {
    this.name,
    this.bad = false,
    this.folder = false,
  });
  final String label;

  /// File name for the type icon.
  final String? name;
  final bool bad, folder;
}

/// Window overlay of S17 (DESIGN.md §4 DropZone): `bg` 72 % + blur 3,
/// dashed 2.5 px frame (radius 20, inset 18), 76 px icon circle, title
/// 22/700, subtitle, file chips, footer.
class DropZone extends StatelessWidget {
  const DropZone({
    super.key,
    required this.allowed,
    required this.title,
    this.subtitle,
    this.chips = const [],
    this.footerLeading,
    this.footer,
  });

  final bool allowed;
  final String title;
  final String? subtitle;
  final List<DropChip> chips;
  final Widget? footerLeading;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final accent = allowed ? c.primary : c.danger;
    final soft = allowed ? c.primarySoft : c.dangerSoft;
    final fg = allowed ? c.onPrimarySoft : Color.lerp(c.danger, c.text, .2)!;
    return Material(
      type: MaterialType.transparency,
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
          child: Container(
            color: c.bg.withValues(alpha: .72),
            padding: const EdgeInsets.all(18),
            child: CustomPaint(
              painter: _DashedBorder(color: accent, radius: 20, width: 2.5),
              child: Container(
                decoration: BoxDecoration(
                  color: soft.withValues(alpha: .75),
                  borderRadius: BorderRadius.circular(20),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 12,
                    children: [
                      Container(
                        width: 76,
                        height: 76,
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          allowed ? LucideIcons.upload : LucideIcons.ban,
                          size: 30,
                          color: allowed ? c.onPrimary : Colors.white,
                        ),
                      ),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: t.title.copyWith(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          textAlign: TextAlign.center,
                          style: t.body.copyWith(color: c.text2),
                        ),
                      if (chips.isNotEmpty)
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [for (final ch in chips) _Chip(ch)],
                        ),
                      if (footer != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [
                              ?footerLeading,
                              Flexible(
                                child: Text(
                                  footer!,
                                  style: t.bodySm.copyWith(
                                    fontSize: 12.5,
                                    color: c.text3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.chip);
  final DropChip chip;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final kind = fileKindOf(chip.name);
    final color = chip.bad ? c.danger : c.text;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: chip.bad ? c.dangerSoft : c.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: chip.bad ? c.danger.withValues(alpha: .35) : c.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Icon(
            chip.folder
                ? LucideIcons.folder
                : (chip.name == null ? LucideIcons.plus : kind.icon),
            size: 14,
            color: chip.bad ? c.danger : kind.color(c),
          ),
          Text(
            chip.label,
            style: context.texts.label.copyWith(fontSize: 13, color: color),
          ),
        ],
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  _DashedBorder({
    required this.color,
    required this.radius,
    required this.width,
  });
  final Color color;
  final double radius, width;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(width / 2),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    const dash = 9.0, gap = 6.0;
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, d + dash), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) =>
      old.color != color || old.radius != radius || old.width != width;
}
