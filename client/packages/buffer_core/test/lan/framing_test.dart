import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/src/lan/framing.dart';
import 'package:test/test.dart';

void main() {
  test('encodeFrame: u32 big-endian length prefix', () {
    expect(encodeFrame([1, 2, 3]), [0, 0, 0, 3, 1, 2, 3]);
    expect(encodeFrame(const []), [0, 0, 0, 0]);
    expect(encodeFrame(Uint8List(300)).sublist(0, 4), [0, 0, 1, 44]);
  });

  test('reads frames split and merged arbitrarily across packets', () async {
    final ctl = StreamController<List<int>>();
    final r = FrameReader(ctl.stream);
    final all = [
      ...encodeFrame([1, 2, 3]),
      ...encodeFrame(const []),
      ...encodeFrame(List.generate(1000, (i) => i & 0xff)),
    ];
    // One byte, then a few bytes, then the rest.
    ctl.add(all.sublist(0, 1));
    ctl.add(all.sublist(1, 5));
    ctl.add(all.sublist(5));
    expect(await r.next(maxBytes: 4096), [1, 2, 3]);
    expect(await r.next(maxBytes: 4096), isEmpty);
    expect(await r.next(maxBytes: 4096), List.generate(1000, (i) => i & 0xff));
    await ctl.close();
    await expectLater(r.next(maxBytes: 10), throwsA(isA<FrameEofException>()));
  });

  test('a too large length prefix fails before the body arrives', () async {
    final ctl = StreamController<List<int>>();
    final r = FrameReader(ctl.stream);
    ctl.add([0x7f, 0xff, 0xff, 0xff]); // 2 GiB announced, no body
    await expectLater(
      r.next(maxBytes: 1024),
      throwsA(
        isA<FrameTooLargeException>().having(
          (e) => e.length,
          'length',
          0x7fffffff,
        ),
      ),
    );
    await r.cancel();
    await ctl.close();
  });

  test(
    'limit is per frame: small handshake frame, larger data frame',
    () async {
      final ctl = StreamController<List<int>>();
      final r = FrameReader(ctl.stream);
      ctl.add(encodeFrame(Uint8List(100)));
      ctl.add(encodeFrame(Uint8List(5000)));
      expect(await r.next(maxBytes: 100), hasLength(100));
      await expectLater(
        r.next(maxBytes: 4096),
        throwsA(isA<FrameTooLargeException>()),
      );
      await r.cancel();
      await ctl.close();
    },
  );

  test('truncated frame: EOF error', () async {
    final ctl = StreamController<List<int>>();
    final r = FrameReader(ctl.stream);
    ctl.add([0, 0, 0, 10, 1, 2]);
    await ctl.close();
    await expectLater(r.next(maxBytes: 100), throwsA(isA<FrameEofException>()));
  });

  test('slow peer: timeout', () async {
    final ctl = StreamController<List<int>>();
    final r = FrameReader(ctl.stream);
    ctl.add([0, 0, 0, 10, 1]);
    await expectLater(
      r.next(maxBytes: 100, timeout: const Duration(milliseconds: 50)),
      throwsA(isA<TimeoutException>()),
    );
    await r.cancel();
    await ctl.close();
  });

  test('stream errors surface', () async {
    final ctl = StreamController<List<int>>();
    final r = FrameReader(ctl.stream);
    ctl.addError(StateError('reset'));
    await expectLater(r.next(maxBytes: 100), throwsA(isA<StateError>()));
    await ctl.close();
  });

  test('source is paused while more than one frame is buffered', () async {
    final ctl = StreamController<List<int>>();
    final r = FrameReader(ctl.stream);
    for (var i = 0; i < 10; i++) {
      ctl.add(encodeFrame(Uint8List(4000)));
    }
    expect(await r.next(maxBytes: 4096), hasLength(4000));
    await Future<void>.delayed(Duration.zero);
    expect(ctl.isPaused, isTrue);
    for (var i = 0; i < 9; i++) {
      expect(await r.next(maxBytes: 4096), hasLength(4000));
    }
    await r.cancel();
    await ctl.close();
  });
}
