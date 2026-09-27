import 'noop_services.dart';
import 'platform_interfaces.dart';

export 'noop_services.dart';
export 'platform_interfaces.dart';

/// Bundle of platform services injected into the app.
class PlatformServices {
  PlatformServices({
    required this.clipboard,
    required this.watcher,
    required this.hotkeys,
    required this.tray,
    required this.window,
    required this.notifications,
    required this.autostart,
    required this.files,
    required this.isDesktop,
    required this.isMac,
  });

  factory PlatformServices.noop({bool desktop = true, bool mac = true}) =>
      PlatformServices(
        clipboard: MemoryClipboard(),
        watcher: NoopClipboardWatcher(),
        hotkeys: NoopHotkeys(),
        tray: NoopTray(),
        window: NoopWindow(),
        notifications: NoopNotifications(),
        autostart: NoopAutostart(),
        files: NoopFileSaver(),
        isDesktop: desktop,
        isMac: mac,
      );

  final ClipboardService clipboard;
  final ClipboardWatcherService watcher;
  final HotkeyService hotkeys;
  final TrayService tray;
  final WindowService window;
  final NotificationService notifications;
  final AutostartService autostart;
  final FileSaver files;
  final bool isDesktop;
  final bool isMac;
}
