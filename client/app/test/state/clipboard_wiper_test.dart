import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

/// Android 10+ without window focus: reads return nothing; the platform
/// knows whether its own secret is still the primary clip.
class _BackgroundAndroidClipboard extends MemoryClipboard
    implements OwnSecretClipboard {
  bool focused = false;

  /// Something else was copied since the secret was written.
  bool replaced = false;
  var ownClears = 0;

  @override
  Future<ClipPayload?> read({bool preferImage = true}) async =>
      focused ? content : null;

  @override
  Future<bool> clearOwnSecret() async {
    if (replaced) return false;
    ownClears++;
    await clear();
    return true;
  }
}

void main() {
  late MemoryClipboard cb;
  late ClipboardWiper w;
  late List<(Duration, void Function())> timers;

  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

  Future<void> fire() async {
    final (_, f) = timers.removeAt(0);
    f();
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    cb = MemoryClipboard();
    timers = [];
    w = ClipboardWiper(() => cb, timer: (d, f) {
      timers.add((d, f));
      return Timer(const Duration(days: 1), () {});
    });
  });
  tearDown(() => w.dispose());

  test('clears after the delay while the clipboard still holds it',
      () async {
    cb.content = ClipPayload.text('pa55');
    await w.track('a', bytes('pa55'), const Duration(seconds: 60));
    expect(timers.single.$1, const Duration(seconds: 60));
    expect(cb.clears, 0);
    await fire();
    expect(cb.clears, 1);
    expect(cb.content, isNull);
    expect(w.tracked, isEmpty);
  });

  test('never clears something the user copied meanwhile', () async {
    cb.content = ClipPayload.text('pa55');
    await w.track('a', bytes('pa55'), const Duration(seconds: 10));
    cb.content = ClipPayload.text('my own text');
    await fire();
    expect(cb.clears, 0);
    expect(cb.content!.text, 'my own text');
  });

  test('SENSITIVE_EXPIRED clears at once; other deletions do not', () async {
    cb.content = ClipPayload.text('pa55');
    await w.track('a', bytes('pa55'), const Duration(minutes: 5));
    w.onEvent(const ClipDeletedEvent(
        'a', ClipDeletedReason.CLIP_DELETED_REASON_USER));
    await Future<void>.delayed(Duration.zero);
    expect(cb.clears, 0);
    w.onEvent(const ClipDeletedEvent(
        'a', ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(cb.clears, 1);
  });

  test('untracked clips are ignored', () async {
    cb.content = ClipPayload.text('x');
    expect(await w.wipe('nope'), isFalse);
    expect(cb.clears, 0);
  });

  test('secretClearDelay = min(expiry left, setting)', () {
    final item = clipItem(
        id: 's',
        sender: 'x',
        time: sampleNow,
        text: 't',
        sensitiveTtl: const Duration(minutes: 5));
    const s = AppSettings();
    // received now + 5 min ttl → setting (60 s) wins.
    expect(secretClearDelay(item, s, sampleNow), const Duration(seconds: 60));
    expect(
        secretClearDelay(
            item, s, sampleNow.add(const Duration(minutes: 4, seconds: 30))),
        const Duration(seconds: 30));
    expect(
        secretClearDelay(item,
            s.copyWith(clipboardClearDelay: ClipboardClearDelay.s15), sampleNow),
        const Duration(seconds: 15));
  });

  test('the provider wipes on the client\'s SENSITIVE_EXPIRED event',
      () async {
    final client = FakeBufferClient();
    final p = PlatformServices.noop();
    final mem = p.clipboard as MemoryClipboard..content = ClipPayload.text('k');
    final c =
        ProviderContainer(overrides: fakeOverrides(client: client, platform: p));
    final wiper = c.read(clipboardWiperProvider);
    await wiper.track('k1', bytes('k'), const Duration(minutes: 1));
    client.emitEvent(const ClipDeletedEvent(
        'k1', ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(mem.clears, 1);
    c.dispose();
  });

  group('Android in the background (clipboard unreadable)', () {
    late _BackgroundAndroidClipboard bg;
    late ClipboardWiper aw;
    setUp(() {
      bg = _BackgroundAndroidClipboard()..content = ClipPayload.text('pa55');
      aw = ClipboardWiper(() => bg, timer: (d, f) {
        timers.add((d, f));
        return Timer(const Duration(days: 1), () {});
      });
    });
    tearDown(() => aw.dispose());

    test('the secret is still cleared', () async {
      await aw.track('a', bytes('pa55'), const Duration(seconds: 30));
      await fire();
      expect(bg.ownClears, 1);
      expect(bg.content, isNull);
      expect(aw.tracked, isEmpty);
    });

    test('something copied since is kept', () async {
      await aw.track('a', bytes('pa55'), const Duration(seconds: 30));
      bg
        ..content = ClipPayload.text('mine')
        ..replaced = true;
      await fire();
      expect(bg.clears, 0);
      expect(bg.content!.text, 'mine');
    });

    test('with focus the content is compared as before', () async {
      bg.focused = true;
      await aw.track('a', bytes('pa55'), const Duration(seconds: 30));
      await fire();
      expect(bg.ownClears, 0);
      expect(bg.clears, 1);
    });
  });
}
