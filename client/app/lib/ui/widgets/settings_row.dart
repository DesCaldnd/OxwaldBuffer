import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Row inside a [SettingsGroup] (`.srow`): icon box, title + subtitle,
/// trailing (switch, segmented, value + chevron, button).
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.leading,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.monoSubtitle = false,
    this.titleColor,
  });

  final String title;
  final String? subtitle;

  /// 32×32 icon box (surface2, or dangerSoft when [danger]).
  final IconData? icon;

  /// Custom leading (replaces [icon]), e.g. a small NamespaceAvatar.
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final bool monoSubtitle;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final lead = leading ??
        (icon == null
            ? null
            : Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: danger ? c.dangerSoft : c.surface2,
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: Icon(icon, size: 16, color: danger ? c.danger : c.text2),
              ));
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(spacing: 12, children: [
          ?lead,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: t.body.copyWith(
                        fontSize: 14,
                        height: 20 / 14,
                        color: titleColor ?? (danger ? c.danger : c.text))),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!,
                        style: monoSubtitle
                            ? t.mono.copyWith(fontSize: 12, color: c.text3)
                            : t.bodySm.copyWith(fontSize: 12.5, color: c.text3)),
                  ),
              ],
            ),
          ),
          ?trailing,
        ]),
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, hoverColor: c.surface2, child: row);
  }
}

/// «Семья ›» value + chevron trailing (`.val`).
class SettingsValue extends StatelessWidget {
  const SettingsValue(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
      Text(text, style: context.texts.bodySm.copyWith(color: c.text3)),
      Icon(Icons.chevron_right, size: 16, color: c.text3),
    ]);
  }
}
