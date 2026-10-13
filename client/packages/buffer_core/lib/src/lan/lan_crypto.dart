import 'dart:convert';
import 'dart:typed_data';

import '../crypto/bytes.dart';
import '../crypto/primitives.dart';
import '../gen/buffer/v1/lan.pb.dart';

/// LAN peer protocol version (spec/lan.md).
const lanProtocolVersion = 1;

/// First bytes of every discovery datagram.
final Uint8List lanBeaconMagic = Uint8List.fromList(
  ascii.encode('BUFLAN1\x00'),
);

/// Largest discovery datagram accepted / sent.
const maxBeaconBytes = 512;

final _zero32 = Uint8List(32);

Future<Uint8List> _kdf(
  List<int> ikm,
  String label,
  String ns, {
  List<int>? salt,
}) => hkdfSha256(
  ikm: ikm,
  salt: salt ?? _zero32,
  info: concatBytes([lpString(label), lpString(ns)]),
);

/// Namespace-wide LAN keys, derived from `proof_key` (only members hold
/// it) and bound to the namespace name.
class LanKeys {
  LanKeys._(this.namespace, this.beacon, this.hello);

  final String namespace;

  /// AES-256-GCM key sealing discovery beacons.
  final Uint8List beacon;

  /// HMAC key authenticating handshake hellos (membership proof).
  final Uint8List hello;

  static Future<LanKeys> derive(String namespace, List<int> proofKey) async {
    if (proofKey.length != 32) {
      throw ArgumentError.value(
        proofKey.length,
        'proofKey',
        'must be 32 bytes',
      );
    }
    return LanKeys._(
      namespace,
      await _kdf(proofKey, 'buffer/v1/lan/beacon', namespace),
      await _kdf(proofKey, 'buffer/v1/lan/hello', namespace),
    );
  }
}

/// `magic ‖ nonce(12) ‖ AES-GCM(beacon key, nonce, LanBeacon, aad = magic)`.
/// Random nonce: beacons of one device cannot be linked by non-members.
Future<Uint8List> sealBeacon(LanKeys keys, LanBeacon beacon) async {
  final nonce = randomBytes(12);
  final ct = await aesGcmSeal(
    keys.beacon,
    nonce,
    beacon.writeToBuffer(),
    aad: lanBeaconMagic,
  );
  return concatBytes([lanBeaconMagic, nonce, ct]);
}

/// The beacon inside [packet], or null when it is not a beacon of this
/// namespace (wrong magic, size, key or encoding).
Future<LanBeacon?> openBeacon(LanKeys keys, List<int> packet) async {
  final m = lanBeaconMagic.length;
  if (packet.length < m + 12 + 16 || packet.length > maxBeaconBytes) {
    return null;
  }
  for (var i = 0; i < m; i++) {
    if (packet[i] != lanBeaconMagic[i]) return null;
  }
  try {
    final pt = await aesGcmOpen(
      keys.beacon,
      packet.sublist(m, m + 12),
      packet.sublist(m + 12),
      aad: lanBeaconMagic,
    );
    final b = LanBeacon.fromBuffer(pt);
    if (b.deviceId.isEmpty || b.deviceId.length > 64) return null;
    if (b.tcpPort < 1 || b.tcpPort > 65535) return null;
    return b;
  } catch (_) {
    return null;
  }
}

/// Role of a handshake side.
enum LanRole {
  client('client'),
  server('server');

  const LanRole(this.label);
  final String label;
}

/// Canonical bytes a hello MAC covers (everything but the MAC itself). The
/// server hello also binds the client's nonce.
Uint8List helloTranscript(
  LanRole role,
  String ns,
  LanHello h, {
  List<int>? peerNonce,
}) => concatBytes([
  lpString('buffer/v1/lan/hello'),
  lpString(role.label),
  lpString(ns),
  u32(h.version),
  lpString(h.deviceId),
  lp(h.staticPublicKey),
  lp(h.ephemeralPublicKey),
  lp(h.nonce),
  if (peerNonce != null) lp(peerNonce),
]);

/// Well-formed hello: version, id and key/nonce/MAC sizes.
bool helloWellFormed(LanHello h) =>
    h.version == lanProtocolVersion &&
    h.deviceId.isNotEmpty &&
    h.deviceId.length <= 64 &&
    h.staticPublicKey.length == 32 &&
    h.ephemeralPublicKey.length == 32 &&
    h.nonce.length == 32 &&
    h.mac.length == 32;

/// A hello with a fresh nonce and its membership MAC.
Future<LanHello> makeHello({
  required LanKeys keys,
  required LanRole role,
  required String deviceId,
  required List<int> staticPublicKey,
  required List<int> ephemeralPublicKey,
  List<int>? peerNonce,
}) async {
  final h = LanHello(
    version: lanProtocolVersion,
    deviceId: deviceId,
    staticPublicKey: staticPublicKey,
    ephemeralPublicKey: ephemeralPublicKey,
    nonce: randomBytes(32),
  );
  h.mac = await hmacSha256(
    keys.hello,
    helloTranscript(role, keys.namespace, h, peerNonce: peerNonce),
  );
  return h;
}

/// Constant-time check of a hello MAC (false when malformed).
Future<bool> verifyHello(
  LanKeys keys,
  LanRole role,
  LanHello h, {
  List<int>? peerNonce,
}) async {
  if (!helloWellFormed(h)) return false;
  final want = await hmacSha256(
    keys.hello,
    helloTranscript(role, keys.namespace, h, peerNonce: peerNonce),
  );
  return constantTimeEquals(want, h.mac);
}

/// Keys of one authenticated connection.
class LanSessionKeys {
  LanSessionKeys(
    this.clientToServer,
    this.serverToClient,
    this.confirm,
    this.transcriptHash,
  );
  final Uint8List clientToServer;
  final Uint8List serverToClient;
  final Uint8List confirm;
  final Uint8List transcriptHash;
}

bool _allZero(List<int> b) => b.every((x) => x == 0);

/// Session keys from both hellos and the three X25519 results
/// `ee = X(eph_c, eph_s)`, `se = X(static_c, eph_s)`, `es = X(eph_c,
/// static_s)`: only the holders of both registered device keys (and the
/// namespace hello key) can compute them.
Future<LanSessionKeys> deriveSessionKeys({
  required LanKeys keys,
  required LanHello client,
  required LanHello server,
  required List<int> ee,
  required List<int> se,
  required List<int> es,
}) async {
  if (_allZero(ee) || _allZero(se) || _allZero(es)) {
    throw const LanHandshakeException('degenerate X25519 result');
  }
  final ns = keys.namespace;
  final th = await sha256(
    concatBytes([
      lp(helloTranscript(LanRole.client, ns, client)),
      lp(client.mac),
      lp(helloTranscript(LanRole.server, ns, server, peerNonce: client.nonce)),
      lp(server.mac),
    ]),
  );
  final base = await hkdfSha256(
    ikm: concatBytes([ee, se, es]),
    salt: keys.hello,
    info: concatBytes([lpString('buffer/v1/lan/session'), lp(th)]),
  );
  Future<Uint8List> sub(String l) =>
      hkdfSha256(ikm: base, salt: _zero32, info: lpString(l));
  return LanSessionKeys(
    await sub('c2s'),
    await sub('s2c'),
    await sub('confirm'),
    th,
  );
}

/// Key confirmation MAC of [role].
Future<Uint8List> finishMac(LanSessionKeys k, LanRole role) => hmacSha256(
  k.confirm,
  concatBytes([
    lpString('buffer/v1/lan/finish'),
    lpString(role.label),
    lp(k.transcriptHash),
  ]),
);

final _frameAad = lpString('buffer/v1/lan/frame');

/// AES-256-GCM for post-handshake frames of one direction; the nonce is a
/// counter, so frames cannot be replayed, reordered or dropped unnoticed.
class FrameCipher {
  FrameCipher(this._key);
  final Uint8List _key;
  int _counter = 0;

  Uint8List _nonce() => concatBytes([Uint8List(4), u64(_counter++)]);

  Future<Uint8List> seal(List<int> plaintext) =>
      aesGcmSeal(_key, _nonce(), plaintext, aad: _frameAad);

  Future<Uint8List> open(List<int> sealed) =>
      aesGcmOpen(_key, _nonce(), sealed, aad: _frameAad);
}

/// The peer failed the handshake (not a member, unknown/revoked device,
/// bad MAC, replay …).
class LanHandshakeException implements Exception {
  const LanHandshakeException(this.message);
  final String message;
  @override
  String toString() => 'LanHandshakeException: $message';
}
