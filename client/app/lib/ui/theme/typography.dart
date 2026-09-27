import 'package:flutter/material.dart';

const interFamily = 'Inter';
const monoFamily = 'JetBrainsMono';
const _fallback = ['.AppleSystemUIFont', 'Segoe UI', 'Roboto', 'sans-serif'];
const _monoFallback = ['Menlo', 'Consolas', 'monospace'];

/// Text styles of design/DESIGN.md §2.2 (colors applied by the theme).
@immutable
class BufferText extends ThemeExtension<BufferText> {
  const BufferText({
    required this.display,
    required this.title,
    required this.titleSm,
    required this.body,
    required this.bodySm,
    required this.label,
    required this.caption,
    required this.mono,
    required this.actionLabel,
  });

  final TextStyle display, title, titleSm, body, bodySm, label, caption, mono;
  final TextStyle actionLabel;

  static TextStyle _s(double size, double height, FontWeight w, Color c) =>
      TextStyle(
        fontFamily: interFamily,
        fontFamilyFallback: _fallback,
        fontSize: size,
        height: height / size,
        fontWeight: w,
        color: c,
        letterSpacing: 0,
      );

  factory BufferText.of(Color text, Color text2, Color text3) => BufferText(
        display: _s(28, 34, FontWeight.w700, text),
        title: _s(20, 28, FontWeight.w600, text),
        titleSm: _s(16, 22, FontWeight.w600, text),
        body: _s(15, 22, FontWeight.w400, text),
        bodySm: _s(13, 18, FontWeight.w400, text2),
        label: _s(13, 16, FontWeight.w600, text),
        caption: _s(11, 14, FontWeight.w600, text3).copyWith(letterSpacing: .66),
        mono: const TextStyle(
          fontFamily: monoFamily,
          fontFamilyFallback: _monoFallback,
          fontSize: 13,
          height: 18 / 13,
          fontWeight: FontWeight.w500,
        ).copyWith(color: text),
        actionLabel: _s(17, 22, FontWeight.w600, text),
      );

  @override
  BufferText copyWith() => this;

  @override
  BufferText lerp(ThemeExtension<BufferText>? other, double t) =>
      t < .5 || other is! BufferText ? this : other;
}
