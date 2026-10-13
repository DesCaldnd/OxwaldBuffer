import 'dart:typed_data';

import '../crypto/bytes.dart';
import '../crypto/primitives.dart';
import '../lan/lan_crypto.dart';

/// GATT service of the Bluetooth carrier (spec/bt.md §4). Fixed: it is
/// not advertised (except where the platform insists, Windows), the
/// advertisement carries the rotating tag instead.
const btServiceUuid = '42554642-5401-4c45-8000-000000000001';

/// RX characteristic: the central writes (with response) link packets.
const btRxCharacteristicUuid = '42554642-5401-4c45-8000-000000000002';

/// TX characteristic: the peripheral notifies link packets.
const btTxCharacteristicUuid = '42554642-5401-4c45-8000-000000000003';

/// First 6 bytes of every advertised tag UUID ("BUFBTA").
final Uint8List btTagPrefix = Uint8List.fromList([
  0x42, 0x55, 0x46, 0x42, 0x54, 0x41, //
]);

/// Tags are bound to a time window of this length; a tag is accepted in
/// the current, previous and next window (clock skew, rotation).
const btTagWindow = Duration(minutes: 10);

/// 16 bytes of a UUID string `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`.
Uint8List uuidBytes(String uuid) => hexDecode(uuid.replaceAll('-', ''));

/// Canonical string form of 16 UUID bytes.
String uuidString(List<int> b) {
  final h = hexEncode(b);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Namespace key of the Bluetooth discovery tags, derived from the LAN
/// beacon key (itself from `proof_key`; only members hold it).
class BtKeys {
  BtKeys._(this.namespace, this.tag);

  final String namespace;
  final Uint8List tag;

  static Future<BtKeys> derive(LanKeys lan) async => BtKeys._(
    lan.namespace,
    await hkdfSha256(
      ikm: lan.beacon,
      salt: Uint8List(32),
      info: concatBytes([
        lpString('buffer/v1/bt/tag'),
        lpString(lan.namespace),
      ]),
    ),
  );
}

int _window(DateTime t) =>
    t.millisecondsSinceEpoch ~/ btTagWindow.inMilliseconds;

Future<Uint8List> _mac(
  BtKeys k,
  int window,
  List<int> salt,
  String deviceId,
) async => (await hmacSha256(
  k.tag,
  concatBytes([
    lpString('buffer/v1/bt/adv'),
    u64(window),
    lp(salt),
    lpString(deviceId),
  ]),
)).sublist(0, 6);

/// The advertised tag UUID of [deviceId]: `prefix(6) ‖ salt(4) ‖
/// HMAC(k_tag, lp("buffer/v1/bt/adv") ‖ u64(window) ‖ lp(salt) ‖
/// lp(device_id))[0:6]`. A fresh random salt per rotation: non-members see
/// unrelated random values and cannot link two tags of one device or
/// tell namespaces apart.
Future<Uint8List> makeBtTag(
  BtKeys k,
  String deviceId, {
  required DateTime now,
  List<int>? salt,
}) async {
  final s = salt ?? randomBytes(4);
  if (s.length != 4) throw ArgumentError.value(s.length, 'salt');
  return concatBytes([
    btTagPrefix,
    s,
    await _mac(k, _window(now), s, deviceId),
  ]);
}

/// [uuid] has the tag prefix (worth matching).
bool isBtTag(List<int> uuid) {
  if (uuid.length != 16) return false;
  for (var i = 0; i < btTagPrefix.length; i++) {
    if (uuid[i] != btTagPrefix[i]) return false;
  }
  return true;
}

/// The member device among [candidates] whose tag [uuid] is (current,
/// previous or next window), or null — also for tags of other namespaces
/// and devices not in the list.
Future<String?> matchBtTag(
  BtKeys k,
  List<int> uuid,
  Iterable<String> candidates, {
  required DateTime now,
}) async {
  if (!isBtTag(uuid)) return null;
  final salt = uuid.sublist(6, 10);
  final mac = uuid.sublist(10, 16);
  final w = _window(now);
  for (final d in candidates) {
    for (final x in [w, w - 1, w + 1]) {
      if (constantTimeEquals(await _mac(k, x, salt, d), mac)) return d;
    }
  }
  return null;
}
