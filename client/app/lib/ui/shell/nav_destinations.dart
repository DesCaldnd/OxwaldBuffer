import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../l10n/gen/app_localizations.dart';
import '../routes.dart';

/// The four top-level tabs: Буфер · История · Устройства · Настройки.
enum NavTab { buffer, history, devices, settings }

extension NavTabX on NavTab {
  String get path => switch (this) {
        NavTab.buffer => Routes.home,
        NavTab.history => Routes.history,
        NavTab.devices => Routes.devices,
        NavTab.settings => Routes.settings,
      };

  IconData get icon => switch (this) {
        NavTab.buffer => LucideIcons.clipboard,
        NavTab.history => LucideIcons.history,
        NavTab.devices => LucideIcons.monitorSmartphone,
        NavTab.settings => LucideIcons.settings,
      };

  String label(AppLocalizations l) => switch (this) {
        NavTab.buffer => l.tabBuffer,
        NavTab.history => l.tabHistory,
        NavTab.devices => l.tabDevices,
        NavTab.settings => l.tabSettings,
      };
}

/// Tab for a location; namespace settings count as «Настройки».
NavTab navTabOf(String location) {
  if (location.startsWith(Routes.history)) return NavTab.history;
  if (location.startsWith(Routes.devices)) return NavTab.devices;
  if (location.startsWith(Routes.settings) ||
      location.startsWith('/namespaces')) {
    return NavTab.settings;
  }
  return NavTab.buffer;
}
