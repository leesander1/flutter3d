// Renders the showroom's app icon with flutter3d itself: a cube with
// glowing edges hovering over a turntable ring on a grid floor.
//
//   flutter test tool/icon_test.dart
//   appicon -src build/icon/showroom_icon.png -dir .
//
// The first writes build/icon/showroom_icon.png (1024 x 1024, opaque); the
// second (~/code/tools/appicon) makes every icon size the app needs.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' hide Matrix4, Transform;
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter_test/flutter_test.dart';

const double _size = 1024;

final Vector4 _cyan = Vector4(0.2, 0.95, 1, 1);
final Vector4 _blue = Vector4(0.2, 0.45, 1, 1);
final Vector4 _violet = Vector4(0.62, 0.3, 1, 1);

Vector4 _mix(Vector4 a, Vector4 b, double t) => a + (b - a) * t.clamp(0.0, 1.0);

/// One face of the cube: a grid on the x/z plane (side [s]) coloured from
/// [a] to [b] across it, turned into place by [m].
void _face(MeshBuilder b, Matrix4 m, double s, Vector4 a, Vector4 c, {double lift = 0}) {
  b.withTransform(m, () {
    b.grid(s, s, 8, 8, height: (_, _) => lift, colorAt: (x, y, z) => _mix(a, c, (x + z) / (2 * s) + 0.5));
  });
}

Scene3D _scene() {
  final scene = Scene3D(camera: Camera(fovDegrees: 30, near: 0.1, far: 100), ambient: 1)..minPixelScale = 2;
  scene.camera
    ..position = Vector3(0, 5.0, 8.4)
    ..lookAt = Vector3(0, 1.05, 0);

  // The floor: a grid of thin lines fading out with distance, under the
  // turntable.
  final floor = MeshBuilder();
  for (int i = -8; i <= 8; i++) {
    final x = i * 0.6;
    for (int k = 0; k < 24; k++) {
      final z0 = -7.2 + k * 0.6, z1 = z0 + 0.6;
      Vector4 at(double px, double pz) {
        final r = math.sqrt(px * px + pz * pz);
        final a = (1 - r / 5.2).clamp(0.0, 1.0);
        return Vector4(0.25, 0.55, 1, a * a * 0.55);
      }

      floor.box(Vector3(x, 0, (z0 + z1) / 2), Vector3(0.012, 0.001, 0.6), color: at(x, (z0 + z1) / 2));
      floor.box(Vector3((z0 + z1) / 2, 0, x), Vector3(0.6, 0.001, 0.012), color: at((z0 + z1) / 2, x));
    }
  }
  scene.add(floor.build(), surface: Surface(unlit: true, layer: -2, castsShadow: false));

  // The turntable: a glowing ring, a soft halo round it and a faint pool
  // of light inside it.
  final ring = MeshBuilder();
  ring.torus(Vector3(0, 0.09, 0), 1.75, 0.035, segments: 96, sides: 10, color: _cyan);
  scene.add(ring.build(), surface: Surface(unlit: true, depthBias: -0.3));
  final halo = MeshBuilder();
  halo.grid(5.2, 5.2, 40, 40, colorAt: (x, y, z) {
    final r = math.sqrt(x * x + z * z);
    final rim = math.exp(-math.pow((r - 1.75) / 0.35, 2)) * 0.45;
    final pool = math.exp(-math.pow(r / 1.3, 2)) * 0.22;
    return Vector4(0.25, 0.8 - pool, 1, math.min(1, rim + pool));
  });
  scene.add(halo.build(), position: Vector3(0, 0.02, 0), surface: Surface(unlit: true, layer: -1, castsShadow: false));

  // The cube, turned 45 degrees so three faces show: a bright top and two
  // sides shading from blue to violet, with glowing edges.
  const s = 1.55, h = s / 2;
  final cube = scene.group(position: Vector3(0, 1.72, 0), rotation: Quaternion.axisAngle(Vector3(0, 1, 0), math.pi / 4));
  final faces = MeshBuilder();
  final top = Vector4(0.75, 1, 1, 1);
  _face(faces, Matrix4.translationValues(0, h, 0), s, top, _cyan);
  _face(faces, Matrix4.translationValues(0, 0, h)..rotateX(math.pi / 2), s, _blue, _cyan);
  _face(faces, Matrix4.translationValues(h, 0, 0)..rotateZ(-math.pi / 2), s, _violet, _blue);
  _face(faces, Matrix4.translationValues(-h, 0, 0)..rotateZ(math.pi / 2), s, _blue, _violet);
  _face(faces, Matrix4.translationValues(0, 0, -h)..rotateX(-math.pi / 2), s, _violet, _blue);
  _face(faces, Matrix4.translationValues(0, -h, 0)..rotateX(math.pi), s, _violet, _violet);
  scene.add(faces.build(), parent: cube, surface: Surface(unlit: true));
  final edges = MeshBuilder();
  final corners = <Vector3>[
    for (final x in <double>[-h, h])
      for (final y in <double>[-h, h])
        for (final z in <double>[-h, h]) Vector3(x, y, z),
  ];
  // The back bottom corner is hidden from the camera: leave out it and its
  // three edges, which would only poke out at the cube's bottom corners.
  final hidden = Vector3(h, -h, -h);
  bool seen(Vector3 c) => (c - hidden).length > 1e-6;
  corners.retainWhere(seen);
  for (int i = 0; i < corners.length; i++) {
    for (int j = i + 1; j < corners.length; j++) {
      if ((corners[i] - corners[j]).length > s + 1e-6) continue;
      tube(edges, corners[i], corners[j], 0.022, segments: 10, color: Vector4(0.85, 1, 1, 1));
    }
    edges.sphere(corners[i], 0.04, segments: 12, rings: 6, color: Vector4(0.85, 1, 1, 1));
  }
  scene.add(edges.build(), parent: cube, surface: Surface(unlit: true, depthBias: -0.5));
  return scene;
}

void main() {
  testWidgets('render the icon', (tester) async {
    await tester.runAsync(() async {
      // Drawn with a depth buffer (Scene3D.renderImage), so overlapping
      // parts come out as on the GPU; the background paints behind.
      final img = await _scene().renderImage(_size.toInt(), _size.toInt(), background: (canvas, rect) {
        // Deep navy, with a glow behind the cube.
        canvas.drawRect(
          rect,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Color(0xFF0B1230), Color(0xFF05060C)],
            ).createShader(rect),
        );
        canvas.drawRect(
          rect,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(0, -0.12),
              radius: 0.62,
              colors: <Color>[const Color(0xFF5B3DFF).withValues(alpha: 0.42), const Color(0x00000000)],
            ).createShader(rect),
        );
      });
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
      final dir = Directory('build/icon')..createSync(recursive: true);
      File('${dir.path}/showroom_icon.png').writeAsBytesSync(bytes.buffer.asUint8List());
    });
  });
}
