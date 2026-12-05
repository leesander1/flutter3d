// Scene3D.renderImage: a depth buffer on the CPU, so geometry the canvas
// device's triangle sort can't order (surfaces that pierce each other)
// still comes out right.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter_test/flutter_test.dart';

Future<List<int>> _pixel(ui.Image image, int x, int y) async {
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final o = (y * image.width + x) * 4;
  return <int>[data.getUint8(o), data.getUint8(o + 1), data.getUint8(o + 2), data.getUint8(o + 3)];
}

bool _reddish(List<int> p) => p[0] > 180 && p[1] < 80 && p[2] < 80;
bool _bluish(List<int> p) => p[2] > 180 && p[0] < 80 && p[1] < 80;

Scene3D _scene() {
  final scene = Scene3D(camera: Camera(fovDegrees: 40, near: 0.1, far: 50));
  scene.camera
    ..position = Vector3(0, 0, 5)
    ..lookAt = Vector3.zero();
  return scene;
}

void main() {
  testWidgets('two quads piercing each other: each wins on its own side', (tester) async {
    await tester.runAsync(() async {
      final scene = _scene();
      // A red quad facing the camera, and a blue one turned 45 degrees
      // through it: the blue is in front on the right (+x), behind on the
      // left.
      final red = MeshBuilder()..color = Vector4(1, 0, 0, 1);
      red.quad(Vector3(-1, -1, 0), Vector3(1, -1, 0), Vector3(1, 1, 0), Vector3(-1, 1, 0));
      final blue = MeshBuilder()..color = Vector4(0, 0, 1, 1);
      const k = math.sqrt1_2;
      blue.quad(Vector3(-k, -0.8, -k), Vector3(k, -0.8, k), Vector3(k, 0.8, k), Vector3(-k, 0.8, -k));
      scene.add(red.build(), surface: Surface(unlit: true, doubleSided: true));
      scene.add(blue.build(), surface: Surface(unlit: true, doubleSided: true));
      final image = await scene.renderImage(200, 200, supersample: 1);
      final left = await _pixel(image, 70, 100), right = await _pixel(image, 130, 100);
      expect(_reddish(left), isTrue, reason: 'left: $left');
      expect(_bluish(right), isTrue, reason: 'right: $right');
      // Nothing drawn in the corners: transparent.
      expect((await _pixel(image, 2, 2))[3], 0);
    });
  });

  testWidgets('a decal lifted 3 mm off a curved body shows over it', (tester) async {
    await tester.runAsync(() async {
      final scene = _scene();
      final body = MeshBuilder()..color = Vector4(0.5, 0.5, 0.5, 1);
      body.sphere(Vector3.zero(), 1, segments: 48, rings: 32);
      // A small red patch on the sphere's face toward the camera, 3 mm out.
      final patch = MeshBuilder()..color = Vector4(1, 0, 0, 1);
      Vector3 on(double x, double y) {
        final z = math.sqrt(1 - x * x - y * y);
        return Vector3(x, y, z) * 1.003;
      }

      const s = 0.25;
      for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
          final x0 = -s + i * s / 2, y0 = -s + j * s / 2, x1 = x0 + s / 2, y1 = y0 + s / 2;
          patch.quad(on(x0, y0), on(x1, y0), on(x1, y1), on(x0, y1));
        }
      }
      scene.add(body.build(), surface: Surface(unlit: true));
      scene.add(patch.build(), surface: Surface(unlit: true, doubleSided: true));
      final image = await scene.renderImage(200, 200, supersample: 1);
      for (final (x, y) in <(int, int)>[(100, 100), (93, 107), (107, 93)]) {
        final p = await _pixel(image, x, y);
        expect(_reddish(p), isTrue, reason: '($x, $y): $p');
      }
      // Off the patch: the grey body.
      final grey = await _pixel(image, 100, 60);
      expect(grey[0], inInclusiveRange(100, 150));
    });
  });

  testWidgets('glass blends over what is behind it', (tester) async {
    await tester.runAsync(() async {
      final scene = _scene();
      final back = MeshBuilder()..color = Vector4(1, 0, 0, 1);
      back.quad(Vector3(-1, -1, 0), Vector3(1, -1, 0), Vector3(1, 1, 0), Vector3(-1, 1, 0));
      final glass = MeshBuilder()..color = Vector4(0, 0, 1, 0.5);
      glass.quad(Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1));
      scene.add(back.build(), surface: Surface(unlit: true, doubleSided: true));
      scene.add(glass.build(), surface: Surface(unlit: true, doubleSided: true));
      final p = await _pixel(await scene.renderImage(100, 100, supersample: 1), 50, 50);
      expect(p[0], inInclusiveRange(100, 155));
      expect(p[2], inInclusiveRange(100, 155));
      expect(p[3], 255);
    });
  });
}
