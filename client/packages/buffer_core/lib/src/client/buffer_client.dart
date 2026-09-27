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
import '../gen/buffer/v1/auth.pbgrpc.dart';
import '../gen/buffer/v1/keys.pbenum.dart';
import '../keys/key_manager.dart';
import '../namespaces/namespace_config.dart';
import '../namespaces/namespace_repository.dart';
import '../storage/stores.dart';
import '../sync/sync_engine.dart';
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
    Delay? delay,
  })  : _delay = delay,
        repo = NamespaceRepository(kv: kv, secure: secure);

  final NamespaceRepository repo;
  final DeviceDescriptor device;
  final PasswordHasher hasher;
  final ChannelFactory channels;
  final Delay? _delay;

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
    _set(_state.copyWith(namespaces: list));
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
    await _session?.dispose();
    _session = null;
  }

  NamespaceSession _newSession(NamespaceConfig c) => NamespaceSession(
        config: c,
        channels: channels,
        secrets: repo.secretsFor(c.id),
        hasher: hasher,
        device: DeviceDescriptor(
            displayName: c.deviceName ?? device.displayName,
            platform: device.platform,
            clientVersion: device.clientVersion),
        delay: _delay,
      );

  Future<void> _openActive() async {
    await _closeSession();
    final c = repo.state.active;
    _set(ClientState(
        namespaces: repo.state,
        needsLogin: _state.needsLogin,
        initialized: _state.initialized));
    if (c == null) return;
    final s = _session = _newSession(c);
    _wire(s);
    await s.auth.restore();
    await s.keys.load();
    _set(_state.copyWith(session: s.auth.state, keys: s.keys.state));
    if (s.auth.state.status == SessionStatus.active) {
      s.sync.start();
      unawaited(s.keys.refreshDevices().then((_) {}, onError: (Object _) {}));
    }
  }

  void _wire(NamespaceSession s) {
    _subs
      ..add(s.auth.states.listen((st) {
        _set(_state.copyWith(session: st));
        if (st.status != SessionStatus.active) {
          unawaited(s.sync.stop());
        }
        unawaited(_refreshNeedsLogin());
      }))
      ..add(s.keys.states.listen((k) => _set(_state.copyWith(
          keys: k, epoch: s.keys.epochInfo, queued: s.sync.queued != null))))
      ..add(s.keys.deviceChanges.listen((d) =>
          _set(_state.copyWith(devices: d, epoch: s.keys.epochInfo))))
      ..add(s.sync.connectionChanges.listen((c) => _set(_state.copyWith(
          connection: c,
          certificateChanged: s.certificateChanged,
          queued: s.sync.queued != null))))
      ..add(s.sync.historyChanges.listen((h) => _set(
          _state.copyWith(history: h, queued: s.sync.queued != null))))
      ..add(s.sync.events.listen(_eventsCtl.add));
  }

  NamespaceSession _requireSession() {
    final s = _session;
    if (s == null) throw StateError('no active namespace');
    return s;
  }

  Future<void> _refreshNeedsLogin() async {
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
      if (cfg.pinnedCertSha256 != null) {
        await repo.secretsFor(cfg.id).writeCertPin(cfg.pinnedCertSha256!);
      }
    } catch (_) {
      await repo.secretsFor(cfg.id).wipe();
      await s.dispose();
      rethrow;
    }
    await s.dispose();
    final saved = await repo.add(cfg);
    await _openActive();
    await _refreshNeedsLogin();
    return saved;
  }

  // ------------------------------------------------------------ namespaces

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
  Future<void> relogin(String password, {void Function(LoginPhase)? onPhase}) async {
    final s = _requireSession();
    await s.sync.stop();
    final r = await s.auth.login(password, onPhase: onPhase);
    onPhase?.call(LoginPhase.fetchingKey);
    await s.keys.onLogin(r);
    s.sync.start();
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
    await _openActive();
    await _refreshNeedsLogin();
  }

  // ------------------------------------------------------------ actions

  Future<PushResult> push(ClipPayload p, {bool auto = false}) async {
    final r = await _requireSession().sync.push(p, auto: auto);
    _set(_state.copyWith(queued: _session?.sync.queued != null));
    return r;
  }

  Future<ClipPayload> pull([String? clipId]) =>
      _requireSession().sync.fetch(clipId);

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
    await repo.dispose();
    await _stateCtl.close();
    await _eventsCtl.close();
  }
}
