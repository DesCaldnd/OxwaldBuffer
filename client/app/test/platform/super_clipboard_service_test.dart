import 'package:buffer_app/platform/android_clipboard.dart';
import 'package:buffer_app/platform/platform_interfaces.dart';
import 'package:buffer_app/platform/super_clipboard_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// super_clipboard's view of the clipboard; a format set to an [Exception]
/// throws when read.
class _FakeRead implements ClipboardFormatsRead {
  _FakeRead({this.text, this.htmlText, this.pngBytes, this.isConcealed});
  final Object? text, htmlText, pngBytes, isConcealed;

  Future<T?> _get<T>(Object? v) async {
    if (v is Exception) throw v;
    return v as T?;
  }

  @override
  Future<bool> concealed() async => await _get<bool>(isConcealed) ?? false;
  @override
  Future<Uint8List?> png() => _get(pngBytes);
  @override
  Future<Uint8List?> jpeg() async => null;
  @override
  Future<String?> plainText() => _get(text);
  @override
  Future<String?> html() => _get(htmlText);
}

/// The `app.buffer/clipboard` channel: [reads] are returned in order (the
/// last one repeats); an [Exception] entry throws.
class _FakeAndroid implements AndroidClipboard {
  _FakeAndroid(this.reads);
  final List<Object> reads;
  var readCalls = 0;

  @override
  Future<AndroidClipText> readText() async {
    final r = reads[readCalls < reads.length ? readCalls : reads.length - 1];
    readCalls++;
    if (r is Exception) throw r;
    return r as AndroidClipText;
  }

  @override
  Future<bool> isSensitive() async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Like super_native_extensions on a `Spanned` clip text (Telegram).
final _jni = Exception('JNI: expected java.lang.String');

void main() {
  late List<Duration> delays;

  SuperClipboardService service(ClipboardFormatsRead? read,
      {AndroidClipboard? android}) {
    return SuperClipboardService(
        android: android,
        reader: () async => read,
        delay: (d) async => delays.add(d));
  }

  setUp(() => delays = []);

  test('plain text read normally', () async {
    final s = service(_FakeRead(text: 'hello'));
    final snap = await s.snapshot();
    expect(snap.payload!.text, 'hello');
    expect(snap.html, isNull);
  });

  test('plainText read throws → Android native text is used', () async {
    final a = _FakeAndroid(
        [const AndroidClipText(text: 'из Telegram', html: '<b>из</b>')]);
    final s = service(_FakeRead(text: _jni), android: a);
    final snap = await s.snapshot();
    expect(snap.payload!.text, 'из Telegram');
    expect(snap.html!.html, '<b>из</b>');
    expect(snap.html!.plainText, 'из Telegram');
    expect(await s.read(), isNotNull);
  });

  test('the whole super_clipboard read throws → native text', () async {
    final a = _FakeAndroid([const AndroidClipText(text: 'x')]);
    final s = SuperClipboardService(
        android: a, reader: () async => throw _jni, delay: (_) async {});
    expect((await s.snapshot()).payload!.text, 'x');
  });

  test('only HTML present → plain text derived from it', () async {
    final s = service(_FakeRead(htmlText: '<p>Hello <b>world</b></p>'));
    final snap = await s.snapshot();
    expect(snap.payload!.text, 'Hello world');
    expect(snap.html!.html, '<p>Hello <b>world</b></p>');
  });

  test('HTML read failing does not lose the plain text', () async {
    final s = service(_FakeRead(text: 'plain', htmlText: _jni));
    final snap = await s.snapshot();
    expect(snap.payload!.text, 'plain');
    expect(snap.html, isNull);
  });

  test('image read failing does not lose the text', () async {
    final s = service(_FakeRead(text: 'plain', pngBytes: _jni));
    expect((await s.snapshot()).payload!.text, 'plain');
  });

  test('no window focus → one retry after focusRetry', () async {
    final a = _FakeAndroid([
      const AndroidClipText(focused: false),
      const AndroidClipText(text: 'later'),
    ]);
    final s = service(_FakeRead(), android: a);
    final snap = await s.snapshot();
    expect(snap.payload!.text, 'later');
    expect(a.readCalls, 2);
    expect(delays, [s.focusRetry]);
  });

  test('still no focus after the retry → ClipboardReadException', () async {
    final a = _FakeAndroid([const AndroidClipText(focused: false)]);
    final s = service(_FakeRead(), android: a);
    await expectLater(s.snapshot(), throwsA(isA<ClipboardReadException>()));
    expect(a.readCalls, 2);
    expect(delays, hasLength(1));
    // read() (ClipboardWiper) does not wait and reports "nothing readable".
    expect(await s.read(), isNull);
  });

  test('every read failing → ClipboardReadException, not empty', () async {
    final a = _FakeAndroid([Exception('channel')]);
    final s = service(_FakeRead(text: _jni), android: a);
    await expectLater(
        s.snapshot(),
        throwsA(isA<ClipboardReadException>()
            .having((e) => e.cause, 'cause', isNotNull)));
    expect(delays, isEmpty);
  });

  test('truly empty clipboard → null payload, no error', () async {
    final a = _FakeAndroid([const AndroidClipText()]);
    final s = service(_FakeRead(), android: a);
    final snap = await s.snapshot();
    expect(snap.payload, isNull);
    expect(delays, isEmpty);
  });

  test('native read sees an empty clip → text read failure is moot',
      () async {
    final a = _FakeAndroid([const AndroidClipText()]);
    final s = service(_FakeRead(text: _jni), android: a);
    expect((await s.snapshot()).payload, isNull);
  });

  test('desktop (no Android channel): failing text read throws', () async {
    final s = service(_FakeRead(text: _jni));
    await expectLater(s.snapshot(), throwsA(isA<ClipboardReadException>()));
  });

  test('image preferred over text; text preferred when asked', () async {
    final png = Uint8List.fromList([1, 2, 3]);
    final s = service(_FakeRead(text: 't', pngBytes: png));
    expect((await s.snapshot()).payload!.isImage, isTrue);
    expect((await s.snapshot(preferImage: false)).payload!.text, 't');
  });

  test('AndroidClipboard.readText decodes the channel reply', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const ch = MethodChannel('test/clipboard');
    final replies = <Object?>[
      {'focused': true, 'text': 't', 'html': '<i>t</i>'},
      {'focused': false},
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      expect(call.method, 'readText');
      return replies.removeAt(0);
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null));
    final a = AndroidClipboard(ch);
    final r1 = await a.readText();
    expect((r1.text, r1.html, r1.focused), ('t', '<i>t</i>', true));
    final r2 = await a.readText();
    expect((r2.text, r2.html, r2.focused), (null, null, false));
  });

  test('concealed content is skipped without reading', () async {
    final s = service(_FakeRead(text: _jni, isConcealed: true));
    final snap = await s.snapshot(skipConcealed: true);
    expect(snap.concealed, isTrue);
    expect(snap.payload, isNull);
  });
}
