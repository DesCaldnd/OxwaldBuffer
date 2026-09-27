import 'package:buffer_core/buffer_core.dart' show NamespaceColor;
import 'package:flutter/material.dart';

/// Color tokens of design/DESIGN.md §2.1.
@immutable
class BufferColors extends ThemeExtension<BufferColors> {
  const BufferColors({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.border,
    required this.text,
    required this.text2,
    required this.text3,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.onPrimarySoft,
    required this.success,
    required this.warning,
    required this.danger,
    required this.successSoft,
    required this.warningSoft,
    required this.dangerSoft,
    required this.scrim,
    required this.toastBg,
    required this.toastFg,
    required this.isDark,
  });

  final Color bg, surface, surface2, border, text, text2, text3;
  final Color primary, onPrimary, primarySoft, onPrimarySoft;
  final Color success, warning, danger, successSoft, warningSoft, dangerSoft;
  final Color scrim, toastBg, toastFg;
  final bool isDark;

  static const light = BufferColors(
    bg: Color(0xFFF5F6F8),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF0F4),
    border: Color(0xFFE0E3EA),
    text: Color(0xFF12151C),
    text2: Color(0xFF5A6172),
    text3: Color(0xFF8A91A1),
    primary: Color(0xFF4450E6),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFFE8EAFD),
    onPrimarySoft: Color(0xFF2B35B8),
    success: Color(0xFF1E9E5A),
    warning: Color(0xFFD97706),
    danger: Color(0xFFDC2626),
    successSoft: Color(0xFFE3F6EC),
    warningSoft: Color(0xFFFDF1E0),
    dangerSoft: Color(0xFFFDE8E8),
    scrim: Color(0x7312151C),
    toastBg: Color(0xFF12151C),
    toastFg: Color(0xFFF5F6F8),
    isDark: false,
  );

  static const dark = BufferColors(
    bg: Color(0xFF0D0F14),
    surface: Color(0xFF161920),
    surface2: Color(0xFF1D212B),
    border: Color(0xFF2A2F3B),
    text: Color(0xFFE8EBF1),
    text2: Color(0xFFA2A9B8),
    text3: Color(0xFF6F7686),
    primary: Color(0xFF7C86FF),
    onPrimary: Color(0xFF0D0F14),
    primarySoft: Color(0xFF23284F),
    onPrimarySoft: Color(0xFFC9CDFF),
    success: Color(0xFF3DD68C),
    warning: Color(0xFFF5A524),
    danger: Color(0xFFF87171),
    successSoft: Color(0xFF12301F),
    warningSoft: Color(0xFF35270F),
    dangerSoft: Color(0xFF3A1717),
    scrim: Color(0x99000000),
    toastBg: Color(0xFF2B303C),
    toastFg: Color(0xFFE8EBF1),
    isDark: true,
  );

  static const _ns = {
    NamespaceColor.indigo: Color(0xFF4450E6),
    NamespaceColor.teal: Color(0xFF0E9F9A),
    NamespaceColor.amber: Color(0xFFE59400),
    NamespaceColor.rose: Color(0xFFE11D48),
    NamespaceColor.violet: Color(0xFF8B5CF6),
    NamespaceColor.green: Color(0xFF22A06B),
    NamespaceColor.sky: Color(0xFF0EA5E9),
    NamespaceColor.slate: Color(0xFF64748B),
  };

  /// Namespace color; lightened 12 % in the dark theme.
  Color namespace(NamespaceColor c) {
    final base = _ns[c]!;
    return isDark ? Color.lerp(base, Colors.white, .12)! : base;
  }

  /// Light-theme e1 shadow (dark theme uses the border instead).
  List<BoxShadow> get e1 => isDark
      ? const []
      : const [
          BoxShadow(color: Color(0x0F12151C), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(color: Color(0x0A12151C), blurRadius: 1, offset: Offset(0, 1)),
        ];

  List<BoxShadow> get e2 => isDark
      ? const [BoxShadow(color: Color(0x80000000), blurRadius: 32, offset: Offset(0, 12))]
      : const [BoxShadow(color: Color(0x1F12151C), blurRadius: 24, offset: Offset(0, 8))];

  @override
  BufferColors copyWith() => this;

  @override
  BufferColors lerp(ThemeExtension<BufferColors>? other, double t) =>
      t < .5 || other is! BufferColors ? this : other;
}
