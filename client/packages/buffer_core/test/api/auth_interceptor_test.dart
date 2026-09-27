import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/auth_interceptor.dart';
import 'package:buffer_core/src/api/channel_factory.dart';
import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';

void main() {
  test('adds bearer token to unary and streaming calls', () async {
    final server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    final ns = server.namespaces['family']!;
    final dev = FakeDevice(DeviceInfo(deviceId: 'd1', displayName: 'x'));
    ns.devices['d1'] = dev;
    final tokens = server.issueTokens(ns, 'd1', 'f1');
    final ch = const ChannelFactory(insecure: true)
        .create(ServerAddress('127.0.0.1', server.port));
    var asked = 0;
    final interceptor = AuthInterceptor(() async {
      asked++;
      return tokens.accessToken;
    });
    final keys = KeyServiceClient(ch, interceptors: [interceptor]);
    expect((await keys.listDevices(ListDevicesRequest())).devices, hasLength(1));
    final clips = ClipServiceClient(ch, interceptors: [interceptor]);
    await expectLater(clips.fetch(FetchRequest()).toList(), throwsA(anything));
    expect(asked, 2);
    await ch.shutdown();
    await server.stop();
  });
}
