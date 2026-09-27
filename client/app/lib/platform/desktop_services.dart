import 'dart:io';

import 'connectivity_service.dart';
import 'desktop_hotkeys.dart';
import 'desktop_misc.dart';
import 'desktop_tray.dart';
import 'desktop_watcher.dart';
import 'desktop_window.dart';
import 'io_file_system.dart';
import 'platform_services.dart';
import 'share_intents.dart';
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
      connectivity: PlusConnectivity(),
      fileSystem: IoFileSystem(desktop: false),
      shareIntents: PluginShareIntents(),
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
    connectivity: PlusConnectivity(),
    fileSystem: IoFileSystem(desktop: true),
    fileDrop: true,
  );
}
