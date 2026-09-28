import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_app/platform/clipboard_formats.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/text/rich_format.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

ClipPayload _html(String s) => ClipPayload(
    kind: ClipKind.CLIP_KIND_TEXT,
    mime: mimeTextHtml,
    bytes: Uint8List.fromList(utf8.encode(s)));

void main() {
  group('ClipboardHtml', () {
    test('null without HTML', () {
      expect(ClipboardHtml.of(), isNull);
      expect(ClipboardHtml.of(html: '  \n', plainText: 'x'), isNull);
    });

    test('keeps the clipboard plain text as fallback', () {
      final h = ClipboardHtml.of(html: '<b>Hi</b>', plainText: 'Hi there')!;
      expect(h.html, '<b>Hi</b>');
      expect(h.plainText, 'Hi there');
    });

    test('derives the fallback when the clipboard has no plain text', () {
      final h = ClipboardHtml.of(
          html: '<html><body><h1>T</h1><p>a<br>b</p></body></html>',
          plainText: '')!;
      expect(h.plainText, 'T\n\na\nb');
      expect(ClipboardHtml.of(html: '<i>x</i>')!.plainText, 'x');
    });

    test('toPayload is a text/html text clip', () {
      final p = ClipboardHtml.of(html: '<i>é</i>')!.toPayload();
      expect(p.kind, ClipKind.CLIP_KIND_TEXT);
      expect(p.mime, mimeTextHtml);
      expect(p.text, '<i>é</i>');
    });

    test('equality', () {
      const a = ClipboardHtml(html: 'h', plainText: 'p');
      expect(a, const ClipboardHtml(html: 'h', plainText: 'p'));
      expect(a.hashCode, const ClipboardHtml(html: 'h', plainText: 'p').hashCode);
      expect(a == const ClipboardHtml(html: 'h', plainText: 'q'), isFalse);
    });
  });

  group('ClipboardWriteData', () {
    test('HTML: html + plain fallback, echo is the plain text', () {
      final d = ClipboardWriteData.of(_html('<p>One</p><p>Two</p>'));
      expect(d.html, '<p>One</p><p>Two</p>');
      expect(d.plainText, 'One\n\nTwo');
      expect(utf8.decode(d.echoBytes), 'One\n\nTwo');
      expect(d.png, isNull);
      expect(d.jpeg, isNull);
    });

    test('Markdown and plain text: plain text only (the source)', () {
      final md = ClipPayload(
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: mimeTextMarkdown,
          bytes: Uint8List.fromList(utf8.encode('# T\n\n**b**')));
      final d = ClipboardWriteData.of(md);
      expect(d.plainText, '# T\n\n**b**');
      expect(d.html, isNull);
      expect(d.echoBytes, md.bytes);
      final plain = ClipPayload.text('x');
      expect(ClipboardWriteData.of(plain).plainText, 'x');
      expect(clipboardEchoBytes(plain), plain.bytes);
    });

    test('images: PNG or JPEG', () {
      final png = ClipPayload.image(Uint8List.fromList([1, 2]));
      final jpeg = ClipPayload.image(Uint8List.fromList([3]), mime: 'image/jpeg');
      expect(ClipboardWriteData.of(png).png, png.bytes);
      expect(ClipboardWriteData.of(png).jpeg, isNull);
      expect(ClipboardWriteData.of(jpeg).jpeg, jpeg.bytes);
      expect(ClipboardWriteData.of(jpeg).plainText, isNull);
      expect(clipboardEchoBytes(jpeg), jpeg.bytes);
    });
  });

  group('MemoryClipboard', () {
    test('HTML write stores plain text + html; snapshot exposes both',
        () async {
      final cb = MemoryClipboard();
      await cb.write(_html('<b>bold</b> text'));
      expect(cb.content!.text, 'bold text');
      expect(cb.html, const ClipboardHtml(html: '<b>bold</b> text', plainText: 'bold text'));
      final s = await cb.snapshot();
      expect(s.payload!.text, 'bold text');
      expect(s.html!.html, '<b>bold</b> text');
      await cb.write(ClipPayload.text('plain'));
      expect(cb.html, isNull);
      expect((await cb.snapshot()).html, isNull);
    });

    test('no html next to an image or when concealed', () async {
      final cb = MemoryClipboard()
        ..content = ClipPayload.image(Uint8List.fromList([1]))
        ..html = const ClipboardHtml(html: 'h', plainText: 'p');
      expect((await cb.snapshot()).html, isNull);
      cb
        ..content = ClipPayload.text('p')
        ..concealed = true;
      final s = await cb.snapshot(skipConcealed: true);
      expect(s.payload, isNull);
      expect(s.html, isNull);
      expect(s.concealed, isTrue);
    });
  });

  group('app state', () {
    late FakeBufferClient client;
    late MemoryClipboard cb;
    late ProviderContainer c;

    setUp(() {
      client = FakeBufferClient();
      final p = PlatformServices.noop(desktop: true);
      cb = p.clipboard as MemoryClipboard;
      c = ProviderContainer(
          overrides: fakeOverrides(client: client, platform: p));
    });
    tearDown(() => c.dispose());

    test('local clipboard exposes HTML to callers, keeps it after send',
        () async {
      cb
        ..content = ClipPayload.text('Hello')
        ..html = const ClipboardHtml(html: '<b>Hello</b>', plainText: 'Hello');
      final p = await c.read(localClipboardProvider.notifier).refresh();
      expect(p!.text, 'Hello');
      final local = c.read(localClipboardProvider);
      expect(local.html!.html, '<b>Hello</b>');
      expect(local.html!.toPayload().mime, mimeTextHtml);
      await c.read(clipActionsProvider.notifier).push();
      expect(c.read(localClipboardProvider).sent, isTrue);
      expect(c.read(localClipboardProvider).html, local.html);
    });

    test('pulling an HTML clip writes HTML, remembers the plain echo',
        () async {
      client.pullPayload = _html('<p>Hi <a href="https://x.org">x</a></p>');
      final r = await c.read(clipActionsProvider.notifier).pull('c1');
      expect(r.ok, isTrue);
      expect(cb.html!.html, '<p>Hi <a href="https://x.org">x</a></p>');
      expect(cb.content!.text, 'Hi x');
      expect(utf8.decode(client.remembered.single), 'Hi x');
    });
  });
}
