/// 2D instruments drawn with a Canvas: the round dials and the inclinometer.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A 240-degree dial: tick ring, glowing value arc, needle.
class DialPainter extends CustomPainter {
  DialPainter({
    required this.value,
    required this.max,
    required this.majorStep,
    this.minorPerMajor = 4,
    this.redFrom,
    this.accent = Dash.ice,
    this.labelScale = 1,
  });

  final double value, max, majorStep;
  final int minorPerMajor;
  final double? redFrom;
  final Color accent;

  /// Tick labels show value / labelScale (1000 for a tachometer).
  final double labelScale;

  static const double _start = math.pi * 5 / 6; // 150 degrees
  static const double _sweep = math.pi * 4 / 3; // 240 degrees

  double _angle(double v) => _start + _sweep * (v / max).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    // Face.
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = const RadialGradient(colors: <Color>[Color(0xE6131314), Color(0xF2050505)], stops: <double>[0.55, 1])
              .createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.drawCircle(c, r - 1, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = Dash.stroke);

    final track = Rect.fromCircle(center: c, radius: r * 0.86);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = r * 0.045;
    canvas.drawArc(track, _start, _sweep, false, arc..color = const Color(0xFF1C1C1E));
    if (redFrom != null) {
      canvas.drawArc(track, _angle(redFrom!), _angle(max) - _angle(redFrom!), false,
          arc..color = Dash.red.withValues(alpha: 0.55));
    }
    final over = redFrom != null && value >= redFrom!;
    final live = over ? Dash.red : accent;
    final swept = _angle(value) - _start;
    if (swept > 0.002) {
      canvas.drawArc(
          track,
          _start,
          swept,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = r * 0.11
            ..color = live.withValues(alpha: 0.28)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.07));
      canvas.drawArc(track, _start, swept, false, arc..color = live);
    }

    // Ticks and numerals.
    final steps = (max / majorStep).round();
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (int i = 0; i <= steps * minorPerMajor; i++) {
      final v = i * majorStep / minorPerMajor;
      final a = _angle(v);
      final major = i % minorPerMajor == 0;
      final dir = Offset(math.cos(a), math.sin(a));
      final red = redFrom != null && v >= redFrom!;
      canvas.drawLine(
          c + dir * (r * 0.78),
          c + dir * (r * (major ? 0.68 : 0.73)),
          Paint()
            ..strokeWidth = major ? 2 : 1
            ..color = red ? Dash.red : (major ? Dash.text : Dash.dim.withValues(alpha: 0.7)));
      if (major) {
        tp
          ..text = TextSpan(
              text: (v / labelScale).round().toString(),
              style: TextStyle(color: red ? Dash.red : Dash.dim, fontSize: r * 0.105, fontWeight: FontWeight.w500))
          ..layout();
        tp.paint(canvas, c + dir * (r * 0.56) - Offset(tp.width / 2, tp.height / 2));
      }
    }

    // Needle.
    final a = _angle(value);
    final dir = Offset(math.cos(a), math.sin(a));
    final side = Offset(-dir.dy, dir.dx);
    final needle = Path()
      ..moveTo((c + dir * (r * 0.8)).dx, (c + dir * (r * 0.8)).dy)
      ..lineTo((c + dir * (r * 0.36) + side * (r * 0.018)).dx, (c + dir * (r * 0.36) + side * (r * 0.018)).dy)
      ..lineTo((c + dir * (r * 0.36) - side * (r * 0.018)).dx, (c + dir * (r * 0.36) - side * (r * 0.018)).dy)
      ..close();
    canvas.drawPath(needle, Paint()..color = live.withValues(alpha: 0.5)..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.03));
    canvas.drawPath(needle, Paint()..color = live);
  }

  @override
  bool shouldRepaint(DialPainter old) => old.value != value || old.accent != accent;
}

/// An inclinometer: a horizon that tilts with [degrees] against a fixed
/// scale, the way a Jeep's off-road page shows pitch and roll.
class TiltPainter extends CustomPainter {
  TiltPainter({required this.degrees, required this.limit, this.side = false});

  final double degrees, limit;

  /// True draws the truck from the side (pitch); false from behind (roll).
  final bool side;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final warn = degrees.abs() > limit * 0.7;
    final color = warn ? Dash.amber : Dash.ice;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xD9080808));
    canvas.drawCircle(c, r - 1, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = Dash.stroke);
    // Scale ticks every 10 degrees on both sides.
    for (int d = -40; d <= 40; d += 10) {
      for (final s in <double>[0, math.pi]) {
        final a = d * math.pi / 180 + s;
        final dir = Offset(math.cos(a), math.sin(a));
        canvas.drawLine(c + dir * (r * 0.9), c + dir * (r * (d == 0 ? 0.76 : 0.82)),
            Paint()..strokeWidth = d == 0 ? 2 : 1..color = d == 0 ? Dash.text : Dash.dim);
      }
    }
    canvas.save();
    canvas.translate(c.dx, c.dy);
    // Positive pitch = nose up (nose is on the right); positive roll = left
    // side up, seen from behind.
    canvas.rotate(-degrees * math.pi / 180);
    final line = Paint()..strokeWidth = 2..color = color..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(-r * 0.7, r * 0.26), Offset(r * 0.7, r * 0.26), line);
    final body = Paint()..color = Dash.text;
    final dark = Paint()..color = const Color(0xFF141415);
    if (side) {
      // Side profile: cab, hood, bed, two wheels.
      final p = Path()
        ..moveTo(-r * 0.52, r * 0.12)
        ..lineTo(-r * 0.52, -r * 0.08)
        ..lineTo(-r * 0.12, -r * 0.08)
        ..lineTo(-r * 0.12, -r * 0.3)
        ..lineTo(r * 0.16, -r * 0.3)
        ..lineTo(r * 0.24, -r * 0.08)
        ..lineTo(r * 0.52, -r * 0.05)
        ..lineTo(r * 0.52, r * 0.12)
        ..close();
      canvas.drawPath(p, body);
      canvas.drawRect(Rect.fromLTRB(-r * 0.08, -r * 0.26, r * 0.15, -r * 0.1), dark);
      for (final x in <double>[-0.32, 0.34]) {
        canvas.drawCircle(Offset(r * x, r * 0.14), r * 0.125, dark);
        canvas.drawCircle(Offset(r * x, r * 0.14), r * 0.1, Paint()..color = Dash.dim);
      }
    } else {
      // Rear view: tub, cab, two tyres.
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(-r * 0.3, -r * 0.32, r * 0.3, r * 0.12), Radius.circular(r * 0.03)), body);
      canvas.drawRect(Rect.fromLTRB(-r * 0.24, -r * 0.27, r * 0.24, -r * 0.1), dark);
      for (final x in <double>[-0.4, 0.28]) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(r * x, -r * 0.02, r * 0.12, r * 0.28), Radius.circular(r * 0.03)),
            Paint()..color = Dash.dim);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(TiltPainter old) => old.degrees != degrees;
}
