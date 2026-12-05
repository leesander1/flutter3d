import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Transform, Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('BspModel', () {
    BspModel twoBoxes() {
      final b = BspModelBuilder();
      b.box(-2.5, 0, -0.5, -1.5, 1, 0.5, 0xFFFF0000); // on the -x side
      b.box(1.5, 0, -0.5, 2.5, 1, 0.5, 0xFF00FF00); // on the +x side
      return b.build();
    }

    List<double> order(BspModel m, double ex, double ey, double ez) {
      final xs = <double>[];
      walkBackToFront(m.tree, ex, ey, ez, (p) => xs.add(p.cx));
      return xs;
    }

    test('walks parts far side first from any eye point', () {
      final m = twoBoxes();
      final fromRight = order(m, 10, 2, 0);
      expect(fromRight.first, lessThan(0)); // the -x box is further away
      expect(fromRight.last, greaterThan(0));
      final fromLeft = order(m, -10, 2, 0);
      expect(fromLeft.first, greaterThan(0));
      expect(fromLeft.last, lessThan(0));
      // Every part is visited exactly once.
      expect(fromRight.length, m.parts.length);
    });

    test('a part that straddles the splitting plane is cut, not dropped', () {
      final b = BspModelBuilder();
      b.box(-1, 0, -1, 1, 1, 1, 0xFFFFFFFF); // a block
      b.box(-3, 0.4, -0.1, 3, 0.6, 0.1, 0xFF0000FF); // a beam through it
      final m = b.build();
      var visited = 0;
      walkBackToFront(m.tree, 5, 3, 4, (p) => visited += p.faces.length);
      // Cutting only ever adds faces.
      expect(visited, greaterThanOrEqualTo(m.faceCount));
    });
  });

  group('drawing depth-tree models', () {
    // A long plank reaching toward the camera with a red cube standing on it.
    // The plank's big top triangles have middles nearer the camera than the
    // cube's faces, so sorting triangles by their middle paints the plank
    // over the cube; the depth tree knows the cube is on top.
    BspModel plankAndCube() {
      final b = BspModelBuilder();
      b.box(-2, -0.1, -2, 2, 0, 9.5, 0xFF00FF00); // green plank
      b.box(-0.5, 0, -0.5, 0.5, 1, 0.5, 0xFFFF0000); // red cube on it
      return b.build();
    }

    Future<int> centreOfCube(Scene3D scene) async {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      final rec = ui.PictureRecorder();
      scene.render(Canvas(rec), rect);
      final img = await rec.endRecording().toImage(100, 100);
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final p = scene.project(Vector3(0, 0.4, 0.3), rect)!;
      final o = (p.dy.round() * 100 + p.dx.round()) * 4;
      return (data.getUint8(o) << 16) | (data.getUint8(o + 1) << 8) | data.getUint8(o + 2);
    }

    Scene3D scene() => Scene3D(camera: Camera(position: Vector3(0, 4, 10), lookAt: Vector3.zero()));

    testWidgets('triangle sorting gets it wrong; the depth tree gets it right', (tester) async {
      await tester.runAsync(() async {
        final model = plankAndCube();
        final unlit = Surface(unlit: true, castsShadow: false);

        final sorted = scene();
        sorted.add(bspMeshOf(model).mesh, surface: unlit);
        expect(await centreOfCube(sorted), 0x00FF00); // the plank covers it

        final tree = scene();
        final e = tree.group();
        tree.world
          ..addComponent(e, BspModelRender(model))
          ..addComponent(e, unlit);
        expect(await centreOfCube(tree), 0xFF0000);
      });
    });

    test('team faces take the team color; the mesh is cached per color', () {
      final b = BspModelBuilder();
      b.box(0, 0, 0, 1, 1, 1, 0xFFFFFFFF, team: true);
      final model = b.build();
      final blue = bspMeshOf(model, teamColor: 0xFF0000FF);
      expect(blue.mesh.colors.first, Vector4(0, 0, 1, 1));
      expect(identical(bspMeshOf(model, teamColor: 0xFF0000FF), blue), isTrue);
      expect(bspMeshOf(model, teamColor: 0xFFFF0000).mesh.colors.first.x, 1);
      // Every triangle appears exactly once in a back-to-front order.
      final order = blue.orderFrom(5, 5, 5);
      expect(order.toSet().length, blue.mesh.vertexCount ~/ 3);
    });
  });
}
