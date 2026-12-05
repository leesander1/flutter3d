import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/renderer.dart';

void main() {
  for (final size in <Size>[const Size(393, 852), const Size(852, 393), const Size(1024, 1366)]) {
    testWidgets('the camera buttons keep clear of the minimap at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: RtsGameScreen(mode: RtsMode.solo, fogOfWar: false)));
      await tester.pump(const Duration(milliseconds: 50));

      final minimap = RtsRenderer(projection: f3d.IsoProjectionMatrix(), gridSize: kGridSize).minimapRect(size);
      for (final icon in <IconData>[Icons.rotate_left, Icons.rotate_right, Icons.zoom_in, Icons.zoom_out]) {
        final button = tester.getRect(find.widgetWithIcon(IconButton, icon));
        expect(button.overlaps(minimap), isFalse, reason: '$icon at $button vs minimap $minimap');
        expect(button.right, lessThanOrEqualTo(size.width), reason: '$icon on screen');
      }
    });
  }
}
