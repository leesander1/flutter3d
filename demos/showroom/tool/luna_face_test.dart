// Renders Luna's face, straight on, closed and panting, to build/luna_face_*.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter3d/bench.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/luna.dart';

void main() {
  testWidgets('render Luna face', (tester) async {
    await tester.runAsync(() async {
      for (final (name, actions) in <(String, List<String>)>[
        ('closed', <String>[]),
        ('pant', <String>['Pant']),
        ('bark', <String>['Bark']),
        ('tilt', <String>['Tilt head']),
      ]) {
        final scene = buildStudio();
        final luna = Luna(scene)..build();
        for (final a in actions) {
          luna.actions.firstWhere((x) => x.label == a).run();
        }
        for (int i = 0; i < (name == 'bark' ? 6 : (name == 'tilt' ? 40 : 70)); i++) {
          luna.tick(1 / 60);
        }
        scene.camera
          ..position = name == 'tilt' ? Vector3(0.75, 0.75, 0.85) : Vector3(0.12, 0.72, 1.1)
          ..lookAt = Vector3(0, 0.62, 0.35)
          ..fovDegrees = name == 'tilt' ? 34 : 28;
        final img = await scene.renderImage(700, 700, background: paintStudioBackdrop);
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        File('build/luna_face_$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
      }
    });
  });
}
