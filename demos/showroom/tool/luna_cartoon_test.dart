// Renders the cartoon Luna beside the 2D art's poses: standing three-quarter,
// side-on running (as a side-scroller would show her) and sitting, to
// build/luna_cartoon_*.png.
//
//   flutter test tool/luna_cartoon_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter3d_engine/bench.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/luna.dart';

void main() {
  testWidgets('render cartoon Luna', (tester) async {
    await tester.runAsync(() async {
      for (final (name, action, eye) in <(String, String?, Vector3)>[
        ('front', null, Vector3(0.0, 0.75, 3.0)),
        ('stand', null, Vector3(1.6, 1.1, 2.2)),
        ('east', null, Vector3(3.0, 0.7, 0.0)),
        ('run', 'Run', Vector3(-3.2, 0.5, 0.0)),
        ('sit', 'Sit', Vector3(1.4, 0.9, 2.4)),
        // From under the (one-sided, so see-through) floor: her soles.
        ('paws', null, Vector3(0.25, -1.4, 0.35)),
      ]) {
        final scene = buildStudio();
        final luna = Luna.cartoon(scene)..build();
        if (action != null) luna.actions.firstWhere((x) => x.label == action).run();
        for (int i = 0; i < 75; i++) {
          luna.tick(1 / 60);
        }
        scene.camera
          ..position = eye
          ..lookAt = name == 'paws' ? Vector3(0, 0.1, 0) : Vector3(0, 0.42, 0)
          ..fovDegrees = 26;
        final img = await scene.renderImage(800, 640, background: paintStudioBackdrop);
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        File('build/luna_cartoon_$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
      }
    });
  });
}
