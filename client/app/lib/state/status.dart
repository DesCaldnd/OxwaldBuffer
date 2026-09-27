import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'client_state_provider.dart';
import 'core_providers.dart';
import 'settings.dart';

/// What the StatusPill shows for the active namespace (DESIGN.md §4).
enum UiStatus {
  /// "Подключено · E2E" (success).
  online,

  /// "Подключение…" (warning, spinner).
  connecting,

  /// "Переподключение…" (warning, spinner).
  reconnecting,

  /// "Нет сети" (danger, wifi-off).
  offline,

  /// "Ожидание ключа" (warning, key-round).
  waitingKey,

  /// "Пауза до 14:30" (text2, pause).
  paused,

  /// "Требуется вход" (danger, lock).
  needsLogin,

  /// "Сертификат изменился" (danger, shield-alert).
  certChanged,
}

UiStatus computeUiStatus(ClientState s, {bool paused = false}) {
  if (s.certificateChanged) return UiStatus.certChanged;
  if (s.session.status != SessionStatus.active) return UiStatus.needsLogin;
  if (s.waitingForKey) return UiStatus.waitingKey;
  if (paused) return UiStatus.paused;
  return switch (s.connection) {
    ConnectionStatus.online => UiStatus.online,
    ConnectionStatus.idle || ConnectionStatus.connecting => UiStatus.connecting,
    ConnectionStatus.reconnecting => UiStatus.reconnecting,
    ConnectionStatus.offline => UiStatus.offline,
  };
}

/// Status of the active namespace, including the sync pause.
final uiStatusProvider = Provider<UiStatus>((ref) {
  final s = ref.watch(clientStateProvider);
  final settings = ref.watch(settingsProvider);
  return computeUiStatus(s,
      paused: settings.isPaused(ref.watch(clockProvider)()));
});

/// Session problem for S13 (null when the session is fine).
final sessionProblemProvider = Provider<SessionEndReason?>((ref) {
  final s = ref.watch(sessionStateProvider);
  final hasNs = ref.watch(activeNamespaceProvider) != null;
  if (!hasNs) return null;
  if (s.status == SessionStatus.needsPassword ||
      s.status == SessionStatus.revoked) {
    return s.reason ?? SessionEndReason.refreshInvalid;
  }
  return null;
});

/// Push/pull are possible (key present, session active).
final actionsEnabledProvider = Provider<bool>((ref) {
  final s = ref.watch(clientStateProvider);
  return s.session.status == SessionStatus.active &&
      s.keys.status == KeyStatus.ready &&
      !s.certificateChanged;
});
