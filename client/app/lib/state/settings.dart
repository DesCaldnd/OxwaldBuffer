import 'dart:convert';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:buffer_core/buffer_core.dart' show KvStore;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/platform_interfaces.dart';
import 'core_providers.dart';

enum AppLanguage { ru, en }

/// «Блокировать после ухода из приложения» (S12 «Безопасность»).
enum LockDelay {
  immediately(Duration.zero),
  oneMinute(Duration(minutes: 1)),
  fiveMinutes(Duration(minutes: 5)),
  fifteenMinutes(Duration(minutes: 15));

  const LockDelay(this.duration);
  final Duration duration;
}

/// «Время жизни секретного клипа» (contract v1.2 sensitive clips):
/// `sensitive_ttl_seconds` of clips sent as self-destructing.
enum SensitiveLifetime {
  s30(Duration(seconds: 30)),
  m1(Duration(minutes: 1)),
  m5(Duration(minutes: 5)),
  m15(Duration(minutes: 15));

  const SensitiveLifetime(this.duration);
  final Duration duration;
}

/// «Очищать буфер через»: how long a received secret clip may stay in the
/// system clipboard (capped by the clip's own expiry, CONTRACT.md §13.2).
enum ClipboardClearDelay {
  s15(Duration(seconds: 15)),
  s30(Duration(seconds: 30)),
  m1(Duration(minutes: 1)),
  m2(Duration(minutes: 2));

  const ClipboardClearDelay(this.duration);
  final Duration duration;
}

/// App-wide settings (S12). Immutable; persisted as JSON in [kvStoreProvider].
class AppSettings {
  const AppSettings({
    this.autoSend = true,
    this.autoReceive = true,
    this.preferImage = true,
    this.skipPasswordManagers = true,
    this.pausedUntil,
    this.hotkeys = defaultHotkeys,
    this.notifications = false,
    this.sound = false,
    this.launchAtLogin = true,
    this.minimizeToTray = true,
    this.themeMode = ThemeMode.system,
    this.language = AppLanguage.ru,
    this.downloadDirectory,
    this.askWhereToSave = false,
    this.notifyFiles = true,
    this.notifyClips = false,
    this.biometricLock = false,
    this.lockDelay = LockDelay.oneMinute,
    this.sendConcealedAsSensitive = true,
    this.sensitiveLifetime = SensitiveLifetime.m1,
    this.clipboardClearDelay = ClipboardClearDelay.m1,
    this.sendRichText = true,
    this.localNetworkDelivery = true,
    this.sendTelemetry = true,
    this.bluetoothDelivery = true,
  });

  static const defaultHotkeys = {
    HotkeyAction.push: HotkeyBinding(key: 'C', shift: true, meta: true),
    HotkeyAction.pull: HotkeyBinding(key: 'V', shift: true, meta: true),
    HotkeyAction.showWindow: HotkeyBinding(key: 'B', shift: true, meta: true),
  };

  final bool autoSend, autoReceive, preferImage, skipPasswordManagers;
  final DateTime? pausedUntil;
  final Map<HotkeyAction, HotkeyBinding> hotkeys;
  final bool notifications, sound, launchAtLogin, minimizeToTray;
  final ThemeMode themeMode;
  final AppLanguage language;

  /// Files (S12 «Файлы»): custom download folder (null = platform default),
  /// «Всегда спрашивать, куда сохранять», «Уведомлять о новых файлах».
  final String? downloadDirectory;
  final bool askWhereToSave, notifyFiles, notifyClips;

  /// «Блокировка биометрией» (local_auth; off by default) and how long the
  /// app may stay in the background before it locks again.
  final bool biometricLock;
  final LockDelay lockDelay;

  /// Auto-send of password-manager content when [skipPasswordManagers] is
  /// off: «Отправлять как самоуничтожающийся» (sensitive clip with
  /// [sensitiveLifetime]) instead of a normal clip.
  final bool sendConcealedAsSensitive;

  /// Lifetime of clips sent as secret (auto-send and «Отправить как
  /// секрет»).
  final SensitiveLifetime sensitiveLifetime;

  /// Received secret clips are removed from the system clipboard after
  /// this long (or earlier when the clip expires).
  final ClipboardClearDelay clipboardClearDelay;

  /// «Отправлять форматированный текст (HTML)»: rich text in the clipboard
  /// is pushed as `text/html` (plain text when too large for the text limit
  /// or on a pre-v1.2 server).
  final bool sendRichText;

  /// «Доставка по локальной сети»: clips also go directly to nearby devices
  /// of the namespace on the same Wi-Fi / LAN (and are received from them),
  /// also when the server is unreachable (spec/lan.md).
  final bool localNetworkDelivery;

  /// «Отправлять отчёты об ошибках и метрики»: crashes, errors and
  /// performance metrics go to the user's own Buffer server (never clip
  /// contents or file names). Off: nothing is collected or sent.
  final bool sendTelemetry;
  /// «Bluetooth»: clips and small files also go to nearby devices over
  /// Bluetooth LE when they share no network (spec/bt.md).
  final bool bluetoothDelivery;

  bool isPaused(DateTime now) => pausedUntil != null && now.isBefore(pausedUntil!);

  AppSettings copyWith({
    bool? autoSend,
    bool? autoReceive,
    bool? preferImage,
    bool? skipPasswordManagers,
    DateTime? pausedUntil,
    bool clearPause = false,
    Map<HotkeyAction, HotkeyBinding>? hotkeys,
    bool? notifications,
    bool? sound,
    bool? launchAtLogin,
    bool? minimizeToTray,
    ThemeMode? themeMode,
    AppLanguage? language,
    String? downloadDirectory,
    bool clearDownloadDirectory = false,
    bool? askWhereToSave,
    bool? notifyFiles,
    bool? notifyClips,
    bool? biometricLock,
    LockDelay? lockDelay,
    bool? sendConcealedAsSensitive,
    SensitiveLifetime? sensitiveLifetime,
    ClipboardClearDelay? clipboardClearDelay,
    bool? sendRichText,
    bool? localNetworkDelivery,
    bool? sendTelemetry,
    bool? bluetoothDelivery,
  }) =>
      AppSettings(
        autoSend: autoSend ?? this.autoSend,
        autoReceive: autoReceive ?? this.autoReceive,
        preferImage: preferImage ?? this.preferImage,
        skipPasswordManagers: skipPasswordManagers ?? this.skipPasswordManagers,
        pausedUntil: clearPause ? null : (pausedUntil ?? this.pausedUntil),
        hotkeys: hotkeys ?? this.hotkeys,
        notifications: notifications ?? this.notifications,
        sound: sound ?? this.sound,
        launchAtLogin: launchAtLogin ?? this.launchAtLogin,
        minimizeToTray: minimizeToTray ?? this.minimizeToTray,
        themeMode: themeMode ?? this.themeMode,
        language: language ?? this.language,
        downloadDirectory: clearDownloadDirectory
            ? null
            : (downloadDirectory ?? this.downloadDirectory),
        askWhereToSave: askWhereToSave ?? this.askWhereToSave,
        notifyFiles: notifyFiles ?? this.notifyFiles,
        notifyClips: notifyClips ?? this.notifyClips,
        biometricLock: biometricLock ?? this.biometricLock,
        lockDelay: lockDelay ?? this.lockDelay,
        sendConcealedAsSensitive:
            sendConcealedAsSensitive ?? this.sendConcealedAsSensitive,
        sensitiveLifetime: sensitiveLifetime ?? this.sensitiveLifetime,
        clipboardClearDelay: clipboardClearDelay ?? this.clipboardClearDelay,
        sendRichText: sendRichText ?? this.sendRichText,
        localNetworkDelivery: localNetworkDelivery ?? this.localNetworkDelivery,
        sendTelemetry: sendTelemetry ?? this.sendTelemetry,
        bluetoothDelivery: bluetoothDelivery ?? this.bluetoothDelivery,
      );

  Map<String, Object?> toJson() => {
        'autoSend': autoSend,
        'autoReceive': autoReceive,
        'preferImage': preferImage,
        'skipPasswordManagers': skipPasswordManagers,
        'pausedUntil': pausedUntil?.millisecondsSinceEpoch,
        'hotkeys': {for (final e in hotkeys.entries) e.key.name: e.value.toJson()},
        'notifications': notifications,
        'sound': sound,
        'launchAtLogin': launchAtLogin,
        'minimizeToTray': minimizeToTray,
        'themeMode': themeMode.name,
        'language': language.name,
        'downloadDirectory': downloadDirectory,
        'askWhereToSave': askWhereToSave,
        'notifyFiles': notifyFiles,
        'notifyClips': notifyClips,
        'biometricLock': biometricLock,
        'lockDelay': lockDelay.name,
        'sendConcealedAsSensitive': sendConcealedAsSensitive,
        'sensitiveLifetime': sensitiveLifetime.name,
        'clipboardClearDelay': clipboardClearDelay.name,
        'sendRichText': sendRichText,
        'localNetworkDelivery': localNetworkDelivery,
        'sendTelemetry': sendTelemetry,
        'bluetoothDelivery': bluetoothDelivery,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    const d = AppSettings();
    T? pick<T>(String k) => j[k] is T ? j[k] as T : null;
    final hk = pick<Map<String, dynamic>>('hotkeys');
    return AppSettings(
      autoSend: pick<bool>('autoSend') ?? d.autoSend,
      autoReceive: pick<bool>('autoReceive') ?? d.autoReceive,
      preferImage: pick<bool>('preferImage') ?? d.preferImage,
      skipPasswordManagers:
          pick<bool>('skipPasswordManagers') ?? d.skipPasswordManagers,
      pausedUntil: pick<int>('pausedUntil') == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(pick<int>('pausedUntil')!),
      hotkeys: hk == null
          ? d.hotkeys
          : {
              ...d.hotkeys,
              for (final a in HotkeyAction.values)
                if (hk[a.name] is Map<String, dynamic>)
                  a: HotkeyBinding.fromJson(hk[a.name] as Map<String, dynamic>),
            },
      notifications: pick<bool>('notifications') ?? d.notifications,
      sound: pick<bool>('sound') ?? d.sound,
      launchAtLogin: pick<bool>('launchAtLogin') ?? d.launchAtLogin,
      minimizeToTray: pick<bool>('minimizeToTray') ?? d.minimizeToTray,
      themeMode: ThemeMode.values
          .firstWhere((m) => m.name == j['themeMode'], orElse: () => d.themeMode),
      language: AppLanguage.values
          .firstWhere((l) => l.name == j['language'], orElse: () => d.language),
      downloadDirectory: pick<String>('downloadDirectory'),
      askWhereToSave: pick<bool>('askWhereToSave') ?? d.askWhereToSave,
      notifyFiles: pick<bool>('notifyFiles') ?? d.notifyFiles,
      notifyClips: pick<bool>('notifyClips') ?? d.notifyClips,
      biometricLock: pick<bool>('biometricLock') ?? d.biometricLock,
      lockDelay: LockDelay.values.firstWhere((v) => v.name == j['lockDelay'],
          orElse: () => d.lockDelay),
      sendConcealedAsSensitive: pick<bool>('sendConcealedAsSensitive') ??
          d.sendConcealedAsSensitive,
      sensitiveLifetime: SensitiveLifetime.values.firstWhere(
          (v) => v.name == j['sensitiveLifetime'],
          orElse: () => d.sensitiveLifetime),
      clipboardClearDelay: ClipboardClearDelay.values.firstWhere(
          (v) => v.name == j['clipboardClearDelay'],
          orElse: () => d.clipboardClearDelay),
      sendRichText: pick<bool>('sendRichText') ?? d.sendRichText,
      localNetworkDelivery:
          pick<bool>('localNetworkDelivery') ?? d.localNetworkDelivery,
      sendTelemetry: pick<bool>('sendTelemetry') ?? d.sendTelemetry,
      bluetoothDelivery:
          pick<bool>('bluetoothDelivery') ?? d.bluetoothDelivery,
    );
  }
}

/// Settings state + toggles. Loads asynchronously from the KV store; until
/// then defaults (or [initialSettingsProvider]) are used.
class SettingsNotifier extends Notifier<AppSettings> {
  static const storageKey = 'buffer.app_settings';

  @override
  AppSettings build() {
    _load();
    return ref.watch(initialSettingsProvider);
  }

  Future<void> _load() async {
    final s = await load(ref.read(kvStoreProvider));
    if (s != null) state = s;
  }

  /// Persisted settings, or null when absent / corrupt. `main.dart` loads
  /// them before the first frame (so the biometric lock covers cold start).
  static Future<AppSettings?> load(KvStore kv) async {
    final raw = await kv.read(storageKey);
    if (raw == null) return null;
    try {
      return AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null; // Corrupt settings: keep defaults.
    }
  }

  Future<void> update(AppSettings Function(AppSettings) f) async {
    state = f(state);
    await ref
        .read(kvStoreProvider)
        .write(storageKey, jsonEncode(state.toJson()));
  }

  Future<void> setAutoSend(bool v) => update((s) => s.copyWith(autoSend: v));
  Future<void> setAutoReceive(bool v) =>
      update((s) => s.copyWith(autoReceive: v));
  Future<void> setPreferImage(bool v) =>
      update((s) => s.copyWith(preferImage: v));
  Future<void> setSkipPasswordManagers(bool v) =>
      update((s) => s.copyWith(skipPasswordManagers: v));
  Future<void> setNotifications(bool v) =>
      update((s) => s.copyWith(notifications: v));
  Future<void> setSound(bool v) => update((s) => s.copyWith(sound: v));
  Future<void> setLaunchAtLogin(bool v) =>
      update((s) => s.copyWith(launchAtLogin: v));
  Future<void> setMinimizeToTray(bool v) =>
      update((s) => s.copyWith(minimizeToTray: v));
  Future<void> setThemeMode(ThemeMode m) =>
      update((s) => s.copyWith(themeMode: m));
  Future<void> setLanguage(AppLanguage l) =>
      update((s) => s.copyWith(language: l));
  Future<void> setDownloadDirectory(String? dir) => update((s) => dir == null
      ? s.copyWith(clearDownloadDirectory: true)
      : s.copyWith(downloadDirectory: dir));
  Future<void> setAskWhereToSave(bool v) =>
      update((s) => s.copyWith(askWhereToSave: v));
  Future<void> setNotifyFiles(bool v) =>
      update((s) => s.copyWith(notifyFiles: v));
  Future<void> setNotifyClips(bool v) =>
      update((s) => s.copyWith(notifyClips: v));
  Future<void> setBiometricLock(bool v) =>
      update((s) => s.copyWith(biometricLock: v));
  Future<void> setLockDelay(LockDelay v) =>
      update((s) => s.copyWith(lockDelay: v));
  Future<void> setSendConcealedAsSensitive(bool v) =>
      update((s) => s.copyWith(sendConcealedAsSensitive: v));
  Future<void> setSensitiveLifetime(SensitiveLifetime v) =>
      update((s) => s.copyWith(sensitiveLifetime: v));
  Future<void> setClipboardClearDelay(ClipboardClearDelay v) =>
      update((s) => s.copyWith(clipboardClearDelay: v));
  Future<void> setSendRichText(bool v) =>
      update((s) => s.copyWith(sendRichText: v));
  Future<void> setLocalNetworkDelivery(bool v) =>
      update((s) => s.copyWith(localNetworkDelivery: v));
  Future<void> setSendTelemetry(bool v) =>
      update((s) => s.copyWith(sendTelemetry: v));
  Future<void> setBluetoothDelivery(bool v) =>
      update((s) => s.copyWith(bluetoothDelivery: v));
  Future<void> setHotkey(HotkeyAction a, HotkeyBinding b) =>
      update((s) => s.copyWith(hotkeys: {...s.hotkeys, a: b}));

  /// Pause sync for [d] (5 / 15 / 60 min).
  Future<void> pauseFor(Duration d) => update(
      (s) => s.copyWith(pausedUntil: ref.read(clockProvider)().add(d)));
  Future<void> resume() => update((s) => s.copyWith(clearPause: true));
}

/// Settings before the persisted ones load (override in tests).
final initialSettingsProvider = Provider<AppSettings>((ref) => const AppSettings());

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
