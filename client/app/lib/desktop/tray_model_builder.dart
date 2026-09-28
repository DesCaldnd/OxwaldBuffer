import 'package:buffer_core/buffer_core.dart';

import '../l10n/gen/app_localizations.dart';
import '../platform/platform_interfaces.dart';
import '../state/settings.dart';
import '../state/status.dart';
import '../ui/util/clip_text.dart';
import '../ui/util/format.dart';

/// Max characters of the preview line in the tray menu.
const trayPreviewMax = 40;

/// Status line of the tray header (same texts as the StatusPill).
String trayStatusText(AppLocalizations l, UiStatus s, DateTime? pausedUntil) =>
    switch (s) {
      UiStatus.online => l.statusOnline,
      UiStatus.connecting => l.statusConnecting,
      UiStatus.reconnecting => l.statusReconnecting,
      UiStatus.offline => l.statusOffline,
      UiStatus.waitingKey => l.statusWaitingKey,
      UiStatus.paused =>
        l.statusPausedUntil(pausedUntil == null ? '' : clockTime(pausedUntil)),
      UiStatus.needsLogin => l.statusNeedsLogin,
      UiStatus.certChanged => l.statusCertChanged,
    };

/// Statuses shown with the "error" tray icon (dot).
bool isTrayError(UiStatus s) =>
    s == UiStatus.offline ||
    s == UiStatus.needsLogin ||
    s == UiStatus.certChanged;

String _ellipsize(String s, int max) {
  final r = s.runes.toList();
  return r.length <= max ? s : '${String.fromCharCodes(r.take(max - 1))}…';
}

/// Builds the S14 menu model from app state.
TrayModel buildTrayModel({
  required AppLocalizations l,
  required ClientState client,
  required AppSettings settings,
  required DateTime now,
  required bool mac,
  bool syncError = false,
  bool locked = false,
}) {
  final paused = settings.isPaused(now);
  final status = client.active == null
      ? null
      : computeUiStatus(client, paused: paused);
  final current = client.current;
  String hk(HotkeyAction a) => settings.hotkeys[a]?.label(mac: mac) ?? '';
  return TrayModel(
    namespaceLabel: client.active?.label ?? l.appTitle,
    statusText: status == null
        ? ''
        : trayStatusText(l, status, settings.pausedUntil),
    // App lock: no clip contents in the tray menu until unlocked.
    preview: locked
        ? l.trayLocked
        : (current == null
            ? l.trayEmpty
            : _ellipsize(clipPreview(l, current), trayPreviewMax)),
    namespaces: [
      for (final n in client.namespaces.namespaces) (n.id, n.label),
    ],
    activeNamespaceId: client.active?.id,
    autoSend: settings.autoSend,
    autoReceive: settings.autoReceive,
    paused: paused,
    error: syncError || (status != null && isTrayError(status)),
    strings: TrayStrings(
      push: l.trayPush,
      pull: l.trayPull,
      namespace: l.trayNamespace,
      autoSend: l.trayAutoSend,
      autoReceive: l.trayAutoReceive,
      pause15: l.trayPause15,
      open: l.trayOpen,
      quit: l.trayQuit,
      pushHotkey: hk(HotkeyAction.push),
      pullHotkey: hk(HotkeyAction.pull),
      openHotkey: hk(HotkeyAction.showWindow),
    ),
  );
}
