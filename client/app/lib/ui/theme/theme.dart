import 'package:flutter/material.dart';
import 'package:oxwald_design/oxwald_design.dart';

import 'colors.dart';
import 'tokens.dart';
import 'typography.dart';

export 'colors.dart';
export 'tokens.dart';
export 'typography.dart';

/// Material theme assembled by hand from the tokens (not `fromSeed`).
ThemeData buildTheme(Brightness brightness, {bool ecosystem = false}) {
  if (ecosystem) {
    final theme = brightness == Brightness.dark ? OxwaldTheme.dark() : OxwaldTheme.light();
    final palette = theme.extension<OxwaldColors>()!;
    final accent = theme.extension<OxwaldAccentTheme>()!;
    final colors = BufferColors(
        bg: palette.bg, surface: palette.surface1, surface2: palette.surface2,
        border: palette.divider, text: palette.textPrimary,
        text2: palette.textSecondary, text3: palette.textTertiary,
        primary: accent.accent, onPrimary: accent.onAccent,
        primarySoft: accent.accentTint, onPrimarySoft: accent.accentLight,
        success: palette.ok, warning: palette.warn, danger: palette.danger,
        successSoft: palette.okTint, warningSoft: palette.warnTint,
        dangerSoft: palette.dangerTint, scrim: palette.scrim,
        toastBg: palette.toastBg, toastFg: palette.toastFg,
        isDark: brightness == Brightness.dark);
    return theme.copyWith(extensions: [
      ...theme.extensions.values, colors,
      BufferText.of(colors.text, colors.text2, colors.text3),
    ]);
  }
  final c = brightness == Brightness.dark ? BufferColors.dark : BufferColors.light;
  final t = BufferText.of(c.text, c.text2, c.text3);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.primary,
    onPrimary: c.onPrimary,
    primaryContainer: c.primarySoft,
    onPrimaryContainer: c.onPrimarySoft,
    secondary: c.primary,
    onSecondary: c.onPrimary,
    secondaryContainer: c.primarySoft,
    onSecondaryContainer: c.onPrimarySoft,
    error: c.danger,
    onError: Colors.white,
    errorContainer: c.dangerSoft,
    onErrorContainer: c.danger,
    surface: c.surface,
    onSurface: c.text,
    onSurfaceVariant: c.text2,
    surfaceContainerLowest: c.bg,
    surfaceContainerLow: c.bg,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.surface2,
    surfaceContainerHighest: c.surface2,
    outline: c.border,
    outlineVariant: c.border,
    shadow: Colors.black,
    scrim: c.scrim,
    inverseSurface: c.toastBg,
    onInverseSurface: c.toastFg,
    inversePrimary: c.primarySoft,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    fontFamily: interFamily,
    dividerColor: c.border,
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    splashFactory: NoSplash.splashFactory,
    textTheme: TextTheme(
      displaySmall: t.display,
      titleLarge: t.title,
      titleMedium: t.titleSm,
      bodyLarge: t.body,
      bodyMedium: t.body,
      bodySmall: t.bodySm,
      labelLarge: t.label,
      labelSmall: t.caption,
    ),
    extensions: [c, t],
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      barrierColor: c.scrim,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: c.scrim,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: c.border)),
      textStyle: t.body.copyWith(fontSize: 14),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
          color: c.toastBg, borderRadius: BorderRadius.circular(Radii.xs)),
      textStyle: t.bodySm.copyWith(color: c.toastFg),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.primary,
      selectionColor: c.primary.withValues(alpha: .22),
    ),
  );
}

extension BufferThemeX on BuildContext {
  BufferColors get colors => Theme.of(this).extension<BufferColors>()!;
  BufferText get texts => Theme.of(this).extension<BufferText>()!;
  WidthClass get widthClass => widthClassOf(MediaQuery.sizeOf(this).width);
  bool get isCompact => widthClass == WidthClass.compact;
}
