import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import 'clipboard_settings.dart';
import 'files_settings.dart';
import 'lan_settings.dart';
import 'security_settings.dart';
import 'settings_rows.dart';
import 'telemetry_settings.dart';

/// Phone / tablet groups of S12: «Неймспейсы» (list + «Добавить
/// неймспейс») and «Общие» (notification, theme, language, cache, about).
class MobileSettings extends ConsumerWidget {
  const MobileSettings({super.key, this.showLegacyNamespaces = true});

  final bool showLegacyNamespaces;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.colors;
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final namespaces = ref.watch(namespacesProvider);
    final needsLogin = ref.watch(needsLoginProvider);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showLegacyNamespaces) SettingsGroup(title: l.namespaces, children: [
        for (final ns in namespaces)
          SettingsRow(
            key: ValueKey(ns.id),
            leading: NamespaceAvatar.of(ns,
                size: AvatarSize.small,
                badge: needsLogin.contains(ns.id)
                    ? AvatarBadge.needsLogin
                    : AvatarBadge.none),
            title: ns.label,
            subtitle: '${ns.name} · ${ns.host}',
            monoSubtitle: true,
            trailing: Icon(Icons.chevron_right, size: 16, color: c.text3),
            onTap: () => context.push(Routes.namespaceSettingsOf(ns.id)),
          ),
        SettingsRow(
          leading: Icon(LucideIcons.plus, size: 16, color: c.primary),
          title: l.addNamespace,
          titleColor: c.primary,
          onTap: () => context.push(Routes.add),
        ),
      ]),
      if (showLegacyNamespaces) const SizedBox(height: 10),
      const ClipboardSettingsGroup(),
      const SizedBox(height: 10),
      const FilesSettingsGroup(),
      const SizedBox(height: 10),
      const SecuritySettingsGroup(),
      const SizedBox(height: 10),
      SettingsGroup(title: l.setGeneral, children: [
        SwitchRow(
            icon: LucideIcons.bell,
            title: l.setNotificationsAndroid,
            value: s.notifications,
            onChanged: n.setNotifications),
        if (ref.watch(localDeliverySupportedProvider))
          const LocalDeliveryRow(),
        if (ref.watch(bluetoothSupportedProvider))
          const BluetoothDeliveryRow(),
        ThemeRow(stackOnCompact: !showLegacyNamespaces),
        LanguageRow(stackOnCompact: !showLegacyNamespaces),
        const CacheRow(),
        const TelemetryRow(),
        const AboutRow(),
      ]),
    ]);
  }
}
