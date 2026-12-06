import 'dart:io';

import 'package:win32/win32.dart' show GetClipboardSequenceNumber;

import 'android_clipboard.dart';
import 'connectivity_service.dart';
import 'desktop_hotkeys.dart';
import 'desktop_misc.dart';
import 'desktop_tray.dart';
import 'desktop_watcher.dart';
import 'desktop_window.dart';
import 'io_file_system.dart';
import 'native_files.dart';
import 'platform_services.dart';
import 'share_intents.dart';
import 'super_clipboard_service.dart';

/// Real services for the running platform.
PlatformServices createPlatformServices() {
  final desktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;
  if (!desktop) {
    final native = NativeFiles();
    return PlatformServices(
      clipboard: SuperClipboardService(
          android: Platform.isAndroid ? AndroidClipboard() : null),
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
      fileSystem: IoFileSystem(desktop: false, native: native),
      shareIntents:
          PluginShareIntents(native: Platform.isAndroid ? native : null),
    );
  }
  return PlatformServices(
    clipboard: SuperClipboardService(
        platform: Platform.isMacOS
            ? ClipboardMarkerPlatform.macos
            : (Platform.isWindows
                ? ClipboardMarkerPlatform.windows
                : ClipboardMarkerPlatform.other)),
    watcher: DesktopClipboardWatcher(
        sequenceNumber: Platform.isWindows ? GetClipboardSequenceNumber : null),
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
