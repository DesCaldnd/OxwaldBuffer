import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late FakeBufferClient client;
  late ProviderContainer c;
  late ProviderSubscription<AddNamespaceState> sub;

  setUp(() {
    client = FakeBufferClient(Samples.welcome);
    c = ProviderContainer(overrides: fakeOverrides(client: client));
    sub = c.listen(addNamespaceProvider, (_, _) {});
  });
  tearDown(() => c.dispose());

  AddNamespaceController ctl() => c.read(addNamespaceProvider.notifier);
  AddNamespaceState st() => sub.read();

  test('defaults device name from the client', () {
    expect(st().deviceName, 'MacBook Pro Ивана');
    expect(st().step, AddStep.server);
  });

  test('validates address and namespace', () async {
    ctl().setServerInput('bad host!');
    ctl().setNamespace('family');
    await ctl().submitServer();
    expect(st().error, AddError.invalidAddress);
    ctl().setServerInput('clip.home.lan:7443');
    ctl().setNamespace('Bad Name');
    await ctl().submitServer();
    expect(st().error, AddError.invalidNamespace);
    expect(client.calls, isEmpty);
  });

  test('self-signed server → TOFU → password → done', () async {
    ctl().setServerInput('clip.home.lan:7443');
    ctl().setNamespace('family');
    await ctl().submitServer();
    expect(st().step, AddStep.tofu);
    expect(st().check!.fingerprintLines, hasLength(4));
    await ctl().trust();
    expect(st().step, AddStep.password);
    expect(st().summary, 'family @ clip.home.lan:7443');
    expect(await ctl().submitPassword('secret'), isTrue);
    expect(st().step, AddStep.done);
    expect(st().result!.name, 'family');
    expect(client.calls, contains('addNamespace:family'));
  });

  test('connect link fills name, pins and skips TOFU', () async {
    ctl().setServerInput('buffer://clip.home.lan:7443/family#fp=${sampleCertHex.toUpperCase()}');
    expect(st().namespace, 'family');
    expect(st().linkPinned, isTrue);
    await ctl().submitServer();
    expect(st().step, AddStep.password);
    expect(client.calls.single, 'checkLink:family');
  });

  test('CA-valid server (Let\'s Encrypt) → no TOFU, nothing pinned', () async {
    client.serverCaValid = true;
    ctl().setServerInput('clip.example.com:443');
    ctl().setNamespace('family');
    await ctl().submitServer();
    expect(st().step, AddStep.password);
    expect(st().check!.pinSha256Hex, isNull);
    expect(await ctl().submitPassword('secret'), isTrue);
    expect(st().result!.pinnedCertSha256, isNull);
    expect(client.calls, isNot(contains('trustServer')));
  });

  test('stale #fp link to a CA-valid server → CA mode, no TOFU, no error',
      () async {
    client.serverCaValid = true;
    ctl().setServerInput('buffer://clip.example.com:443/family#fp=${'11' * 32}');
    await ctl().submitServer();
    expect(st().error, isNull);
    expect(st().step, AddStep.password);
    expect(st().check!.pinSha256Hex, isNull);
    expect(await ctl().submitPassword('secret'), isTrue);
    expect(st().result!.pinnedCertSha256, isNull);
  });

  test('maps auth and rate-limit errors', () async {
    client.serverNeedsTrust = false;
    ctl().setServerInput('clip.home.lan');
    ctl().setNamespace('family');
    await ctl().submitServer();
    client.failures['addNamespace'] = BufferApiException(
        16, ErrorReason.ERROR_REASON_INVALID_CREDENTIALS);
    expect(await ctl().submitPassword('x'), isFalse);
    expect(st().error, AddError.auth);
    client.failures['addNamespace'] = BufferApiException(
        8, ErrorReason.ERROR_REASON_RATE_LIMITED,
        metadata: {'retry_after_seconds': '42'});
    await ctl().submitPassword('x');
    expect(st().error, AddError.rateLimited);
    expect(st().retryAfter, 42);
  });

  test('unavailable server', () async {
    client.failures['checkServer'] = ServerUnavailableException('refused');
    ctl().setServerInput('clip.home.lan:7443');
    ctl().setNamespace('family');
    await ctl().submitServer();
    expect(st().error, AddError.unavailable);
    expect(st().checking, isFalse);
  });

  test('weak server Argon2 params are refused', () async {
    final weak = WeakParamsException(
        const Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1),
        Argon2idParams.serverFloor);
    client.failures['checkServer'] = weak;
    ctl().setServerInput('clip.home.lan:7443');
    ctl().setNamespace('family');
    await ctl().submitServer();
    expect(st().error, AddError.weakParams);
    expect(st().step, AddStep.server);

    client.serverNeedsTrust = false;
    await ctl().submitServer();
    client.failures['addNamespace'] = weak;
    expect(await ctl().submitPassword('x'), isFalse);
    expect(st().error, AddError.weakParams);
  });

  test('weak params map to their own messages', () {
    final weak = WeakParamsException(
        const Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1),
        Argon2idParams.serverFloor);
    expect(failureOf(weak).message, ActionMessage.weakParams);
    expect(loginErrorOf(weak), LoginError.weakParams);
    const p = Argon2idParams(memoryKib: 65536, iterations: 3, parallelism: 1);
    expect(loginErrorOf(NamespaceParamsChangedException(p, p)),
        LoginError.paramsChanged);
  });
}
