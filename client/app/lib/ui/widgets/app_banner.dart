import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'app_button.dart';

enum BannerTone { info, warning, danger }

/// Banner at the top of content: icon + bold title + text + action.
class AppBanner extends StatelessWidget {
  const AppBanner({
    super.key,
    required this.tone,
    required this.icon,
    this.title,
    this.text,
    this.actionLabel,
    this.onAction,
  });

  final BannerTone tone;
  final IconData icon;

  /// Bold lead («Нет соединения.»).
  final String? title;
  final String? text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (bg, fg) = switch (tone) {
      BannerTone.info => (c.surface2, c.text2),
      BannerTone.warning => (c.warningSoft, Color.lerp(c.warning, c.text, .25)!),
      BannerTone.danger => (c.dangerSoft, Color.lerp(c.danger, c.text, .2)!),
    };
    final style = context.texts.bodySm.copyWith(fontSize: 13.5, height: 1.4, color: fg);
    return Semantics(
      container: true,
      liveRegion: tone != BannerTone.info,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.md)),
        child: Row(spacing: 12, children: [
          Icon(icon, size: 20, color: fg),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                if (title != null)
                  TextSpan(text: title, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (title != null && text != null) const TextSpan(text: ' '),
                if (text != null) TextSpan(text: text),
              ]),
              style: style,
            ),
          ),
          if (actionLabel != null)
            AppButton(
                label: actionLabel!,
                onPressed: onAction,
                size: AppButtonSize.small,
                variant: AppButtonVariant.outline),
        ]),
      ),
    );
  }
}
