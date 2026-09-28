import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_app/desktop/sync_coordinator.dart';
import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/state/settings.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import 'desktop_fakes.dart';

void main() {
  late RecordingClient client;
  late DesktopFakes fx;
  late AppSettings settings;
  late DateTime now;
  late SyncCoordinator sc;

  SyncCoordinator make({bool desktop = true}) {
    fx = DesktopFakes(desktop: desktop);
    return SyncCoordinator(
      client: client,
      services: fx.services,
      settings: () => settings,
      l10n: () => lookupAppLocalizations(const Locale('ru')),
      clock: () => now,
    );
  }

  HistoryItem remote(String id, {String? text, bool withPayload = true}) =>
      clipItem(
        id: id,
        sender: 'Pixel 8',
        time: sampleNow,
        text: text ?? 'clip $id',
        status: withPayload ? ClipItemStatus.ready : ClipItemStatus.encrypted,
      );

  setUp(() {
    client = RecordingClient();
    settings = const AppSettings(notifications: false);
    now = sampleNow;
    sc = make();
  });

  group('auto-send', () {
    test('sends a new clipboard text with auto flag', () async {
      fx.clipboard.text = 'hello';
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(client.pushed.single.$1.text, 'hello');
      expect(client.pushed.single.$2, isTrue);
    });

    test('disabled / paused do nothing; resumes after pause ends', () async {
      fx.clipboard.text = 'x';
      settings = settings.copyWith(autoSend: false);
      expect(await sc.handleClipboardChange(), AutoSendOutcome.disabled);
      settings = settings.copyWith(
          autoSend: true, pausedUntil: now.add(const Duration(minutes: 5)));
      expect(await sc.handleClipboardChange(), AutoSendOutcome.paused);
      expect(client.pushed, isEmpty);
      now = now.add(const Duration(minutes: 5, seconds: 1));
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
    });

    test('format preference: image vs text', () async {
      fx.clipboard
        ..text = 'caption'
        ..image = Uint8List.fromList([1, 2, 3]);
      await sc.handleClipboardChange();
      expect(client.pushed.last.$1.isImage, isTrue);
      expect(fx.clipboard.reads.last, isTrue);

      settings = settings.copyWith(preferImage: false);
      await sc.handleClipboardChange();
      expect(client.pushed.last.$1.text, 'caption');
      expect(fx.clipboard.reads.last, isFalse);
    });

    test('skips password-manager (concealed) content when enabled', () async {
      fx.clipboard
        ..text = 'hunter2'
        ..concealed = true;
      expect(await sc.handleClipboardChange(), AutoSendOutcome.concealed);
      expect(fx.clipboard.reads, isEmpty, reason: 'content not even read');
      settings = settings.copyWith(skipPasswordManagers: false);
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
    });

    test('same content twice is sent once', () async {
      fx.clipboard.text = 'same';
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(await sc.handleClipboardChange(), AutoSendOutcome.known);
      fx.clipboard.text = 'other';
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(client.pushed, hasLength(2));
    });

    test('empty clipboard and not-ready namespace are skipped', () async {
      expect(await sc.handleClipboardChange(), AutoSendOutcome.empty);
      client.emit(Samples.waitingKey());
      fx.clipboard.text = 'x';
      expect(await sc.handleClipboardChange(), AutoSendOutcome.notReady);
      client.emit(Samples.sessionExpired());
      expect(await sc.handleClipboardChange(), AutoSendOutcome.notReady);
      expect(client.pushed, isEmpty);
    });

    test('push failure sets lastError, next success clears it', () async {
      fx.clipboard.text = 'a';
      client.failures['push'] = ServerUnavailableException('down');
      expect(await sc.handleClipboardChange(), AutoSendOutcome.failed);
      expect(sc.lastError, isNotNull);
      fx.clipboard.text = 'b';
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
      expect(sc.lastError, isNull);
    });

    test('queued / duplicate results are reported', () async {
      fx.clipboard.text = 'q';
      client.pushResult = PushResult.queued;
      expect(await sc.handleClipboardChange(), AutoSendOutcome.queued);
      fx.clipboard.text = 'd';
      client.pushResult = PushResult.duplicate;
      expect(await sc.handleClipboardChange(), AutoSendOutcome.duplicate);
    });
  });

  group('auto-receive', () {
    test('writes a clip from another device into the clipboard', () async {
      expect(await sc.handleClipAdded(remote('r1', text: 'from phone')),
          AutoReceiveOutcome.written);
      expect(fx.clipboard.writes.single.text, 'from phone');
      expect(client.remembered.single, fx.clipboard.writes.single.bytes);
    });

    test('HTML clip: loop guard remembers its plain-text echo', () async {
      final item = clipItem(
          id: 'h1',
          sender: 'Pixel 8',
          time: sampleNow,
          text: '<p>Hello <b>world</b></p>',
          mime: 'text/html; charset=utf-8');
      expect(await sc.handleClipAdded(item), AutoReceiveOutcome.written);
      expect(fx.clipboard.writes.single.mime, 'text/html; charset=utf-8');
      expect(utf8.decode(client.remembered.single), 'Hello world');
    });

    test('fetches the payload when not decrypted yet', () async {
      client.pullPayload = ClipPayload.text('fetched');
      expect(await sc.handleClipAdded(remote('r2', withPayload: false)),
          AutoReceiveOutcome.written);
      expect(client.calls, contains('pull:r2'));
      expect(fx.clipboard.text, 'fetched');
    });

    test('own clips, disabled and paused are not written', () async {
      final own = clipItem(
          id: 'o', sender: 'me', time: sampleNow, text: 'x', fromSelf: true);
      expect(await sc.handleClipAdded(own), AutoReceiveOutcome.fromSelf);
      settings = settings.copyWith(autoReceive: false);
      expect(await sc.handleClipAdded(remote('a')), AutoReceiveOutcome.disabled);
      settings = settings.copyWith(
          autoReceive: true, pausedUntil: now.add(const Duration(minutes: 15)));
      expect(await sc.handleClipAdded(remote('b')), AutoReceiveOutcome.paused);
      expect(fx.clipboard.writes, isEmpty);
    });

    test('replayed (stale) clips are never auto-written', () async {
      final notes = fx.notifications;
      settings = settings.copyWith(notifications: true);
      fx.window.visible = false;
      final r = remote('old', text: 'replayed').copyWith(isReplay: true);
      expect(await sc.handleClipAdded(r), AutoReceiveOutcome.replay);
      expect(fx.clipboard.writes, isEmpty);
      expect(client.calls, isNot(contains('pull:old')));
      expect(notes.shown, isEmpty);
    });

    test('namespace switch while fetching drops the clip', () async {
      client
        ..delay = const Duration(milliseconds: 20)
        ..pullPayload = ClipPayload.text('old ns');
      final f = sc.handleClipAdded(remote('r3', withPayload: false));
      client.emit(Samples.home(activeId: 'ns-work'));
      expect(await f, AutoReceiveOutcome.stale);
      expect(fx.clipboard.writes, isEmpty);
    });

    test('a newer clip supersedes an in-flight older one', () async {
      client
        ..delay = const Duration(milliseconds: 20)
        ..pullPayload = ClipPayload.text('older');
      final older = sc.handleClipAdded(remote('r4', withPayload: false));
      final newer = sc.handleClipAdded(remote('r5', text: 'newer'));
      expect(await newer, AutoReceiveOutcome.written);
      expect(await older, AutoReceiveOutcome.stale);
      expect(fx.clipboard.text, 'newer');
    });
  });

  group('loop protection', () {
    test('echo of our own write is ignored within 300 ms, then by hash',
        () async {
      await sc.handleClipAdded(remote('r6', text: 'incoming'));
      now = now.add(const Duration(milliseconds: 100));
      expect(await sc.handleClipboardChange(), AutoSendOutcome.echo);
      now = now.add(const Duration(milliseconds: 400));
      expect(await sc.handleClipboardChange(), AutoSendOutcome.known);
      expect(client.pushed, isEmpty);
      fx.clipboard.text = 'user copied';
      expect(await sc.handleClipboardChange(), AutoSendOutcome.sent);
    });

    test('watcher events drive auto-send after start()', () async {
      await sc.start();
      expect(fx.watcher.started, isTrue);
      fx.clipboard.text = 'via watcher';
      fx.watcher.ctl.add(null);
      await pump();
      expect(client.pushed.single.$1.text, 'via watcher');

      client.emitEvent(ClipAddedEvent(remote('r7', text: 'via event')));
      await pump(10);
      expect(fx.clipboard.text, 'via event');
      await sc.stop();
      expect(fx.watcher.started, isFalse);
    });

    test('start() is a no-op on non-desktop platforms', () async {
      sc = make(desktop: false);
      await sc.start();
      expect(sc.isRunning, isFalse);
      expect(fx.watcher.started, isFalse);
    });
  });

  group('notifications (S15)', () {
    test('shown when enabled and window hidden', () async {
      settings = settings.copyWith(notifications: true);
      fx.window.visible = false;
      await sc.handleClipAdded(remote('n1', text: 'Привет!\nвторая строка'));
      final (title, body) = fx.notifications.shown.single;
      expect(title, 'Семья · Pixel 8');
      expect(body, 'Привет! — уже в буфере, нажмите ⌘V');
    });

    test('image clip without auto-receive: plain «Изображение»', () async {
      settings = settings.copyWith(notifications: true, autoReceive: false);
      fx.window.visible = false;
      client.failures['pull'] = ServerUnavailableException('x');
      final img = clipItem(
          id: 'n2',
          sender: 'Pixel 8',
          time: sampleNow,
          image: const [1, 2],
          status: ClipItemStatus.encrypted);
      await sc.handleClipAdded(img);
      expect(fx.notifications.shown.single.$2, 'Изображение');
    });

    test('not shown when window visible or disabled', () async {
      settings = settings.copyWith(notifications: true);
      await sc.handleClipAdded(remote('n3'));
      settings = settings.copyWith(notifications: false);
      fx.window.visible = false;
      await sc.handleClipAdded(remote('n4'));
      expect(fx.notifications.shown, isEmpty);
    });
  });
}
