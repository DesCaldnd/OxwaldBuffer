import 'dart:async';
import 'dart:developer' as developer;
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
import '../crypto/signing.dart';
import '../crypto/signing.dart' as signing show signingPublicKey;
import '../storage/namespace_secrets.dart';
import 'client_version.dart' as cv;
import 'session.dart';

export 'client_version.dart';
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

  /// The app's version (informational; see [reportedClientVersion]).
  final String clientVersion;

  /// `client_version` sent at login: [clientVersion], raised to
  /// [cv.coreClientVersion] (1.6.0) when lower or unparseable: what this
  /// device can read (contract v1.2 content, CONTRACT.md §13.5) is a
  /// property of this core.
  String get reportedClientVersion => reportedVersionFor(clientVersion);
}

/// See [DeviceDescriptor.reportedClientVersion].
String reportedVersionFor(String appVersion) =>
    cv.reportedClientVersion(appVersion);

const protocolVersion = 1;

/// Server `contract_revision` from which contract v1.2 features may be used
/// (CONTRACT.md §12).
const contractRevisionV12 = 2;

typedef AccountAccessToken = Future<String> Function(bool forceRefresh);
typedef AccountDeviceVerifier = Future<bool> Function(
    String namespace, String deviceId, List<int> exchangeKey,
    {List<int>? signingKey});

/// Device-bound OxwaldPass identity and a verified group directory.
class BufferAccountSession {
  const BufferAccountSession({required this.identity, required this.signingSeed,
      required this.accessToken, required this.verifyDevice});

  final DeviceIdentity identity;
  final Uint8List signingSeed;
  final AccountAccessToken accessToken;
  final AccountDeviceVerifier verifyDevice;
}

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
    this.account,
    this.minParams = Argon2idParams.serverFloor,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _channel = channel {
    _plain = AuthServiceClient(channel);
    interceptor = AuthInterceptor(accessToken,
        namespace: account == null ? null : namespace);
  }

  final String namespace;
  final NamespaceSecrets secrets;
  final PasswordHasher hasher;
  final DeviceDescriptor device;
  final BufferAccountSession? account;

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

  /// Effective server limits: from Login, replaced by `Welcome.limits` /
  /// `NamespaceSettingsChanged` (contract v1.2, CONTRACT.md §12).
  ServerLimits? limits;

  /// `contract_revision` of the server (0 = pre-v1.2). See [supportsV12].
  int contractRevision = 0;

  /// Namespace options (contract v1.2): `hide_metadata`,
  /// `key_rotation_days`. Defaults on older servers.
  NamespaceOptions options = NamespaceOptions();

  Uint8List? _signingSeed;
  Uint8List? _signingPublicKey;

  /// The server stored our current signing key (sent at Login or via
  /// `RegisterSigningKey`, or seen in our own `DeviceInfo`). Content is
  /// signed only then (spec §15.4).
  bool signingKeyRegistered = false;

  final _settingsCtl = StreamController<void>.broadcast();

  SessionState get state => _state;
  Stream<SessionState> get states => _states.stream;
  DeviceIdentity? get identity => _identity;
  String? get deviceId => _identity?.deviceId;
  Uint8List? get proofKey => _proofKey;
  Future<LoginResponse>? _accountLogin;

  /// Contract v1.2 features may be used (CONTRACT.md §12).
  bool get supportsV12 => contractRevision >= contractRevisionV12;

  /// Sticky (persisted per namespace): the server has reported v1.2 at
  /// least once.
  bool v12Seen = false;

  /// The server reports a pre-v1.2 revision after having reported v1.2:
  /// possibly a malicious downgrade to strip signature trailers. Signature
  /// trailers keep being requested ([signaturesExpected]); the UI shows a
  /// warning (spec §15.4).
  bool get downgradeSuspected => v12Seen && !supportsV12;

  /// Fetch/Download request signature trailers (`include_signature`):
  /// on v1.2 servers and, sticky, after a suspicious downgrade.
  bool get signaturesExpected => supportsV12 || v12Seen;

  /// Records [rev] as the server's contract revision (persisted) and keeps
  /// [v12Seen] sticky.
  Future<void> _setContractRevision(int rev) async {
    contractRevision = rev;
    await secrets.writeContractRevision(rev);
    if (rev >= contractRevisionV12) {
      if (!v12Seen) {
        v12Seen = true;
        await secrets.writeV12Seen();
      }
    } else if (v12Seen) {
      developer.log(
          'namespace $namespace: server reports contract_revision $rev after '
          'v1.2 — possible downgrade; still requesting signatures',
          name: 'buffer_core.auth',
          level: 900);
    }
  }

  /// Ed25519 seed of this device's signing key (null before the first v1.2
  /// login / after the identity was wiped).
  Uint8List? get signingSeed => _signingSeed;

  /// Raw Ed25519 public key for [signingSeed].
  Uint8List? get signingPublicKey => _signingPublicKey;

  /// Fires after [limits], [options] or [contractRevision] changed.
  Stream<void> get settingsChanges => _settingsCtl.stream;

  /// Estimated server wall-clock time (local clock corrected by the skew
  /// from `LoginResponse.server_time` / `Heartbeat.server_time`).
  DateTime serverNow() => _clock().toUtc().add(_skew);

  /// Records a server timestamp (e.g. `Heartbeat.server_time`) for
  /// [serverNow].
  void observeServerTime(DateTime serverTime) {
    _skew = serverTime.toUtc().difference(_clock().toUtc());
  }

  void _set(SessionState s) {
    if (s == _state) return;
    _state = s;
    _states.add(s);
  }

  /// Loads identity and session from secure storage.
  Future<void> restore() async {
    final pass = account;
    _identity = pass?.identity ?? await secrets.readIdentity();
    _proofKey = pass == null ? await secrets.readProofKey() : null;
    final l = await secrets.readLimits();
    if (l != null) {
      try {
        limits = ServerLimits.fromBuffer(l);
      } on Exception {
        limits = null;
      }
    }
    contractRevision = await secrets.readContractRevision();
    v12Seen = supportsV12 || await secrets.readV12Seen();
    final o = await secrets.readOptions();
    if (o != null) {
      try {
        options = NamespaceOptions.fromBuffer(o);
      } on Exception {
        options = NamespaceOptions();
      }
    }
    if (pass != null) {
      _signingSeed = pass.signingSeed;
      _signingPublicKey = await signing.signingPublicKey(pass.signingSeed);
      _set(const SessionState(SessionStatus.active));
      return;
    }
    await _loadSigningKey();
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
    // v1.2 server: register the signing key (with a fresh proof) at every
    // login (CONTRACT.md §13.3).
    final sign = params.contractRevision >= contractRevisionV12;
    var ident = await secrets.readIdentity() ?? await _newIdentity();
    LoginResponse resp;
    try {
      resp = await _login(derived, ident, displayName, sign: sign);
    } on BufferApiException catch (e) {
      if (!e.isDeviceRevoked &&
          !e.has(ErrorReason.ERROR_REASON_DEVICE_ID_CONFLICT)) {
        rethrow;
      }
      await secrets.wipeDeviceState();
      _signingSeed = null;
      _signingPublicKey = null;
      ident = await _newIdentity();
      resp = await _login(derived, ident, displayName, sign: sign);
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
    await _setContractRevision(resp.contractRevision);
    options = resp.hasOptions() ? resp.options : NamespaceOptions();
    await secrets.writeOptions(options.writeToBuffer());
    signingKeyRegistered = sign && supportsV12;
    _settingsCtl.add(null);
    _set(const SessionState(SessionStatus.active));
    return resp;
  }

  /// Opens a scoped session with the Pass JWT. No Buffer refresh token is
  /// issued, and the scoped session cannot be opened with a password.
  Future<LoginResponse> loginAccount() => _accountLogin ??=
      _loginAccount().then((value) => value, onError: (Object error, StackTrace stack) {
        _accountLogin = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<LoginResponse> _loginAccount() async {
    final pass = account!;
    final identity = pass.identity;
    final token = await pass.accessToken(false);
    final publicKey = await signing.signingPublicKey(pass.signingSeed);
    final response = await guardGrpc(() => _plain.login(
        LoginRequest(
          namespace: namespace,
          deviceId: identity.deviceId,
          displayName: device.displayName,
          platform: device.platform,
          protocolVersion: protocolVersion,
          clientVersion: device.reportedClientVersion,
          publicKey: identity.publicKey,
          signingPublicKey: publicKey,
        ),
        options: interactiveCallOptions.mergedWith(CallOptions(metadata: {
          'authorization': 'Bearer $token',
          'x-buffer-namespace': namespace,
        }))));
    _identity = identity;
    _signingSeed = pass.signingSeed;
    _signingPublicKey = publicKey;
    if (response.hasServerTime()) {
      observeServerTime(response.serverTime.toDateTime());
    }
    await _setContractRevision(response.contractRevision);
    await applySettings(limits: response.limits, options: response.options);
    signingKeyRegistered = supportsV12;
    _set(const SessionState(SessionStatus.active));
    return response;
  }

  Future<void> setPushRegistration(String token,
      {required bool files, required bool clips}) async {
    await call(() => AuthServiceClient(_channel, interceptors: [interceptor])
        .setPushRegistration(SetPushRegistrationRequest(fcmToken: token,
            files: files, clips: clips), options: interactiveCallOptions));
  }

  Future<void> _loadSigningKey() async {
    final seed = await secrets.readSigningSeed();
    if (seed == null || seed.length != signingSeedBytes) {
      _signingSeed = null;
      _signingPublicKey = null;
      return;
    }
    _signingSeed = seed;
    _signingPublicKey = await signing.signingPublicKey(seed);
  }

  /// This device's signing seed, generated and stored on first use
  /// (spec §15.1).
  Future<Uint8List> _ensureSigningSeed() async {
    await _loadSigningKey();
    final have = _signingSeed;
    if (have != null) return have;
    final seed = generateSigningSeed();
    await secrets.writeSigningSeed(seed);
    _signingSeed = seed;
    _signingPublicKey = await signing.signingPublicKey(seed);
    return seed;
  }

  /// `(signing_public_key, signing_key_proof)` of this device for the
  /// current proof key (for `RegisterSigningKey`); generates the key if
  /// needed. Null without an identity/proof key.
  Future<(Uint8List, Uint8List)?> signingKeyMaterial() async {
    final id = _identity;
    final pk = _proofKey;
    if (id == null || pk == null) return null;
    await _ensureSigningSeed();
    final pub = _signingPublicKey!;
    final proof = await computeSigningKeyProof(
        proofKey: pk,
        namespace: namespace,
        deviceId: id.deviceId,
        signingPublicKey: pub);
    return (pub, proof);
  }

  /// Re-reads `contract_revision` via `GetNamespaceParams` (the server may
  /// have been upgraded or downgraded while this session was restored).
  /// Errors are swallowed (the stored value stays).
  Future<void> probeContractRevision() async {
    try {
      final p = await fetchParams();
      if (p.contractRevision != contractRevision) {
        await _setContractRevision(p.contractRevision);
        if (!supportsV12) signingKeyRegistered = false;
        _settingsCtl.add(null);
      }
    } on Object {
      // Keep the known value; the next Welcome retries.
    }
  }

  /// Applies limits/options from `Welcome` or `NamespaceSettingsChanged`
  /// (absent = keep the known ones, CONTRACT.md §12). Persists them.
  Future<void> applySettings(
      {ServerLimits? limits, NamespaceOptions? options}) async {
    var changed = false;
    if (limits != null && limits != this.limits) {
      this.limits = limits;
      await secrets.writeLimits(limits.writeToBuffer());
      changed = true;
    }
    if (options != null && options != this.options) {
      this.options = options;
      await secrets.writeOptions(options.writeToBuffer());
      changed = true;
    }
    if (changed && !_settingsCtl.isClosed) _settingsCtl.add(null);
  }

  Future<LoginResponse> _login(
      PasswordSecrets s, DeviceIdentity ident, String? displayName,
      {bool sign = false}) async {
    final proof = await computeDeviceProof(
        proofKey: s.proofKey,
        namespace: namespace,
        deviceId: ident.deviceId,
        publicKey: ident.publicKey);
    Uint8List? signPub;
    Uint8List? signProof;
    if (sign) {
      await _ensureSigningSeed();
      signPub = _signingPublicKey;
      signProof = await computeSigningKeyProof(
          proofKey: s.proofKey,
          namespace: namespace,
          deviceId: ident.deviceId,
          signingPublicKey: signPub!);
    }
    return guardGrpc(() => _plain.login(LoginRequest(
          namespace: namespace,
          authSecret: s.authSecret,
          deviceId: ident.deviceId,
          displayName: displayName ?? device.displayName,
          platform: device.platform,
          publicKey: ident.publicKey,
          deviceProof: proof,
          protocolVersion: protocolVersion,
          clientVersion: device.reportedClientVersion,
          signingPublicKey: signPub,
          signingKeyProof: signProof,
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
    final pass = account;
    if (pass != null) {
      await loginAccount();
      return pass.accessToken(false);
    }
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
    final pass = account;
    if (pass != null) {
      await pass.accessToken(true);
      return;
    }
    final rt = await secrets.readRefreshToken();
    if (rt == null) {
      throw SessionEndedException(_state.reason);
    }
    try {
      final r = await guardGrpc(() => _plain.refresh(
          RefreshRequest(refreshToken: rt.token),
          options: interactiveCallOptions));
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
    _forgetSigningKey();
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
          .logout(LogoutRequest(revokeDevice: revokeDevice),
              options: interactiveCallOptions);
    } catch (_) {
      // Best effort: local state is cleared regardless.
    }
    if (revokeDevice) {
      await secrets.wipe();
      _identity = null;
      _forgetSigningKey();
      _proofKey = null;
      _access = null;
      _set(const SessionState(SessionStatus.signedOut));
    } else {
      await _end(SessionEndReason.loggedOut);
    }
  }

  void _forgetSigningKey() {
    _signingSeed = null;
    _signingPublicKey = null;
    signingKeyRegistered = false;
  }

  Future<void> dispose() async {
    await _states.close();
    await _settingsCtl.close();
  }
}
