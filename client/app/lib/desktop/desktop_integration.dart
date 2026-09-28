import 'dart:async';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/gen/app_localizations.dart';
import '../platform/platform_services.dart';
import '../state/providers.dart';
import 'hotkey_config.dart';
import 'sync_coordinator.dart';
import 'tray_model_builder.dart';

/// Pause length of the tray item «Пауза на 15 минут».
const trayPause = Duration(minutes: 15);

/// Wires the desktop features to app state (README §8, S14/S15):
/// [SyncCoordinator] (auto-send/receive), global hotkeys, tray menu + icon,
/// close-to-tray, launch at login and the pause timer.
///
/// Created by reading [desktopIntegrationProvider] once in `main.dart`
/// (desktop only); inert when `PlatformServices.isDesktop` is false.
class DesktopIntegration {
  DesktopIntegration(this._ref, {this.autostartDelay = const Duration(seconds: 2)})
      : _services = _ref.read(platformServicesProvider);

  final Ref _ref;
  final PlatformServices _services;

  /// Launch-at-login is applied after settings settle (they load async).
  final Duration autostartDelay;

  late final SyncCoordinator coordinator;
  final _subs = <StreamSubscription<Object?>>[];
  Map<HotkeyAction, HotkeyBinding>? _hotkeys;
  bool? _toTray, _autostart;
  Timer? _autostartTimer, _pauseTimer;
  var _trayScheduled = false;
  var _started = false;
  var _disposed = false;

  AppSettings get _settings => _ref.read(settingsProvider);
  DateTime _now() => _ref.read(clockProvider)();

  AppLocalizations get l10n =>
      lookupAppLocalizations(Locale(_settings.language.name));

  /// Currently registered hotkeys (after the platform mapping).
  Map<HotkeyAction, HotkeyBinding>? get registeredHotkeys => _hotkeys;

  Future<void> start() async {
    if (_started || !_services.isDesktop) return;
    _started = true;
    coordinator = SyncCoordinator(
      client: _ref.read(bufferClientProvider),
      services: _services,
      settings: () => _settings,
      l10n: () => l10n,
      clock: _now,
      wiper: _ref.read(clipboardWiperProvider),
      locked: () => _ref.read(appLockProvider).locked,
    );
    _subs
      ..add(_services.tray.commands.listen(handleTrayCommand))
      ..add(coordinator.changes.listen((_) => scheduleTrayUpdate()));
    _ref
      ..listen(settingsProvider, (_, s) => _applySettings(s))
      ..listen(clientStateProvider, (_, _) => scheduleTrayUpdate())
      ..listen(appLockProvider.select((s) => s.locked),
          (_, _) => scheduleTrayUpdate());
    await coordinator.start();
    await _applySettings(_settings);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _autostartTimer?.cancel();
    _pauseTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    if (_started) {
      await coordinator.dispose();
      await _services.hotkeys.unregisterAll();
    }
  }

  // ------------------------------------------------------------ settings

  Future<void> _applySettings(AppSettings s) async {
    if (_disposed) return;
    final services = _services;
    final hk = platformHotkeys(s.hotkeys, mac: services.isMac);
    if (_hotkeys == null || !sameHotkeys(_hotkeys!, hk)) {
      _hotkeys = hk;
      await services.hotkeys.registerAll(hk, handleHotkey);
    }
    if (_toTray != s.minimizeToTray) {
      _toTray = s.minimizeToTray;
      await services.window.setMinimizeToTray(s.minimizeToTray);
    }
    _autostartTimer?.cancel();
    _autostartTimer = Timer(autostartDelay, () {
      final v = _settings.launchAtLogin;
      if (_disposed || _autostart == v) return;
      _autostart = v;
      unawaited(services.autostart.setEnabled(v));
    });
    _schedulePauseEnd(s);
    scheduleTrayUpdate();
  }

  /// Clears the pause when it expires so status/tray refresh.
  void _schedulePauseEnd(AppSettings s) {
    _pauseTimer?.cancel();
    final until = s.pausedUntil;
    if (until == null) return;
    final left = until.difference(_now());
    if (left <= Duration.zero) {
      unawaited(_ref.read(settingsProvider.notifier).resume());
      return;
    }
    _pauseTimer = Timer(left, () {
      if (!_disposed) unawaited(_ref.read(settingsProvider.notifier).resume());
    });
  }

  // ------------------------------------------------------------ actions

  void handleHotkey(HotkeyAction a) {
    switch (a) {
      case HotkeyAction.push:
        unawaited(_ref.read(clipActionsProvider.notifier).push());
      case HotkeyAction.pull:
        unawaited(_ref.read(clipActionsProvider.notifier).pull());
      case HotkeyAction.showWindow:
        unawaited(_services.window.show());
    }
  }

  Future<void> handleTrayCommand(TrayCommand c) async {
    final settings = _ref.read(settingsProvider.notifier);
    switch (c) {
      case TrayPush():
        await _ref.read(clipActionsProvider.notifier).push();
      case TrayPull():
        await _ref.read(clipActionsProvider.notifier).pull();
      case TraySwitchNamespace(:final id):
        await _ref.read(namespaceActionsProvider).switchTo(id);
      case TrayToggleAutoSend():
        await settings.setAutoSend(!_settings.autoSend);
      case TrayToggleAutoReceive():
        await settings.setAutoReceive(!_settings.autoReceive);
      case TrayPause():
        _settings.isPaused(_now())
            ? await settings.resume()
            : await settings.pauseFor(trayPause);
      case TrayOpen():
        await _services.window.show();
      case TrayQuit():
        await dispose();
        await _services.window.quit();
    }
  }

  // ------------------------------------------------------------ tray

  /// Coalesces tray updates into one per microtask.
  void scheduleTrayUpdate() {
    if (_trayScheduled || _disposed) return;
    _trayScheduled = true;
    scheduleMicrotask(() async {
      _trayScheduled = false;
      if (_disposed) return;
      try {
        await _services.tray.update(currentTrayModel());
      } on Object {
        // Tray unavailable (e.g. no StatusNotifier host on Linux).
      }
    });
  }

  TrayModel currentTrayModel() => buildTrayModel(
        l: l10n,
        client: _ref.read(clientStateProvider),
        settings: _settings,
        now: _now(),
        mac: _services.isMac,
        syncError: coordinator.lastError != null,
        locked: _ref.read(appLockProvider).locked,
      );
}

/// Delay before applying launch-at-login (overridden in tests).
final autostartDelayProvider =
    Provider<Duration>((ref) => const Duration(seconds: 2));

final desktopIntegrationProvider = Provider<DesktopIntegration>((ref) {
  final d = DesktopIntegration(ref,
      autostartDelay: ref.read(autostartDelayProvider));
  ref.onDispose(() => unawaited(d.dispose()));
  unawaited(d.start());
  return d;
});
