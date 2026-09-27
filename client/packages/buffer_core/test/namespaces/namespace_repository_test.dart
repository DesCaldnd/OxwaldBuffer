import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:buffer_core/src/namespaces/namespace_config.dart';
import 'package:buffer_core/src/namespaces/namespace_repository.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:test/test.dart';

NamespaceConfig ns(String id, String name, {String host = 'h'}) =>
    NamespaceConfig(
        id: id,
        address: ServerAddress(host, 7443),
        name: name,
        label: name,
        color: defaultColorFor(name));

void main() {
  late InMemoryKvStore kv;
  late InMemorySecureStore sec;
  late NamespaceRepository repo;
  var now = DateTime.utc(2026, 1, 1);

  setUp(() async {
    kv = InMemoryKvStore();
    sec = InMemorySecureStore();
    now = DateTime.utc(2026, 1, 1);
    repo = NamespaceRepository(kv: kv, secure: sec, clock: () => now);
    await repo.load();
  });

  test('empty initially', () {
    expect(repo.state.namespaces, isEmpty);
    expect(repo.state.active, isNull);
  });

  test('add activates, persists and rejects duplicates', () async {
    final events = <NamespaceListState>[];
    repo.changes.listen(events.add);
    await repo.add(ns('1', 'family'));
    now = now.add(const Duration(minutes: 1));
    await repo.add(ns('2', 'work'));
    expect(repo.state.activeId, '2');
    expect(() => repo.add(ns('3', 'family')),
        throwsA(isA<DuplicateNamespaceException>()));
    await repo.add(ns('4', 'family', host: 'other'));
    final repo2 = NamespaceRepository(kv: kv, secure: sec);
    final st = await repo2.load();
    expect(st.namespaces.map((n) => n.id), ['1', '2', '4']);
    expect(st.active!.name, 'family');
    expect(st.namespaces.first.lastUsedAt, DateTime.utc(2026, 1, 1));
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(3));
    expect(DuplicateNamespaceException(ns('1', 'x')).toString(), contains('x'));
  });

  test('switch and update', () async {
    await repo.add(ns('1', 'family'));
    await repo.add(ns('2', 'work'));
    await repo.setActive('1');
    expect(repo.state.active!.id, '1');
    await repo.update(repo.byId('1')!.copyWith(label: 'Семья'));
    expect(repo.byId('1')!.label, 'Семья');
    expect(repo.byId('zzz'), isNull);
    expect(() => repo.setActive('zzz'), throwsArgumentError);
  });

  test('remove wipes secrets and picks most recent', () async {
    await repo.add(ns('1', 'a'));
    now = now.add(const Duration(hours: 1));
    await repo.add(ns('2', 'b'));
    now = now.add(const Duration(hours: 1));
    await repo.add(ns('3', 'c'));
    await repo.setActive('1');
    await repo.secretsFor('1').writeProofKey([1]);
    await repo.secretsFor('2').writeProofKey([2]);
    await repo.remove('1');
    expect(await repo.secretsFor('1').readProofKey(), isNull);
    expect(await repo.secretsFor('2').readProofKey(), [2]);
    expect(repo.state.activeId, '3');
    await repo.remove('2');
    expect(repo.state.activeId, '3');
    await repo.remove('3');
    expect(repo.state.activeId, isNull);
    await repo.dispose();
  });

  test('stale active id falls back to first', () async {
    await kv.write('buffer.namespaces',
        '[{"id":"x","host":"h","port":1,"name":"n","label":"L","color":"bogus"}]');
    await kv.write('buffer.active_namespace', 'gone');
    final st = await repo.load();
    expect(st.activeId, 'x');
    expect(st.active!.color, NamespaceColor.indigo);
  });

  group('config', () {
    test('initials, subtitle, json round trip', () {
      final c = ns('1', 'family').copyWith(
          label: 'Семья Ивановых',
          pinnedCertSha256: 'ab',
          deviceName: 'Mac',
          lastUsedAt: DateTime.utc(2026));
      expect(c.initials, 'СИ');
      expect(ns('1', 'work').initials, 'W');
      expect(ns('1', 'x').copyWith(label: '  ').initials, '?');
      expect(c.subtitle, 'family · h');
      expect(c.host, 'h');
      expect(c.port, 7443);
      final back = NamespaceConfig.fromJson(c.toJson());
      expect(back.pinnedCertSha256, 'ab');
      expect(back.deviceName, 'Mac');
      expect(back.lastUsedAt, DateTime.utc(2026));
      expect(back.label, 'Семья Ивановых');
    });
    test('default color is stable', () {
      expect(defaultColorFor('family'), defaultColorFor('family'));
      expect(NamespaceColor.values.length, 8);
    });
  });
}
