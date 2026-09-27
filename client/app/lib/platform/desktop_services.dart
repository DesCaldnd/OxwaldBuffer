import 'dart:io';

import 'desktop_hotkeys.dart';
import 'desktop_misc.dart';
import 'desktop_tray.dart';
import 'desktop_watcher.dart';
import 'desktop_window.dart';
import 'platform_services.dart';
import 'super_clipboard_service.dart';

/// Real services for the running platform.
PlatformServices createPlatformServices() {
  final desktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;
  if (!desktop) {
    return PlatformServices(
      clipboard: SuperClipboardService(),
      watcher: NoopClipboardWatcher(),
      hotkeys: NoopHotkeys(),
      tray: NoopTray(),
      window: NoopWindow(),
      notifications: LocalNotifications(),
      autostart: NoopAutostart(),
      files: NoopFileSaver(),
      isDesktop: false,
      isMac: false,
    );
  }
  return PlatformServices(
    clipboard: SuperClipboardService(),
    watcher: DesktopClipboardWatcher(),
    hotkeys: DesktopHotkeys(),
    tray: DesktopTray(),
    window: DesktopWindow(),
    notifications: LocalNotifications(),
    autostart: DesktopAutostart(),
    files: DownloadsFileSaver(),
    isDesktop: true,
    isMac: Platform.isMacOS,
  );
}
