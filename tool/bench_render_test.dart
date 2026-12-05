// Render benchmark: time the canvas pipeline on a synthetic scene.
//
//   flutter test tool/bench_render_test.dart
//
// Prints milliseconds per frame for building one frame's triangle batch
// (transform, light, cull, sort) at a few scene sizes. It runs in the test
// VM (JIT, unoptimized), so read the numbers against each other and against
// the last run, not as what a release build does.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Matrix4, Transform;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  test('canvas render benchmark', () {
    final rounded = (MeshBuilder()..roundedBox(Vector3.zero(), Vector3.all(1), 0.2, steps: 3)).build();
    final perMesh = rounded.vertexCount ~/ 3;
    for (final count in <int>[25, 100, 400]) {
      final scene = Scene3D(
        camera: Camera(position: Vector3(0, 14, 26), lookAt: Vector3.zero(), far: 200),
        lights: <Light>[
          Light.directional(direction: Vector3(0.4, 0.8, 0.5)),
          Light.point(position: Vector3(0, 6, 0), radius: 40),
        ],
      );
      final side = math.sqrt(count).round();
      final surface = Surface(specular: 0.5, reflectivity: 0.3);
      for (int i = 0; i < count; i++) {
        scene.add(rounded,
            position: Vector3((i % side - side / 2) * 1.5, 0, (i ~/ side - side / 2) * 1.5), surface: surface);
      }
      scene.device.shadowPlaneY = -0.5;
      const rect = Rect.fromLTWH(0, 0, 1280, 720);
      void frame() {
        final rec = ui.PictureRecorder();
        scene.render(Canvas(rec), rect);
        rec.endRecording().dispose();
      }

      for (int i = 0; i < 5; i++) {
        frame(); // warm up
      }
      final sw = Stopwatch()..start();
      const frames = 30;
      for (int i = 0; i < frames; i++) {
        frame();
      }
      final ms = sw.elapsedMicroseconds / frames / 1000;
      // ignore: avoid_print
      print('${count.toString().padLeft(4)} objects, ${(count * perMesh).toString().padLeft(7)} triangles: '
          '${ms.toStringAsFixed(2)} ms/frame (${scene.device.trianglesDrawn} drawn)');
    }
  });
}
