import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../storage/stores.dart';
import 'lan_discovery.dart';

/// Last known discovery endpoints (IPv4 address + UDP port) of peers that
/// completed an authenticated handshake with this device (spec/lan.md §3.1).
/// Beacons are also sent unicast to them: a VPN or a hotspot that drops
/// broadcast often still routes the local subnet.
///
/// Kept in memory and, with a [store], persisted under [storeKey]
/// (one key per namespace); bounded to [maxEntries], entries older than
/// [maxAge] are dropped.
class LanAddressBook {
  LanAddressBook({
    this.store,
    this.storeKey = 'lan.peers',
    this.maxEntries = 16,
    this.maxAge = const Duration(days: 7),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final KeyValueStore? store;
  final String storeKey;
  final int maxEntries;
  final Duration maxAge;
  final DateTime Function() _clock;

  /// device id → (endpoint, last authenticated).
  final _entries = <String, (LanEndpoint, DateTime)>{};
  bool _loaded = false;
  Timer? _save;

  /// Endpoints to beacon to (not expired), newest first.
  List<LanEndpoint> get endpoints {
    _prune();
    final list = _entries.values.toList()..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final e in list) e.$1];
  }

  /// Device ids remembered (tests, diagnostics).
  Iterable<String> get deviceIds => _entries.keys;

  void _prune() {
    final cutoff = _clock().subtract(maxAge);
    _entries.removeWhere((_, v) => v.$2.isBefore(cutoff));
  }

  /// Loads the persisted entries (once; later calls are no-ops).
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final s = store;
    if (s == null) return;
    try {
      final raw = await s.read(storeKey);
      if (raw == null) return;
      final list = jsonDecode(raw);
      if (list is! List) return;
      for (final e in list) {
        if (e is! Map) continue;
        final d = e['d'], a = e['a'], p = e['p'], t = e['t'];
        if (d is! String || a is! String || p is! int || t is! int) continue;
        final addr = InternetAddress.tryParse(a);
        if (addr == null ||
            addr.type != InternetAddressType.IPv4 ||
            p < 1 ||
            p > 65535 ||
            d.isEmpty ||
            d.length > 64) {
          continue;
        }
        final at = DateTime.fromMillisecondsSinceEpoch(t);
        final cur = _entries[d];
        if (cur == null || cur.$2.isBefore(at)) {
          _entries[d] = (LanEndpoint(addr, p), at);
        }
      }
      _prune();
      _trim();
    } catch (_) {
      // Corrupt entry: start empty.
    }
  }

  void _trim() {
    while (_entries.length > maxEntries) {
      final oldest = _entries.entries.reduce(
        (a, b) => a.value.$2.isBefore(b.value.$2) ? a : b,
      );
      _entries.remove(oldest.key);
    }
  }

  /// [deviceId] authenticated itself; its beacons came from [endpoint].
  void remember(String deviceId, LanEndpoint endpoint) {
    if (endpoint.address.type != InternetAddressType.IPv4 ||
        endpoint.port < 1 ||
        deviceId.isEmpty ||
        deviceId.length > 64) {
      return;
    }
    _entries[deviceId] = (endpoint, _clock());
    _trim();
    _scheduleSave();
  }

  void _scheduleSave() {
    if (store == null) return;
    _save?.cancel();
    _save = Timer(const Duration(seconds: 1), () => unawaited(flush()));
  }

  /// Writes the entries now.
  Future<void> flush() async {
    _save?.cancel();
    _save = null;
    final s = store;
    if (s == null) return;
    _prune();
    final list = [
      for (final e in _entries.entries)
        {
          'd': e.key,
          'a': e.value.$1.address.address,
          'p': e.value.$1.port,
          't': e.value.$2.millisecondsSinceEpoch,
        },
    ];
    try {
      await s.write(storeKey, jsonEncode(list));
    } catch (_) {
      // Best effort.
    }
  }
}
