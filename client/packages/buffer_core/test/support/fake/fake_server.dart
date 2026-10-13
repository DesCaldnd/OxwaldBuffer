import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:grpc/grpc.dart';

import 'errors.dart';
import 'file_service.dart';
import 'services.dart';
import 'state.dart';
import 'telemetry_service.dart';

export 'errors.dart';
export 'state.dart';
export 'telemetry_service.dart' show FakeTelemetry;

/// Small Argon2 params so tests stay fast.
const testArgon = Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1);

/// Client floor for server Argon2 params that admits [testArgon]
/// (production uses [Argon2idParams.serverFloor]).
const testArgonFloor = Argon2idParams(
  memoryKib: 8,
  iterations: 1,
  parallelism: 1,
);

/// In-process Buffer server implementing the contract closely enough for
/// client unit tests (plus hooks for fault injection).
class FakeBufferServer {
  FakeBufferServer({this.accessTtl = const Duration(minutes: 15)});

  final Duration accessTtl;

  /// false → pre-v1.1 server (FileService UNIMPLEMENTED).
  bool filesEnabled = true;

  /// TelemetryService behaviour and received reports (`implemented` =
  /// false → not registered: UNIMPLEMENTED).
  final telemetry = FakeTelemetry();

  int _contractRevision = 2;

  /// `contract_revision` reported by the server: 2 = contract v1.2 (default),
  /// 0 = older server (v1.2 fields are not sent, new RPCs UNIMPLEMENTED).
  int get contractRevision => _contractRevision;
  set contractRevision(int v) {
    _contractRevision = v;
    for (final n in namespaces.values) {
      n.v12 = v >= 2;
    }
  }

  bool get v12 => _contractRevision >= 2;

  /// Server wall clock (sensitive expiry, partial-upload expiry).
  DateTime Function() now = DateTime.now;
  final namespaces = <String, FakeNamespace>{};
  final access = <String, AccessToken>{};
  final refresh = <String, RefreshTok>{};
  final calls = <String>[];

  /// Errors to throw on the next call of a method (by name, e.g. 'Login').
  final failNext = <String, List<GrpcError>>{};

  /// Malicious Fetch: requested clip id ('' = latest) → id of the clip
  /// actually served.
  final fetchSubstitute = <String, String>{};

  /// When set, ListHistory takes its snapshot and then waits for this
  /// future before responding (a listing that is stale on arrival).
  Future<void>? holdListHistory;

  /// Number of ListHistory snapshots taken.
  int listHistorySnapshots = 0;

  /// When set, Fetch takes its snapshot of the clip (info, chunks,
  /// signature) and then waits for this future before streaming it (a
  /// download that is stale on arrival).
  Future<void>? holdFetch;

  /// Number of Fetch snapshots taken.
  int fetchSnapshots = 0;

  /// Optional artificial delay before handling unary calls.
  Duration latency = Duration.zero;
  Server? _server;
  int get port => _server!.port!;
  var _counter = 0;
  final _rng = Random(1);

  /// With [tls] serves the certificate chain [tlsChain] and key [tlsKey]
  /// (file names in test/fixtures).
  Future<void> start({
    bool tls = false,
    String tlsChain = 'server.crt',
    String tlsKey = 'server.key',
  }) async {
    _server = Server.create(
      services: [
        FakeAuthService(this),
        FakeKeyService(this),
        FakeClipService(this),
        FakeEventService(this),
        if (filesEnabled) FakeFileService(this),
        if (telemetry.implemented) FakeTelemetryService(this),
      ],
    );
    ServerTlsCredentials? creds;
    if (tls) {
      final dir = _fixtures();
      creds = ServerTlsCredentials(
        certificate: File('$dir/$tlsChain').readAsBytesSync(),
        privateKey: File('$dir/$tlsKey').readAsBytesSync(),
      );
    }
    await _server!.serve(
      address: InternetAddress.loopbackIPv4,
      port: 0,
      security: creds,
    );
  }

  /// Path of the test fixture [name] (test/fixtures).
  static String fixture(String name) => '${_fixtures()}/$name';

  static String _fixtures() {
    var d = Directory.current;
    while (!File('${d.path}/test/fixtures/server.crt').existsSync()) {
      d = d.parent;
    }
    return '${d.path}/test/fixtures';
  }

  Future<void> stop() async {
    for (final n in namespaces.values) {
      for (final s in List.of(n.subscribers)) {
        await s.controller.close();
      }
      n.subscribers.clear();
    }
    final server = _server;
    if (server == null) return;
    // Drop connections forcefully before shutdown(). shutdown() awaits the
    // graceful http2 `finish()` of every connection, and even terminate()'s
    // future may never complete: when the peer socket goes away (client
    // channel terminated, BlackholeProxy destroyed its sockets) while a
    // server stream (e.g. Subscribe) is still open, package:http2 keeps that
    // stream in its open set forever. terminate() still tears the connection
    // down synchronously, so fire it without awaiting and wait until grpc has
    // dropped the connections; shutdown() then only closes the listener.
    // ignore: invalid_use_of_visible_for_testing_member
    final conns = server.handlers;
    for (final c in conns.keys.toList()) {
      unawaited(c.terminate().then((_) {}, onError: (Object _) {}));
    }
    for (var i = 0; conns.isNotEmpty && i < 200; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await server.shutdown();
  }

  Future<FakeNamespace> addNamespace(
    String name,
    String password, {
    Argon2idParams params = testArgon,
  }) async {
    final salt = Uint8List.fromList(
      List.generate(16, (_) => _rng.nextInt(256)),
    );
    final s = await derivePasswordSecrets(
      password: password,
      salt: salt,
      params: params,
      hasher: const DartArgon2idHasher(),
    );
    final verifier = await verifierFor(s.authSecret);
    final ph = PasswordHash(params: params, salt: salt, verifier: verifier);
    final ns = FakeNamespace(
      name,
      salt,
      params,
      verifier,
      hexEncode(await passwordVersion(ph.format())),
    );
    ns.v12 = v12;
    namespaces[name] = ns;
    return ns;
  }

  /// Simulates a password change in the server config. With [newSalt] the
  /// salt changes too (like the real server's config rewrite).
  Future<void> changePassword(
    String name,
    String password, {
    bool newSalt = false,
  }) async {
    final ns = namespaces[name]!;
    if (newSalt) {
      ns.salt = Uint8List.fromList(List.generate(16, (_) => _rng.nextInt(256)));
    }
    final s = await derivePasswordSecrets(
      password: password,
      salt: ns.salt,
      params: ns.params,
      hasher: const DartArgon2idHasher(),
    );
    ns.verifier = await verifierFor(s.authSecret);
    ns.pwv = 'pwv${++_counter}';
    ns.rotationRequired = true;
    for (final d in ns.devices.values) {
      d.info.needsRelogin = true;
      ns.invalidateSessionsOf(
        d.info.deviceId,
        SessionInvalidatedReason.SESSION_INVALIDATED_REASON_PASSWORD_CHANGED,
        ErrorReason.ERROR_REASON_PASSWORD_CHANGED,
      );
    }
  }

  void expireAccessTokens() {
    for (final t in access.values) {
      t.exp = DateTime.now().subtract(const Duration(seconds: 1));
    }
  }

  String newToken(String prefix) =>
      '$prefix-${++_counter}-${_rng.nextInt(1 << 30)}';

  /// Called at the start of every RPC (after it was recorded in [calls]):
  /// simulate concurrent actions of other devices.
  Future<void> Function(String method)? onCall;

  Future<void> hook(String method) async {
    calls.add(method);
    final cb = onCall;
    if (cb != null) await cb(method);
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    final q = failNext[method];
    if (q != null && q.isNotEmpty) throw q.removeAt(0);
  }

  TokenPair issueTokens(FakeNamespace ns, String deviceId, String family) {
    final at = newToken('at');
    final rt = newToken('rt');
    final exp = DateTime.now().add(accessTtl);
    access[at] = AccessToken(ns.name, deviceId, family, ns.pwv, exp);
    refresh[rt] = RefreshTok(ns.name, deviceId, family, ns.pwv);
    return TokenPair(
      accessToken: at,
      accessExpiresAt: ts(exp),
      refreshToken: rt,
      refreshExpiresAt: ts(DateTime.now().add(const Duration(days: 30))),
    );
  }

  /// Validates the bearer token (CONTRACT.md §2 interceptor).
  (FakeNamespace, FakeDevice) authorize(ServiceCall call) {
    final h = call.clientMetadata?['authorization'];
    if (h == null || !h.startsWith('Bearer ')) {
      throw apiError(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_TOKEN_MISSING,
      );
    }
    final t = access[h.substring(7)];
    if (t == null) {
      throw apiError(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_TOKEN_INVALID,
      );
    }
    final ns = namespaces[t.ns];
    if (ns == null) {
      throw apiError(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_NAMESPACE_REMOVED,
      );
    }
    if (DateTime.now().isAfter(t.exp)) {
      throw apiError(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_TOKEN_EXPIRED,
      );
    }
    final dev = ns.devices[t.deviceId]!;
    if (dev.info.revoked) {
      throw apiError(
        StatusCode.permissionDenied,
        ErrorReason.ERROR_REASON_DEVICE_REVOKED,
      );
    }
    if (ns.revokedFamilies.contains(t.family)) {
      throw apiError(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_SESSION_REVOKED,
      );
    }
    if (t.pwv != ns.pwv) {
      throw apiError(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_PASSWORD_CHANGED,
      );
    }
    return (ns, dev);
  }

  void revokeDevice(FakeNamespace ns, String deviceId, String by) {
    final d = ns.devices[deviceId]!;
    d.info.revoked = true;
    ns.revokedFamilies.addAll(d.families);
    ns.rotationRequired = true;
    ns.envelopes.removeWhere((e) => e.recipientDeviceId == deviceId);
    for (final id in [
      for (final p in ns.partials.entries)
        if (p.value.owner == deviceId) p.key,
    ]) {
      ns.reservedBytes -= ns.partials.remove(id)!.reserved;
    }
    ns.emit(
      Event(
        deviceRevoked: DeviceRevoked(
          deviceId: deviceId,
          revokedByDeviceId: by,
          rotationRequired: true,
        ),
      ),
    );
    ns.closeStreamsOf(
      deviceId,
      apiError(
        StatusCode.permissionDenied,
        ErrorReason.ERROR_REASON_DEVICE_REVOKED,
      ),
    );
  }
}
