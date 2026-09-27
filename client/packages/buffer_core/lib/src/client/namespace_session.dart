import 'package:grpc/grpc.dart';

import '../api/channel_factory.dart';
import '../auth/auth_manager.dart';
import '../crypto/password.dart';
import '../gen/buffer/v1/clips.pbgrpc.dart';
import '../gen/buffer/v1/events.pbgrpc.dart';
import '../gen/buffer/v1/keys.pbgrpc.dart';
import '../keys/key_manager.dart';
import '../namespaces/namespace_config.dart';
import '../storage/namespace_secrets.dart';
import '../sync/backoff.dart';
import '../sync/sync_engine.dart';

/// Channel + auth + keys + sync for one namespace.
class NamespaceSession {
  NamespaceSession({
    required this.config,
    required ChannelFactory channels,
    required NamespaceSecrets secrets,
    required PasswordHasher hasher,
    required DeviceDescriptor device,
    Delay? delay,
  }) {
    pin = config.pinnedCertSha256 == null
        ? null
        : PinVerifier(config.pinnedCertSha256!);
    channel = channels.create(config.address, pin: pin);
    auth = AuthManager(
      namespace: config.name,
      channel: channel,
      secrets: secrets,
      hasher: hasher,
      device: device,
    );
    keys = KeyManager(
      auth: auth,
      client: KeyServiceClient(channel, interceptors: [auth.interceptor]),
      secrets: secrets,
      delay: delay,
    );
    sync = SyncEngine(
      auth: auth,
      keys: keys,
      clips: ClipServiceClient(channel, interceptors: [auth.interceptor]),
      events: EventServiceClient(channel, interceptors: [auth.interceptor]),
      delay: delay,
      backoff: Backoff(),
    );
  }

  final NamespaceConfig config;
  PinVerifier? pin;
  late final ClientChannel channel;
  late final AuthManager auth;
  late final KeyManager keys;
  late final SyncEngine sync;

  bool get certificateChanged => pin?.mismatchSeen ?? false;

  Future<void> dispose() async {
    await sync.dispose();
    await keys.dispose();
    await auth.dispose();
    await channel.terminate();
  }
}
