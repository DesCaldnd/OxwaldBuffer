import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';

const fixturePin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

BufferClient newClient({InMemoryKvStore? kv, InMemorySecureStore? sec, String name = 'Mac'}) =>
    BufferClient(
      kv: kv ?? InMemoryKvStore(),
      secure: sec ?? InMemorySecureStore(),
      device: DeviceDescriptor(displayName: name, platform: Platform.PLATFORM_MACOS),
      minArgon2Params: testArgonFloor,
      delay: (_) async {},
    );

void main() {
  late FakeBufferServer server;
  late ServerAddress addr;
  final clients = <BufferClient>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.addNamespace('work', 'pw2');
    await server.start(tls: true);
    addr = ServerAddress('127.0.0.1', server.port);
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    await server.stop();
  });

  Future<BufferClient> added(String ns, String pw, {String name = 'Mac', BufferClient? into}) async {
    final c = into ?? newClient(name: name);
    if (into == null) {
      clients.add(c);
      await c.init();
    }
    final check = await c.checkServer(addr, ns, pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: pw, label: ns);
    return c;
  }

  test('init with nothing → no namespaces', () async {
    final c = newClient();
    clients.add(c);
    await c.init();
    expect(c.state.initialized, isTrue);
    expect(c.state.hasNamespaces, isFalse);
  });

  test('removing an account space switches active scope and wipes its cache',
      () async {
    final kv = InMemoryKvStore();
    final secure = InMemorySecureStore();
    final cache = InMemoryLocalCache();
    final client = BufferClient(kv: kv, secure: secure, cache: cache,
        ecosystemOnly: true,
        device: const DeviceDescriptor(displayName: 'Test',
            platform: Platform.PLATFORM_WINDOWS));
    clients.add(client);
    client.onAppPaused();
    client.onNetworkChanged(false);
    await client.init();
    final personal = NamespaceConfig(id: 'user:personal-user', address: addr,
        name: 'personal-user', label: 'Personal', color: NamespaceColor.indigo);
    final team = NamespaceConfig(id: 'user:team-project', address: addr,
        name: 'team-project', label: 'Project', color: NamespaceColor.teal);
    final private = randomBytes(32);
    final account = BufferAccountSession(
        identity: DeviceIdentity(deviceId: 'device-id', privateKey: private,
            publicKey: await x25519PublicKey(private)),
        signingSeed: generateSigningSeed(),
        accessToken: (_) async => 'test-token',
        verifyDevice: (_, _, _, {signingKey}) async => false);
    await client.configureAccount(account, [personal, team]);
    await client.switchTo(team.id);
    await cache.write(team.id, CacheTable.clips,
        put: {'sample': randomBytes(32)});

    await client.updateAccountScopes([personal], removeFromCache: team.id);
    expect(client.state.active?.id, personal.id);
    expect(client.state.namespaces.namespaces.map((scope) => scope.id), [personal.id]);
    expect(await cache.read(team.id, CacheTable.clips), isEmpty);
    final reloaded = NamespaceRepository(kv: kv, secure: secure);
    addTearDown(reloaded.dispose);
    expect((await reloaded.load()).namespaces.map((scope) => scope.id), [personal.id]);

    await client.updateAccountScopes([personal, team]);
    await client.switchTo(team.id);
    expect(client.state.active?.id, team.id);
  });

  test('checkServer: TOFU for self-signed, pinned from link', () async {
    final c = newClient();
    clients.add(c);
    await c.init();
    final tofu = await c.checkServer(addr, 'family');
    expect(tofu.needsTrust, isTrue);
    expect(tofu.certSha256Hex, fixturePin);
    expect(tofu.fingerprintLines, hasLength(4));
    final pinned = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin.toUpperCase());
    expect(pinned.needsTrust, isFalse);
    expect(pinned.pinnedFromLink, isTrue);
    await expectLater(c.checkServer(addr, 'family', pinSha256Hex: '00' * 32),
        throwsA(isA<CertificateMismatchException>()));
    final link = ConnectLink.parse('buffer://127.0.0.1:${server.port}/family#fp=$fixturePin');
    final viaLink = await c.checkLink(link);
    expect(viaLink.needsTrust, isFalse);
    expect(viaLink.namespace, 'family');
  });

  test('checkServer: unreachable server', () async {
    final c = newClient();
    clients.add(c);
    await c.init();
    await server.stop();
    await expectLater(c.checkServer(addr, 'family'),
        throwsA(isA<ServerUnavailableException>()));
    await server.start(tls: true);
  });

  test('add namespace: login, epoch, online, push/pull round trip', () async {
    final phases = <LoginPhase>[];
    final c = newClient();
    clients.add(c);
    await c.init();
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    final cfg = await c.addNamespace(
        check: check, password: 'pw', label: 'Семья', color: NamespaceColor.teal,
        onPhase: phases.add);
    expect(phases, [LoginPhase.derivingKey, LoginPhase.loggingIn, LoginPhase.fetchingKey]);
    expect(cfg.pinnedCertSha256, fixturePin);
    expect(c.state.active!.label, 'Семья');
    expect(c.state.keys.status, KeyStatus.ready);
    await until(() => c.state.connection == ConnectionStatus.online, what: 'online');
    expect(await c.push(ClipPayload.text('hello')), PushResult.sent);
    await until(() => c.state.history.isNotEmpty);
    expect((await c.pull()).text, 'hello');
    await until(() => c.state.devices.length == 1, what: "devices");
    expect(c.state.epoch?.epoch, 1);
  });

  test('wrong password does not add the namespace', () async {
    final c = newClient();
    clients.add(c);
    await c.init();
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    await expectLater(c.addNamespace(check: check, password: 'bad'),
        throwsA(isA<BufferApiException>()));
    expect(c.state.hasNamespaces, isFalse);
  });

  test('duplicate namespace rejected', () async {
    final c = await added('family', 'pw');
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    await expectLater(c.addNamespace(check: check, password: 'pw'),
        throwsA(isA<DuplicateNamespaceException>()));
  });

  test('two devices: second waits for key, then gets it; toasts', () async {
    final a = await added('family', 'pw', name: 'A');
    await until(() => a.state.connection == ConnectionStatus.online);
    final served = <SyncEvent>[];
    a.events.listen(served.add);
    final b = await added('family', 'pw', name: 'B');
    await until(() => b.state.keys.status == KeyStatus.ready, what: 'key');
    await until(() => served.any((e) => e is KeyServedEvent), what: 'served');
    await until(() => b.state.connection == ConnectionStatus.online, what: 'b online');
    final got = <ClipAddedEvent>[];
    b.events.listen((e) {
      if (e is ClipAddedEvent) got.add(e);
    });
    await a.push(ClipPayload.text('shared'));
    await until(() => got.isNotEmpty);
    expect((await b.pull()).text, 'shared');
    await until(() => a.state.devices.length == 2);
    final bId = b.state.devices.firstWhere((d) => d.isSelf).info.deviceId;
    await a.renameDevice(bId, 'Phone');
    await a.revokeDevice(bId);
    await until(() => b.state.session.status == SessionStatus.revoked, what: 'revoked');
    expect(server.namespaces['family']!.currentEpoch, 2);
    await a.rotateKey();
    expect(server.namespaces['family']!.currentEpoch, 3);
  });

  test('switch namespaces, restore after restart, needsLogin markers', () async {
    final kv = InMemoryKvStore();
    final sec = InMemorySecureStore();
    final c = newClient(kv: kv, sec: sec);
    clients.add(c);
    await c.init();
    await added('family', 'pw', into: c);
    await added('work', 'pw2', into: c);
    expect(c.state.active!.name, 'work');
    final famId = c.state.namespaces.namespaces.first.id;
    await c.switchTo(famId);
    expect(c.state.active!.name, 'family');
    await until(() => c.state.connection == ConnectionStatus.online);
    await c.dispose();
    clients.remove(c);

    final c2 = newClient(kv: kv, sec: sec);
    clients.add(c2);
    await c2.init();
    expect(c2.state.active!.name, 'family');
    expect(c2.state.session.status, SessionStatus.active);
    expect(c2.state.keys.status, KeyStatus.ready);
    await until(() => c2.state.connection == ConnectionStatus.online);
    expect(c2.state.needsLogin, isEmpty);
    await c2.logout();
    expect(c2.state.session.status, SessionStatus.needsPassword);
    expect(c2.state.needsLogin, contains(famId));
    await c2.relogin('pw');
    expect(c2.state.session.status, SessionStatus.active);
    await c2.updateNamespace(c2.state.active!.copyWith(label: 'Дом'));
    expect(c2.state.active!.label, 'Дом');
  });

  test('password change → needs password → relogin', () async {
    final c = await added('family', 'pw');
    await until(() => c.state.connection == ConnectionStatus.online);
    await server.changePassword('family', 'new');
    await until(() => c.state.session.status == SessionStatus.needsPassword);
    expect(c.state.session.reason, SessionEndReason.passwordChanged);
    await c.relogin('new');
    await until(() => c.state.connection == ConnectionStatus.online);
  });

  test('password change with a new salt: relogin needs acceptParamsChange',
      () async {
    final c = await added('family', 'pw');
    await until(() => c.state.connection == ConnectionStatus.online);
    await server.changePassword('family', 'new', newSalt: true);
    await until(() => c.state.session.status == SessionStatus.needsPassword);
    await expectLater(
        c.relogin('new'), throwsA(isA<NamespaceParamsChangedException>()));
    expect(c.state.session.status, SessionStatus.needsPassword);
    await c.relogin('new', acceptParamsChange: true);
    await until(() => c.state.connection == ConnectionStatus.online);
  });

  test('server with weak Argon2 params is refused at checkServer/add',
      () async {
    await server.addNamespace('weak', 'pw',
        params: const Argon2idParams(
            memoryKib: 8, iterations: 1, parallelism: 1));
    final c = BufferClient(
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: DeviceDescriptor(
          displayName: 'Mac', platform: Platform.PLATFORM_MACOS),
      delay: (_) async {},
    );
    clients.add(c);
    await c.init();
    await expectLater(c.checkServer(addr, 'weak', pinSha256Hex: fixturePin),
        throwsA(isA<WeakParamsException>()));
    final check = ServerCheck(
        address: addr,
        namespace: 'weak',
        certSha256Hex: fixturePin,
        needsTrust: false,
        pinnedFromLink: true);
    await expectLater(c.addNamespace(check: check, password: 'pw'),
        throwsA(isA<WeakParamsException>()));
    expect(c.state.hasNamespaces, isFalse);
  });

  test('remove namespace wipes it and activates the other', () async {
    final c = await added('family', 'pw');
    await added('work', 'pw2', into: c);
    final workId = c.state.active!.id;
    await c.removeNamespace(workId);
    expect(c.state.namespaces.namespaces, hasLength(1));
    expect(c.state.active!.name, 'family');
    await c.removeNamespace(c.state.active!.id);
    expect(c.state.hasNamespaces, isFalse);
    expect(c.state.session.status, SessionStatus.signedOut);
  });

  test('certificate change is detected on a pinned namespace', () async {
    final c = await added('family', 'pw');
    await until(() => c.state.connection == ConnectionStatus.online);
    final cfg = c.state.active!;
    await c.updateNamespace(cfg.copyWith(pinnedCertSha256: '11' * 32));
    await c.switchTo(cfg.id);
    await until(() => c.state.certificateChanged, what: 'cert changed');
  });

  test('operations without a session fail cleanly', () async {
    final c = newClient();
    clients.add(c);
    await c.init();
    await expectLater(c.push(ClipPayload.text('x')), throwsA(isA<StateError>()));
    expect(ServerUnavailableException('x').toString(), contains('x'));
    expect(CertificateMismatchException('a', 'b').toString(), contains('b'));
  });

  test('app lifecycle + network: pause suspends, resume reconnects at once',
      () async {
    final c = await added('family', 'pw');
    await until(() => c.state.connection == ConnectionStatus.online);
    final ns = server.namespaces['family']!;
    final channel = c.session!.channel;
    final gen = channel.generation;

    c.onAppPaused();
    await until(() => ns.subscribers.isEmpty, what: 'stream closed on pause');
    expect(c.state.connection, ConnectionStatus.reconnecting);
    expect(await c.push(ClipPayload.text('bg')), PushResult.queued);
    expect(c.state.queued, isTrue);

    c.onAppResumed();
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online after resume');
    expect(channel.generation, greaterThan(gen));
    await until(() => ns.clips.isNotEmpty && !c.state.queued,
        what: 'queue flushed');

    final seen = <ConnectionStatus>[];
    c.states.listen((s) => seen.add(s.connection));
    c.onNetworkChanged(false);
    expect(c.session!.sync.connection, ConnectionStatus.offline);
    await until(() => seen.contains(ConnectionStatus.offline));
    c.onNetworkChanged(true);
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online after network returns');
  });

  test('lifecycle state carries over to a newly opened session', () async {
    final c = await added('family', 'pw');
    await added('work', 'pw2', into: c);
    c.onAppPaused();
    await c.switchTo(c.state.namespaces.namespaces.first.id);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.session!.sync.isSuspended, isTrue);
    expect(server.namespaces['family']!.subscribers, isEmpty);
    c.onAppResumed();
    await until(() => c.state.connection == ConnectionStatus.online);
  });
}
