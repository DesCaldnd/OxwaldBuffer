import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../state/status.dart';
import '../theme/theme.dart';
import '../util/format.dart';
import 'app_spinner.dart';
import 'pill.dart';

/// Connection / key status of the active namespace (DESIGN.md §4).
///
/// [iconOnly] is the compact app-bar variant (online shows `lock E2E`).
class StatusPill extends StatelessWidget {
  const StatusPill(
      {super.key, required this.status, this.pausedUntil, this.iconOnly = false});

  final UiStatus status;

  /// `14:30` for [UiStatus.paused].
  final String? pausedUntil;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final (tone, leading, label) = switch (status) {
      UiStatus.online => (
          Tone.success,
          iconOnly ? const Icon(LucideIcons.lock) : const _Dot(),
          iconOnly ? 'E2E' : l.statusOnline
        ),
      UiStatus.connecting => (
          Tone.warning,
          const AppSpinner(size: 11, stroke: 1.5),
          l.statusConnecting
        ),
      UiStatus.reconnecting => (
          Tone.warning,
          const AppSpinner(size: 11, stroke: 1.5),
          l.statusReconnecting
        ),
      UiStatus.offline =>
        (Tone.danger, const Icon(LucideIcons.wifiOff), l.statusOffline),
      UiStatus.waitingKey =>
        (Tone.warning, const Icon(LucideIcons.keyRound), l.statusWaitingKey),
      UiStatus.paused => (
          Tone.muted,
          const Icon(LucideIcons.pause),
          l.statusPausedUntil(pausedUntil ?? '')
        ),
      UiStatus.needsLogin =>
        (Tone.danger, const Icon(LucideIcons.lock), l.statusNeedsLogin),
      UiStatus.certChanged =>
        (Tone.danger, const Icon(LucideIcons.shieldAlert), l.statusCertChanged),
    };
    final showLabel = !iconOnly || status == UiStatus.online;
    final pill = Pill(tone: tone, leading: leading, label: showLabel ? label : null);
    return Semantics(
      label: label,
      container: true,
      excludeSemantics: true,
      child: showLabel ? pill : Tooltip(message: label, child: pill),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
            color: IconTheme.of(context).color, shape: BoxShape.circle),
      );
}

/// Used by other widgets for the dot color of a status.
Color statusDotColor(BufferColors c, UiStatus s) => switch (s) {
      UiStatus.online => c.success,
      UiStatus.offline || UiStatus.needsLogin || UiStatus.certChanged => c.danger,
      UiStatus.paused => c.text3,
      _ => c.warning,
    };
