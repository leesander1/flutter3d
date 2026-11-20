// Renders turnaround stills of every showroom vehicle to PNG files.
//
//   flutter test tool/preview_test.dart
//
// Output goes to the directory in the PREVIEW_DIR environment variable
// (default: build/preview). Set ONLY to one vehicle's file prefix
// (carnival, escalade) to render just that one.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Matrix4, Transform;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d/flutter3d.dart';
import 'package:showroom/src/garage.dart';
import 'package:showroom/src/studio.dart';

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
      final only = Platform.environment['ONLY'];
      for (final entry in kGarage) {
        if (only != null && only != entry.id) continue;
        final scene = buildStudio();
        final v = entry.make(scene)..build();
        final orbit = OrbitController(target: v.focus, distance: v.viewDistance, damping: 0);
        Future<void> view(String name, double yaw, {double pitch = 0.18, double? distance}) async {
          orbit
            ..yaw = yaw
            ..pitch = pitch
            ..distance = distance ?? v.viewDistance
            ..update(scene.camera, 0);
          await shot(scene, '${entry.id}_$name');
        }

        await view('front34', 0.7);
        await view('front', 0.0, pitch: 0.08);
        await view('side', 1.5708, pitch: 0.05);
        await view('rear34', 2.45);
        await view('rear', 3.1416, pitch: 0.1);
        await view('top', 0.9, pitch: 0.85);
        await view('close', 0.45, pitch: 0.1, distance: v.viewDistance * 0.62);
        // Nose and tail details, close up.
        orbit.target = Vector3(0, 0.75, 2.3);
        await view('nose', 0.35, pitch: 0.05, distance: v.viewDistance * 0.3);
        orbit.target = Vector3(0, 0.95, -2.5);
        await view('tail', 2.8, pitch: 0.1, distance: v.viewDistance * 0.32);
        orbit.target = v.focus;
        // ignore: avoid_print
        print('${entry.id}: ${scene.device.trianglesDrawn} triangles drawn');
      }
    });
  });
}
