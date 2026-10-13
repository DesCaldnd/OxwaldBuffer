import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// An IPv4 address of a local interface with its prefix length.
class Ipv4Interface {
  const Ipv4Interface({
    required this.name,
    required this.address,
    required this.prefixLength,
    this.pointToPoint = false,
    this.loopback = false,
  });

  final String name;

  /// 4 bytes.
  final List<int> address;

  /// Netmask length (0–32); null = unknown (assume /24).
  final int? prefixLength;

  /// IFF_POINTOPOINT (VPN tunnels, PPP).
  final bool pointToPoint;
  final bool loopback;

  @override
  String toString() =>
      'Ipv4Interface($name ${address.join('.')}/${prefixLength ?? '?'}'
      '${pointToPoint ? ' p2p' : ''}${loopback ? ' lo' : ''})';
}

/// Number of leading one bits of a 4-byte netmask (null if not contiguous).
int? prefixFromNetmask(List<int> mask) {
  if (mask.length != 4) return null;
  final v = (mask[0] << 24) | (mask[1] << 16) | (mask[2] << 8) | mask[3];
  var n = 0;
  while (n < 32 && (v & (0x80000000 >> n)) != 0) {
    n++;
  }
  // Contiguous: every bit after the first zero is zero.
  final rest = n == 32 ? 0 : v & ((1 << (32 - n)) - 1);
  return rest == 0 ? n : null;
}

/// Directed broadcast address of [address]/[prefixLength] (e.g.
/// 172.20.10.2/28 → 172.20.10.15). Null for /31 and /32 (no broadcast).
List<int>? ipv4Broadcast(List<int> address, int prefixLength) {
  if (address.length != 4 || prefixLength < 0 || prefixLength > 30) {
    return null;
  }
  final a =
      (address[0] << 24) | (address[1] << 16) | (address[2] << 8) | address[3];
  final host = prefixLength == 0 ? 0xffffffff : (1 << (32 - prefixLength)) - 1;
  final b = (a | host) & 0xffffffff;
  return [(b >> 24) & 0xff, (b >> 16) & 0xff, (b >> 8) & 0xff, b & 0xff];
}

/// Name prefixes of tunnel / VPN / peer-to-peer interfaces: their subnet
/// is not the local network (and broadcasts there go nowhere useful).
const tunnelInterfacePrefixes = [
  'utun', // macOS / iOS VPNs
  'tun',
  'tap',
  'ppp',
  'wg', // WireGuard
  'ipsec',
  'gif',
  'stf',
  'awdl', // Apple Wireless Direct Link
  'llw',
  'zt', // ZeroTier
  'tailscale',
  'nordlynx',
  'rmnet', // Android cellular data
  'ccmni', // MediaTek cellular data
  'pdp_ip', // iOS cellular data
];

/// Whether [i] can carry beacons to the local network: not loopback,
/// not link-local (169.254/16), not a point-to-point or tunnel interface.
bool isBroadcastCandidate(Ipv4Interface i) {
  if (i.loopback || i.pointToPoint) return false;
  final a = i.address;
  if (a.length != 4) return false;
  if (a[0] == 127) return false;
  if (a[0] == 169 && a[1] == 254) return false;
  final n = i.name.toLowerCase();
  for (final p in tunnelInterfacePrefixes) {
    if (n.startsWith(p)) return false;
  }
  return true;
}

/// Directed broadcast addresses of the usable interfaces in [ifs]
/// (unknown prefix: /24), deduplicated.
List<List<int>> directedBroadcasts(Iterable<Ipv4Interface> ifs) {
  final out = <String, List<int>>{};
  for (final i in ifs) {
    if (!isBroadcastCandidate(i)) continue;
    final b = ipv4Broadcast(i.address, i.prefixLength ?? 24);
    if (b != null) out[b.join('.')] = b;
  }
  return out.values.toList();
}

/// IPv4 interfaces with netmasks: `getifaddrs()` through FFI on macOS /
/// iOS / Linux / Android; elsewhere (Windows) or when that fails,
/// `NetworkInterface.list` without prefix (callers assume /24).
Future<List<Ipv4Interface>> listIpv4Interfaces() async {
  if (Platform.isMacOS ||
      Platform.isIOS ||
      Platform.isLinux ||
      Platform.isAndroid) {
    try {
      final r = _getifaddrs();
      if (r != null) return r;
    } catch (_) {
      // Fall through.
    }
  }
  final out = <Ipv4Interface>[];
  final ifs = await NetworkInterface.list(
    includeLoopback: false,
    type: InternetAddressType.IPv4,
  );
  for (final i in ifs) {
    for (final a in i.addresses) {
      out.add(
        Ipv4Interface(name: i.name, address: a.rawAddress, prefixLength: null),
      );
    }
  }
  return out;
}

// ------------------------------------------------------------ getifaddrs

const _iffLoopback = 0x8;
const _iffPointToPoint = 0x10;
const _afInet = 2;

final class _Ifaddrs extends Struct {
  external Pointer<_Ifaddrs> next;
  external Pointer<Utf8> name;
  @Uint32()
  external int flags;
  external Pointer<Uint8> addr;
  external Pointer<Uint8> netmask;
  external Pointer<Uint8> dstaddr;
  external Pointer<Void> data;
}

typedef _GetifaddrsC = Int32 Function(Pointer<Pointer<_Ifaddrs>>);
typedef _GetifaddrsDart = int Function(Pointer<Pointer<_Ifaddrs>>);
typedef _FreeifaddrsC = Void Function(Pointer<_Ifaddrs>);
typedef _FreeifaddrsDart = void Function(Pointer<_Ifaddrs>);

DynamicLibrary _libc() {
  if (Platform.isAndroid) {
    try {
      return DynamicLibrary.open('libc.so');
    } catch (_) {
      return DynamicLibrary.process();
    }
  }
  if (Platform.isLinux) {
    try {
      return DynamicLibrary.open('libc.so.6');
    } catch (_) {
      return DynamicLibrary.process();
    }
  }
  return DynamicLibrary.process();
}

/// `sockaddr` family: BSD layout (`sa_len`, `sa_family` bytes) on Apple
/// platforms, `u16 sa_family` (little endian) on Linux / Android. The IPv4
/// address is at offset 4 of `sockaddr_in` on both.
bool get _bsdSockaddr => Platform.isMacOS || Platform.isIOS;

int _family(Pointer<Uint8> sa) => _bsdSockaddr ? sa[1] : sa[0] | (sa[1] << 8);

List<int> _ipv4(Pointer<Uint8> sa) => [sa[4], sa[5], sa[6], sa[7]];

List<Ipv4Interface>? _getifaddrs() {
  final lib = _libc();
  final get = lib.lookupFunction<_GetifaddrsC, _GetifaddrsDart>('getifaddrs');
  final free = lib.lookupFunction<_FreeifaddrsC, _FreeifaddrsDart>(
    'freeifaddrs',
  );
  final out = calloc<Pointer<_Ifaddrs>>();
  try {
    if (get(out) != 0) return null;
    final head = out.value;
    final list = <Ipv4Interface>[];
    try {
      var p = head;
      while (p != nullptr) {
        final e = p.ref;
        if (e.addr != nullptr && _family(e.addr) == _afInet) {
          int? prefix;
          if (e.netmask != nullptr) {
            prefix = prefixFromNetmask(_ipv4(e.netmask));
          }
          list.add(
            Ipv4Interface(
              name: e.name == nullptr ? '' : e.name.toDartString(),
              address: _ipv4(e.addr),
              prefixLength: prefix,
              pointToPoint: e.flags & _iffPointToPoint != 0,
              loopback: e.flags & _iffLoopback != 0,
            ),
          );
        }
        p = e.next;
      }
    } finally {
      free(head);
    }
    return list;
  } finally {
    calloc.free(out);
  }
}
