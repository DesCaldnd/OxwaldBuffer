import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../flutter_test_config.dart';

class _Recording extends GoldenFileComparator {
  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async => false;

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) async {}

  @override
  Uri getTestUri(Uri key, int? version) => Uri.parse('v$version/$key');
}

/// 100×100 white PNG with [dots] black pixels in the first row.
Future<Uint8List> _png(int dots) async {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec)
    ..drawRect(const ui.Rect.fromLTWH(0, 0, 100, 100),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  for (var i = 0; i < dots; i++) {
    canvas.drawRect(ui.Rect.fromLTWH(i.toDouble(), 0, 1, 1),
        ui.Paint()..color = const ui.Color(0xFF000000));
  }
  final img = await rec.endRecording().toImage(100, 100);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  final c = MacOSOnlyGoldenComparator(_Recording());
  final img = Uint8List(4);
  final uri = Uri.parse('goldens/x.png');

  test('off macOS every image matches', () async {
    expect(await c.compare(img, uri), isTrue);
  });

  test('off macOS goldens are not rewritten', () {
    expect(() => c.update(uri, img), throwsUnsupportedError);
  });

  test('versioned golden names come from the delegate', () {
    expect(c.getTestUri(uri, 2), Uri.parse('v2/goldens/x.png'));
  });

  testWidgets('tolerant comparator: small diffs pass, larger ones fail',
      (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('golden_tol');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/g.png').writeAsBytes(await _png(0));
      // 10 000 px image, 0.1 % tolerance = 10 px.
      final t = TolerantGoldenComparator(
          Uri.file('${dir.path}/x_test.dart'), ciGoldenTolerance);
      final golden = Uri.parse('g.png');
      expect(await t.compare(await _png(0), golden), isTrue);
      expect(await t.compare(await _png(10), golden), isTrue);
      await expectLater(
          t.compare(await _png(11), golden), throwsA(isA<FlutterError>()));
    });
  });
}
