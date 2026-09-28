import 'dart:async';
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import '../api/auth_interceptor.dart';
import '../api/errors.dart';
import '../crypto/bytes.dart';
import '../crypto/device_proof.dart';
import '../crypto/password.dart';
import '../crypto/primitives.dart';
import '../crypto/uuid.dart';
import '../gen/buffer/v1/auth.pbgrpc.dart';
import '../gen/buffer/v1/common.pb.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/events.pbenum.dart';
import '../storage/namespace_secrets.dart';
import 'session.dart';

export 'session.dart';

/// How this device presents itself at login.
class DeviceDescriptor {
  const DeviceDescriptor({
    required this.displayName,
    required this.platform,
    this.clientVersion = '',
  });
  final String displayName;
  final Platform platform;
  final String clientVersion;
}

const protocolVersion = 1;

/// The server returned a different password salt or Argon2id params than at
/// the last successful login of this device. Legitimate after a password
/// change on the server (the salt changes with it); otherwise a server may
/// be trying to weaken the derivation. Ask the user ("Пароль изменили на
/// сервере?") and retry with `acceptParamsChange: true`.
class NamespaceParamsChangedException implements Exception {
  NamespaceParamsChangedException(this.previous, this.current);

  /// Params pinned at the last successful login.
  final Argon2idParams previous;

  /// Params the server returned now.
  final Argon2idParams current;

  /// True when only the salt changed (params equal).
  bool get saltOnly => previous == current;

  @override
  String toString() =>
      'NamespaceParamsChangedException($previous -> $current)';
}

/// Login, token storage/refresh (singleflight) and session state for one
/// namespace (README §4, CONTRACT.md §4).
class AuthManager {
  AuthManager({
    required this.namespace,
    required ClientChannel channel,
    required this.secrets,
    required this.hasher,
    required this.device,
    this.minParams = Argon2idParams.serverFloor,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _channel = channel {
    _plain = AuthServiceClient(channel);
    interceptor = AuthInterceptor(accessToken);
  }

  final String namespace;
  final NamespaceSecrets secrets;
  final PasswordHasher hasher;
  final DeviceDescriptor device;

  /// Weakest Argon2id params accepted from the server (tests lower it).
  final Argon2idParams minParams;
  final DateTime Function() _clock;
  final ClientChannel _channel;
  late final AuthServiceClient _plain;

  /// Adds the bearer token; use for Key/Clip/Event clients.
  late final AuthInterceptor interceptor;

  final _states = StreamController<SessionState>.broadcast();
  SessionState _state = const SessionState(SessionStatus.signedOut);
  DeviceIdentity? _identity;
  Uint8List? _proofKey;
  String? _access;
  DateTime? _accessExp;
  Duration _skew = Duration.zero;
  Completer<void>? _inflight;
  ServerLimits? limits;

  SessionState get state => _state;
  Stream<SessionState> get states => _states.stream;
  DeviceIdentity? get identity => _identity;
  String? get deviceId => _identity?.deviceId;
  Uint8List? get proofKey => _proofKey;

  void _set(SessionState s) {
    if (s == _state) return;
    _state = s;
    _states.add(s);
  }

  /// Loads identity and session from secure storage.
  Future<void> restore() async {
    _identity = await secrets.readIdentity();
    _proofKey = await secrets.readProofKey();
    final l = await secrets.readLimits();
    if (l != null) {
      try {
        limits = ServerLimits.fromBuffer(l);
      } on Exception {
        limits = null;
      }
    }
    final rt = await secrets.readRefreshToken();
    if (rt != null && _identity != null && _proofKey != null) {
      _set(const SessionState(SessionStatus.active));
    } else if (_identity != null) {
      _set(const SessionState(SessionStatus.needsPassword));
    } else {
      _set(const SessionState(SessionStatus.signedOut));
    }
  }

  /// `GetNamespaceParams` with protocol and parameter validation: throws
  /// [UnsupportedProtocolException], [UnsupportedParamsException] /
  /// [WeakParamsException] (below [minParams]).
  Future<GetNamespaceParamsResponse> fetchParams() async {
    final p = await guardGrpc(() => _plain
        .getNamespaceParams(GetNamespaceParamsRequest(namespace: namespace)));
    if (p.protocolVersion != protocolVersion) {
      throw UnsupportedProtocolException(p.protocolVersion);
    }
    argon2ParamsOf(p).validateServerParams(minParams);
    return p;
  }

  static Argon2idParams argon2ParamsOf(GetNamespaceParamsResponse p) =>
      Argon2idParams(
          memoryKib: p.argon2.memoryKib,
          iterations: p.argon2.iterations,
          parallelism: p.argon2.parallelism);

  static Argon2idParams _paramsOf(StoredLoginParams s) => Argon2idParams(
      memoryKib: s.memoryKib,
      iterations: s.iterations,
      parallelism: s.parallelism);

  Future<DeviceIdentity> _newIdentity() async {
    final priv = randomBytes(32);
    final id = DeviceIdentity(
        deviceId: uuidV7(now: _clock()),
        privateKey: priv,
        publicKey: await x25519PublicKey(priv));
    await secrets.writeIdentity(id);
    return id;
  }

  /// Full password login (README §7.3). Returns the server response; the
  /// caller (KeyManager) continues with key acquisition.
  ///
  /// The salt and params of the first successful login are pinned; if the
  /// server later returns different ones, throws
  /// [NamespaceParamsChangedException] (before the password is used) unless
  /// [acceptParamsChange] is set.
  Future<LoginResponse> login(
    String password, {
    String? displayName,
    void Function(LoginPhase)? onPhase,
    bool acceptParamsChange = false,
  }) async {
    onPhase?.call(LoginPhase.derivingKey);
    final params = await fetchParams();
    final argon = argon2ParamsOf(params);
    final pinned = await secrets.readLoginParams();
    if (pinned != null &&
        !acceptParamsChange &&
        (_paramsOf(pinned) != argon ||
            !constantTimeEquals(pinned.salt, params.salt))) {
      throw NamespaceParamsChangedException(_paramsOf(pinned), argon);
    }
    final derived = await derivePasswordSecrets(
      password: password,
      salt: params.salt,
      params: argon,
      hasher: hasher,
    );
    onPhase?.call(LoginPhase.loggingIn);
    var ident = await secrets.readIdentity() ?? await _newIdentity();
    LoginResponse resp;
    try {
      resp = await _login(derived, ident, displayName);
    } on BufferApiException catch (e) {
      if (!e.isDeviceRevoked &&
          !e.has(ErrorReason.ERROR_REASON_DEVICE_ID_CONFLICT)) {
        rethrow;
      }
      await secrets.wipeDeviceState();
      ident = await _newIdentity();
      resp = await _login(derived, ident, displayName);
    }
    _identity = ident;
    _proofKey = derived.proofKey;
    await secrets.writeProofKey(derived.proofKey);
    await secrets.writeLoginParams(StoredLoginParams(
        salt: Uint8List.fromList(params.salt),
        memoryKib: argon.memoryKib,
        iterations: argon.iterations,
        parallelism: argon.parallelism));
    if (resp.hasServerTime()) {
      _skew = resp.serverTime.toDateTime().difference(_clock().toUtc());
    }
    await _storeTokens(resp.tokens);
    limits = resp.limits;
    await secrets.writeLimits(resp.limits.writeToBuffer());
    _set(const SessionState(SessionStatus.active));
    return resp;
  }

  Future<LoginResponse> _login(
      PasswordSecrets s, DeviceIdentity ident, String? displayName) async {
    final proof = await computeDeviceProof(
        proofKey: s.proofKey,
        namespace: namespace,
        deviceId: ident.deviceId,
        publicKey: ident.publicKey);
    return guardGrpc(() => _plain.login(LoginRequest(
          namespace: namespace,
          authSecret: s.authSecret,
          deviceId: ident.deviceId,
          displayName: displayName ?? device.displayName,
          platform: device.platform,
          publicKey: ident.publicKey,
          deviceProof: proof,
          protocolVersion: protocolVersion,
          clientVersion: device.clientVersion,
        )));
  }

  Future<void> _storeTokens(TokenPair t) async {
    _access = t.accessToken;
    _accessExp = t.accessExpiresAt.toDateTime().subtract(_skew);
    await secrets.writeRefreshToken(StoredRefreshToken(t.refreshToken,
        t.hasRefreshExpiresAt() ? t.refreshExpiresAt.toDateTime() : null));
  }

  /// A valid access token; refreshes when missing or within 30 s of expiry.
  Future<String> accessToken() async {
    final exp = _accessExp;
    if (_access != null &&
        exp != null &&
        _clock().toUtc().add(const Duration(seconds: 30)).isBefore(exp)) {
      return _access!;
    }
    await refresh();
    return _access!;
  }

  /// Testing hook: forget the cached access token expiry.
  void debugExpireAccessToken() => _accessExp = DateTime.utc(2000);

  /// Rotates the token pair; concurrent callers share one request.
  Future<void> refresh() {
    final f = _inflight;
    if (f != null) return f.future;
    final c = _inflight = Completer<void>();
    _doRefresh().then(c.complete, onError: c.completeError).whenComplete(() {
      _inflight = null;
    });
    return c.future;
  }

  Future<void> _doRefresh() async {
    final rt = await secrets.readRefreshToken();
    if (rt == null) {
      throw SessionEndedException(_state.reason);
    }
    try {
      final r = await guardGrpc(
          () => _plain.refresh(RefreshRequest(refreshToken: rt.token)));
      await _storeTokens(r.tokens);
    } on BufferApiException catch (e) {
      if (e.requiresPassword || e.isDeviceRevoked) {
        await _handleFatal(e);
        throw SessionEndedException(_state.reason);
      }
      rethrow;
    }
  }

  /// Runs an authenticated RPC with one refresh-and-retry on token errors and
  /// session bookkeeping for fatal errors.
  Future<T> call<T>(Future<T> Function() rpc) async {
    try {
      return await guardGrpc(rpc);
    } on BufferApiException catch (e) {
      if (!e.isTokenRetryable) {
        await _handleFatal(e);
        rethrow;
      }
    }
    _access = null;
    await refresh();
    try {
      return await guardGrpc(rpc);
    } on BufferApiException catch (e) {
      await _handleFatal(e);
      rethrow;
    }
  }

  /// Applies session consequences of an API error (no-op for others).
  Future<void> handleError(BufferApiException e) => _handleFatal(e);

  Future<void> _handleFatal(BufferApiException e) async {
    if (e.isDeviceRevoked) {
      await markRevoked();
    } else if (e.requiresPassword) {
      await _end(_reasonFor(e.reason));
    }
  }

  /// This device was revoked: wipe keys, require a fresh identity.
  Future<void> markRevoked() async {
    await secrets.wipeDeviceState();
    _identity = null;
    _access = null;
    _set(const SessionState(
        SessionStatus.revoked, SessionEndReason.deviceRevoked));
  }

  static SessionEndReason _reasonFor(ErrorReason? r) => switch (r) {
        ErrorReason.ERROR_REASON_PASSWORD_CHANGED =>
          SessionEndReason.passwordChanged,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_REUSED =>
          SessionEndReason.refreshReused,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_INVALID =>
          SessionEndReason.refreshInvalid,
        ErrorReason.ERROR_REASON_NAMESPACE_REMOVED =>
          SessionEndReason.namespaceRemoved,
        _ => SessionEndReason.sessionRevoked,
      };

  Future<void> _end(SessionEndReason reason) async {
    _access = null;
    _accessExp = null;
    await secrets.deleteRefreshToken();
    _set(SessionState(SessionStatus.needsPassword, reason));
  }

  /// `SessionInvalidated` event for this device.
  Future<void> handleSessionInvalidated(SessionInvalidatedReason r) => _end(
        switch (r) {
          SessionInvalidatedReason.SESSION_INVALIDATED_REASON_PASSWORD_CHANGED =>
            SessionEndReason.passwordChanged,
          SessionInvalidatedReason
                .SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED =>
            SessionEndReason.refreshReused,
          SessionInvalidatedReason.SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED =>
            SessionEndReason.namespaceRemoved,
          SessionInvalidatedReason.SESSION_INVALIDATED_REASON_LOGGED_OUT =>
            SessionEndReason.loggedOut,
          SessionInvalidatedReason.SESSION_INVALIDATED_REASON_SUPERSEDED =>
            SessionEndReason.superseded,
          _ => SessionEndReason.sessionRevoked,
        },
      );

  /// Logout. With [revokeDevice] the device is revoked server-side and all
  /// local secrets of the namespace are wiped.
  Future<void> logout({bool revokeDevice = false}) async {
    try {
      await AuthServiceClient(_channel, interceptors: [interceptor])
          .logout(LogoutRequest(revokeDevice: revokeDevice));
    } catch (_) {
      // Best effort: local state is cleared regardless.
    }
    if (revokeDevice) {
      await secrets.wipe();
      _identity = null;
      _proofKey = null;
      _access = null;
      _set(const SessionState(SessionStatus.signedOut));
    } else {
      await _end(SessionEndReason.loggedOut);
    }
  }

  Future<void> dispose() => _states.close();
}
