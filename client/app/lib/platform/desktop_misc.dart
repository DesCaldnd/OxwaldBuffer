import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:launch_at_startup/launch_at_startup.dart';

import 'platform_interfaces.dart';
import 'windows_shell.dart';

/// System notifications (flutter_local_notifications).
class LocalNotifications implements NotificationService {
  final _p = FlutterLocalNotificationsPlugin();
  var _id = 0;
  var _ready = false;

  @override
  Future<void> init() async {
    try {
      _ready = await _p.initialize(
            settings: const InitializationSettings(
              macOS: DarwinInitializationSettings(),
              linux: LinuxInitializationSettings(defaultActionName: 'Open'),
              android: AndroidInitializationSettings('@mipmap/ic_launcher'),
              iOS: DarwinInitializationSettings(),
              windows: WindowsInitializationSettings(
                appName: 'Remote Buffer',
                appUserModelId: 'Buffer.Buffer.Desktop',
                guid: '6f7c9a52-3b1e-4c8d-9f2a-51d0b8e4a7c3',
              ),
            ),
          ) ??
          false;
    } catch (_) {
      _ready = false;
    }
  }

  @override
  Future<void> show({required String title, required String body}) async {
    if (!_ready) return;
    // Linux notification servers render a subset of HTML in the body
    // (and some in the summary); names and clip text come from other
    // devices, so markup is escaped there.
    final linux = Platform.isLinux;
    await _p.show(
      id: _id++,
      title: linux ? escapeNotificationMarkup(title) : title,
      body: linux ? escapeNotificationMarkup(body) : body,
      notificationDetails: const NotificationDetails(
        macOS: DarwinNotificationDetails(),
        android: AndroidNotificationDetails('clips', 'Clips'),
      ),
    );
  }
}

/// Escapes `&`, `<`, `>` for freedesktop notification markup.
String escapeNotificationMarkup(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// Launch at login: launch_at_startup (HKCU Run key on Windows,
/// LaunchAgent plist on macOS) and an XDG autostart entry on Linux.
///
/// Limitation (macOS): inside the App Sandbox `HOME` is the container, so
/// the LaunchAgent plist is not seen by launchd. TODO(desktop): switch to
/// `SMAppService.mainApp` (macOS 13+) via a small method channel.
class DesktopAutostart implements AutostartService {
  DesktopAutostart() {
    if (!Platform.isLinux) {
      LaunchAtStartup.instance.setup(
          appName: 'Buffer', appPath: Platform.resolvedExecutable);
    }
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    try {
      if (Platform.isLinux) return await _linux(enabled);
      enabled ? await LaunchAtStartup.instance.enable() : await LaunchAtStartup.instance.disable();
    } catch (e) {
      debugPrint('autostart failed: $e');
    }
  }

  Future<void> _linux(bool enabled) async {
    final home = Platform.environment['HOME'];
    if (home == null) return;
    final base = Platform.environment['XDG_CONFIG_HOME'] ?? '$home/.config';
    final f = File('$base/autostart/buffer.desktop');
    if (!enabled) {
      if (f.existsSync()) await f.delete();
      return;
    }
    await f.parent.create(recursive: true);
    await f.writeAsString('[Desktop Entry]\nType=Application\nName=Remote Buffer\n'
        'Exec="${Platform.resolvedExecutable}"\nX-GNOME-Autostart-enabled=true\n');
  }
}

/// File extensions of the image types a clip may carry. The MIME type
/// comes from another device's clip header, so it is never used to build a
/// path directly (`image/..\..\x.bat` would escape on Windows).
const imageExtensions = <String, String>{
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/webp': 'webp',
  'image/gif': 'gif',
};

/// Saves images into ~/Downloads (desktop).
class DownloadsFileSaver implements FileSaver {
  @override
  Future<String?> saveImage(Uint8List bytes, String mime) async {
    final ext = imageExtensions[mime.trim().toLowerCase()];
    if (ext == null) return null;
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null) return null;
    final dir = Directory('$home${Platform.pathSeparator}Downloads');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final ts = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final f = File('${dir.path}${Platform.pathSeparator}buffer-$ts.$ext');
    await f.writeAsBytes(bytes);
    await writeMarkOfTheWeb(f.path);
    return f.path;
  }
}
