import 'dart:typed_data';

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
}
