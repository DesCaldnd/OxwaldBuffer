import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'action_result.dart';
import 'client_state_provider.dart';
import 'core_providers.dart';

/// Device / key actions (S07, S10). Errors → [ActionResult].
class DeviceActions {
  DeviceActions(this._ref);
  final Ref _ref;

  BufferClient get _c => _ref.read(bufferClientProvider);

  Future<ActionResult> _run(ActionMessage ok, Future<void> Function() f) async {
    try {
      await f();
      return ActionResult(ok);
    } on Object catch (e) {
      return failureOf(e);
    }
  }

  /// S10a «Отозвать» (confirm in UI first).
  Future<ActionResult> revoke(String deviceId) =>
      _run(ActionMessage.revoked, () => _c.revokeDevice(deviceId));

  Future<ActionResult> rename(String deviceId, String name) =>
      _run(ActionMessage.renamed, () => _c.renameDevice(deviceId, name.trim()));

  /// S10 «Сменить ключ» (confirm in UI first).
  Future<ActionResult> rotateKey() => _run(ActionMessage.rotated, _c.rotateKey);

  /// S07 «Запросить ключ снова».
  Future<ActionResult> requestKey() =>
      _run(ActionMessage.keyRequested, () => _c.requestKey());
}

final deviceActionsProvider =
    Provider<DeviceActions>((ref) => DeviceActions(ref));

/// Fingerprint of this device's X25519 key (S07), e.g. `KQ7M · 4ZTD · …`.
/// Tests override it with a constant.
final selfFingerprintProvider = FutureProvider<String?>((ref) async {
  final c = ref.watch(bufferClientProvider);
  // Recompute when the active namespace / session / devices change.
  ref.watch(clientStateProvider
      .select((s) => (s.active?.id, s.session.status, s.devices.length)));
  final self = c.state.devices.where((d) => d.isSelf).firstOrNull;
  if (self != null && self.fingerprint.isNotEmpty) return self.fingerprint;
  final pk = c.session?.auth.identity?.publicKey;
  if (pk == null) return null;
  return deviceFingerprint(pk);
});

