
import '../api/channel_factory.dart';
import '../auth/auth_manager.dart';
import '../crypto/password.dart';
import '../files/download_journal.dart';
import '../files/file_io.dart';
import '../files/files_engine.dart';
import '../gen/buffer/v1/clips.pbgrpc.dart';
import '../gen/buffer/v1/events.pbgrpc.dart';
import '../gen/buffer/v1/files.pbgrpc.dart';
import '../gen/buffer/v1/keys.pbgrpc.dart';
import '../keys/key_manager.dart';
import '../namespaces/namespace_config.dart';
import '../storage/namespace_secrets.dart';
import '../sync/backoff.dart';
import '../sync/sync_engine.dart';

/// Channel + auth + keys + sync + files for one namespace.
class NamespaceSession {
  NamespaceSession({
    required this.config,
    required ChannelFactory channels,
    required NamespaceSecrets secrets,
    required PasswordHasher hasher,
    required DeviceDescriptor device,
    Argon2idParams minParams = Argon2idParams.serverFloor,
    Delay? delay,
    FileStorage fileStorage = const LocalFileStorage(),
    DownloadJournal? downloadJournal,
    UploadJournal? uploadJournal,
    UploadSourceResolver? resolveUploadSource,
    String? downloadDirectory,
  }) {
    pin = config.pinnedCertSha256 == null
        ? null
        : PinVerifier(config.pinnedCertSha256!);
    channel = channels.createResettable(config.address, pin: pin);
    auth = AuthManager(
      namespace: config.name,
      channel: channel,
      secrets: secrets,
      hasher: hasher,
      device: device,
      minParams: minParams,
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
      resetTransport: channel.reset,
    );
    files = FilesEngine(
      auth: auth,
      keys: keys,
      client: FileServiceClient(channel, interceptors: [auth.interceptor]),
      storage: fileStorage,
      journal: downloadJournal,
      uploadJournal: uploadJournal,
      resolveUploadSource: resolveUploadSource,
      delay: delay,
      connection: sync.connectionChanges,
      initialConnection: sync.connection,
      defaultDirectory: downloadDirectory,
      meter: channel.meter,
    );
    sync.files = files;
    keys.liveEpochs = () => {
          ...files.liveEpochs,
          for (final h in sync.history) h.epoch,
        };
  }

  final NamespaceConfig config;
  PinVerifier? pin;
  late final ResettableChannel channel;
  late final AuthManager auth;
  late final KeyManager keys;
  late final SyncEngine sync;
  late final FilesEngine files;

  bool get certificateChanged => pin?.mismatchSeen ?? false;

  Future<void> dispose() async {
    await files.dispose();
    await sync.dispose();
    await keys.dispose();
    await auth.dispose();
    await channel.terminate();
  }
}
