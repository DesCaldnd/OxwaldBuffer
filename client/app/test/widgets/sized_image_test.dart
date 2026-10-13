import 'dart:typed_data';

import 'package:buffer_app/ui/util/sized_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sample_images.dart';

/// PNG header claiming [w]×[h] (enough for `imageSizeOf`).
Uint8List pngOfSize(int w, int h) {
  final b = Uint8List(32);
  b.setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  ByteData.sublistView(b)
    ..setUint32(16, w)
    ..setUint32(20, h);
  return b;
}

void main() {
  test('a large image is decoded at the display size, keeping its ratio', () {
    final p = sizedMemoryImage(pngOfSize(4000, 3000),
        width: 40, height: 40, devicePixelRatio: 3, cover: true);
    expect(p, isA<ResizeImage>());
    final r = p as ResizeImage;
    // Cover: twice the 120 px box so the short side still fills it.
    expect((r.width, r.height), (240, 240));
    expect(r.policy, ResizeImagePolicy.fit);
    expect(r.allowUpscaling, isFalse);
    expect(r.imageProvider, isA<MemoryImage>());
  });

  test('contain: bounded by the box times the pixel ratio', () {
    final r = sizedMemoryImage(pngOfSize(4000, 3000),
        width: 300, height: 238, devicePixelRatio: 2) as ResizeImage;
    expect((r.width, r.height), (600, 476));
  });

  test('images within the bound and unbounded boxes are decoded as is', () {
    // sunsetPng is 160×100: fits 2 × 2 × 40 px.
    expect(
        sizedMemoryImage(sunsetPng,
            width: 40, height: 40, devicePixelRatio: 2, cover: true),
        isA<MemoryImage>());
    expect(
        sizedMemoryImage(pngOfSize(4000, 3000),
            width: 300, height: double.infinity, devicePixelRatio: 2),
        isA<MemoryImage>());
  });

  test('a pixel ratio below 1 never shrinks below the logical box', () {
    final r = sizedMemoryImage(pngOfSize(4000, 3000),
        width: 100, height: 100, devicePixelRatio: .5) as ResizeImage;
    expect((r.width, r.height), (100, 100));
  });
}
