// Compiles only if package:flutter3d_engine/material.dart resolves the Matrix4 and
// Transform clashes: everything below uses unprefixed names from both
// Flutter and the engine.
import 'package:flutter3d_engine/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('one import gives Flutter widgets and engine types together', (tester) async {
    final scene = Scene3D();
    final e = scene.add(cuboidMesh(), position: Vector3(1, 2, 3));
    final Transform t = scene.transformOf(e); // the engine's component
    final Matrix4 m = t.toMatrix(); // the engine's 32-bit Matrix4
    expect(m.getTranslation().y, 2);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Scene3DView(scene: scene, orbit: OrbitController(distance: 8))),
    ));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(Scene3DView), findsOneWidget);
  });
}
