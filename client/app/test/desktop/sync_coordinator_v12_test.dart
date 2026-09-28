import 'dart:async';

import 'package:buffer_app/desktop/sync_coordinator.dart';
import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import 'desktop_fakes.dart';

/// Contract v1.2 behaviour of desktop auto-send / auto-receive.
void main() {
  late RecordingClient client;
  late DesktopFakes fx;
  late AppSettings settings;
  late SyncCoordinator sc;
  late ClipboardWiper wiper;
  late List<Duration> wipeDelays;

  setUp(() {
    client = RecordingClient(Samples.home(features: v12Features));
    settings = const AppSettings(notifications: false);
    fx = DesktopFakes();
    wipeDelays = [];
    wiper = ClipboardWiper(() => fx.clipboard, timer: (d, f) {
      wipeDelays.add(d);
      return Timer(const Duration(days: 1), () {});
    });
    sc = SyncCoordinator(
      client: client,
      services: fx.services,
      settings: () => settings,
      l10n: () => lookupAppLocalizations(const Locale('ru')),
      clock: () => sampleNow,
      wiper: wiper,
    );
  });
  tearDown(() => wiper.dispose());

  group('auto-send', () {
    test('password-manager content: skipped by default', () async {
      fx.clipboard
        ..text = 'hunter2'
        ..concealed = true;
      expect(await sc.handleClipboardChange(), AutoSendOutcome.concealed);
      expect(client.pushedClips, isEmpty);
    });

    test('skip off + «самоуничтожающийся» on: sent as a secret', () async {
      settings = settings.copyWith(
          skipPasswordManagers: false,
          sensitiveLifetime: SensitiveLifetime.m5);
      fx.clipboard
        ..text = 'hunter2'
        ..concealed = true;
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      final (p, ttl, auto) = client.pushedClips.single;
      expect(p.text, 'hunter2');
      expect(ttl, const Duration(minutes: 5));
      expect(auto, isTrue);
    });

    test('skip off + «самоуничтожающийся» off: a normal clip', () async {
      settings = settings.copyWith(
          skipPasswordManagers: false, sendConcealedAsSensitive: false);
      fx.clipboard
        ..text = 'hunter2'
        ..concealed = true;
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(client.pushedClips, isEmpty);
      expect(client.pushed.single.$1.text, 'hunter2');
    });

    test('rich text goes as HTML; setting off sends the plain text',
        () async {
      fx.clipboard
        ..text = 'Bold'
        ..html = const ClipboardHtml(html: '<b>Bold</b>', plainText: 'Bold');
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(client.pushedClips.single.$1.isHtml, isTrue);

      settings = settings.copyWith(sendRichText: false);
      fx.clipboard
        ..text = 'Other'
        ..html =
            const ClipboardHtml(html: '<b>Other</b>', plainText: 'Other');
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(client.pushedClips, hasLength(1));
      expect(client.pushed.last.$1.isHtml, isFalse);
    });

    test('HTML too large falls back to the plain text', () async {
      fx.clipboard
        ..text = 'Bold'
        ..html = const ClipboardHtml(html: '<b>Bold</b>', plainText: 'Bold');
      client.failures['pushClip'] = ClipTooLargeException(1, 0);
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(client.pushedClips.single.$1.text, 'Bold');
      expect(client.pushedClips.single.$1.isHtml, isFalse);
    });
  });

  group('auto-receive', () {
    HistoryItem remote(String id,
            {SignatureStatus? signature, Duration? ttl}) =>
        clipItem(
            id: id,
            sender: 'Pixel 8',
            time: sampleNow,
            text: 'text $id',
            signature: signature,
            sensitiveTtl: ttl);

    test('invalid signature: never written', () async {
      final item = remote('bad', signature: SignatureStatus.invalid);
      expect(item.canAutoCopy, isFalse);
      expect(await sc.handleClipAdded(item), AutoReceiveOutcome.untrusted);
      expect(fx.clipboard.writes, isEmpty);
    });

    test('invalid signature found after fetching: never written', () async {
      final bare = clipItem(
          id: 'late',
          sender: 'Pixel 8',
          time: sampleNow,
          text: 'x',
          status: ClipItemStatus.encrypted);
      client.emit(client.state.copyWith(history: [
        remote('late', signature: SignatureStatus.invalid),
        ...client.state.history
      ]));
      client.pullPayload = ClipPayload.text('x');
      expect(await sc.handleClipAdded(bare), AutoReceiveOutcome.untrusted);
      expect(fx.clipboard.writes, isEmpty);
    });

    test('valid signature of a revoked device: never written', () async {
      final item = remote('rev', signature: SignatureStatus.revokedSender);
      expect(item.canAutoCopy, isFalse);
      expect(await sc.handleClipAdded(item), AutoReceiveOutcome.untrusted);
      expect(fx.clipboard.writes, isEmpty);
    });

    test('signature missing from a signing device: never written', () async {
      final item = remote('strip', signature: SignatureStatus.missing);
      expect(item.canAutoCopy, isFalse);
      expect(await sc.handleClipAdded(item), AutoReceiveOutcome.untrusted);
      expect(fx.clipboard.writes, isEmpty);
    });

    test('app locked: the notification shows no clip content', () async {
      var locked = true;
      sc = SyncCoordinator(
        client: client,
        services: fx.services,
        settings: () => settings.copyWith(notifications: true),
        l10n: () => lookupAppLocalizations(const Locale('ru')),
        clock: () => sampleNow,
        wiper: wiper,
        locked: () => locked,
      );
      fx.window.visible = false;
      await sc.handleClipAdded(remote('l1', signature: SignatureStatus.verified));
      expect(fx.notifications.shown.last.$2, isNot(contains('text l1')));
      expect(fx.notifications.shown.last.$2, contains('Новый клип'));
      locked = false;
      await sc.handleClipAdded(remote('l2', signature: SignatureStatus.verified));
      expect(fx.notifications.shown.last.$2, contains('text l2'));
    });

    test('verified clips are written as before', () async {
      final item = remote('ok', signature: SignatureStatus.verified);
      expect(await sc.handleClipAdded(item), AutoReceiveOutcome.written);
      expect(fx.clipboard.sensitiveWrites, [false]);
    });

    test('secret clips: sensitive write, wipe scheduled, no content in the '
        'notification', () async {
      settings = settings.copyWith(notifications: true);
      fx.window.visible = false;
      final item = remote('s', ttl: const Duration(minutes: 5));
      expect(await sc.handleClipAdded(item), AutoReceiveOutcome.written);
      expect(fx.clipboard.sensitiveWrites, [true]);
      expect(wiper.tracked, ['s']);
      expect(wipeDelays.single, const Duration(seconds: 60));
      final body = fx.notifications.shown.single.$2;
      expect(body, isNot(contains('text s')));
      expect(body, contains('Секретный клип'));
    });
  });
}
