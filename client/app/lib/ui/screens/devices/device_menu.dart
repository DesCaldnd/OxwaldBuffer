import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../util/platform_icon.dart';
import '../../widgets/widgets.dart';
import '../namespace_settings/edit_text_dialog.dart';

enum DeviceMenuAction { rename, verify, revoke }

/// Opens the «…» menu of [d]: a popup menu at [position] on medium/expanded,
/// a bottom sheet (S10 «действия с устройством») on compact. Runs the chosen
/// action.
Future<void> openDeviceMenu(
    BuildContext context, WidgetRef ref, DeviceView d, Offset position) async {
  final l = context.l10n;
  final DeviceMenuAction? action;
  if (context.isCompact) {
    action = await showAppSheet<DeviceMenuAction>(context,
        builder: (ctx) => DeviceActionsSheet(device: d));
  } else {
    final c = context.colors;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    PopupMenuItem<DeviceMenuAction> item(
            DeviceMenuAction a, IconData icon, String label,
            {bool danger = false}) =>
        PopupMenuItem(
          value: a,
          height: 40,
          child: Row(spacing: 10, children: [
            Icon(icon, size: 16, color: danger ? c.danger : c.text2),
            Text(label,
                style: context.texts.body.copyWith(
                    fontSize: 14, color: danger ? c.danger : c.text)),
          ]),
        );
    action = await showMenu<DeviceMenuAction>(
      context: context,
      color: c.surface,
      position: RelativeRect.fromRect(
          position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        item(DeviceMenuAction.rename, LucideIcons.pencil, l.deviceRename),
        item(DeviceMenuAction.verify, LucideIcons.fingerprint, l.deviceVerify),
        item(DeviceMenuAction.revoke, LucideIcons.trash2, l.deviceRevoke,
            danger: true),
      ],
    );
  }
  if (action == null || !context.mounted) return;
  switch (action) {
    case DeviceMenuAction.rename:
      await renameDevice(context, ref, d);
    case DeviceMenuAction.verify:
      await showVerifyDialog(context, d);
    case DeviceMenuAction.revoke:
      await revokeDevice(context, ref, d);
  }
}

/// Compact action sheet: device header + rename / verify / revoke.
class DeviceActionsSheet extends StatelessWidget {
  const DeviceActionsSheet({super.key, required this.device});

  final DeviceView device;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final info = device.info;
    void pick(DeviceMenuAction a) => Navigator.of(context).pop(a);
    return AppSheet(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
        child: Row(spacing: 12, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
                color: device.unverified ? c.dangerSoft : c.surface2,
                borderRadius: BorderRadius.circular(10)),
            child: Icon(platformIcon(info.platform),
                size: 20, color: device.unverified ? c.danger : c.text2),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(info.displayName,
                    style: t.titleSm.copyWith(fontSize: 15)),
                Text(device.fingerprint,
                    style: t.mono.copyWith(fontSize: 12, color: c.text3)),
              ],
            ),
          ),
        ]),
      ),
      SheetAction(
          icon: LucideIcons.pencil,
          label: l.deviceRename,
          onTap: () => pick(DeviceMenuAction.rename)),
      SheetAction(
          icon: LucideIcons.fingerprint,
          label: l.deviceVerify,
          onTap: () => pick(DeviceMenuAction.verify)),
      SheetAction(
          icon: LucideIcons.trash2,
          label: l.deviceRevoke,
          danger: true,
          onTap: () => pick(DeviceMenuAction.revoke)),
    ]);
  }
}

/// «Переименовать» → dialog → rename → toast.
Future<void> renameDevice(
    BuildContext context, WidgetRef ref, DeviceView d) async {
  final l = context.l10n;
  final name = await showEditTextDialog(context,
      title: l.renameTitle,
      initial: d.info.displayName,
      label: l.fieldDeviceName);
  if (name == null || !context.mounted) return;
  final r = await ref.read(deviceActionsProvider).rename(d.info.deviceId, name);
  if (context.mounted) showResultToast(context, r);
}

/// S10a «Отозвать «…»?» → revoke → toast (with «Повторить» on failure).
Future<void> revokeDevice(
    BuildContext context, WidgetRef ref, DeviceView d) async {
  final l = context.l10n;
  final ns = ref.read(activeNamespaceProvider)?.label ?? '';
  final ok = await confirmAppDialog(context,
      title: l.revokeTitle(d.info.displayName),
      body: l.revokeBody(ns),
      confirmLabel: l.revoke,
      cancelLabel: l.cancel,
      danger: true,
      icon: LucideIcons.trash2);
  if (!ok || !context.mounted) return;
  Future<void> run() async {
    final r = await ref.read(deviceActionsProvider).revoke(d.info.deviceId);
    if (context.mounted) {
      showResultToast(context, r, onRetry: r.ok ? null : run);
    }
  }

  await run();
}

/// «Сверить отпечаток»: the device's fingerprint next to this device's.
Future<void> showVerifyDialog(BuildContext context, DeviceView d) =>
    showAppDialog<void>(context, builder: (ctx) => VerifyDialog(device: d));

class VerifyDialog extends ConsumerWidget {
  const VerifyDialog({super.key, required this.device});

  final DeviceView device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final mine = ref.watch(selfFingerprintProvider).valueOrNull;
    final sheet = AppDialog.inSheet(context);
    return AppDialog(
      title: l.deviceVerify,
      icon: LucideIcons.fingerprint,
      iconTone: device.unverified ? Tone.danger : Tone.primary,
      body: l.s10VerifyBody(device.info.displayName),
      content: [
        FingerprintBox(
            label: l.s10VerifyTheirs(device.info.displayName),
            lines: [device.fingerprint]),
        if (mine != null)
          FingerprintBox(label: l.s10VerifyMine, lines: [mine], dense: true),
      ],
      actions: [
        AppButton(
            label: l.close,
            variant: AppButtonVariant.outline,
            size: sheet ? AppButtonSize.full : AppButtonSize.regular,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}
