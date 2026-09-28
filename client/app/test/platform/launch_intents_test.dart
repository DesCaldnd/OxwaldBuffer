import 'package:buffer_app/platform/launch_intents.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sample_data.dart';

const _channel = MethodChannel('app.buffer/launch');
final _link =
    'buffer://clip.home.lan:7443/family#fp=${sampleCertHex.toUpperCase()}';

/// Sends a platform → Dart `intent` call on [_channel].
Future<void> _fromPlatform(Object? args) async {
  final data = const StandardMethodCodec()
      .encodeMethodCall(MethodCall('intent', args));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(_channel.name, data, (_) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChannelLaunchIntents.decode', () {
    test('links and actions', () {
      expect(ChannelLaunchIntents.decode({'type': 'link', 'url': _link}),
          LinkLaunch(_link));
      expect(
          ChannelLaunchIntents.decode(
              {'type': 'action', 'action': 'send_clipboard'}),
          const QuickActionLaunch(QuickAction.sendClipboard));
      expect(
          ChannelLaunchIntents.decode(
              {'type': 'action', 'action': 'copy_latest'}),
          const QuickActionLaunch(QuickAction.copyLatest));
    });

    test('unknown payloads are dropped', () {
      for (final a in <Object?>[
        null,
        'link',
        {'type': 'link'},
        {'type': 'link', 'url': ''},
        {'type': 'link', 'url': 42},
        {'type': 'action', 'action': 'format_disk'},
        {'type': 'other'},
      ]) {
        expect(ChannelLaunchIntents.decode(a), isNull, reason: '$a');
      }
    });
  });

  group('ChannelLaunchIntents over the channel', () {
    late List<MethodCall> sent;

    setUp(() {
      sent = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
        sent.add(call);
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    });

    test('listening calls ready, platform intents arrive in order', () async {
      final s = ChannelLaunchIntents();
      final got = <LaunchIntent>[];
      final sub = s.intents.listen(got.add);
      await pumpEventQueue();
      expect(sent.map((c) => c.method), ['ready']);

      await _fromPlatform({'type': 'link', 'url': _link});
      await _fromPlatform({'type': 'bogus'});
      await _fromPlatform({'type': 'action', 'action': 'copy_latest'});
      await pumpEventQueue();
      expect(got, [
        LinkLaunch(_link),
        const QuickActionLaunch(QuickAction.copyLatest),
      ]);
      await sub.cancel();

      // After cancel a new listener gets a fresh stream and a new `ready`.
      final again = <LaunchIntent>[];
      final sub2 = s.intents.listen(again.add);
      await pumpEventQueue();
      expect(sent.map((c) => c.method), ['ready', 'ready']);
      await _fromPlatform({'type': 'link', 'url': _link});
      await pumpEventQueue();
      expect(again, [LinkLaunch(_link)]);
      await sub2.cancel();
    });

    test('finishQuickAction sends the result', () async {
      await ChannelLaunchIntents()
          .finishQuickAction(message: 'Скопировано', ok: true, background: true);
      expect(sent.single.method, 'finishAction');
      expect(sent.single.arguments,
          {'message': 'Скопировано', 'ok': true, 'background': true});
    });

    test('a platform without the channel is not an error', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
      final s = ChannelLaunchIntents();
      final sub = s.intents.listen((_) {});
      await pumpEventQueue();
      await s.finishQuickAction(message: 'x', ok: false, background: false);
      await sub.cancel();
    });
  });

  group('resolveLink', () {
    test('known server + name switches to the namespace', () {
      final t = resolveLink(_link, sampleNamespaces);
      expect(t, isA<SwitchToNamespace>());
      expect((t as SwitchToNamespace).namespace.id, 'ns-family');
      // Host case and default port do not matter; the pin does not either.
      final t2 = resolveLink('buffer://BUFFER.acme.io/team-dev', sampleNamespaces);
      expect((t2 as SwitchToNamespace).namespace.id, 'ns-work');
    });

    test('unknown namespace opens the add flow with the parsed link', () {
      final t = resolveLink(
          'buffer://clip.home.lan:7443/other#fp=${sampleCertHex.toUpperCase()}',
          sampleNamespaces);
      expect(t, isA<AddFromLink>());
      final link = (t as AddFromLink).link;
      expect(link.address, const ServerAddress('clip.home.lan', 7443));
      expect(link.namespace, 'other');
      expect(link.certSha256Hex, sampleCertHex.toLowerCase());
      // Same name on another port is another namespace.
      expect(resolveLink('buffer://clip.home.lan:7444/family', sampleNamespaces),
          isA<AddFromLink>());
      expect(resolveLink(_link, const []), isA<AddFromLink>());
    });

    test('invalid links keep the raw text', () {
      for (final raw in [
        'buffer://clip.home.lan:7443/',
        'buffer://clip.home.lan:7443/family#fp=zz',
        'buffer://user@host/ns',
      ]) {
        final t = resolveLink(' $raw ', sampleNamespaces);
        expect(t, isA<InvalidLink>(), reason: raw);
        expect((t as InvalidLink).raw, raw);
      }
    });
  });

  test('NoopLaunchIntents is empty', () async {
    const n = NoopLaunchIntents();
    expect(await n.intents.isEmpty, isTrue);
    await n.finishQuickAction(message: '', ok: true, background: true);
  });

  test('LaunchIntent equality', () {
    expect(LinkLaunch(_link).hashCode, LinkLaunch(_link).hashCode);
    expect(LinkLaunch(_link), isNot(LinkLaunch('$_link&v=2')));
    expect(const QuickActionLaunch(QuickAction.copyLatest).hashCode,
        const QuickActionLaunch(QuickAction.copyLatest).hashCode);
    expect('${LinkLaunch(_link)}', contains('family'));
    expect('${const QuickActionLaunch(QuickAction.sendClipboard)}',
        contains('sendClipboard'));
  });

  test('ServerAddress host is compared case-insensitively via parse', () {
    // Guards the assumption resolveLink relies on.
    expect(ConnectLink.parse('buffer://BUFFER.acme.io/team-dev').host,
        'buffer.acme.io');
  });

}
