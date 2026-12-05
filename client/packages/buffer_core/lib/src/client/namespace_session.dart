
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
import '../bt/ble_radio.dart';
import '../bt/bt_transport.dart';
import '../lan/lan_address_book.dart';
import '../lan/lan_peers.dart';
import '../lan/lan_transport.dart';
import '../namespaces/namespace_config.dart';
import '../storage/local_cache.dart';
import '../storage/namespace_cache.dart';
import '../storage/namespace_secrets.dart';
import '../storage/stores.dart';
import '../sync/backoff.dart';
import '../sync/sync_engine.dart';
import 'session_cache.dart';

/// Channel + auth + keys + sync + files for one namespace.
class NamespaceSession {
  NamespaceSession({
    required this.config,
    required ChannelFactory channels,
    required NamespaceSecrets secrets,
    required PasswordHasher hasher,
    required DeviceDescriptor device,
    BufferAccountSession? account,
    Argon2idParams minParams = Argon2idParams.serverFloor,
    Delay? delay,
    FileStorage fileStorage = const LocalFileStorage(),
    DownloadJournal? downloadJournal,
    UploadJournal? uploadJournal,
    UploadSourceResolver? resolveUploadSource,
    String? downloadDirectory,
    LocalCache? localCache,
    Duration cacheDebounce = const Duration(milliseconds: 300),
    LanOptions? lanOptions,
    LocalCopyResolver? resolveLocalCopy,
    BleRadio? bleRadio,
    BtOptions btOptions = const BtOptions(),
    KeyValueStore? lanStore,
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
      account: account,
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
      resolveLocalCopy: resolveLocalCopy,
    );
    sync.files = files;
    if (localCache != null) {
      cache = SessionCache(
        cache: NamespaceCache(store: localCache, secrets: secrets),
        auth: auth,
        keys: keys,
        sync: sync,
        files: files,
        debounce: cacheDebounce,
      );
    }
    if (lanOptions != null || bleRadio != null) {
      lan = LanPeers(
        auth: auth,
        keys: keys,
        sync: sync,
        files: files,
        transports: [
          if (lanOptions != null)
            LanTransport(
              options: lanOptions,
              addressBook: LanAddressBook(
                  store: lanStore, storeKey: 'lan.peers.${config.id}'),
            ),
          if (bleRadio != null) BtTransport(radio: bleRadio, options: btOptions),
        ],
      );
    }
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

  /// Offline cache of this session (null = not cached).
  SessionCache? cache;
  /// Direct delivery to nearby devices (null when not configured); started
  /// and stopped by `BufferClient`.
  LanPeers? lan;

  bool get certificateChanged => pin?.mismatchSeen ?? false;

  Future<void> dispose() async {
    await cache?.dispose();
    await lan?.dispose();
    await files.dispose();
    await sync.dispose();
    await keys.dispose();
    await auth.dispose();
    await channel.terminate();
  }
}
