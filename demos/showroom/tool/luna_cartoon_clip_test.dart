// Renders the cartoon Luna going through her moves, as numbered frames in
// build/luna_clip/ (24 fps), for a video:
//
//   flutter test tool/luna_cartoon_clip_test.dart
//   ffmpeg -framerate 24 -i build/luna_clip/%04d.png -pix_fmt yuv420p build/luna_clip.mp4
//
// The camera sways gently round her front three-quarter view while she
// stands and looks around, walks, runs, jumps, sits, tilts her head, barks
// and play-bows.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter3d_engine/bench.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/luna.dart';

void main() {
  testWidgets('render cartoon Luna clip', (tester) async {
    await tester.runAsync(() async {
      const fps = 24;
      // (buttons to press when the beat starts, by their current labels,
      // and how many seconds it lasts)
      const beats = <(List<String>, double)>[
        (<String>[], 2.5), // stand: breathing, glancing round
        (<String>['Walk'], 3.0),
        (<String>['Stop', 'Run'], 2.5), // stop walking, run
        (<String>['Stop'], 1.2), // back to standing
        (<String>['Jump'], 1.6),
        (<String>['Sit'], 2.2),
        (<String>['Tilt head'], 2.0),
        (<String>['Stand', 'Bark'], 1.6), // stand up, bark
        (<String>['Play bow'], 2.0),
        (<String>['Stand'], 1.2),
      ];
      final dir = Directory('build/luna_clip');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      final scene = buildStudio();
      final luna = Luna.cartoon(scene)..build();
      for (int i = 0; i < 60; i++) {
        luna.tick(1 / fps);
      }
      var frame = 0;
      var t = 0.0;
      for (final (press, seconds) in beats) {
        for (final label in press) {
          luna.actions.firstWhere((a) => a.label == label).run();
        }
        for (int i = 0; i < (seconds * fps).round(); i++) {
          luna.tick(1 / fps);
          t += 1 / fps;
          final a = 0.55 + 0.45 * math.sin(t * 0.35);
          scene.camera
            ..position = Vector3(math.sin(a) * 2.6, 0.95, math.cos(a) * 2.6)
            ..lookAt = Vector3(0, 0.38, 0)
            ..fovDegrees = 30;
          final img = await scene.renderImage(640, 480, background: paintStudioBackdrop);
          final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
          File('${dir.path}/${(frame++).toString().padLeft(4, '0')}.png').writeAsBytesSync(bytes.buffer.asUint8List());
        }
      }
    });
  }, timeout: const Timeout(Duration(minutes: 10)));
}
