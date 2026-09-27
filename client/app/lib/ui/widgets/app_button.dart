import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'app_spinner.dart';
import 'hover_builder.dart';

enum AppButtonVariant { primary, tonal, outline, ghost, danger, dangerOutline }

enum AppButtonSize { small, regular, full }

/// Secondary button (`.btn`): dialogs, forms, settings.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = AppButtonVariant.primary,
    this.size = AppButtonSize.regular,
    this.icon,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final AppButtonSize size;
  final IconData? icon;

  /// Spinner instead of the icon; taps ignored.
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (bg, fg, border) = switch (variant) {
      AppButtonVariant.primary => (c.primary, c.onPrimary, null),
      AppButtonVariant.tonal => (c.primarySoft, c.onPrimarySoft, null),
      AppButtonVariant.outline => (null, c.text, c.border),
      AppButtonVariant.ghost => (null, c.text2, null),
      AppButtonVariant.danger => (c.danger, Colors.white, null),
      AppButtonVariant.dangerOutline =>
        (null, c.danger, c.danger.withValues(alpha: .35)),
    };
    final (h, pad, radius, font) = switch (size) {
      AppButtonSize.small => (32.0, 12.0, Radii.sm, 13.0),
      AppButtonSize.regular => (40.0, 18.0, 10.0, 14.0),
      AppButtonSize.full => (50.0, 18.0, Radii.md, 15.0),
    };
    final enabled = onPressed != null && !loading;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Opacity(
        opacity: onPressed == null ? .5 : 1,
        child: HoverBuilder(
          onTap: enabled ? onPressed : null,
          builder: (context, hover, pressed) {
            Color? fill = bg;
            if (hover) {
              fill = bg == null
                  ? c.surface2
                  : Color.alphaBlend(Colors.black.withValues(alpha: .04), bg);
            }
            return AnimatedScale(
              scale: pressed ? .98 : 1,
              duration: Motion.hover,
              child: AnimatedContainer(
                duration: Motion.hover,
                height: h,
                width: size == AppButtonSize.full ? double.infinity : null,
                padding: EdgeInsets.symmetric(horizontal: pad),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(radius),
                  border: border == null ? null : Border.all(color: border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 8,
                  children: [
                    if (loading)
                      AppSpinner(size: 16, color: fg)
                    else if (icon != null)
                      Icon(icon, size: 16, color: fg),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.texts.label.copyWith(
                              fontSize: font, height: 1.2, color: fg)),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
