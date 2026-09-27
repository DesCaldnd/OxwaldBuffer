/// Spacing, radii, sizes and motion of design/DESIGN.md §2.3.
abstract final class Space {
  static const s4 = 4.0, s8 = 8.0, s12 = 12.0, s16 = 16.0, s20 = 20.0;
  static const s24 = 24.0, s32 = 32.0, s40 = 40.0;
}

abstract final class Radii {
  static const xs = 6.0, sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0;
  static const full = 999.0;
}

abstract final class Motion {
  static const hover = Duration(milliseconds: 150);
  static const sheet = Duration(milliseconds: 250);
  static const clipIn = Duration(milliseconds: 220);
  static const success = Duration(milliseconds: 1200);
  static const newHighlight = Duration(milliseconds: 1500);
  static const toast = Duration(milliseconds: 2500);
}

/// Width classes (DESIGN.md §3).
enum WidthClass { compact, medium, expanded }

WidthClass widthClassOf(double width) => width < 600
    ? WidthClass.compact
    : (width < 1024 ? WidthClass.medium : WidthClass.expanded);
