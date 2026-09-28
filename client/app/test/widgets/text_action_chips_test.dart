import 'dart:convert';

import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/widgets/clip_card.dart';
import 'package:buffer_app/ui/widgets/text_action_chips.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

void main() {
  final ru = lookupAppLocalizations(const Locale('ru'));
  final en = lookupAppLocalizations(const Locale('en'));
  final now = sampleNow;

  group('chip specs', () {
    List<String> labels(String text,
            {bool canCall = true, AppLocalizations? l}) =>
        [
          for (final s in textActionChipSpecs(l ?? ru, detectTextActions(text),
              canCall: canCall))
            s.label
        ];

    test('one link, one phone, one code', () {
      expect(
          labels('Код 482913, звоните +7 912 345-67-89, '
              'детали https://example.com/a'),
          [
            'Открыть ссылку',
            'Позвонить',
            'Скопировать номер',
            'Скопировать код 482913',
          ]);
    });

    test('several links show the host; several phones the number', () {
      expect(labels('https://a.example.org и https://b.example.com'),
          ['Открыть a.example.org', 'Открыть b.example.com']);
      final two = labels('+7 912 345-67-89 или +7 495 123-45-67');
      expect(two.where((s) => s.startsWith('Позвонить +7')).length, 2);
    });

    test('no dialer: copy only (number in the label when ambiguous)', () {
      expect(labels('+7 912 345-67-89', canCall: false),
          ['Скопировать номер']);
      final two =
          labels('+7 912 345-67-89 или +7 495 123-45-67', canCall: false);
      expect(two, hasLength(2));
      expect(two.every((s) => s.startsWith('Скопировать номер +7')), isTrue);
    });

    test('english labels', () {
      expect(labels('Your code is 1234 https://x.org', l: en),
          ['Open link', 'Copy code 1234']);
    });

    test('cachedTextActions caches by text', () {
      final a = cachedTextActions('see https://x.org');
      expect(identical(cachedTextActions('see https://x.org'), a), isTrue);
      expect(cachedTextActions('nothing here'), isEmpty);
    });
  });

  group('TextActionRunner', () {
    late FakeBufferClient client;
    late RecordingUrlOpener opener;
    late ProviderContainer c;
    late MemoryClipboard cb;

    setUp(() {
      client = FakeBufferClient();
      opener = RecordingUrlOpener();
      final p = PlatformServices.noop();
      cb = p.clipboard as MemoryClipboard;
      c = ProviderContainer(
          overrides: fakeOverrides(
              client: client, urlOpener: opener, platform: p));
    });
    tearDown(() => c.dispose());

    TextActionRunner run() => c.read(textActionRunnerProvider);

    test('open: only safe schemes reach the opener', () async {
      expect((await run().open(Uri.parse('https://x.org'))).message,
          ActionMessage.opened);
      expect((await run().openHref(' mailto:a@b.c ')).ok, isTrue);
      final bad = await run().openHref('javascript:alert(1)');
      expect(bad.ok, isFalse);
      expect(bad.message, ActionMessage.openFailed);
      expect((await run().openHref('file:///etc/passwd')).ok, isFalse);
      expect((await run().openHref('http://[::1')).ok, isFalse);
      expect(opener.opened.map((u) => u.toString()),
          ['https://x.org', 'mailto:a@b.c']);
    });

    test('open failure is reported', () async {
      opener.result = false;
      final r = await run().open(Uri.parse('https://x.org'));
      expect(r.ok, isFalse);
      expect(r.message, ActionMessage.openFailed);
    });

    test('primary: link opens, phone dials, code copies', () async {
      final acts = detectTextActions(
          'Код: 5531 https://x.org/p +7 912 345-67-89');
      for (final a in acts) {
        await run().primary(a);
      }
      expect(opener.opened.map((u) => u.toString()),
          ['https://x.org/p', 'tel:+79123456789']);
      expect(cb.content!.text, '5531');
    });

    test('copy: only the value, remembered against auto-send', () async {
      final phone = detectTextActions('звоните 8 (912) 345-67-89').single;
      final r = await run().copy(phone);
      expect(r.message, ActionMessage.numberCopied);
      expect(cb.content!.text, phone.value);
      expect(utf8.decode(client.remembered.single), phone.value);
      final code = detectTextActions('Your code: 739201').single;
      expect((await run().copy(code)).message, ActionMessage.codeCopied);
      expect(cb.content!.text, '739201');
    });
  });

  group('widgets', () {
    late RecordingUrlOpener opener;
    setUp(() => opener = RecordingUrlOpener());

    Future<void> pumpCard(WidgetTester t, HistoryItem item,
            {bool desktop = true, bool mac = true}) =>
        pumpApp(t, SingleChildScrollView(child: ClipCard(item: item, now: now)),
            size: const Size(700, 600),
            overrides: fakeOverrides(
                urlOpener: opener,
                platform: PlatformServices.noop(desktop: desktop, mac: mac)));

    HistoryItem item(String text) =>
        clipItem(id: 'x', sender: 'Pixel 8', time: now, text: text);

    testWidgets('card: tapping «Открыть ссылку» opens the link', (t) async {
      await pumpCard(t, item('https://github.com/acme/buffer/pull/42/files'));
      await t.tap(find.text('Открыть ссылку'));
      await t.pump();
      expect(opener.opened.single.toString(),
          'https://github.com/acme/buffer/pull/42/files');
      // A successful open shows no toast.
      expect(find.text('Не удалось открыть'), findsNothing);
    });

    testWidgets('card: failed open shows a toast', (t) async {
      opener.result = false;
      await pumpCard(t, item('https://example.com'));
      await t.tap(find.text('Открыть ссылку'));
      await t.pump();
      await t.pump();
      expect(find.text(ru.toastOpenFailed), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('card: code chip copies the code with a toast', (t) async {
      await pumpCard(t, item('Код подтверждения: 482 913'));
      await t.tap(find.text('Скопировать код 482913'));
      await t.pump();
      await t.pump();
      expect(find.text(ru.toastCodeCopied), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('Windows/Linux desktop: no «Позвонить»', (t) async {
      await pumpCard(t, item('Мой номер +7 912 345-67-89'), mac: false);
      expect(find.text('Позвонить'), findsNothing);
      expect(find.text('Скопировать номер'), findsOneWidget);
      await pumpCard(t, item('Мой номер +7 912 345-67-89'), desktop: false);
      await t.tap(find.text('Позвонить'));
      await t.pump();
      expect(opener.opened.single.scheme, 'tel');
    });

    testWidgets('no chips for text without actions or images', (t) async {
      await pumpCard(t, item('Просто текст без ссылок'));
      expect(find.byType(TextActionChip), findsNothing);
      await pumpCard(t, sampleHistory()[1]);
      expect(find.byType(TextActionChip), findsNothing);
    });
  });

  componentGolden(
      'text_action_chips',
      () => Column(spacing: 12, children: [
            ClipCard(
                item: clipItem(
                    id: 'a',
                    sender: 'Pixel 8',
                    time: now,
                    text: 'Ваш код подтверждения: 482913. Вопросы: '
                        '+7 912 345-67-89, https://bank.example.ru/help'),
                now: now),
          ]),
      size: const Size(640, 330));
}
