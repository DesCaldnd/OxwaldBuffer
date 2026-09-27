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
    this.connectivity = const NoopConnectivity(),
    FileSystemService? fileSystem,
    ShareIntentService? shareIntents,
    this.fileDrop = false,
  })  : fileSystem = fileSystem ?? MemoryFileSystem(desktop: isDesktop),
        shareIntents = shareIntents ?? MemoryShareIntents();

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

  /// Network changes → [BufferClient.onNetworkChanged].
  final ConnectivityService connectivity;

  /// Pickers, download folder, open/reveal/share (files feed, S16–S19).
  final FileSystemService fileSystem;

  /// «Поделиться → Buffer» (S18; mobile).
  final ShareIntentService shareIntents;

  /// Native drag & drop of files onto the window (S17; desktop_drop).
  final bool fileDrop;

  PlatformServices copyWith({
    ConnectivityService? connectivity,
    FileSystemService? fileSystem,
    ShareIntentService? shareIntents,
    bool? fileDrop,
  }) =>
      PlatformServices(
        clipboard: clipboard,
        watcher: watcher,
        hotkeys: hotkeys,
        tray: tray,
        window: window,
        notifications: notifications,
        autostart: autostart,
        files: files,
        isDesktop: isDesktop,
        isMac: isMac,
        connectivity: connectivity ?? this.connectivity,
        fileSystem: fileSystem ?? this.fileSystem,
        shareIntents: shareIntents ?? this.shareIntents,
        fileDrop: fileDrop ?? this.fileDrop,
      );
}
