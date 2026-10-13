import 'dart:convert';

import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/util/action_text.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late FakeBufferClient client;
  late MemoryClipboard cb;
  late ProviderContainer c;
  final l = lookupAppLocalizations(const Locale('ru'));

  ProviderContainer make({AppSettings settings = const AppSettings()}) {
    final p = PlatformServices.noop(desktop: true);
    cb = p.clipboard as MemoryClipboard;
    return ProviderContainer(
        overrides: fakeOverrides(
            client: client, platform: p, settings: settings));
  }

  setUp(() {
    client = FakeBufferClient(Samples.home(features: v12Features));
    c = make();
  });
  tearDown(() => c.dispose());

  ClipActionsNotifier actions() => c.read(clipActionsProvider.notifier);

  group('push (rich text / secret)', () {
    test('HTML in the clipboard goes as text/html with its plain text',
        () async {
      cb
        ..content = ClipPayload.text('Hello')
        ..html = const ClipboardHtml(html: '<b>Hello</b>', plainText: 'Hello');
      final r = await actions().push();
      expect(r.message, ActionMessage.pushed);
      final (p, ttl, auto) = client.pushedClips.single;
      expect(p.isHtml, isTrue);
      expect(p.text, '<b>Hello</b>');
      expect(p.plainText, 'Hello');
      expect(ttl, isNull);
      expect(auto, isFalse);
    });

    test('«Отправлять форматированный текст» off: plain push', () async {
      c.dispose();
      c = make(settings: const AppSettings(sendRichText: false));
      cb
        ..content = ClipPayload.text('Hello')
        ..html = const ClipboardHtml(html: '<b>Hello</b>', plainText: 'Hello');
      await actions().push();
      expect(client.calls, contains('push'));
      expect(client.pushedClips, isEmpty);
    });

    test('plain text without HTML keeps the plain push', () async {
      cb.content = ClipPayload.text('plain');
      final r = await actions().push();
      expect(r.message, ActionMessage.pushed);
      expect(client.calls, contains('push'));
    });

    test('downgrade to plain text is reported as an info toast', () async {
      cb
        ..content = ClipPayload.text('Hello')
        ..html = const ClipboardHtml(html: '<i>Hello</i>', plainText: 'Hello');
      client.pushOutcome =
          const PushOutcome(PushResult.sent, downgradedToPlainText: true);
      final r = await actions().push();
      expect(r.message, ActionMessage.pushedPlain);
      expect(r.ok, isTrue);
      expect(r.notice, isTrue);
      expect(actionText(l, r), contains('без форматирования'));
    });

    test('HTML over the text limit falls back to the plain text', () async {
      cb
        ..content = ClipPayload.text('Hello')
        ..html = const ClipboardHtml(html: '<b>Hello</b>', plainText: 'Hello');
      client.failures['pushClip'] = ClipTooLargeException(10, 5);
      final r = await actions().push();
      expect(r.message, ActionMessage.pushedPlain);
      expect(client.pushedClips.single.$1.isHtml, isFalse);
      expect(client.pushedClips.single.$1.text, 'Hello');
    });

    test('«Отправить как секрет» sends with the lifetime setting', () async {
      cb.content = ClipPayload.text('s3cret');
      var r = await actions().push(secret: true);
      expect(client.pushedClips.last.$2, const Duration(minutes: 1));
      expect(r.message, ActionMessage.pushedSecret);
      expect(actionText(l, r), contains('1 мин'));

      await c
          .read(settingsProvider.notifier)
          .setSensitiveLifetime(SensitiveLifetime.s30);
      r = await actions().push(secret: true);
      expect(client.pushedClips.last.$2, const Duration(seconds: 30));
      expect(actionText(l, r), contains('30 с'));
    });

    test('secret dropped by a pre-v1.2 server: info toast', () async {
      cb.content = ClipPayload.text('s3cret');
      client.pushOutcome =
          const PushOutcome(PushResult.sent, sensitiveDropped: true);
      final r = await actions().push(secret: true);
      expect(r.message, ActionMessage.pushedNotSecret);
      expect(r.notice, isTrue);
      expect(actionText(l, r), contains('обычный клип'));
    });

    test('password-manager content is sent as a secret unless turned off',
        () async {
      cb
        ..content = ClipPayload.text('hunter2')
        ..concealed = true;
      await actions().push();
      expect(client.pushedClips.single.$2, const Duration(minutes: 1));

      c.dispose();
      c = make(settings: const AppSettings(sendConcealedAsSensitive: false));
      cb
        ..content = ClipPayload.text('hunter2')
        ..concealed = true;
      await actions().push();
      expect(client.pushedClips, hasLength(1), reason: 'plain push now');
      expect(client.calls.last, 'push');
    });

    test('queued keeps its toast', () async {
      cb.content = ClipPayload.text('x');
      client.pushOutcome = const PushOutcome(PushResult.queued);
      expect((await actions().push(secret: true)).message,
          ActionMessage.queued);
    });
  });

  group('copy of a secret clip', () {
    HistoryItem secret({DateTime? expiresAt}) => clipItem(
        id: 'sx',
        sender: 'Pixel 8',
        time: sampleNow,
        text: 'pa55',
        sensitiveTtl: const Duration(minutes: 5),
        expiresAt: expiresAt);

    test('marked sensitive, cleared after the setting', () async {
      client.emit(Samples.home(history: [secret()], features: v12Features));
      final r = await actions().pull('sx');
      expect(r.message, ActionMessage.pulledSecret);
      expect(r.args['seconds'], 60);
      expect(cb.sensitive, isTrue);
      expect(cb.content!.text, 'pa55');
      expect(c.read(clipboardWiperProvider).tracked, ['sx']);
      expect(actionText(l, r), 'Скопировано · буфер очистится через 1 мин');
    });

    test('an earlier expiry wins over the setting', () async {
      client.emit(Samples.home(
          history: [secret(expiresAt: sampleNow.add(const Duration(seconds: 20)))],
          features: v12Features));
      final r = await actions().pull('sx');
      expect(r.args['seconds'], 20);
    });

    test('normal clips are not marked', () async {
      await actions().pull('c1');
      expect(cb.sensitive, isFalse);
      expect(c.read(clipboardWiperProvider).tracked, isEmpty);
    });
  });

  group('copy latest (hotkey, tray, tile, widget)', () {
    HistoryItem fetched(
            {Duration? ttl, SignatureStatus? signature, String text = 'pa55'}) =>
        clipItem(
            id: 'fetched',
            sender: 'Pixel 8',
            time: sampleNow,
            text: text,
            sensitiveTtl: ttl,
            signature: signature);

    test('sensitivity comes from the clip actually fetched', () async {
      // state.current is a normal clip (or none yet); the server's latest
      // is a secret.
      client.pulledItem = fetched(ttl: const Duration(minutes: 5));
      final r = await actions().pull();
      expect(r.message, ActionMessage.pulledSecret);
      expect(cb.sensitive, isTrue);
      expect(c.read(clipboardWiperProvider).tracked, ['fetched']);
    });

    for (final sig in [
      SignatureStatus.invalid,
      SignatureStatus.revokedSender,
      SignatureStatus.missing
    ]) {
      test('untrusted signature (${sig.name}): not copied', () async {
        cb.content = ClipPayload.text('before');
        client.pulledItem = fetched(signature: sig, text: 'evil');
        final r = await actions().pull();
        expect(r.ok, isFalse);
        expect(r.message, ActionMessage.untrustedNotCopied);
        expect(cb.content!.text, 'before');
        expect(actionText(l, r), l.toastUntrustedNotCopied);
      });
    }

    test('an explicit copy of a chosen clip still works', () async {
      client.pulledItem = fetched(signature: SignatureStatus.invalid);
      final r = await actions().pull('fetched');
      expect(r.ok, isTrue);
      expect(cb.content!.text, 'pa55');
    });
  });

  group('pins', () {
    test('pin / unpin update the item', () async {
      var r = await actions().pin('c3', true);
      expect(r.message, ActionMessage.pinned);
      expect(client.state.history.firstWhere((h) => h.id == 'c3').pinned,
          isTrue);
      r = await actions().pin('c3', false);
      expect(r.message, ActionMessage.unpinned);
      expect(client.calls, ['pinClip:c3:true', 'pinClip:c3:false']);
    });

    test('TOO_MANY_PINNED shows the limit', () async {
      client.failures['pinClip'] = const TooManyPinnedException(10);
      final r = await actions().pin('c3', true);
      expect(r.ok, isFalse);
      expect(r.message, ActionMessage.tooManyPinned);
      expect(actionText(l, r), contains('10'));
    });

    test('unsupported server', () async {
      client.failures['pinClip'] = const PinningUnsupportedException();
      final r = await actions().pin('c3', true);
      expect(r.message, ActionMessage.pinningUnsupported);
    });
  });

  test('new settings persist and default sensibly', () {
    const d = AppSettings();
    expect(d.sendRichText, isTrue);
    expect(d.sendConcealedAsSensitive, isTrue);
    expect(d.sensitiveLifetime, SensitiveLifetime.m1);
    expect(d.clipboardClearDelay.duration, const Duration(seconds: 60));
    final s = d.copyWith(
        sendRichText: false,
        sendConcealedAsSensitive: false,
        sensitiveLifetime: SensitiveLifetime.m15,
        clipboardClearDelay: ClipboardClearDelay.s15);
    final back = AppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
    expect(back.sendRichText, isFalse);
    expect(back.sendConcealedAsSensitive, isFalse);
    expect(back.sensitiveLifetime, SensitiveLifetime.m15);
    expect(back.clipboardClearDelay, ClipboardClearDelay.s15);
    final old = AppSettings.fromJson({'autoSend': false});
    expect(old.sendRichText, isTrue);
    expect(old.sensitiveLifetime, SensitiveLifetime.m1);
  });
}
