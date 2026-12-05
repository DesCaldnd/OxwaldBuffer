import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../ecosystem/buffer_account.dart';
import '../../state/providers.dart';
import '../routes.dart';
import '../theme/theme.dart';
import '../util/format.dart';
import '../widgets/app_logo.dart';
import '../widgets/app_switch.dart';
import '../widgets/hover_builder.dart';
import '../widgets/namespace_tile.dart';
import '../widgets/settings_group.dart';
import 'nav_destinations.dart';

/// Expanded sidebar (248 px): logo, namespaces, «+ Добавить неймспейс»,
/// Файлы (count / «N новых») / Устройства / Настройки, auto-sync mini status.
class Sidebar extends ConsumerWidget {
  const Sidebar({super.key, required this.current});

  final NavTab current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final account = ref.watch(bufferAccountProvider) != null;
    final l = context.l10n;
    final list = ref.watch(namespacesProvider);
    final active = ref.watch(activeNamespaceProvider);
    final needs = ref.watch(needsLoginProvider);
    final status = ref.watch(uiStatusProvider);
    final devices = ref.watch(devicesProvider).length;
    final settings = ref.watch(settingsProvider);
    final mac = ref.watch(platformServicesProvider).isMac;
    final filesOn = ref.watch(filesSupportedProvider);
    final fileCount = ref.watch(filesStateProvider.select((s) => s.items.length));
    final newFiles = ref.watch(newFilesCountProvider);
    final onHome = current == NavTab.buffer ||
        current == NavTab.history ||
        current == NavTab.files;
    final autoOn = settings.autoSend || settings.autoReceive;

    return Container(
      width: 248,
      decoration: BoxDecoration(
          color: c.surface, border: Border(right: BorderSide(color: c.border))),
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 4, 8, 16),
          child: Align(alignment: Alignment.centerLeft, child: AppLogo(showName: true)),
        ),
        SectionCaption(l.namespacesCaption,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6)),
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [
            for (final ns in list)
              GestureDetector(
                onSecondaryTap: account ? null : () =>
                    context.go(Routes.namespaceSettingsOf(ns.id)),
                child: NamespaceTile(
                  namespace: ns,
                  active: onHome && ns.id == active?.id,
                  needsLogin: needs.contains(ns.id),
                  online: ns.id == active?.id && status == UiStatus.online,
                  onTap: () {
                    if (ns.id != active?.id) {
                      ref.read(namespaceActionsProvider).switchTo(ns.id);
                    }
                    context.go(Routes.home);
                  },
                ),
              ),
            if (!account)
              _AddNamespace(label: l.addNamespace, onTap: () => context.push(Routes.add)),
          ]),
        ),
        Container(
          padding: const EdgeInsets.only(top: 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 2, children: [
            if (filesOn)
              _NavItem(
                  tab: NavTab.files,
                  active: current == NavTab.files,
                  count: fileCount == 0 ? null : '$fileCount',
                  newLabel: newFiles > 0 ? l.navFilesNew(newFiles) : null),
            _NavItem(
                tab: NavTab.devices,
                active: current == NavTab.devices,
                count: devices == 0 ? null : '$devices'),
            _NavItem(tab: NavTab.settings, active: current == NavTab.settings),
            if (account)
              _NavItem(tab: NavTab.account, active: current == NavTab.account),
            Container(
              margin: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: c.surface2, borderRadius: BorderRadius.circular(10)),
              child: Row(spacing: 8, children: [
                AppSwitch(value: autoOn, small: true),
                Expanded(
                  child: Text(
                      autoOn
                          ? l.autoSyncOn(mac ? '⌘C' : 'Ctrl+C', mac ? '⌘V' : 'Ctrl+V')
                          : l.autoSyncOff,
                      style: context.texts.bodySm.copyWith(fontSize: 12)),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _AddNamespace extends StatelessWidget {
  const _AddNamespace({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return HoverBuilder(
      onTap: onTap,
      builder: (_, hover, _) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
            color: hover ? c.surface2 : null,
            borderRadius: BorderRadius.circular(Radii.md)),
        child: Row(spacing: 10, children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: c.primary.withValues(alpha: .5), width: 1.5),
            ),
            child: Icon(LucideIcons.plus, size: 16, color: c.primary),
          ),
          Expanded(
            child: Text(label,
                style: context.texts.label.copyWith(fontSize: 14, color: c.primary)),
          ),
        ]),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem(
      {required this.tab, required this.active, this.count, this.newLabel});
  final NavTab tab;
  final bool active;
  final String? count;

  /// «2 новых» pill (primarySoft) instead of the count.
  final String? newLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      selected: active,
      button: true,
      child: HoverBuilder(
        onTap: () => context.go(tab.path),
        builder: (_, hover, _) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
              color: active || hover ? c.surface2 : null,
              borderRadius: BorderRadius.circular(10)),
          child: Row(spacing: 10, children: [
            Icon(tab.icon, size: 20, color: active ? c.text : c.text2),
            Expanded(
              child: Text(tab.label(context.l10n),
                  style: context.texts.body.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: active ? c.text : c.text2)),
            ),
            if (newLabel != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                    color: c.primarySoft,
                    borderRadius: BorderRadius.circular(999)),
                child: Text(newLabel!,
                    style: context.texts.bodySm.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.onPrimarySoft)),
              )
            else if (count != null)
              Text(count!, style: context.texts.bodySm.copyWith(fontSize: 12, color: c.text3)),
          ]),
        ),
      ),
    );
  }
}
