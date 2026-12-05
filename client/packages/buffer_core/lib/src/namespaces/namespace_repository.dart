import 'dart:async';
import 'dart:convert';

import '../storage/namespace_secrets.dart';
import '../storage/stores.dart';
import 'namespace_config.dart';

class DuplicateNamespaceException implements Exception {
  DuplicateNamespaceException(this.existing);
  final NamespaceConfig existing;
  @override
  String toString() => 'DuplicateNamespaceException(${existing.name})';
}

/// Snapshot of the namespace list.
class NamespaceListState {
  const NamespaceListState(this.namespaces, this.activeId);
  final List<NamespaceConfig> namespaces;
  final String? activeId;

  NamespaceConfig? get active {
    for (final n in namespaces) {
      if (n.id == activeId) return n;
    }
    return null;
  }
}

/// Persistent list of namespaces with exactly one active (README §7.3).
class NamespaceRepository {
  NamespaceRepository({
    required KvStore kv,
    required SecureStore secure,
    DateTime Function()? clock,
  })  : _kv = kv,
        _secure = secure,
        _clock = clock ?? DateTime.now;

  static const _listKey = 'buffer.namespaces';
  static const _activeKey = 'buffer.active_namespace';

  final KvStore _kv;
  final SecureStore _secure;
  final DateTime Function() _clock;
  final _changes = StreamController<NamespaceListState>.broadcast();
  List<NamespaceConfig> _items = [];
  String? _activeId;

  NamespaceListState get state => NamespaceListState(List.unmodifiable(_items), _activeId);
  Stream<NamespaceListState> get changes => _changes.stream;

  NamespaceSecrets secretsFor(String id) => NamespaceSecrets(_secure, id);

  Future<NamespaceListState> load() async {
    final raw = await _kv.read(_listKey);
    _items = raw == null
        ? []
        : [
            for (final j in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
              NamespaceConfig.fromJson(j)
          ];
    _activeId = await _kv.read(_activeKey);
    if (_items.every((n) => n.id != _activeId)) {
      _activeId = _items.isEmpty ? null : _items.first.id;
    }
    return state;
  }

  Future<void> _save() async {
    await _kv.write(_listKey, jsonEncode([for (final n in _items) n.toJson()]));
    if (_activeId == null) {
      await _kv.delete(_activeKey);
    } else {
      await _kv.write(_activeKey, _activeId!);
    }
    _changes.add(state);
  }

  NamespaceConfig? byId(String id) {
    for (final n in _items) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// Adds and activates. The same name on the same server is a duplicate.
  Future<NamespaceConfig> add(NamespaceConfig config) async {
    for (final n in _items) {
      if (n.sameTarget(config)) throw DuplicateNamespaceException(n);
    }
    final c = config.copyWith(lastUsedAt: _clock().toUtc());
    _items = [..._items, c];
    _activeId = c.id;
    await _save();
    return c;
  }

  Future<void> update(NamespaceConfig config) async {
    _items = [for (final n in _items) n.id == config.id ? config : n];
    await _save();
  }

  Future<void> setActive(String id) async {
    final n = byId(id);
    if (n == null) throw ArgumentError.value(id, 'id', 'unknown namespace');
    _activeId = id;
    _items = [
      for (final x in _items)
        x.id == id ? x.copyWith(lastUsedAt: _clock().toUtc()) : x
    ];
    await _save();
  }

  /// Replaces the list with scopes obtained from the signed-in account.
  Future<void> setAccountScopes(List<NamespaceConfig> scopes) async {
    final oldId = _activeId;
    _items = [...scopes];
    _activeId = scopes.any((scope) => scope.id == oldId)
        ? oldId
        : scopes.firstOrNull?.id;
    await _save();
  }

  /// Removes the namespace and wipes its secrets; activates the most
  /// recently used remaining one.
  Future<void> remove(String id) async {
    await secretsFor(id).wipe();
    _items = _items.where((n) => n.id != id).toList();
    if (_activeId == id) {
      final rest = [..._items]..sort((a, b) => (b.lastUsedAt ?? DateTime(0))
          .compareTo(a.lastUsedAt ?? DateTime(0)));
      _activeId = rest.isEmpty ? null : rest.first.id;
    }
    await _save();
  }

  Future<void> dispose() => _changes.close();
}
