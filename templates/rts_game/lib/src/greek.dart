/// Greek-looking ornament for the RTS Game UI, drawn as vectors (no font
/// needed):
///
///  * [GreekInscription]: words in carved stone capitals with a Greek look
///    (a diamond O, a triangular P, a zigzag S), as on the RTS GAME title,
///  * [GreekKeyBand]: a running meander (Greek key) frieze,
///  * [RtsMarble]: the off-white marble and terracotta palette they sit on.
///
/// The painters work on any [Canvas], so the icon and launch-screen tool
/// (`tool/make_icon.dart`) draws the same lettering and key pattern.
library;

import 'package:material_ui/material_ui.dart';

/// Colours of the marble menus.
abstract final class RtsMarble {
  /// Off-white marble (the panel).
  static const Color marble = Color(0xFFF4ECDD);

  /// Slightly warmer marble at the bottom of a panel.
  static const Color marbleShade = Color(0xFFE7DBC4);

  /// Terracotta: Greek key, inscriptions, icons.
  static const Color terracotta = Color(0xFFA94D2B);

  /// Dark ink for text.
  static const Color ink = Color(0xFF2A1E14);

  /// Secondary text.
  static const Color inkSoft = Color(0xFF6E5C45);

  /// Disabled rows.
  static const Color inkFaint = Color(0xFFB2A58F);
}

/// Stroke paths of the Greek-style capitals (Latin letters drawn the way a
/// stone carver of the period might have: straight cuts, a diamond O, a
/// triangular P, a zigzag S). Each is a list of polylines in a box one unit
/// tall and the glyph's width wide; y runs down.
const Map<String, (double, List<List<(double, double)>>)> _glyphs = {
  'A': (0.78, [[(0, 1), (0.39, 0), (0.78, 1)], [(0.18, 0.62), (0.6, 0.62)]]),
  'B': (0.56, [[(0, 0), (0, 1)], [(0, 0), (0.48, 0.24), (0, 0.48), (0.56, 0.74), (0, 1)]]),
  'C': (0.6, [[(0.6, 0), (0.2, 0), (0, 0.5), (0.2, 1), (0.6, 1)]]),
  'D': (0.64, [[(0, 0), (0, 1), (0.3, 1), (0.64, 0.5), (0.3, 0), (0, 0)]]),
  'E': (0.54, [[(0.54, 0), (0, 0), (0, 1), (0.54, 1)], [(0, 0.5), (0.44, 0.5)]]),
  'F': (0.54, [[(0.54, 0), (0, 0), (0, 1)], [(0, 0.5), (0.44, 0.5)]]),
  'G': (0.64, [[(0.6, 0), (0.2, 0), (0, 0.5), (0.2, 1), (0.64, 1), (0.64, 0.56), (0.36, 0.56)]]),
  'H': (0.64, [[(0, 0), (0, 1)], [(0.64, 0), (0.64, 1)], [(0, 0.5), (0.64, 0.5)]]),
  'I': (0.0, [[(0, 0), (0, 1)]]),
  'J': (0.46, [[(0.46, 0), (0.46, 1), (0.08, 1), (0, 0.74)]]),
  'K': (0.6, [[(0, 0), (0, 1)], [(0.6, 0), (0, 0.56)], [(0.2, 0.4), (0.62, 1)]]),
  'L': (0.52, [[(0, 0), (0, 1), (0.52, 1)]]),
  'M': (0.84, [[(0, 1), (0.06, 0), (0.42, 0.7), (0.78, 0), (0.84, 1)]]),
  'N': (0.66, [[(0, 1), (0, 0), (0.66, 1), (0.66, 0)]]),
  'O': (0.8, [[(0.4, 0), (0.8, 0.5), (0.4, 1), (0, 0.5), (0.4, 0)]]),
  'P': (0.56, [[(0, 1), (0, 0), (0.56, 0.28), (0, 0.56)]]),
  'Q': (0.8, [[(0.4, 0), (0.8, 0.5), (0.4, 1), (0, 0.5), (0.4, 0)], [(0.5, 0.78), (0.8, 1.04)]]),
  'R': (0.6, [[(0, 1), (0, 0), (0.56, 0.26), (0, 0.52), (0.6, 1)]]),
  'S': (0.6, [[(0.6, 0), (0.08, 0), (0, 0.24), (0.6, 0.74), (0.52, 1), (0, 1)]]),
  'T': (0.66, [[(0, 0), (0.66, 0)], [(0.33, 0), (0.33, 1)]]),
  'U': (0.64, [[(0, 0), (0, 0.78), (0.18, 1), (0.46, 1), (0.64, 0.78), (0.64, 0)]]),
  'V': (0.72, [[(0, 0), (0.36, 1), (0.72, 0)]]),
  'W': (0.96, [[(0, 0), (0.22, 1), (0.48, 0.32), (0.74, 1), (0.96, 0)]]),
  'X': (0.64, [[(0, 0), (0.64, 1)], [(0.64, 0), (0, 1)]]),
  'Y': (0.68, [[(0, 0), (0.34, 0.5), (0.68, 0)], [(0.34, 0.5), (0.34, 1)]]),
  'Z': (0.6, [[(0, 0), (0.6, 0), (0, 1), (0.6, 1)]]),
  ' ': (0.36, []),
};

/// Width of [text] in Greek-style capitals, for a cap height of 1.
double inscriptionWidth(String text, {double spacing = 0.3}) {
  var w = 0.0;
  var n = 0;
  for (final ch in text.toUpperCase().split('')) {
    final g = _glyphs[ch];
    if (g == null) continue;
    w += g.$1;
    n++;
  }
  return n == 0 ? 0 : w + spacing * (n - 1);
}

/// The strokes of [text] as one path, top-left at [origin], cap height
/// [height].
Path inscriptionPath(String text, Offset origin, double height, {double spacing = 0.3}) {
  final path = Path();
  var x = origin.dx;
  var first = true;
  for (final ch in text.toUpperCase().split('')) {
    final g = _glyphs[ch];
    if (g == null) continue;
    if (!first) x += spacing * height;
    first = false;
    for (final line in g.$2) {
      for (int i = 0; i < line.length; i++) {
        final (gx, gy) = line[i];
        final px = x + gx * height, py = origin.dy + gy * height;
        if (i == 0) {
          path.moveTo(px, py);
        } else {
          path.lineTo(px, py);
        }
      }
    }
    x += g.$1 * height;
  }
  return path;
}

/// Draw [text] as carved stone capitals: a dark cut outline, a stone body
/// shaded top to bottom, and a light chisel edge on the upper left.
/// [weight] is the stroke width as a fraction of the cap [height].
void paintInscription(Canvas canvas, String text, Offset origin, double height,
    {double weight = 0.2,
    Color light = const Color(0xFFD9CFBC),
    Color dark = const Color(0xFF8F8574),
    Color outline = const Color(0xFF3B3128)}) {
  final path = inscriptionPath(text, origin, height);
  final w = height * weight;
  Paint stroke(double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.square
    ..strokeJoin = StrokeJoin.miter
    ..strokeMiterLimit = 1.5;
  // Cut shadow and outline.
  canvas.drawPath(path.shift(Offset(w * 0.18, w * 0.28)), stroke(w * 1.5)..color = outline.withValues(alpha: 0.45));
  canvas.drawPath(path, stroke(w * 1.4)..color = outline);
  // Stone body.
  canvas.drawPath(
      path,
      stroke(w)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[light, dark],
        ).createShader(Rect.fromLTWH(origin.dx, origin.dy - w, 1, height + 2 * w)));
  // Chisel highlight: a thin light line nudged up and left.
  canvas.drawPath(path.shift(Offset(-w * 0.22, -w * 0.22)),
      stroke(w * 0.16)..color = const Color(0xFFF4EEE2).withValues(alpha: 0.45));
}

/// A word in carved, Greek-style stone capitals.
class GreekInscription extends StatelessWidget {
  const GreekInscription(this.text, {super.key, this.height = 16, this.weight = 0.2});

  final String text;

  /// Cap height in logical pixels.
  final double height;

  /// Stroke width as a fraction of [height].
  final double weight;

  @override
  Widget build(BuildContext context) {
    final pad = height * weight;
    return Semantics(
      label: text,
      child: CustomPaint(
        size: Size(inscriptionWidth(text) * height + pad * 2.4, height + pad * 2.4),
        painter: _InscriptionPainter(text, height, weight),
      ),
    );
  }
}

class _InscriptionPainter extends CustomPainter {
  _InscriptionPainter(this.text, this.height, this.weight);
  final String text;
  final double height, weight;

  @override
  void paint(Canvas canvas, Size size) {
    final pad = height * weight * 1.2;
    paintInscription(canvas, text, Offset(pad, pad), height, weight: weight);
  }

  @override
  bool shouldRepaint(_InscriptionPainter old) =>
      old.text != text || old.height != height || old.weight != weight;
}

/// Paint a running meander (Greek key) filling [rect]: one key every
/// `rect.height` along it, with a rule above and below.
void paintGreekKey(Canvas canvas, Rect rect, Color color) {
  final h = rect.height;
  final u = h / 14; // grid unit: the key spans 10 units between the rules
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = u * 1.25
    ..strokeCap = StrokeCap.square
    ..strokeJoin = StrokeJoin.miter;
  canvas.save();
  canvas.clipRect(rect);
  // Rules.
  canvas.drawLine(Offset(rect.left, rect.top + u * 0.6), Offset(rect.right, rect.top + u * 0.6), paint);
  canvas.drawLine(Offset(rect.left, rect.bottom - u * 0.6), Offset(rect.right, rect.bottom - u * 0.6), paint);
  // One period, 10 units wide and tall, as a continuous line: up, across,
  // spiralling in, and out along the bottom into the next key's upright.
  const unit = <(double, double)>[
    (0, 10), (0, 0), (8, 0), (8, 6), (4, 6), (4, 4), (6, 4), (6, 2), (2, 2), (2, 8), (10, 8),
  ];
  final top = rect.top + 2 * u;
  final period = 10 * u;
  // Centre the pattern so both ends look alike.
  final count = (rect.width / period).ceil() + 1;
  final start = rect.left + (rect.width - (count - 1) * period) / 2 - period / 2;
  final path = Path();
  for (int k = 0; k < count; k++) {
    final ox = start + k * period;
    for (int i = 0; i < unit.length; i++) {
      final (gx, gy) = unit[i];
      final px = ox + gx * u, py = top + gy * u;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
  }
  canvas.drawPath(path, paint);
  canvas.restore();
}

/// A horizontal meander frieze.
class GreekKeyBand extends StatelessWidget {
  const GreekKeyBand({super.key, this.height = 14, this.color = RtsMarble.terracotta});

  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _KeyPainter(color)),
      );
}

class _KeyPainter extends CustomPainter {
  _KeyPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => paintGreekKey(canvas, Offset.zero & size, color);

  @override
  bool shouldRepaint(_KeyPainter old) => old.color != color;
}
