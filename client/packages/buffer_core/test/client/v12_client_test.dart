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

void main() {
  late FakeBufferServer server;
  late BufferClient c;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start(tls: true);
    c = BufferClient(
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: const DeviceDescriptor(
          displayName: 'Mac', platform: Platform.PLATFORM_MACOS),
      minArgon2Params: testArgonFloor,
      delay: (_) async {},
    );
    await c.init();
  });
  tearDown(() async {
    await c.dispose();
    await server.stop();
  });

  test('features, pushClip and pinClip through the facade', () async {
    expect(c.state.features, const SessionFeatures());
    expect(c.state.features.pinning, isFalse);
    final check = await c.checkServer(
        ServerAddress('127.0.0.1', server.port), 'family',
        pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: 'pw', label: 'family');
    await until(() => c.state.connection == ConnectionStatus.online);
    await until(() => c.state.features.signing, what: 'features');
    final f = c.state.features;
    expect(f.v12, isTrue);
    expect(f.pinning, isTrue);
    expect(f.maxPinned, 50);
    expect(f.richContent, isTrue);
    expect(f.hideMetadata, isFalse);
    expect(f.uploadResume, isTrue);
    expect(f.keyRotationDays, 0);
    expect(f.toString(), contains('rev 2'));
    expect(f == c.state.features && f.hashCode == c.state.features.hashCode,
        isTrue);

    final out = await c.pushClip(ClipPayload.markdown('# hi'),
        sensitiveTtl: const Duration(minutes: 1));
    expect(out.result, PushResult.sent);
    expect(out.signed, isTrue);
    expect(out.toString(), contains('sent'));
    final item = await c.pinClip(out.clipId!, true);
    expect(item!.pinned, isTrue);
    await until(() => c.state.history.any((h) => h.id == out.clipId && h.pinned));

    server.namespaces['family']!
        .updateSettings(options: NamespaceOptions(hideMetadata: true));
    await until(() => c.state.features.hideMetadata, what: 'settings event');
  });
}
