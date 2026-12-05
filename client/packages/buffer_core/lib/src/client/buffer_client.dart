import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import '../api/channel_factory.dart';
import '../api/errors.dart';
import '../auth/auth_manager.dart';
import '../crypto/connect_link.dart';
import '../crypto/password.dart';
import '../crypto/uuid.dart';
import '../files/buffer_files.dart';
import '../files/download_journal.dart';
import '../files/file_io.dart';
import '../files/files_engine.dart'
    show UploadSourceResolver, FilesEngine, LocalCopyResolver;
import '../files/upload_journal.dart';
import '../files/models.dart';
import '../gen/buffer/v1/auth.pbgrpc.dart';
import '../gen/buffer/v1/keys.pbenum.dart';
import '../keys/key_manager.dart';
import '../bt/ble_radio.dart';
import '../bt/bt_transport.dart';
import '../lan/lan_transport.dart';
import '../namespaces/namespace_config.dart';
import '../namespaces/namespace_repository.dart';
import '../storage/local_cache.dart';
import '../storage/stores.dart';
import '../sync/sync_engine.dart';
import '../telemetry/instrumentation.dart';
import '../telemetry/reasons.dart';
import '../telemetry/telemetry.dart';
import 'client_state.dart';
import 'namespace_session.dart';
import 'server_check.dart';

/// Single facade consumed by the UI: namespaces, the active session and
/// every user action (README §7).
class BufferClient {
  BufferClient({
    required KvStore kv,
    required SecureStore secure,
    required this.device,
    this.hasher = const DartArgon2idHasher(),
    this.channels = const ChannelFactory(),
    this.fileStorage = const LocalFileStorage(),
    this.minArgon2Params = Argon2idParams.serverFloor,
    this.resolveUploadSource,
    LocalCache? cache,
    this.cacheDebounce = const Duration(milliseconds: 300),
    this.lanOptions,
    this.bleRadio,
    this.btOptions = const BtOptions(),
    Delay? delay,
    this.telemetry,
    this.ecosystemOnly = false,
  })  : _delay = delay,
        localCache = cache ?? InMemoryLocalCache(),
        _kv = kv,
        repo = NamespaceRepository(kv: kv, secure: secure);

  final NamespaceRepository repo;
  final DeviceDescriptor device;
  final PasswordHasher hasher;
  final ChannelFactory channels;
  final bool ecosystemOnly;
  BufferAccountSession? _account;

  /// Weakest Argon2id params accepted from a server
  /// ([WeakParamsException] below it). Lowered only in tests.
  final Argon2idParams minArgon2Params;
  final Delay? _delay;
  final KvStore _kv;

  /// Filesystem used by file downloads (in-memory in tests).
  final FileStorage fileStorage;

  /// Re-opens sources of interrupted uploads after an app restart
  /// (contract v1.2 resumable uploads). Null = [FilesEngine.defaultUploadSource]
  /// (filesystem paths of [LocalFileSource]s).
  final UploadSourceResolver? resolveUploadSource;
  late final _ClientFiles _files = _ClientFiles(this);

  /// Offline cache of history, devices and the files feed (encrypted per
  /// namespace; see `SessionCache`). In memory unless the app passes a
  /// persistent one (`SqliteLocalCache`). Owned by the caller: not closed
  /// by [dispose].
  final LocalCache localCache;

  /// Delay before cache changes are written (batched).
  final Duration cacheDebounce;
  /// Path of a local plaintext copy of a downloaded file (the app's
  /// "downloaded files" map), so nearby devices can download it from this
  /// device (spec/lan.md; re-encrypted and verified before sending). Read
  /// at call time: may be set after construction.
  LocalCopyResolver? resolveLocalCopy;

  /// Local network delivery of clips and files to nearby devices (spec/lan.md);
  /// null = not supported on this platform / disabled for good. Turned
  /// on/off at runtime with [setLocalDelivery].
  final LanOptions? lanOptions;
  bool _localDelivery = true;

  /// Client telemetry (metrics, error reports) or null. Attached to the
  /// active session while it is signed in; fed with push/pull/file/
  /// connection metrics. Owned by the caller: not disposed by [dispose].
  final Telemetry? telemetry;
  NamespaceSession? _telemetrySession;
  ConnectionTelemetry? _connTelemetry;

  /// The user setting "Local network delivery" (default on).
  bool get localDeliveryEnabled => _localDelivery;

  /// Bluetooth LE radio for delivery to nearby devices without a shared
  /// network (spec/bt.md); null = not supported on this platform. Turned
  /// on/off at runtime with [setBluetoothDelivery].
  final BleRadio? bleRadio;

  /// Tunables of the Bluetooth transport (payload cap etc.).
  final BtOptions btOptions;
  bool _bluetoothDelivery = true;

  /// The user setting "Bluetooth" (default on).
  bool get bluetoothDeliveryEnabled => _bluetoothDelivery;

  /// The files feed of the active namespace (contract v1.1, README §7.5):
  /// list with per-item transfer state, upload/download/cancel/delete,
  /// quota. Stable across namespace switches (re-targets the new session).
  BufferFiles get files => _files;

  final _stateCtl = StreamController<ClientState>.broadcast();
  final _eventsCtl = StreamController<SyncEvent>.broadcast();
  ClientState _state = const ClientState();
  NamespaceSession? _session;
  final _subs = <StreamSubscription<Object?>>[];

  ClientState get state => _state;
  Stream<ClientState> get states => _stateCtl.stream;
  Stream<SyncEvent> get events => _eventsCtl.stream;
  NamespaceSession? get session => _session;

  void _set(ClientState s) {
    _state = s;
    if (!_stateCtl.isClosed) _stateCtl.add(s);
  }

  Future<void> init() async {
    final list = await repo.load();
    if (!ecosystemOnly) _set(_state.copyWith(namespaces: list));
    await _openActive();
    await _refreshNeedsLogin();
    _set(_state.copyWith(initialized: true));
  }

  // ------------------------------------------------------------ sessions

  Future<void> _closeSession() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    if (_telemetrySession != null) {
      _telemetrySession = null;
      telemetry?.detach();
    }
    _connTelemetry = null;
    await _session?.dispose();
    _session = null;
    _files._publish(null);
  }

  NamespaceSession _newSession(NamespaceConfig c, {bool cached = false}) {
    final s = NamespaceSession(
        config: c,
        channels: channels,
        secrets: repo.secretsFor(c.id),
        hasher: hasher,
        minParams: minArgon2Params,
        account: _account,
        device: DeviceDescriptor(
            displayName: c.deviceName ?? device.displayName,
            platform: device.platform,
            clientVersion: device.clientVersion),
        delay: _delay,
        fileStorage: fileStorage,
        downloadJournal: KvDownloadJournal(_kv, c.id),
        uploadJournal: KvUploadJournal(_kv, c.id),
        resolveUploadSource: resolveUploadSource,
        downloadDirectory: _files._dir,
        localCache: cached ? localCache : null,
        cacheDebounce: cacheDebounce,
        lanOptions: lanOptions,
        bleRadio: bleRadio,
        btOptions: btOptions,
        lanStore: _kv,
        resolveLocalCopy: (id) async => resolveLocalCopy?.call(id),
      );
    s.pin?.onCaMigration = () => unawaited(_migrateToCa(c.id));
    return s;
  }

  /// The pinned namespace [id] got a non-matching but CA-valid certificate
  /// for its DNS host (e.g. the server switched from a self-signed
  /// certificate to Let's Encrypt): its pin is dropped for good, so later
  /// sessions use normal CA + hostname validation and certificate renewals
  /// (new keys) keep working. Not a "certificate changed" situation.
  Future<void> _migrateToCa(String id) async {
    final cur = repo.byId(id);
    if (cur == null || cur.pinnedCertSha256 == null) return;
    await repo.update(cur.copyWith(clearPin: true));
    _set(_state.copyWith(namespaces: repo.state));
  }

  Future<void> _openActive() async {
    await _closeSession();
    if (ecosystemOnly && _account == null) {
      _set(ClientState(initialized: _state.initialized));
      return;
    }
    final c = repo.state.active;
    _set(ClientState(
        namespaces: repo.state,
        needsLogin: _state.needsLogin,
        initialized: _state.initialized));
    if (c == null) return;
    final s = _session = _newSession(c, cached: true);
    _wire(s);
    _wireTelemetry(s);
    await s.auth.restore();
    // Connect (TLS) and refresh the access token while the cache is read:
    // the event stream needs both right after. Failures are handled by the
    // sync loop / session state as before.
    if (s.auth.state.status == SessionStatus.active && !_appPaused) {
      unawaited(s.auth.accessToken().then((_) {}, onError: (Object _) {}));
    }
    await s.keys.load();
    // Cached history/devices/files first: shown at once, also offline.
    await s.cache?.restore();
    if (s.cache != null) {
      telemetry?.count('cache_restore',
          reason: s.sync.history.isNotEmpty ? 'hit' : 'miss');
    }
    s.cache?.attach();
    _files._publish(s.files.state);
    _set(_state.copyWith(
        session: s.auth.state,
        keys: s.keys.state,
        history: s.sync.history,
        devices: s.keys.devices,
        epoch: s.keys.epochInfo,
        features: _featuresOf(s)));
    if (s.auth.state.status == SessionStatus.active) {
      _startSync(s);
      unawaited(s.keys.refreshDevices().then((_) {}, onError: (Object _) {}));
    }
  }

  void _wire(NamespaceSession s) {
    int? lanEpoch;
    _subs
      ..add(s.auth.states.listen((st) {
        _set(_state.copyWith(session: st));
        if (st.status != SessionStatus.active) {
          unawaited(s.sync.stop());
        }
        _updateLan(s);
        unawaited(_refreshNeedsLogin());
      }))
      ..add(s.keys.states.listen((k) {
        _set(_state.copyWith(keys: k, epoch: s.keys.epochInfo,
            queued: s.sync.queued != null, features: _featuresOf(s)));
        if (s.auth.account == null) return;
        final epoch = s.keys.currentKey == null ? null : s.keys.currentEpoch;
        if (epoch != lanEpoch) {
          final rotated = lanEpoch != null && epoch != null;
          lanEpoch = epoch;
          _updateLan(s);
          if (rotated) unawaited(s.lan?.restart());
        }
      }))
      ..add(s.keys.deviceChanges.listen((d) => _set(_state.copyWith(
          devices: d,
          epoch: s.keys.epochInfo,
          features: _featuresOf(s)))))
      ..add(s.auth.settingsChanges
          .listen((_) => _set(_state.copyWith(features: _featuresOf(s)))))
      ..add(s.sync.connectionChanges.listen((c) => _set(_state.copyWith(
          connection: c,
          certificateChanged: s.certificateChanged,
          queued: s.sync.queued != null))))
      ..add(s.sync.historyChanges.listen((h) => _set(
          _state.copyWith(history: h, queued: s.sync.queued != null))))
      ..add(s.sync.events.listen(_eventsCtl.add))
      ..addAll([
        if (s.lan != null)
          s.lan!.changes.listen((l) => _set(_state.copyWith(lan: l))),
      ])
      ..add(s.files.states.listen(_files._publish))
      ..add(s.files.events.listen(_files._eventsCtl.add));
    _files._publish(s.files.state);
  }

  /// Telemetry: attach while signed in, connection metrics, LAN delivery.
  void _wireTelemetry(NamespaceSession s) {
    final t = telemetry;
    if (t == null) return;
    final conn = _connTelemetry = ConnectionTelemetry(t);
    _subs
      ..add(s.auth.states.listen((_) => _syncTelemetry(s)))
      ..add(s.sync.connectionChanges.listen(conn.onStatus));
    final peers = s.sync.peers;
    if (peers != null) s.sync.peers = CountingPeerClipSink(peers, t);
  }

  void _syncTelemetry(NamespaceSession s) {
    final t = telemetry;
    if (t == null || !identical(_session, s)) return;
    if (s.auth.state.status == SessionStatus.active) {
      if (!identical(_telemetrySession, s)) {
        _telemetrySession = s;
        t.attach(telemetryTransportFor(s.channel, s.auth));
      }
    } else if (identical(_telemetrySession, s)) {
      _telemetrySession = null;
      t.detach();
    }
  }

  /// Runs [op], counting [counter] ok / failure class and observing
  /// [latency] for successes ([counts] = false → not counted, e.g. queued).
  Future<T> _measured<T>(String counter, String? latency, Future<T> Function() op,
      {bool Function(T r)? counts}) async {
    final t = telemetry;
    if (t == null || !t.enabled) return op();
    final sw = Stopwatch()..start();
    try {
      final r = await op();
      if (counts == null || counts(r)) {
        t.count(counter, reason: TelemetryReason.ok);
        if (latency != null) t.observe(latency, sw.elapsed);
      }
      return r;
    } catch (e) {
      if (e is! FileTransferCancelledException) {
        t.count(counter, reason: telemetryReasonFor(e));
      }
      rethrow;
    }
  }

  static SessionFeatures _featuresOf(NamespaceSession s) => SessionFeatures(
        contractRevision: s.auth.contractRevision,
        maxPinned: s.auth.supportsV12 ? s.sync.limits.maxPinned : 0,
        richContent: s.sync.canSendRichContent,
        hideMetadata: s.sync.hidesMetadata,
        signing: s.sync.signsContent,
        uploadResume: s.files.uploadResumeSupported,
        keyRotationDays:
            s.auth.supportsV12 ? s.auth.options.keyRotationDays : 0,
        signatureDowngrade: s.auth.downgradeSuspected,
      );

  void _startSync(NamespaceSession s) {
    _syncTelemetry(s);
    _connTelemetry?.markStart();
    s.sync.start();
    if (!_networkAvailable) s.sync.setNetworkAvailable(false);
    if (_appPaused) s.sync.suspend();
    _updateLan(s);
  }

  /// Nearby delivery runs while signed in and in the foreground; the LAN
  /// transport while enabled and on a network, Bluetooth while enabled
  /// (no network needed); stopped otherwise (logout, pause, namespace
  /// switch).
  void _updateLan(NamespaceSession s) {
    final lan = s.lan;
    if (lan == null || !identical(_session, s)) return;
    final lanOn = _localDelivery && _networkAvailable;
    final btOn = _bluetoothDelivery && bleRadio != null;
    final want = (lanOn || btOn) &&
        s.auth.state.status == SessionStatus.active &&
        (s.auth.account == null || s.keys.currentKey != null) &&
        !_appPaused;
    unawaited(lan.setTransportEnabled('lan', lanOn));
    unawaited(lan.setTransportEnabled('bt', btOn));
    unawaited(lan.setActive(want));
  }

  /// "Bluetooth" setting: clips and small files also go to nearby devices
  /// over Bluetooth LE when they are not on the same network.
  void setBluetoothDelivery(bool enabled) {
    _bluetoothDelivery = enabled;
    final s = _session;
    if (s != null) _updateLan(s);
  }

  /// "Local network delivery" setting: clips also go directly to nearby
  /// devices of the namespace (and are received from them).
  void setLocalDelivery(bool enabled) {
    _localDelivery = enabled;
    final s = _session;
    if (s != null) _updateLan(s);
  }

  // ------------------------------------------------------------ lifecycle

  bool _appPaused = false;
  bool _networkAvailable = true;

  /// App moved to the background. Call on mobile only (Android/iOS kill
  /// backgrounded sockets): the event stream is closed gracefully and the
  /// connection dropped; pushes are queued until [onAppResumed]. Desktop
  /// apps keep syncing in the background and should not call this.
  void onAppPaused() {
    _appPaused = true;
    _session?.sync.suspend();
    telemetry?.onAppPaused();
    unawaited(flushCache());
    final s = _session;
    if (s != null) _updateLan(s);
  }

  /// Writes pending offline-cache changes of the active namespace now
  /// (they are otherwise batched for [cacheDebounce]).
  Future<void> flushCache() async => _session?.cache?.flush();

  /// App is in the foreground again: reconnects immediately (fresh
  /// connection, resume from the last seq, backoff reset) unless the event
  /// stream is demonstrably alive. Safe to call on every "resumed".
  void onAppResumed() {
    _appPaused = false;
    _connTelemetry?.markStart();
    _session?.sync.resume();
    telemetry?.onAppResumed();
    final s = _session;
    if (s != null) _updateLan(s);
  }

  /// Platform connectivity report: `false` shows "offline" at once, `true`
  /// after a loss reconnects immediately on a fresh connection.
  void onNetworkChanged(bool available) {
    final was = _networkAvailable;
    _networkAvailable = available;
    if (available && !was) _connTelemetry?.markStart();
    _session?.sync.setNetworkAvailable(available);
    final s = _session;
    if (s == null) return;
    _updateLan(s);
    // Back on a (possibly different) network: rebind and re-announce.
    if (available && !was) unawaited(s.lan?.restart());
  }

  NamespaceSession _requireSession() {
    final s = _session;
    if (s == null) throw StateError('no active namespace');
    return s;
  }

  Future<void> _refreshNeedsLogin() async {
    if (ecosystemOnly) return;
    final ids = <String>{};
    for (final n in repo.state.namespaces) {
      if (await repo.secretsFor(n.id).readRefreshToken() == null) ids.add(n.id);
    }
    _set(_state.copyWith(needsLogin: ids));
  }

  // ------------------------------------------------------------ add flow

  /// S02 "Далее": probes the certificate and checks the protocol.
  Future<ServerCheck> checkServer(ServerAddress address, String namespace,
      {String? pinSha256Hex, bool fromLink = true}) async {
    if (pinSha256Hex != null) {
      final pin = PinVerifier(pinSha256Hex);
      final r = await _params(address, namespace, pin);
      if (pin.caMigrated) {
        // The pin (e.g. a stale `#fp=` of a server now on Let's Encrypt)
        // did not match, but the certificate is CA-valid for this DNS
        // host: CA mode, nothing is pinned.
        return ServerCheck(
            address: address,
            namespace: namespace,
            certSha256Hex: pin.caLeafSha256Hex!,
            needsTrust: false,
            pinnedFromLink: false,
            pin: false,
            serverVersion: r.serverVersion);
      }
      return ServerCheck(
          address: address,
          namespace: namespace,
          certSha256Hex: pin.expected,
          needsTrust: false,
          pinnedFromLink: fromLink,
          serverVersion: r.serverVersion);
    }
    final CertificateProbe probe;
    try {
      probe = await channels.probe(address);
    } on SocketException catch (e) {
      throw ServerUnavailableException(e);
    } on TlsException catch (e) {
      throw ServerUnavailableException(e);
    } on TimeoutException catch (e) {
      throw ServerUnavailableException(e);
    }
    if (!probe.trustedByPlatform) {
      return ServerCheck(
          address: address,
          namespace: namespace,
          certSha256Hex: probe.sha256Hex,
          needsTrust: true,
          pinnedFromLink: false);
    }
    final r = await _params(address, namespace, null);
    return ServerCheck(
        address: address,
        namespace: namespace,
        certSha256Hex: probe.sha256Hex,
        needsTrust: false,
        pinnedFromLink: false,
        pin: false,
        serverVersion: r.serverVersion);
  }

  /// S03 "Доверять этому серверу".
  Future<ServerCheck> trustServer(ServerCheck c) => checkServer(
      c.address, c.namespace,
      pinSha256Hex: c.certSha256Hex, fromLink: false);

  /// S02 with a connect link.
  Future<ServerCheck> checkLink(ConnectLink link) => checkServer(
      link.address, link.namespace,
      pinSha256Hex: link.certSha256Hex);

  Future<GetNamespaceParamsResponse> _params(
      ServerAddress address, String ns, PinVerifier? pin) async {
    final ch = channels.create(address, pin: pin);
    try {
      final r = await AuthServiceClient(ch)
          .getNamespaceParams(GetNamespaceParamsRequest(namespace: ns));
      if (r.protocolVersion != protocolVersion) {
        throw UnsupportedProtocolException(r.protocolVersion);
      }
      AuthManager.argon2ParamsOf(r).validateServerParams(minArgon2Params);
      return r;
    } on GrpcError catch (e) {
      if (pin != null && pin.mismatchSeen) {
        throw CertificateMismatchException(pin.expected, pin.mismatchSha256Hex);
      }
      if (e.code == StatusCode.unavailable ||
          e.code == StatusCode.deadlineExceeded ||
          e.code == StatusCode.unknown) {
        throw ServerUnavailableException(e);
      }
      throw BufferApiException.fromGrpc(e);
    } finally {
      await ch.shutdown();
    }
  }

  /// S04 "Войти": logs in, obtains/creates the key, persists and activates.
  Future<NamespaceConfig> addNamespace({
    required ServerCheck check,
    required String password,
    String? label,
    NamespaceColor? color,
    String? deviceName,
    void Function(LoginPhase)? onPhase,
  }) async {
    final cfg = NamespaceConfig(
      id: uuidV7(),
      address: check.address,
      name: check.namespace,
      label: (label == null || label.trim().isEmpty) ? check.namespace : label.trim(),
      color: color ?? defaultColorFor(check.namespace),
      pinnedCertSha256: check.pinSha256Hex,
      deviceName: deviceName,
    );
    for (final n in repo.state.namespaces) {
      if (n.sameTarget(cfg)) throw DuplicateNamespaceException(n);
    }
    final s = _newSession(cfg);
    try {
      final r = await s.auth
          .login(password, displayName: deviceName, onPhase: onPhase);
      onPhase?.call(LoginPhase.fetchingKey);
      await s.keys.onLogin(r);
    } catch (_) {
      await repo.secretsFor(cfg.id).wipe();
      await s.dispose();
      rethrow;
    }
    final migrated = s.pin?.caMigrated ?? false;
    await s.dispose();
    final saved =
        await repo.add(migrated ? cfg.copyWith(clearPin: true) : cfg);
    await _openActive();
    await _refreshNeedsLogin();
    return saved;
  }

  // ------------------------------------------------------------ namespaces

  /// Applies the Pass directory's account-scoped namespace list. The legacy
  /// password path is unavailable to the ecosystem client.
  Future<void> configureAccount(BufferAccountSession? session,
      List<NamespaceConfig> scopes) async {
    if (!ecosystemOnly) throw StateError('ecosystem mode is disabled');
    await _closeSession();
    _account = session;
    if (session != null) await repo.setAccountScopes(scopes);
    await _openActive();
  }

  /// Updates the device's visible spaces, disconnecting an active space before
  /// dropping its local cache. Pass membership and keys remain usable when the
  /// device adds the space back.
  Future<void> updateAccountScopes(List<NamespaceConfig> scopes,
      {String? removeFromCache}) async {
    if (_account == null) throw StateError('no active account');
    final oldId = _session?.config.id;
    if (oldId != null && !scopes.any((scope) => scope.id == oldId)) {
      await _closeSession();
    }
    await repo.setAccountScopes(scopes);
    if (_session?.config.id != repo.state.activeId) {
      await _openActive();
    } else {
      _set(_state.copyWith(namespaces: repo.state));
    }
    if (removeFromCache != null) await localCache.wipe(removeFromCache);
  }

  Future<void> setPushRegistration(String token,
          {required bool files, required bool clips}) =>
      _requireSession().auth.setPushRegistration(token, files: files, clips: clips);

  Future<void> switchTo(String id) async {
    await repo.setActive(id);
    await _openActive();
    await _refreshNeedsLogin();
  }

  Future<void> updateNamespace(NamespaceConfig c) async {
    await repo.update(c);
    _set(_state.copyWith(namespaces: repo.state));
  }

  /// S13 / needs-login: password login for the active namespace.
  ///
  /// Throws [NamespaceParamsChangedException] when the server's password
  /// salt/params differ from the last login (password changed on the
  /// server, or a server weakening the derivation): after the user
  /// confirms, call again with [acceptParamsChange]. Throws
  /// [WeakParamsException] for params below [minArgon2Params].
  Future<void> relogin(String password,
      {void Function(LoginPhase)? onPhase,
      bool acceptParamsChange = false}) async {
    final s = _requireSession();
    await s.sync.stop();
    final r = await s.auth.login(password,
        onPhase: onPhase, acceptParamsChange: acceptParamsChange);
    onPhase?.call(LoginPhase.fetchingKey);
    await s.keys.onLogin(r);
    _startSync(s);
    await _refreshNeedsLogin();
  }

  /// S11 "Выйти" (secrets kept; password needed again).
  Future<void> logout() async {
    final s = _requireSession();
    await s.sync.stop();
    await s.auth.logout();
    await _refreshNeedsLogin();
  }

  /// S11 "Удалить неймспейс с устройства": logout(revoke) + wipe.
  Future<void> removeNamespace(String id) async {
    if (_session?.config.id == id) {
      final s = _session!;
      await s.sync.stop();
      if (s.auth.state.status == SessionStatus.active) {
        await s.auth.logout(revokeDevice: true);
      }
      await _closeSession();
    }
    await repo.remove(id);
    await localCache.wipe(id);
    await _openActive();
    await _refreshNeedsLogin();
  }

  // ------------------------------------------------------------ actions

  Future<PushResult> push(ClipPayload p, {bool auto = false}) async {
    final r = await _measured(
        'push', 'push_latency', () => _requireSession().sync.push(p, auto: auto),
        counts: (r) => r == PushResult.sent);
    _set(_state.copyWith(queued: _session?.sync.queued != null));
    return r;
  }

  /// Contract v1.2 push (rich text, sensitive TTL, opaque, signature); see
  /// `SyncEngine.pushClip`. The [PushOutcome] reports downgrades
  /// (CONTRACT.md §13.5) so the UI can tell the user.
  Future<PushOutcome> pushClip(ClipPayload p,
      {bool auto = false, Duration? sensitiveTtl}) async {
    final r = await _measured(
        'push',
        'push_latency',
        () => _requireSession()
            .sync
            .pushClip(p, auto: auto, sensitiveTtl: sensitiveTtl),
        counts: (r) => r.result == PushResult.sent);
    _set(_state.copyWith(queued: _session?.sync.queued != null));
    return r;
  }

  /// Pins/unpins a clip for everybody (contract v1.2); throws
  /// [PinningUnsupportedException] / [TooManyPinnedException].
  Future<HistoryItem?> pinClip(String id, bool pinned) =>
      _requireSession().sync.pinClip(id, pinned);

  Future<ClipPayload> pull([String? clipId]) => _measured(
      'pull', 'fetch_latency', () => _requireSession().sync.fetch(clipId));

  /// Like [pull], returning the history item the content comes from (use
  /// its sensitivity and signature: for "latest" it may not be
  /// `state.current`).
  Future<HistoryItem> pullItem([String? clipId]) => _measured(
      'pull', 'fetch_latency', () => _requireSession().sync.fetchItem(clipId));

  /// Loop protection: content written to / read from the clipboard.
  Future<void> rememberContent(Uint8List bytes) async =>
      _session?.sync.rememberContent(bytes);

  Future<void> deleteClip(String id) => _requireSession().sync.deleteClip(id);
  Future<void> makeCurrent(String id) => _requireSession().sync.makeCurrent(id);
  Future<void> retryUpload(String id) => _requireSession().sync.retryUpload(id);
  Future<void> revokeDevice(String id) => _requireSession().keys.revokeDevice(id);
  Future<void> renameDevice(String id, String name) =>
      _requireSession().keys.renameDevice(id, name);
  Future<void> rotateKey() =>
      _requireSession().keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
  Future<int> requestKey() => _requireSession().keys.requestKey();

  Future<void> dispose() async {
    await _closeSession();
    await _files._close();
    await repo.dispose();
    await _stateCtl.close();
    await _eventsCtl.close();
  }
}

/// [BufferFiles] of whichever namespace session is active.
class _ClientFiles implements BufferFiles {
  _ClientFiles(this._c);
  final BufferClient _c;
  final _statesCtl = StreamController<FilesState>.broadcast();
  final _eventsCtl = StreamController<FileEvent>.broadcast();
  FilesState _state = const FilesState();
  String? _dir;

  BufferFiles get _engine => _c._requireSession().files;

  void _publish(FilesState? s) {
    _state = s ?? FilesState(defaultDirectory: _dir);
    if (!_statesCtl.isClosed) _statesCtl.add(_state);
  }

  Future<void> _close() async {
    await _statesCtl.close();
    await _eventsCtl.close();
  }

  @override
  FilesState get state => _state;
  @override
  Stream<FilesState> get states => _statesCtl.stream;
  @override
  Stream<FileEvent> get events => _eventsCtl.stream;

  @override
  String? get defaultDirectory => _dir;
  @override
  set defaultDirectory(String? d) {
    _dir = d;
    final s = _c._session;
    if (s != null) {
      s.files.defaultDirectory = d;
    } else {
      _publish(null);
    }
  }

  @override
  Future<FileItem> upload(FileSource source) =>
      _c._measured('file_upload', null, () => _engine.upload(source));
  @override
  Future<String> download(String fileId,
          {String? directory, String? exactPath}) =>
      _c._measured('file_download', null,
          () => _engine.download(fileId, directory: directory, exactPath: exactPath));
  @override
  Future<void> cancel(String fileId) => _engine.cancel(fileId);
  @override
  void forgetDownload(String fileId) =>
      _c._session?.files.forgetDownload(fileId);
  @override
  Future<void> delete(String fileId) => _engine.delete(fileId);
  @override
  Future<FileItem> retryUpload(String fileId) => _engine.retryUpload(fileId);
  @override
  Future<void> refresh() => _engine.refresh();
  @override
  String? suggestedName(String fileId) =>
      _c._session?.files.suggestedName(fileId);
}
