/// Access-token expiry against the real server (tokens.access_ttl_minutes = 1,
/// the smallest value config allows): the server closes the event stream with
/// TOKEN_EXPIRED at `exp`; the Dart client refreshes, resubscribes and keeps
/// working. Takes ~75 s.
@Tags(['integration'])
@Timeout(Duration(minutes: 4))
library;

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:test/test.dart';

import 'support/dart_device.dart';
import 'support/go_peer.dart';
import 'support/it_server.dart';
import 'support/scenario.dart';

const ns = 'ttl';
const pw = 'ttl-interop-passphrase-3Lp9';

void main() {
  late ItBinaries bin;
  late ItServer server;
  final a = DartDevice('Dart A');
  GoPeer? go;

  setUpAll(() async {
    bin = await ItBinaries.build();
    server = await ItServer.start(bin, [nsPlain(ns, pw)], extra: {
      'tokens': {'access_ttl_minutes': 1},
    });
  });

  tearDownAll(() async {
    await a.dispose();
    await go?.close();
    await server.stop();
    await bin.dispose();
  });

  test('refresh after access token expiry keeps the session alive', () async {
    addTearDown(() => printOnFailure('server logs:\n${server.logs}'));
    await addViaLink(a, server, ns, pw);
    await a.keyReady(1);
    await a.online();
    final g = go = await GoPeer.start(server, ns, pw);
    await g.login();
    await g.subscribe();
    await g.waitKey(1);
    final firstSubscribe = a.client.session!.sync.lastSubscribe;

    // Past the 60 s access TTL: the server ends A's stream (TOKEN_EXPIRED).
    await Future<void>.delayed(const Duration(seconds: 70));
    await a.online();
    expect(a.state.session.status, SessionStatus.active);
    expect(identical(a.client.session!.sync.lastSubscribe, firstSubscribe), isFalse,
        reason: 'the stream must have been re-established');

    // The Go testclient does not auto-refresh: rotate its pair and resubscribe.
    await g.cmd({'cmd': 'refresh'});
    await g.subscribe();

    final id = await g.pushText('after expiry');
    expect((await a.clip(id)).payload!.text, 'after expiry');
    final mine = await pushFrom(a, ClipPayload.text('dart after expiry'));
    final got = await g.waitClip();
    expect(got.clipId, mine);
    expect(got.text, 'dart after expiry');
  });
}
