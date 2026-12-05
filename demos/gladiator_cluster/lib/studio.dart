/// The showroom the truck stands in: lights, floor, backdrop.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// A dark studio scene: a key light, a cool fill, a warm rim, soft ground
/// shadow, and a floor disc that fades into the backdrop.
Scene3D buildStudio({bool floor = true}) {
  final scene = Scene3D(
    camera: Camera(fovDegrees: 32, near: 0.2, far: 200),
    ambient: 0.36,
    lights: <Light>[
      Light.directional(direction: Vector3(0.5, 0.75, 0.6), intensity: 0.58),
      Light.directional(
          direction: Vector3(-0.7, 0.35, -0.3),
          color: Vector4(0.8, 0.85, 1, 1),
          intensity: 0.28),
      Light.directional(
          direction: Vector3(0.2, 0.25, -0.9),
          color: Vector4(1, 0.82, 0.62, 1),
          intensity: 0.22),
    ],
  );
  scene.minPixelScale = 2;
  scene.device
    ..skyColor = Vector3(1, 1, 1)
    ..groundColor = Vector3(0.5, 0.52, 0.58)
    ..envSky = Vector3(0.6, 0.62, 0.68)
    ..envHorizon = Vector3(0.95, 0.97, 1)
    ..envGround = Vector3(0.05, 0.05, 0.06)
    ..shadowPlaneY = 0.0
    ..shadowDirection = Vector3(-0.3, -1, -0.25)
    ..shadowOpacity = 0.55
    ..shadowBlur = 7
    // GPU devices: a shadow map, so the truck also shadows itself.
    ..shadowMaps = true
    ..shadowCenter = Vector3(0, 0.8, 0)
    ..shadowExtent = 5.5;
  if (floor) scene.add(floorDisc(), surface: Surface(unlit: true, layer: -2, castsShadow: false));
  return scene;
}

/// A round floor whose color fades to transparent at the rim.
Mesh floorDisc({double radius = 9, Vector4? color}) {
  final c = color ?? Vector4(0.19, 0.19, 0.2, 1);
  final b = MeshBuilder();
  const rings = 6, segs = 48;
  Vector3 p(int r, int s) {
    final rad = radius * r / rings;
    final a = 2 * math.pi * s / segs;
    return Vector3(math.cos(a) * rad, 0, math.sin(a) * rad);
  }

  Vector4 col(int r) {
    final t = r / rings;
    return Vector4(c.x, c.y, c.z, (1 - t * t) * c.w);
  }

  final up = Vector3(0, 1, 0);
  for (int r = 0; r < rings; r++) {
    for (int s = 0; s < segs; s++) {
      // Two triangles per cell, colored per ring so the fade is radial.
      final a = p(r, s), bb = p(r, s + 1), cc = p(r + 1, s + 1), d = p(r + 1, s);
      b.triSmooth(a, cc, d, up, up, up, color: col(r));
      b.triSmooth(a, bb, cc, up, up, up, color: col(r));
    }
  }
  return b.build();
}

/// The backdrop behind the 3D frame: a vertical gradient with a soft glow
/// where the floor meets the wall.
void paintStudioBackdrop(ui.Canvas canvas, ui.Rect rect) {
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF050505), Color(0xFF151516), Color(0xFF090909)],
        stops: <double>[0, 0.62, 1],
      ).createShader(rect),
  );
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, 0.25),
        radius: 0.75,
        colors: <Color>[const Color(0xFF5A1A1C).withValues(alpha: 0.5), const Color(0x00000000)],
      ).createShader(rect),
  );
}

ImageTexture? _plate;

/// The number plate texture, painted once with Flutter text and shared by
/// every truck.
Future<ImageTexture> plateTexture() async => _plate ??= await paintTexture(512, 256, (canvas, size) {
      final rect = Offset.zero & size;
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(22)),
          ui.Paint()..color = const Color(0xFFF4F4F0));
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(10), const Radius.circular(16)),
          ui.Paint()
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 6
            ..color = const Color(0xFF16161A));
      void text(String value, double fontSize, double y, Color color, {double spacing = 0}) {
        final tp = TextPainter(
          text: TextSpan(
              text: value,
              style: TextStyle(
                  color: color, fontSize: fontSize, fontWeight: FontWeight.w900, letterSpacing: spacing, height: 1)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset((size.width - tp.width) / 2, y));
      }

      text('UTAH', 34, 26, const Color(0xFFE2212B), spacing: 10);
      text('GLDTR', 124, 70, const Color(0xFF16161A), spacing: 6);
      text('TRAIL RATED', 24, 204, const Color(0xFF55555A), spacing: 6);
    });
