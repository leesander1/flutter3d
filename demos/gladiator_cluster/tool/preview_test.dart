// Renders turnaround stills of the Gladiator model to PNG files.
//
//   flutter test tool/preview_test.dart
//
// Output goes to the directory in the PREVIEW_DIR environment variable
// (default: build/preview).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Matrix4, Transform;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:gladiator_cluster/gladiator.dart';
import 'package:gladiator_cluster/studio.dart';

Future<void> shot(Scene3D scene, String name, {int w = 1200, int h = 700}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  paintStudioBackdrop(canvas, rect);
  scene.render(canvas, rect);
  final img = await rec.endRecording().toImage(w, h);
  final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
  final dir = Directory(Platform.environment['PREVIEW_DIR'] ?? 'build/preview')..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
}

void main() {
  testWidgets('render previews', (tester) async {
    await tester.runAsync(() async {
      final scene = buildStudio();
      final truck = Gladiator.build(scene);
      final orbit = OrbitController(target: Vector3(0, 1.0, -0.2), distance: 9.5, pitch: 0.22, damping: 0);
      Future<void> view(String name, double yaw, {double pitch = 0.22, double distance = 9.5}) async {
        orbit
          ..yaw = yaw
          ..pitch = pitch
          ..distance = distance
          ..update(scene.camera, 0);
        await shot(scene, name);
      }

      await view('front34', 0.7);
      await view('close', 0.62, pitch: 0.16, distance: 6.2);
      final sw = Stopwatch()..start();
      for (int i = 0; i < 40; i++) {
        final rec = ui.PictureRecorder();
        scene.device.viewProjection = scene.camera.viewProjection(1.7);
        scene.renderer.update(scene.world, 0);
        scene.device.paint(Canvas(rec), const Rect.fromLTWH(0, 0, 1200, 700));
        rec.endRecording().dispose();
      }
      // ignore: avoid_print
      print('frame build: ${(sw.elapsedMicroseconds / 40 / 1000).toStringAsFixed(2)} ms '
          '(${scene.device.trianglesDrawn} drawn / ${scene.device.trianglesCulled} culled)');
      await view('side', 1.5708);
      // Close-ups all the way round, to check draw order.
      for (int k = 0; k < 8; k++) {
        await view('turn$k', k * 0.785 + 0.3, pitch: k.isEven ? 0.12 : 0.42, distance: 6.6);
      }
      await view('rear34', 2.5);
      await view('front', 0.0, pitch: 0.1);
      await view('top', 0.9, pitch: 0.9);
      truck
        ..topOn = false
        ..setDoor(0, 1)
        ..setDoor(1, 1)
        ..drive(0.3, steerAngle: 0.4);
      await view('open', 0.9, pitch: 0.35);
      // ignore: avoid_print
      print('triangles: ${scene.device.trianglesDrawn} drawn, ${scene.device.trianglesCulled} culled');
    });
  });
}
