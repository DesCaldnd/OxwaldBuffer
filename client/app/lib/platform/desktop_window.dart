import 'dart:io';
import 'dart:ui';

import 'package:window_manager/window_manager.dart';

import 'platform_interfaces.dart';

/// Window 1120×720 (min 720×520), hidden titlebar on macOS, close-to-tray.
class DesktopWindow with WindowListener implements WindowService {
  var _toTray = true;

  @override
  Future<void> init() async {
    await windowManager.ensureInitialized();
    windowManager.addListener(this);
    const opts = WindowOptions(
      size: Size(1120, 720),
      minimumSize: Size(720, 520),
      center: true,
      title: 'Remote Buffer',
      titleBarStyle: TitleBarStyle.hidden,
    );
    await windowManager.waitUntilReadyToShow(
        Platform.isMacOS ? opts : const WindowOptions(
            size: Size(1120, 720), minimumSize: Size(720, 520), center: true, title: 'Remote Buffer'),
        () async {
      await windowManager.show();
      await windowManager.focus();
    });
    await windowManager.setPreventClose(true);
  }

  @override
  void onWindowClose() async {
    if (_toTray) {
      await windowManager.hide();
    } else {
      await windowManager.destroy();
    }
  }

  @override
  Future<void> show() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> hide() => windowManager.hide();

  @override
  Future<bool> isVisible() => windowManager.isVisible();

  @override
  Future<void> setMinimizeToTray(bool enabled) async => _toTray = enabled;

  @override
  Future<void> quit() async {
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }
}
