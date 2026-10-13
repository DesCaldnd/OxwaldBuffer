// CA mode and the migration of pinned channels to it (server moved from a
// self-signed certificate to Let's Encrypt). A test CA stands in for the
// platform roots (ChannelFactory.trustedRootsPem) and `buffer.test` /
// `other.test` are dialled at 127.0.0.1 (ChannelFactory.resolveHost).
// Fixtures: test/fixtures/gen_test_ca.sh.
import 'dart:io';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/channel_factory.dart';
import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/ca.dart';
import '../support/fake/fake_server.dart';

Future<GetNamespaceParamsResponse> params(ClientChannel ch) =>
    AuthServiceClient(ch)
        .getNamespaceParams(GetNamespaceParamsRequest(namespace: 'family'));

void main() {
  test('isDnsHost: DNS names only, never IP literals or localhost', () {
    for (final h in ['diplom.funandchecks.ru', 'buffer.test', 'Clip.Home.LAN', 'nas']) {
      expect(isDnsHost(h), isTrue, reason: h);
    }
    for (final h in [
      '127.0.0.1', '10.0.0.5', '::1', '[::1]', 'fe80::1', '2001:db8::7',
      'localhost', 'LOCALHOST', 'localhost.', 'a.localhost', '',
    ]) {
      expect(isDnsHost(h), isFalse, reason: h);
    }
  });

  test('test CA leaf fixture is not about to expire (regenerate: '
      'test/fixtures/gen_test_ca.sh)', () async {
    // macOS caps TLS server leaves at 825 days, so ca_leaf.crt expires.
    final server = FakeBufferServer();
    await server.start(tls: true, tlsChain: 'ca_leaf.crt', tlsKey: 'ca_leaf.key');
    try {
      final s = await SecureSocket.connect('127.0.0.1', server.port,
          onBadCertificate: (_) => true);
      final end = s.peerCertificate!.endValidity;
      s.destroy();
      expect(end.isAfter(DateTime.now().add(const Duration(days: 30))), isTrue,
          reason: 'ca_leaf.crt expires $end: run sh test/fixtures/gen_test_ca.sh');
    } finally {
      await server.stop();
    }
  });

  group('server with a CA-issued leaf (buffer.test, 127.0.0.1)', () {
    late FakeBufferServer server;
    late String caLeafPin;
    setUp(() async {
      server = FakeBufferServer();
      await server.addNamespace('family', 'pw');
      await server.start(
          tls: true, tlsChain: 'ca_leaf.crt', tlsKey: 'ca_leaf.key');
      caLeafPin = fixturePin('ca_leaf.crt');
    });
    tearDown(() => server.stop());

    ServerAddress at(String host) => ServerAddress(host, server.port);

    test('pinned + matching → OK, no migration', () async {
      final pin = PinVerifier(caLeafPin);
      var migrations = 0;
      pin.onCaMigration = () => migrations++;
      final ch = caFactory().create(at('buffer.test'), pin: pin);
      expect((await params(ch)).protocolVersion, 1);
      expect(pin.caMigrated, isFalse);
      expect(pin.mismatchSeen, isFalse);
      expect(migrations, 0);
      await ch.shutdown();
    });

    test('pinned + mismatching + CA-valid for the DNS host → migrates',
        () async {
      final pin = PinVerifier(selfSignedPin);
      var migrations = 0;
      pin.onCaMigration = () => migrations++;
      final ch = caFactory().createResettable(at('buffer.test'), pin: pin);
      final client = AuthServiceClient(ch);
      final req = GetNamespaceParamsRequest(namespace: 'family');
      expect((await client.getNamespaceParams(req)).protocolVersion, 1);
      expect(pin.caMigrated, isTrue);
      expect(pin.caLeafSha256Hex, caLeafPin);
      expect(pin.mismatchSeen, isFalse);
      await ch.reset();
      expect((await client.getNamespaceParams(req)).protocolVersion, 1);
      expect(migrations, 1, reason: 'reported once');
      await ch.terminate();
    });

    test('pinned + mismatching, CA-valid but wrong hostname → rejected',
        () async {
      final pin = PinVerifier(selfSignedPin);
      final ch = caFactory().create(at('other.test'), pin: pin);
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      expect(pin.caMigrated, isFalse);
      expect(pin.mismatchSha256Hex, caLeafPin);
      await ch.shutdown();
    });

    test('pinned + mismatching on an IP host → never migrates', () async {
      // ca_leaf.crt is CA-valid for IP:127.0.0.1 too.
      final pin = PinVerifier(selfSignedPin);
      final ch = caFactory().create(at('127.0.0.1'), pin: pin);
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      expect(pin.caMigrated, isFalse);
      expect(pin.mismatchSha256Hex, caLeafPin);
      await ch.shutdown();
    });

    test('pinned + mismatching, roots without the issuer → rejected',
        () async {
      // Production default: platform roots, which do not know the test CA.
      final pin = PinVerifier(selfSignedPin);
      final ch = ChannelFactory(
              resolveHost: (h) => h.endsWith('.test') ? '127.0.0.1' : h)
          .create(at('buffer.test'), pin: pin);
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      expect(pin.caMigrated, isFalse);
      expect(pin.mismatchSeen, isTrue);
      await ch.shutdown();
    });

    test('unpinned + CA-valid → OK (also on an IP host it is valid for)',
        () async {
      for (final h in ['buffer.test', '127.0.0.1']) {
        final ch = caFactory().create(at(h));
        expect((await params(ch)).protocolVersion, 1, reason: h);
        await ch.shutdown();
      }
      final r = caFactory().createResettable(at('buffer.test'));
      expect((await AuthServiceClient(r).getNamespaceParams(
                  GetNamespaceParamsRequest(namespace: 'family')))
              .protocolVersion,
          1);
      await r.terminate();
    });

    test('unpinned + CA-valid but wrong hostname → rejected', () async {
      final ch = caFactory().create(at('other.test'));
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      await ch.shutdown();
    });

    test('probe: CA-valid for the host, not for another name', () async {
      final ok = await caFactory().probe(at('buffer.test'));
      expect(ok.trustedByPlatform, isTrue);
      expect(ok.sha256Hex, caLeafPin);
      final wrong = await caFactory().probe(at('other.test'));
      expect(wrong.trustedByPlatform, isFalse);
      expect(wrong.sha256Hex, caLeafPin);
    });
  });

  group('self-signed server reached by a DNS name', () {
    late FakeBufferServer server;
    setUp(() async {
      server = FakeBufferServer();
      await server.addNamespace('family', 'pw');
      await server.start(tls: true);
    });
    tearDown(() => server.stop());

    ServerAddress addr() => ServerAddress('buffer.test', server.port);

    test('pinned + matching → OK', () async {
      final pin = PinVerifier(selfSignedPin);
      final ch = caFactory().create(addr(), pin: pin);
      expect((await params(ch)).protocolVersion, 1);
      expect(pin.caMigrated, isFalse);
      await ch.shutdown();
    });

    test('pinned + mismatching + not CA-valid → rejected, recorded', () async {
      final pin = PinVerifier('00' * 32);
      final ch = caFactory().create(addr(), pin: pin);
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      expect(pin.caMigrated, isFalse);
      expect(pin.mismatchSha256Hex, selfSignedPin);
      await ch.shutdown();
    });

    test('unpinned → rejected; probe says not trusted', () async {
      final ch = caFactory().create(addr());
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      await ch.shutdown();
      final p = await caFactory().probe(addr());
      expect(p.trustedByPlatform, isFalse);
      expect(p.sha256Hex, selfSignedPin);
    });

    test('a migrated verifier no longer accepts the formerly pinned cert',
        () async {
      final pin = PinVerifier(selfSignedPin)..caMigrated = true;
      final ch = caFactory().create(addr(), pin: pin);
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      expect(pin.mismatchSha256Hex, selfSignedPin);
      await ch.shutdown();
    });
  });

  group('chain [evil leaf, pinned cert] on a DNS host', () {
    late FakeBufferServer evil;
    setUp(() async {
      evil = FakeBufferServer();
      await evil.addNamespace('family', 'pw');
      await evil.start(
          tls: true, tlsChain: 'evil_chain.pem', tlsKey: 'evil_leaf.key');
    });
    tearDown(() => evil.stop());

    test('rejected: neither pinned nor CA-valid', () async {
      final pin = PinVerifier(selfSignedPin);
      final ch = caFactory()
          .create(ServerAddress('buffer.test', evil.port), pin: pin);
      await expectLater(params(ch), throwsA(isA<GrpcError>()));
      expect(pin.caMigrated, isFalse);
      expect(pin.mismatchSeen, isTrue);
      await ch.shutdown();
    });
  });
}
