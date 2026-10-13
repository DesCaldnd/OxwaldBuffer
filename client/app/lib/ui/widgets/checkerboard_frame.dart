import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/theme.dart';
import '../util/sized_image.dart';

/// Checkerboard background (`.checker`) for transparent images; the child
/// is centered and clipped. Use [CheckerboardFrame.image] for image bytes.
class CheckerboardFrame extends StatelessWidget {
  const CheckerboardFrame(
      {super.key, required this.child, this.height, this.radius = 10});

  /// Image `contain` with 12 px inset and 6 px radius.
  CheckerboardFrame.image(Uint8List bytes,
      {super.key, this.height, this.radius = 10, String? semanticLabel})
      : child = Padding(
          padding: const EdgeInsets.all(12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            // Decoded at the size of the frame, not of the photo.
            child: LayoutBuilder(
              builder: (context, box) => Image(
                  image: sizedMemoryImage(bytes,
                      width: box.maxWidth,
                      height: box.maxHeight,
                      devicePixelRatio: MediaQuery.devicePixelRatioOf(context)),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  semanticLabel: semanticLabel,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined)),
            ),
          ),
        );

  final Widget child;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(
        painter: _CheckerPainter(c.surface2, c.border),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Center(child: child),
        ),
      ),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  _CheckerPainter(this.a, this.b);
  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = a);
    final p = Paint()..color = b;
    const s = 8.0;
    for (var y = 0.0; y < size.height; y += s) {
      final odd = (y / s).round().isOdd;
      for (var x = odd ? s : 0.0; x < size.width; x += 2 * s) {
        canvas.drawRect(Rect.fromLTWH(x, y, s, s), p);
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter old) => old.a != a || old.b != b;
}
