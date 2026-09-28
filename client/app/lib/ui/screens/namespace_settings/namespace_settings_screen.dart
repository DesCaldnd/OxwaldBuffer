import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import 'edit_text_dialog.dart';
import 'namespace_info_group.dart';
import 'page_header.dart';

/// `A1F3 9C0E 77B2 D41A …` — first 8 bytes of a SHA-256 hex digest.
String shortCert(String hex) {
  final h = hex.toUpperCase();
  final groups = [
    for (var i = 0; i + 4 <= h.length && i < 16; i += 4) h.substring(i, i + 4)
  ];
  return '${groups.join(' ')}${h.length > 16 ? ' …' : ''}';
}

/// S11 — settings of one namespace (DESIGN.md §5 S11): label, color,
/// server, name, pinned certificate, this device's name; «Шифрование и
/// возможности» (active namespace on a v1.2 server); logout; remove.
class NamespaceSettingsScreen extends ConsumerWidget {
  const NamespaceSettingsScreen({super.key, required this.namespaceId});

  /// Namespace id from the route.
  final String namespaceId;

  Future<void> _update(BuildContext context, WidgetRef ref,
      {String? label, NamespaceColor? color, String? deviceName}) async {
    final r = await ref.read(namespaceActionsProvider).update(namespaceId,
        label: label, color: color, deviceName: deviceName);
    if (context.mounted && (!r.ok || color == null)) showResultToast(context, r);
  }

  Future<void> _editLabel(
      BuildContext context, WidgetRef ref, NamespaceConfig ns) async {
    final v = await showEditTextDialog(context,
        title: context.l10n.s11LabelTitle,
        initial: ns.label,
        label: context.l10n.nsLabel);
    if (v != null && context.mounted) await _update(context, ref, label: v);
  }

  Future<void> _editDeviceName(
      BuildContext context, WidgetRef ref, String current) async {
    final l = context.l10n;
    final v = await showEditTextDialog(context,
        title: l.fieldDeviceName,
        initial: current,
        label: l.fieldDeviceName,
        helper: l.fieldDeviceNameHint);
    if (v != null && context.mounted) {
      await _update(context, ref, deviceName: v);
    }
  }

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(namespaceActionsProvider);
    if (ref.read(activeNamespaceProvider)?.id != namespaceId) {
      final s = await actions.switchTo(namespaceId);
      if (!s.ok) {
        if (context.mounted) showResultToast(context, s);
        return;
      }
    }
    final r = await actions.logout();
    if (context.mounted) showResultToast(context, r);
  }

  Future<void> _remove(
      BuildContext context, WidgetRef ref, NamespaceConfig ns) async {
    final l = context.l10n;
    final ok = await confirmAppDialog(context,
        title: l.removeConfirmTitle(ns.label),
        body: l.removeConfirmBody,
        confirmLabel: l.remove,
        cancelLabel: l.cancel,
        danger: true,
        icon: LucideIcons.trash2);
    if (!ok || !context.mounted) return;
    final router = GoRouter.maybeOf(context);
    final r = await ref.read(namespaceActionsProvider).remove(namespaceId);
    if (!context.mounted) return;
    showResultToast(context, r);
    if (r.ok) router?.go(Routes.home);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.colors;
    final compact = context.isCompact;
    final ns = ref
        .watch(namespacesProvider)
        .where((n) => n.id == namespaceId)
        .firstOrNull;

    if (ns == null) {
      final empty = EmptyState(
          icon: LucideIcons.server, title: l.s11NotFound);
      if (!compact) return Center(child: empty);
      return Column(children: [
        CompactBackBar(l.nsSection),
        Expanded(child: Center(child: empty)),
      ]);
    }

    final needsLogin = ref.watch(needsLoginProvider).contains(ns.id);
    final deviceName =
        ns.deviceName ?? ref.watch(bufferClientProvider).device.displayName;
    final cert = ns.pinnedCertSha256;
    final showInfo = ref.watch(activeNamespaceProvider)?.id == ns.id &&
        ref.watch(featuresProvider.select((f) => f.v12));

    final groups = <Widget>[
      SettingsGroup(title: l.nsSection, children: [
        SettingsRow(
          title: l.nsLabel,
          trailing: SettingsValue(ns.label),
          onTap: () => _editLabel(context, ref, ns),
        ),
        SettingsRow(
          title: l.nsColor,
          trailing: ColorDots(
            value: ns.color,
            size: 20,
            onChanged: (v) => _update(context, ref, color: v),
          ),
        ),
        SettingsRow(
            title: l.nsServer,
            subtitle: '${ns.address}',
            monoSubtitle: true),
        SettingsRow(
            title: l.nsServerName, subtitle: ns.name, monoSubtitle: true),
        SettingsRow(
          title: l.nsCert,
          subtitle: cert == null ? null : shortCert(cert),
          monoSubtitle: true,
          trailing: cert == null
              ? Pill(tone: Tone.muted, label: l.nsCertCa)
              : Pill(
                  tone: Tone.success,
                  leading: const Icon(LucideIcons.check, size: 14),
                  label: l.nsCertPinned),
        ),
        SettingsRow(
          title: l.nsThisDevice,
          trailing: Flexible(
              child: Align(
                  alignment: Alignment.centerRight,
                  child: SettingsValue(deviceName))),
          onTap: () => _editDeviceName(context, ref, deviceName),
        ),
      ]),
      SettingsGroup(title: l.sessionSection, children: [
        if (!needsLogin)
          SettingsRow(
            icon: LucideIcons.logOut,
            title: l.logout,
            subtitle: l.logoutHint,
            onTap: () => _logout(context, ref),
          ),
        SettingsRow(
          icon: LucideIcons.trash2,
          title: l.removeNs,
          subtitle: l.removeNsHint,
          danger: true,
          onTap: () => _remove(context, ref, ns),
        ),
      ]),
    ];

    if (compact) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CompactBackBar(ns.label),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              groups[0],
              const SizedBox(height: 6),
              if (showInfo) ...[
                const NamespaceInfoGroup(),
                const SizedBox(height: 6),
              ],
              groups[1],
            ],
          ),
        ),
      ]);
    }
    return ColoredBox(
      color: c.bg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(
          leading: NamespaceAvatar.of(ns, size: AvatarSize.large),
          title: l.nsSettingsTitle(ns.label),
          subtitle: '${ns.name} @ ${ns.address}',
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 28),
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      groups[0],
                      const SizedBox(height: 14),
                      if (showInfo) ...[
                        const NamespaceInfoGroup(),
                        const SizedBox(height: 14),
                      ],
                      groups[1]
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}
