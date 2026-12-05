import 'package:flutter3d_engine/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('widgets.dart single import compiles and runs', (tester) async {
    final scene = Scene3D();
    scene.add(cuboidMesh());
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr, child: Scene3DView(scene: scene, orbit: OrbitController())));
    expect(find.byType(Scene3DView), findsOneWidget);
  });
}
