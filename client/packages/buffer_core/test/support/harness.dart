import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/channel_factory.dart';
import 'package:buffer_core/src/auth/auth_manager.dart';
import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:buffer_core/src/crypto/password.dart';
import 'package:buffer_core/src/files/download_journal.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/files_engine.dart';
import 'package:buffer_core/src/keys/key_manager.dart';
import 'package:buffer_core/src/sync/sync_engine.dart';
import 'package:buffer_core/src/sync/backoff.dart';
import 'package:buffer_core/src/storage/namespace_secrets.dart';
import 'package:buffer_core/src/storage/stores.dart';

import 'fake/fake_server.dart';

/// One simulated client device talking to a [FakeBufferServer].
class TestDevice {
  TestDevice(FakeBufferServer server,
      {String namespace = 'family', String name = 'Mac', int? port})
      : this.withStore(server, InMemorySecureStore(), name,
            namespace: namespace, port: port);

  /// [port] overrides the server port (e.g. a [BlackholeProxy] in front).
  TestDevice.withStore(this.server, this.store, String name,
      {this.namespace = 'family', int? port}) {
    channel = const ChannelFactory(insecure: true)
        .createResettable(ServerAddress('127.0.0.1', port ?? server.port));
    secrets = NamespaceSecrets(store, 'ns-$name');
    auth = AuthManager(
      namespace: namespace,
      channel: channel,
      secrets: secrets,
      hasher: const DartArgon2idHasher(),
      minParams: testArgonFloor,
      device: DeviceDescriptor(
          displayName: name, platform: Platform.PLATFORM_MACOS, clientVersion: 't'),
    );
  }

  final FakeBufferServer server;
  final String namespace;
  final InMemorySecureStore store;
  late final ResettableChannel channel;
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

  /// Fake wall clock for the sync engine (null → real time).
  DateTime? fakeNow;

  /// Timer factory of the sync engine (sensitive expiry; null → real).
  TimerFactory? syncTimer;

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
    clock: () => fakeNow ?? DateTime.now(),
    resetTransport: channel.reset,
    timer: syncTimer,
  );

  /// Files engine (16-byte chunks) on an in-memory filesystem; assumes
  /// "online" until [wireFiles] connects it to the sync engine.
  MemoryFileStorage fileStorage = MemoryFileStorage();
  MemoryDownloadJournal fileJournal = MemoryDownloadJournal();
  late FilesEngine files = newFilesEngine();

  FilesEngine newFilesEngine(
          {bool wired = false,
          TransportMeter? meter,
          Duration idleTimeout = const Duration(seconds: 60),
          LocalCopyResolver? resolveLocalCopy,
          UploadJournal? uploadJournal}) =>
      FilesEngine(
        auth: auth,
        keys: keys,
        client: FileServiceClient(channel, interceptors: [auth.interceptor]),
        storage: fileStorage,
        journal: fileJournal,
        uploadJournal: uploadJournal,
        chunkSize: 16,
        delay: (_) => Future<void>.delayed(const Duration(milliseconds: 5)),
        defaultDirectory: '/dl',
        connection: wired ? sync.connectionChanges : null,
        initialConnection: wired ? sync.connection : null,
        meter: meter ?? channel.meter,
        idleTimeout: idleTimeout,
        progressInterval: Duration.zero,
        resolveLocalCopy: resolveLocalCopy,
        clock: () => fakeNow ?? DateTime.now(),
      );

  /// Routes FileAdded/FileDeleted + resync + connection state like the
  /// real session.
  void wireFiles(
      {LocalCopyResolver? resolveLocalCopy, UploadJournal? uploadJournal}) {
    files = newFilesEngine(
        wired: true,
        resolveLocalCopy: resolveLocalCopy,
        uploadJournal: uploadJournal);
    sync.files = files;
    keys.liveEpochs = () => files.liveEpochs;
  }

  /// Login + key acquisition like the real flow.
  Future<LoginResponse> loginAndKeys([String password = 'pw']) async {
    final r = await auth.login(password);
    await keys.onLogin(r);
    return r;
  }

  Future<void> close() async {
    await files.dispose();
    await sync.stop();
    await channel.terminate();
  }
}
