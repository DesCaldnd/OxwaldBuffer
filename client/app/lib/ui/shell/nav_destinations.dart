import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../l10n/gen/app_localizations.dart';
import '../routes.dart';

/// Top-level tabs: Буфер · Файлы · История · Устройства · Настройки
/// («Файлы» is hidden when the server does not support files).
enum NavTab { buffer, files, history, devices, settings, account }

/// Tabs shown in the bottom navigation / rail.
List<NavTab> visibleTabs({required bool files, bool account = false}) => [
      for (final t in NavTab.values)
        if ((files || t != NavTab.files) && (account || t != NavTab.account)) t
    ];

extension NavTabX on NavTab {
  String get path => switch (this) {
        NavTab.buffer => Routes.home,
        NavTab.files => Routes.files,
        NavTab.history => Routes.history,
        NavTab.devices => Routes.devices,
        NavTab.settings => Routes.settings,
        NavTab.account => Routes.account,
      };

  IconData get icon => switch (this) {
        NavTab.buffer => LucideIcons.clipboard,
        NavTab.files => LucideIcons.files,
        NavTab.history => LucideIcons.history,
        NavTab.devices => LucideIcons.monitorSmartphone,
        NavTab.settings => LucideIcons.settings,
        NavTab.account => LucideIcons.user,
      };

  String label(AppLocalizations l) => switch (this) {
        NavTab.buffer => l.tabBuffer,
        NavTab.files => l.tabFiles,
        NavTab.history => l.tabHistory,
        NavTab.devices => l.tabDevices,
        NavTab.settings => l.tabSettings,
        NavTab.account => l.accountTab,
      };
}

/// Tab for a location; namespace settings count as «Настройки».
NavTab navTabOf(String location) {
  if (location.startsWith(Routes.history)) return NavTab.history;
  if (location.startsWith(Routes.files)) return NavTab.files;
  if (location.startsWith(Routes.devices)) return NavTab.devices;
  if (location.startsWith(Routes.account)) return NavTab.account;
  if (location.startsWith(Routes.settings) ||
      location.startsWith('/namespaces')) {
    return NavTab.settings;
  }
  return NavTab.buffer;
}
