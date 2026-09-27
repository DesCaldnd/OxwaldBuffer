import 'package:flutter/material.dart';

/// Small circular spinner. Static when animations are disabled
/// (`MediaQuery.disableAnimations`, used by goldens and reduced motion).
class AppSpinner extends StatelessWidget {
  const AppSpinner({super.key, this.size = 16, this.stroke = 2, this.color});

  final double size;
  final double stroke;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        value: still ? .75 : null,
        strokeWidth: stroke,
        strokeCap: StrokeCap.round,
        color: color ?? DefaultTextStyle.of(context).style.color,
      ),
    );
  }
}
