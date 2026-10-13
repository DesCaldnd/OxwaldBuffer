import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'image_size.dart';

/// Clip image bytes decoded at (about) the resolution they are shown at.
///
/// `Image.memory` decodes at full size: a 40 px history thumbnail of a
/// 12 MP photo becomes a ~48 MB bitmap in the image cache (100 MB by
/// default) plus a texture upload, for every such clip in the list — slow
/// first frames, cache thrashing and re-decodes while scrolling. Here the
/// codec downsamples while decoding instead: the result fits within
/// [width] × [height] logical pixels times [devicePixelRatio], keeping the
/// aspect ratio; never upscaled. For `BoxFit.cover` boxes pass [cover]:
/// the bound is doubled so the shorter side still fills the box for
/// aspect ratios up to 2:1.
///
/// Images already within the bound (header size, either orientation) are
/// decoded as they are.
ImageProvider sizedMemoryImage(
  Uint8List bytes, {
  required double width,
  required double height,
  required double devicePixelRatio,
  bool cover = false,
}) {
  final image = MemoryImage(bytes);
  if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
    return image;
  }
  final k = math.max(devicePixelRatio, 1.0) * (cover ? 2 : 1);
  final w = (width * k).ceil(), h = (height * k).ceil();
  final size = imageSizeOf(bytes);
  if (size != null && math.max(size.$1, size.$2) <= math.min(w, h)) {
    return image;
  }
  return ResizeImage(image,
      width: w,
      height: h,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false);
}
