import 'dart:io';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/channel_factory.dart';
import 'package:buffer_core/src/api/errors.dart';
import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';

const fixturePin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

void main() {
  late FakeBufferServer server;
  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start(tls: true);
  });
  tearDown(() => server.stop());

  ServerAddress addr() => ServerAddress('127.0.0.1', server.port);

  test('probe returns leaf fingerprint of a self-signed cert', () async {
    final p = await const ChannelFactory().probe(addr());
    expect(p.sha256Hex, fixturePin);
    expect(p.trustedByPlatform, isFalse);
  });

  test('pinned channel accepts matching self-signed cert', () async {
    final pin = PinVerifier(fixturePin.toUpperCase());
    final ch = const ChannelFactory().create(addr(), pin: pin);
    final r = await AuthServiceClient(ch)
        .getNamespaceParams(GetNamespaceParamsRequest(namespace: 'family'));
    expect(r.protocolVersion, 1);
    expect(pin.mismatchSeen, isFalse);
    await ch.shutdown();
  });

  test('pinned channel rejects a different cert and records it', () async {
    final pin = PinVerifier('00' * 32);
    final ch = const ChannelFactory().create(addr(), pin: pin);
    await expectLater(
        AuthServiceClient(ch)
            .getNamespaceParams(GetNamespaceParamsRequest(namespace: 'family')),
        throwsA(isA<GrpcError>()));
    expect(pin.mismatchSeen, isTrue);
    expect(pin.mismatchSha256Hex, fixturePin);
    await ch.shutdown();
  });

  group('server whose chain ends with the pinned cert (leaf is not it)', () {
    // Chain [evil_leaf, server.crt]: the server proves possession of the
    // evil leaf's key only. The pin must be checked against the leaf, not
    // the certificate at which chain validation failed.
    late FakeBufferServer evil;
    setUp(() async {
      evil = FakeBufferServer();
      await evil.addNamespace('family', 'pw');
      await evil.start(
          tls: true, tlsChain: 'evil_chain.pem', tlsKey: 'evil_leaf.key');
    });
    tearDown(() => evil.stop());

    ServerAddress evilAddr() => ServerAddress('127.0.0.1', evil.port);

    test('pinned channel rejects it', () async {
      final pin = PinVerifier(fixturePin);
      final ch = const ChannelFactory().create(evilAddr(), pin: pin);
      await expectLater(
          AuthServiceClient(ch)
              .getNamespaceParams(GetNamespaceParamsRequest(namespace: 'family')),
          throwsA(isA<GrpcError>()));
      expect(pin.mismatchSeen, isTrue);
      expect(pin.mismatchSha256Hex, isNot(fixturePin));
      await ch.shutdown();
    });

    test('metered resettable channel rejects it, also after reset', () async {
      final pin = PinVerifier(fixturePin);
      final ch = const ChannelFactory().createResettable(evilAddr(), pin: pin);
      final client = AuthServiceClient(ch);
      final req = GetNamespaceParamsRequest(namespace: 'family');
      await expectLater(client.getNamespaceParams(req), throwsA(isA<GrpcError>()));
      expect(pin.mismatchSeen, isTrue);
      await ch.reset();
      await expectLater(client.getNamespaceParams(req), throwsA(isA<GrpcError>()));
      await ch.terminate();
    });

    test('probe reports the leaf fingerprint', () async {
      final p = await const ChannelFactory().probe(evilAddr());
      expect(p.sha256Hex, isNot(fixturePin));
      expect(p.trustedByPlatform, isFalse);
    });
  });

  test('unpinned channel rejects self-signed cert', () async {
    final ch = const ChannelFactory(connectTimeout: Duration(seconds: 3))
        .create(addr());
    await expectLater(
        AuthServiceClient(ch)
            .getNamespaceParams(GetNamespaceParamsRequest(namespace: 'family')),
        throwsA(isA<GrpcError>()));
    await ch.shutdown();
  });

  test('probe of closed port fails', () async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    await expectLater(
        const ChannelFactory().probe(ServerAddress('127.0.0.1', port)),
        throwsA(isA<SocketException>()));
  });

  test('errors carry ErrorInfo reason and metadata', () async {
    server.failNext['GetNamespaceParams'] = [
      apiError(StatusCode.resourceExhausted, ErrorReason.ERROR_REASON_RATE_LIMITED,
          {'retry_after_seconds': '42'})
    ];
    final ch = const ChannelFactory().create(addr(), pin: PinVerifier(fixturePin));
    try {
      await guardGrpc(() => AuthServiceClient(ch)
          .getNamespaceParams(GetNamespaceParamsRequest(namespace: 'family')));
      fail('expected error');
    } on BufferApiException catch (e) {
      expect(e.reason, ErrorReason.ERROR_REASON_RATE_LIMITED);
      expect(e.retryAfterSeconds, 42);
      expect(e.code, StatusCode.resourceExhausted);
      expect(e.toString(), contains('RATE_LIMITED'));
    }
    await ch.shutdown();
  });

  test('channels ping to detect dead connections (within server MinTime)',
      () async {
    final ch = const ChannelFactory().create(addr());
    final ka = ch.options.keepAlive;
    expect(ka.pingInterval, isNotNull);
    // Server enforcement policy: MinTime 10 s (server/internal/grpcserver).
    expect(ka.pingInterval!, greaterThanOrEqualTo(const Duration(seconds: 10)));
    expect(ka.pingInterval! + ka.timeout,
        lessThanOrEqualTo(const Duration(seconds: 30)));
    await ch.terminate();
  });

  test('resettable channel swaps its connection and keeps working', () async {
    final pin = PinVerifier(fixturePin);
    final ch = const ChannelFactory().createResettable(addr(), pin: pin);
    final client = AuthServiceClient(ch);
    final req = GetNamespaceParamsRequest(namespace: 'family');
    expect((await client.getNamespaceParams(req)).protocolVersion, 1);
    final first = ch.inner;
    await ch.reset();
    expect(ch.generation, 1);
    expect(identical(ch.inner, first), isFalse);
    expect((await client.getNamespaceParams(req)).protocolVersion, 1);
    await ch.terminate();
    await ch.reset(); // no-op after terminate
    expect(ch.generation, 1);
  });
}
