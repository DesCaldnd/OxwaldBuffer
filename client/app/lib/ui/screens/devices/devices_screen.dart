import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import '../namespace_settings/page_header.dart';
import 'device_menu.dart';
import 'encryption_card.dart';

/// S10 — devices & security of the active namespace (DESIGN.md §5 S10):
/// encryption card (epoch, «Сменить ключ»), unverified-proof banner, device
/// list (this device → online → offline) with rename / verify / revoke.
class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  bool _rotating = false;

  Future<void> _rotate() async {
    final l = context.l10n;
    final ok = await confirmAppDialog(context,
        title: l.rotateConfirmTitle,
        body: l.rotateConfirmBody,
        confirmLabel: l.rotateKey,
        cancelLabel: l.cancel,
        icon: LucideIcons.refreshCw);
    if (!ok || !mounted) return;
    setState(() => _rotating = true);
    final r = await ref.read(deviceActionsProvider).rotateKey();
    if (!mounted) return;
    setState(() => _rotating = false);
    showResultToast(context, r, onRetry: r.ok ? null : _rotate);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.colors;
    final compact = context.isCompact;
    final ns = ref.watch(activeNamespaceProvider);
    final devices = ref.watch(devicesProvider);
    final epochInfo = ref.watch(epochProvider);
    final keys = ref.watch(keyStateProvider);
    final now = ref.watch(clockProvider)();

    final epoch = epochInfo?.epoch ?? keys.currentEpoch;
    final rotatedAt = epochInfo != null && epochInfo.hasCreatedAt()
        ? epochInfo.createdAt.toDateTime()
        : null;
    final online = devices.where((d) => d.isSelf || d.info.online).length;
    final lan = ref.watch(lanStatusProvider);
    final hasBad = devices.any((d) => d.unverified);
    final v12 = ref.watch(featuresProvider.select((f) => f.v12));
    final badSigning = v12 &&
        devices.any(
            (d) => !d.isSelf && d.signing == DeviceSigningStatus.invalid);

    final content = <Widget>[
      EncryptionCard(
        epoch: epoch,
        rotatedAt: rotatedAt,
        compact: compact,
        rotating: _rotating,
        onRotate: _rotating ? null : _rotate,
      ),
      if (hasBad)
        AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldAlert,
          title: l.bannerUnverified,
          text: l.bannerUnverifiedHint,
        ),
      if (badSigning)
        AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldAlert,
          title: l.bannerSigningInvalid,
          text: l.bannerSigningInvalidHint,
        ),
      if (devices.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: AppSpinner(size: 20)),
        )
      else
        SettingsGroup(
          title: l.s10DevicesCount(devices.length, online),
          children: [
            for (final d in devices)
              _DeviceRow(device: d, now: now, showSigning: v12),
          ],
        ),
      if (lan.active && lan.lanPeers > 0)
        _NearbyLine(
            icon: LucideIcons.wifi, text: l.devicesNearby(lan.lanPeers)),
      if (lan.bluetoothActive && lan.bluetoothPeers > 0)
        _NearbyLine(
            icon: LucideIcons.bluetooth,
            text: l.devicesNearbyBluetooth(lan.bluetoothPeers)),
    ];

    if (compact) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CompactTitle(l.devicesTitle),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: _spaced(content, 14),
          ),
        ),
      ]);
    }

    final settings = ref.watch(settingsProvider);
    return ColoredBox(
      color: c.bg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(
          leading: ns == null
              ? null
              : NamespaceAvatar.of(ns, size: AvatarSize.large),
          title: ns == null ? l.devicesTitle : l.devicesTitleNs(ns.label),
          subtitle: ns == null ? null : '${ns.name} @ ${ns.address}',
          trailing: StatusPill(
            status: ref.watch(uiStatusProvider),
            pausedUntil: settings.pausedUntil == null
                ? null
                : clockTime(settings.pausedUntil!),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 28),
            children: _spaced(content, 18),
          ),
        ),
      ]),
    );
  }
}

List<Widget> _spaced(List<Widget> items, double gap) => [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) SizedBox(height: gap),
        items[i],
      ],
    ];

/// DeviceTile that remembers where the pointer went down, to anchor the
/// desktop popup menu at the «…» button.
class _DeviceRow extends ConsumerStatefulWidget {
  const _DeviceRow(
      {required this.device, required this.now, required this.showSigning});

  final DeviceView device;
  final DateTime now;
  final bool showSigning;

  @override
  ConsumerState<_DeviceRow> createState() => _DeviceRowState();
}

class _DeviceRowState extends ConsumerState<_DeviceRow> {
  Offset? _down;

  Offset _anchor() {
    if (_down != null) return _down!;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    return box.localToGlobal(box.size.centerRight(Offset.zero));
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    return Listener(
      onPointerDown: (e) => _down = e.position,
      child: DeviceTile(
        key: ValueKey(d.info.deviceId),
        device: d,
        now: widget.now,
        showSigning: widget.showSigning,
        onMore: d.isSelf
            ? null
            : () {
                final at = _anchor();
                _down = null;
                openDeviceMenu(context, ref, d, at);
              },
      ),
    );
  }
}

/// «Рядом по локальной сети: N» / «Рядом по Bluetooth: N» — devices
/// reachable directly (spec/lan.md, spec/bt.md).
class _NearbyLine extends StatelessWidget {
  const _NearbyLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        Icon(icon, size: 14, color: c.text3),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              style: context.texts.caption.copyWith(color: c.text3)),
        ),
      ]),
    );
  }
}
