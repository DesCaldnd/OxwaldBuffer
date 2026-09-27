import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/channel_factory.dart';
import 'package:buffer_core/src/auth/auth_manager.dart';
import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:buffer_core/src/crypto/password.dart';
import 'package:buffer_core/src/keys/key_manager.dart';
import 'package:buffer_core/src/sync/sync_engine.dart';
import 'package:buffer_core/src/sync/backoff.dart';
import 'package:buffer_core/src/storage/namespace_secrets.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:grpc/grpc.dart';

import 'fake/fake_server.dart';

/// One simulated client device talking to a [FakeBufferServer].
class TestDevice {
  TestDevice(FakeBufferServer server,
      {String namespace = 'family', String name = 'Mac'})
      : this.withStore(server, InMemorySecureStore(), name, namespace: namespace);

  TestDevice.withStore(this.server, this.store, String name,
      {this.namespace = 'family'}) {
    channel = const ChannelFactory(insecure: true)
        .create(ServerAddress('127.0.0.1', server.port));
    secrets = NamespaceSecrets(store, 'ns-$name');
    auth = AuthManager(
      namespace: namespace,
      channel: channel,
      secrets: secrets,
      hasher: const DartArgon2idHasher(),
      device: DeviceDescriptor(
          displayName: name, platform: Platform.PLATFORM_MACOS, clientVersion: 't'),
    );
  }

  final FakeBufferServer server;
  final String namespace;
  final InMemorySecureStore store;
  late final ClientChannel channel;
  late final NamespaceSecrets secrets;
  late final AuthManager auth;
  late final KeyManager keys = KeyManager(
    auth: auth,
    client: KeyServiceClient(channel, interceptors: [auth.interceptor]),
    secrets: secrets,
    delay: (_) async {},
  );

  /// Delays requested by the sync engine (backoff); completes immediately
  /// unless [gate] is set.
  final delays = <Duration>[];
  Future<void>? gate;

  late final SyncEngine sync = SyncEngine(
    auth: auth,
    keys: keys,
    clips: ClipServiceClient(channel, interceptors: [auth.interceptor]),
    events: EventServiceClient(channel, interceptors: [auth.interceptor]),
    delay: (d) async {
      delays.add(d);
      if (gate != null) await gate;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    },
    backoff: Backoff(),
    chunkSize: 16,
  );

  /// Login + key acquisition like the real flow.
  Future<LoginResponse> loginAndKeys([String password = 'pw']) async {
    final r = await auth.login(password);
    await keys.onLogin(r);
    return r;
  }

  Future<void> close() async {
    await sync.stop();
    await channel.terminate();
  }
}
