/// A Dart device: the real [BufferClient] facade with in-memory stores.
library;

import 'dart:async';

import 'package:buffer_core/buffer_core.dart' as core;
import 'package:buffer_core/buffer_core.dart' hide Platform;

class DartDevice {
  /// A fresh device, or a "restarted app" when given the stores of a
  /// previous [DartDevice].
  DartDevice(String name, {InMemoryKvStore? kv, InMemorySecureStore? secure})
      : this._(name, kv ?? InMemoryKvStore(), secure ?? InMemorySecureStore());

  DartDevice._(this.name, this.kv, this.secure)
      : client = BufferClient(
          kv: kv,
          secure: secure,
          device: DeviceDescriptor(
              displayName: name,
              platform: core.Platform.PLATFORM_MACOS,
              clientVersion: 'it'),
          // it_server.dart configures cheap Argon2 (m=64,t=1).
          minArgon2Params: const Argon2idParams(
              memoryKib: 8, iterations: 1, parallelism: 1),
        ) {
    _sub = client.events.listen(received.add);
  }

  final String name;
  final InMemoryKvStore kv;
  final InMemorySecureStore secure;
  final BufferClient client;
  final received = <SyncEvent>[];
  late final StreamSubscription<SyncEvent> _sub;

  ClientState get state => client.state;
  String get deviceId => client.session!.auth.deviceId!;

  /// Waits until [pred] holds for the client state.
  Future<ClientState> until(bool Function(ClientState s) pred, String what,
      {Duration timeout = const Duration(seconds: 30)}) async {
    if (pred(client.state)) return client.state;
    try {
      return await client.states.firstWhere(pred).timeout(timeout);
    } on TimeoutException {
      if (pred(client.state)) return client.state;
      throw TimeoutException('$name: $what (state: session ${state.session}, '
          'keys ${state.keys}, conn ${state.connection})');
    }
  }

  Future<ClientState> online() => until(
      (s) => s.connection == ConnectionStatus.online, 'online');

  Future<ClientState> keyReady(int epoch) => until(
      (s) => s.keys.status == KeyStatus.ready && s.keys.currentEpoch == epoch,
      'key of epoch $epoch');

  /// Waits for a decrypted history item with [clipId].
  Future<HistoryItem> clip(String clipId,
      {Duration timeout = const Duration(seconds: 30)}) async {
    bool ready(ClientState s) => s.history.any(
        (h) => h.id == clipId && h.status == ClipItemStatus.ready);
    final s = await until(ready, 'clip $clipId', timeout: timeout);
    return s.history.firstWhere((h) => h.id == clipId);
  }

  Future<void> dispose() async {
    await _sub.cancel();
    await client.dispose();
  }
}
