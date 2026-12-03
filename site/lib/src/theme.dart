/// The site's look: colours, type and the theme built from them.
library;

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// The palette: a deep night-blue base with an electric cyan accent and a
/// warm counter-accent, taken from the landing page's scene.
abstract final class Palette {
  static const Color ink = Color(0xFF070B16);
  static const Color panel = Color(0xFF0E1424);
  static const Color raised = Color(0xFF151D33);
  static const Color line = Color(0x1FFFFFFF);
  static const Color text = Color(0xFFE8EDF7);
  static const Color dim = Color(0xFF9AA6BF);
  static const Color faint = Color(0xFF66728C);
  static const Color accent = Color(0xFF6FE3FF);
  static const Color warm = Color(0xFFFFA36B);
  static const Color pink = Color(0xFFFF7AD9);
  static const Color code = Color(0xFF0A1020);
}

abstract final class Type {
  static TextStyle sans({double size = 16, FontWeight weight = FontWeight.w400, Color color = Palette.text, double? height}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: weight, color: color, height: height);

  static TextStyle mono({double size = 13.5, Color color = Palette.text, FontWeight weight = FontWeight.w400}) =>
      GoogleFonts.jetBrainsMono(fontSize: size, color: color, height: 1.6, fontWeight: weight);

  static TextStyle display(double size) =>
      sans(size: size, weight: FontWeight.w800, height: 1.0).copyWith(letterSpacing: -size * 0.035);

  static TextStyle kicker(Color color) =>
      sans(size: 12, weight: FontWeight.w700, color: color).copyWith(letterSpacing: 3);
}

ThemeData siteTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    fontFamily: GoogleFonts.inter().fontFamily,
    useMaterial3: true,
    colorScheme: const ColorScheme.dark(
      primary: Palette.accent,
      secondary: Palette.warm,
      surface: Palette.panel,
      onSurface: Palette.text,
    ),
    scaffoldBackgroundColor: Palette.ink,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: Palette.text, displayColor: Palette.text),
    textSelectionTheme: const TextSelectionThemeData(selectionColor: Color(0x556FE3FF)),
    dividerColor: Palette.line,
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(const Color(0x33FFFFFF)),
      radius: const Radius.circular(4),
    ),
  );
}

/// Content width limits.
const double kMaxWidth = 1180;

/// Whether the layout is a phone's.
bool isNarrow(BuildContext context) => MediaQuery.sizeOf(context).width < 820;
