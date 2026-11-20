import 'package:material_ui/material_ui.dart';

/// Display palette.
abstract final class Dash {
  static const Color bg = Color(0xFF030303);
  static const Color panel = Color(0xFF0B0B0C);
  static const Color stroke = Color(0xFF26262A);

  /// The main accent: Jeep red. (Named `ice` from the first palette.)
  static const Color ice = Color(0xFFE2212B);

  /// The second accent: a hotter red-orange for warnings and the tach.
  static const Color amber = Color(0xFFFF4A2E);
  static const Color red = Color(0xFFFF2D2D);
  static const Color green = Color(0xFF5CE68A);
  static const Color text = Color(0xFFF2F2F2);
  static const Color dim = Color(0xFF8B8B90);

  static TextStyle label([double size = 11, Color color = dim]) => TextStyle(
      color: color, fontSize: size, letterSpacing: 1.6, fontWeight: FontWeight.w600, height: 1.1);

  static TextStyle number(double size, [Color color = text]) => TextStyle(
      color: color,
      fontSize: size,
      fontWeight: FontWeight.w300,
      height: 1,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()]);
}
