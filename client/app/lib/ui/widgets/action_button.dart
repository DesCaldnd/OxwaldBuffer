import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../state/clip_actions.dart' show ActionPhase;
import '../theme/theme.dart';
import 'app_spinner.dart';
import 'hotkey_chip.dart';
import 'hover_builder.dart';

enum ActionButtonKind { primary, tonal }

/// «Вставить» / «Скопировать» (DESIGN.md §4 ActionButton).
///
/// States: default, hover (+4 % darker), pressed (scale .98),
/// [phase] busy (spinner + [busyLabel]), success (check icon),
/// disabled ([onPressed] null → 40 % opacity).
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.kind,
    required this.icon,
    required this.label,
    required this.hint,
    this.busyLabel,
    this.hotkey,
    this.phase = ActionPhase.idle,
    this.compact = false,
    this.onPressed,
  });

  /// Push button with standard icon.
  const ActionButton.push({
    super.key,
    required this.label,
    required this.hint,
    this.busyLabel,
    this.hotkey,
    this.phase = ActionPhase.idle,
    this.compact = false,
    this.onPressed,
  })  : kind = ActionButtonKind.primary,
        icon = LucideIcons.upload;

  /// Pull button with standard icon.
  const ActionButton.pull({
    super.key,
    required this.label,
    required this.hint,
    this.busyLabel,
    this.hotkey,
    this.phase = ActionPhase.idle,
    this.compact = false,
    this.onPressed,
  })  : kind = ActionButtonKind.tonal,
        icon = LucideIcons.download;

  final ActionButtonKind kind;
  final IconData icon;
  final String label, hint;
  final String? busyLabel;

  /// Hotkey chip in the hint line (desktop only; pass null on mobile).
  final String? hotkey;
  final ActionPhase phase;

  /// 64 px mobile variant (otherwise 72 px desktop).
  final bool compact;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final primary = kind == ActionButtonKind.primary;
    final bg = primary ? c.primary : c.primarySoft;
    final fg = primary ? c.onPrimary : c.onPrimarySoft;
    final circle = primary
        ? Colors.white.withValues(alpha: .18)
        : c.onPrimarySoft.withValues(alpha: .12);
    final busy = phase == ActionPhase.busy;
    final enabled = onPressed != null;
    final t = context.texts;
    final circleSize = compact ? 36.0 : 40.0;

    final Widget glyph = switch (phase) {
      ActionPhase.busy => AppSpinner(size: 18, color: fg),
      ActionPhase.success => Icon(LucideIcons.check, size: 24, color: fg),
      ActionPhase.idle => Icon(icon, size: compact ? 22 : 24, color: fg),
    };

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      hint: hint,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : .4,
        child: HoverBuilder(
          onTap: enabled && !busy ? onPressed : null,
          builder: (context, hover, pressed) => AnimatedScale(
            scale: pressed ? .98 : 1,
            duration: Motion.hover,
            child: AnimatedContainer(
              duration: Motion.hover,
              height: compact ? 64 : 72,
              padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 18),
              decoration: BoxDecoration(
                color: hover
                    ? Color.alphaBlend(Colors.black.withValues(alpha: .04), bg)
                    : bg,
                borderRadius: BorderRadius.circular(Radii.lg),
              ),
              child: Row(spacing: compact ? 10 : 14, children: [
                Container(
                  width: circleSize,
                  height: circleSize,
                  alignment: Alignment.center,
                  decoration:
                      BoxDecoration(color: circle, shape: BoxShape.circle),
                  child: glyph,
                ),
                Expanded(
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: fg),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(busy ? (busyLabel ?? label) : label,
                              maxLines: 1,
                              style: t.actionLabel.copyWith(
                                  color: fg, fontSize: compact ? 16 : 17)),
                        ),
                        Row(children: [
                          Flexible(
                            child: Text(hint,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.bodySm.copyWith(
                                    color: fg.withValues(alpha: .8),
                                    fontSize: compact ? 11.5 : 13)),
                          ),
                          if (hotkey != null) ...[
                            const SizedBox(width: 6),
                            HotkeyChip(hotkey!, small: true, inverted: primary),
                          ],
                        ]),
                      ],
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
