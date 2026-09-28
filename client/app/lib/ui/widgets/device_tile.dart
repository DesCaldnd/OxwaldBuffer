import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/format.dart';
import '../util/platform_icon.dart';
import 'app_badge.dart';
import 'icon_btn.dart';
import 'pill.dart';

/// Device row for S10 (DESIGN.md §4 DeviceTile): online, offline,
/// this-device, unverified proof. Place inside a SettingsGroup.
/// With [showSigning] (v1.2 servers) a line shows the state of the
/// device's signing key ([DeviceSigningStatus]) with an explanation.
class DeviceTile extends StatelessWidget {
  const DeviceTile(
      {super.key,
      required this.device,
      required this.now,
      this.onMore,
      this.showSigning = false});

  final DeviceView device;
  final DateTime now;

  /// «…» menu (hidden for this device).
  final VoidCallback? onMore;

  /// Show the signing key line (contract v1.2).
  final bool showSigning;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final info = device.info;
    final bad = device.unverified;
    final String status;
    if (device.isSelf) {
      final p = platformName(info.platform);
      status = p.isEmpty ? l.deviceOnline : '${l.deviceOnline} · $p';
    } else if (bad) {
      status = l.deviceUnverifiedHint;
    } else if (info.needsRelogin) {
      status = l.deviceNeedsLogin;
    } else if (info.online) {
      status = l.deviceOnline;
    } else {
      status = l.deviceLastSeen(info.hasLastSeenAt()
          ? relativeTime(l, info.lastSeenAt.toDateTime().toLocal(), now)
          : '—');
    }
    final online = device.isSelf || info.online;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(spacing: 12, children: [
        Stack(clipBehavior: Clip.none, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: bad ? c.dangerSoft : c.surface2,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(platformIcon(info.platform),
                size: 20, color: bad ? c.danger : c.text2),
          ),
          if (!bad)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: online ? c.success : c.text3,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.surface, width: 2),
                ),
              ),
            ),
        ]),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(info.displayName,
                      style: t.titleSm.copyWith(fontSize: 14, height: 20 / 14)),
                  if (device.isSelf)
                    AppBadge(l.thisDeviceBadge, tone: Tone.primary, small: true),
                  if (bad)
                    AppBadge(l.deviceUnverified, tone: Tone.danger, small: true),
                ],
              ),
              const SizedBox(height: 2),
              Text(status,
                  style: t.bodySm.copyWith(fontSize: 12, height: 16 / 12, color: c.text3)),
              if (showSigning) ...[
                const SizedBox(height: 3),
                DeviceSigningLine(device.signing),
              ],
              const SizedBox(height: 3),
              Text(device.fingerprint,
                  style: t.mono.copyWith(fontSize: 11.5, height: 16 / 11.5, color: c.text2)),
            ],
          ),
        ),
        if (!device.isSelf && onMore != null)
          IconBtn(icon: LucideIcons.ellipsis, tooltip: l.more, onPressed: onMore),
      ]),
    );
  }
}

/// «Подпись: ключ подтверждён» etc. (icon + text, explanation tooltip).
class DeviceSigningLine extends StatelessWidget {
  const DeviceSigningLine(this.status, {super.key});
  final DeviceSigningStatus status;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.colors;
    final (text, hint, icon, tone) = switch (status) {
      DeviceSigningStatus.verified => (
          l.devSigningVerified,
          l.sigVerifiedHint,
          LucideIcons.shieldCheck,
          Tone.success
        ),
      DeviceSigningStatus.none => (
          l.devSigningNone,
          l.sigUnverifiedHint,
          LucideIcons.shieldQuestion,
          Tone.muted
        ),
      DeviceSigningStatus.unverifiable => (
          l.devSigningUnverifiable,
          l.sigUnverifiedHint,
          LucideIcons.shieldQuestion,
          Tone.muted
        ),
      DeviceSigningStatus.invalid => (
          l.devSigningInvalid,
          l.bannerSigningInvalidHint,
          LucideIcons.shieldAlert,
          Tone.danger
        ),
    };
    final color = tone == Tone.muted ? c.text3 : tone.fg(c);
    return Tooltip(
      message: hint,
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
        Icon(icon, size: 12, color: color),
        Flexible(
          child: Text(text,
              style: context.texts.bodySm
                  .copyWith(fontSize: 12, height: 16 / 12, color: color)),
        ),
      ]),
    );
  }
}
