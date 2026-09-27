/// Device lifecycle across implementations: a Go device revokes a Dart
/// device (the Dart side wipes and a Dart key holder rotates), an app restart
/// restores the session from storage, removing the namespace revokes the
/// device server-side.
@Tags(['integration'])
@Timeout(Duration(minutes: 4))
library;

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:test/test.dart';

import 'support/dart_device.dart';
import 'support/go_peer.dart';
import 'support/it_server.dart';
import 'support/scenario.dart';

const ns = 'life';
const pw = 'life-interop-passphrase-8Tn1';

void main() {
  late ItBinaries bin;
  late ItServer server;
  final a = DartDevice('Dart A');
  final c = DartDevice('Dart C');
  DartDevice? a2;
  late GoPeer go;
  var goStarted = false;

  setUpAll(() async {
    bin = await ItBinaries.build();
    server = await ItServer.start(bin, [nsPlain(ns, pw)]);
  });

  tearDownAll(() async {
    await a2?.dispose();
    await c.dispose();
    if (goStarted) await go.close();
    await server.stop();
    await bin.dispose();
  });

  setUp(() => addTearDown(() {
        printOnFailure('server logs:\n${server.logs}');
        if (goStarted) printOnFailure('goclient stderr:\n${go.stderrLog}');
      }));

  test('setup: Dart A, Go device and Dart C share epoch 1', () async {
    await addViaLink(a, server, ns, pw);
    await a.keyReady(1);
    await a.online();
    go = await GoPeer.start(server, ns, pw);
    goStarted = true;
    await go.login();
    await go.subscribe();
    await go.waitKey(1);
    await addViaLink(c, server, ns, pw);
    await c.keyReady(1);
    await c.online();
  });

  test('Go revokes Dart C → C is revoked; Dart A rotates for the Go device', () async {
    await go.revoke(c.deviceId);
    await c.until((s) => s.session.status == SessionStatus.revoked, 'C revoked');
    expect(c.state.session.reason, SessionEndReason.deviceRevoked);
    // The Go testclient does not rotate; A holds the key and rotates after 2–10 s.
    await a.keyReady(2);
    await go.waitKey(2, timeoutMs: 30000);
    final id = await go.pushText('epoch 2 from Go');
    final item = await a.clip(id);
    expect(item.epoch, 2);
    expect(item.payload!.text, 'epoch 2 from Go');
  });

  test('app restart restores session, keys and history from storage', () async {
    await a.dispose();
    final r = a2 = DartDevice('Dart A', kv: a.kv, secure: a.secure);
    await r.client.init();
    expect(r.state.session.status, SessionStatus.active);
    expect(r.state.needsLogin, isEmpty);
    await r.keyReady(2);
    await r.online();
    await r.until((s) => s.history.isNotEmpty, 'history resynced');
    final id = await go.pushText('after restart');
    expect((await r.clip(id)).payload!.text, 'after restart');
    final mine = await pushFrom(r, ClipPayload.text('restarted Dart'));
    expect((await go.waitClip()).clipId, mine);
  });

  test('removing the namespace revokes the device and wipes local state', () async {
    final r = a2!;
    final id = r.state.active!.id;
    final deviceId = r.deviceId;
    await r.client.removeNamespace(id);
    expect(r.state.hasNamespaces, isFalse);
    expect(await r.secure.readAll(), isEmpty);
    // Logout(revoke_device) on the server: the device is revoked for everyone.
    final list = ((await go.cmd({'cmd': 'devices'}))['devices'] as List)
        .cast<Map<String, Object?>>();
    final entry = list.where((d) => d['device_id'] == deviceId);
    expect(entry.every((d) => d['revoked'] == true), isTrue,
        reason: 'device must be absent or revoked: $list');
  });
}
