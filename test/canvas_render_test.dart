import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Transform, Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// Every triangle of a closed convex-ish shape built around [center] must
/// face away from it, and its stored normals must agree with its winding.
void expectOutward(Mesh mesh, Vector3 center, {double slack = 1e-6}) {
  final n = mesh.normals!;
  for (int i = 0; i + 2 < mesh.vertexCount; i += 3) {
    final a = mesh.positions[i], b = mesh.positions[i + 1], c = mesh.positions[i + 2];
    final g = (b - a).cross(c - a);
    if (g.length < 1e-10) continue; // degenerate (a cone tip)
    final mid = (a + b + c) / 3.0;
    expect(g.dot(mid - center), greaterThan(-slack), reason: 'winding of triangle ${i ~/ 3}');
    expect(g.normalized().dot(n[i]), greaterThan(0.2), reason: 'normal of triangle ${i ~/ 3}');
  }
}

void main() {
  cameraViewTests();
  group('MeshBuilder', () {
    test('box, wedge, cylinder, sphere and lathe face outward', () {
      final c = Vector3(1, 2, 3);
      expectOutward((MeshBuilder()..box(c, Vector3(2, 1, 3))).build(), c);
      expectOutward(
          (MeshBuilder()..wedge(c, Vector3(2, 1, 3), insetFront: 0.5, insetBack: 0.2, insetSide: 0.3)).build(), c);
      expectOutward((MeshBuilder()..cylinder(c, 1, 2, segments: 12)).build(), c);
      expectOutward((MeshBuilder()..cylinder(c, 1, 2, axis: Vector3(1, 0, 0), smooth: false)).build(), c);
      expectOutward((MeshBuilder()..cylinder(c, 1, 2, axis: Vector3(0, 0, 1), radiusTop: 0)).build(), c);
      expectOutward((MeshBuilder()..sphere(c, 1.5)).build(), c);
      final rounded = (MeshBuilder()..roundedBox(c, Vector3(2, 1, 3), 0.2)).build();
      expectOutward(rounded, c);
      // It stays inside the sharp box and reaches every face.
      double maxX = 0, maxY = 0, maxZ = 0;
      for (final p in rounded.positions) {
        maxX = math.max(maxX, (p.x - c.x).abs());
        maxY = math.max(maxY, (p.y - c.y).abs());
        maxZ = math.max(maxZ, (p.z - c.z).abs());
      }
      expect(maxX, closeTo(1, 1e-5));
      expect(maxY, closeTo(0.5, 1e-5));
      expect(maxZ, closeTo(1.5, 1e-5));
      final lathe = MeshBuilder()
        ..lathe(<Vector2>[Vector2(0.01, -1), Vector2(1, -0.5), Vector2(1, 0.5), Vector2(0.01, 1)], segments: 10);
      expectOutward(lathe.build(), Vector3.zero());
    });

    test('a mirrored transform keeps faces outward', () {
      final b = MeshBuilder()
        ..push(Matrix4.diagonal3Values(-1, 1, 1))
        ..box(Vector3(2, 0, 0), Vector3.all(1))
        ..cylinder(Vector3(2, 0, 0), 0.5, 1)
        ..pop();
      expectOutward(b.build(), Vector3(-2, 0, 0));
    });

    test('extrude triangulates a concave outline with outward caps', () {
      // An L shape: area 3, extruded 2 deep.
      final outline = <Vector2>[
        Vector2(0, 0), Vector2(2, 0), Vector2(2, 1), Vector2(1, 1), Vector2(1, 2), Vector2(0, 2),
      ];
      expect(triangulate(outline).length, 4);
      final mesh = (MeshBuilder()..extrude(outline, 2)).build();
      // 6 side quads + 4 triangles per cap.
      expect(mesh.vertexCount ~/ 3, 6 * 2 + 4 * 2);
      double capArea = 0;
      for (int i = 0; i < mesh.vertexCount; i += 3) {
        final g = (mesh.positions[i + 1] - mesh.positions[i]).cross(mesh.positions[i + 2] - mesh.positions[i]);
        if (g.z > 1e-9) {
          capArea += g.length / 2;
          expect(mesh.positions[i].z, closeTo(1, 1e-9));
        }
      }
      expect(capArea, closeTo(3, 1e-9));
      // Clockwise input gives the same solid.
      final cw = (MeshBuilder()..extrude(outline.reversed.toList(), 2)).build();
      expect(cw.vertexCount, mesh.vertexCount);
    });

    test('filletOutline rounds corners; extrude smooths and bevels them', () {
      final square = <Vector2>[Vector2(0, 0), Vector2(2, 0), Vector2(2, 2), Vector2(0, 2)];
      final round = filletOutline(square, 0.5, steps: 4);
      expect(round.length, 4 * 5);
      for (final p in round) {
        // Every point is inside the square and off the sharp corners.
        expect(p.x, inInclusiveRange(-1e-6, 2 + 1e-6));
        expect(p.y, inInclusiveRange(-1e-6, 2 + 1e-6));
        final corner = Vector2(p.x < 1 ? 0 : 2, p.y < 1 ? 0 : 2);
        expect((p - corner).length, greaterThan(0.5 * (math.sqrt2 - 1) - 1e-6));
      }
      // Per-corner radii: 0 keeps a corner sharp.
      expect(filletOutline(square, 0, radii: <double>[0.5, 0, 0, 0], steps: 4).length, 5 + 3);
      final mesh = (MeshBuilder()..extrude(round, 1, smoothAngle: 0.6, bevel: 0.05)).build();
      expectOutward(mesh, Vector3(1, 1, 0));
      // Smoothed walls carry normals that differ across a triangle.
      bool blended = false;
      for (int i = 0; i < mesh.vertexCount; i += 3) {
        if ((mesh.normals![i] - mesh.normals![i + 2]).length > 1e-3) blended = true;
      }
      expect(blended, isTrue);
    });

    test('torus and grid produce the expected triangle counts', () {
      expect((MeshBuilder()..torus(Vector3.zero(), 2, 0.5, segments: 8, sides: 6)).triangleCount, 8 * 6 * 2);
      final g = MeshBuilder()..grid(4, 4, 4, 4, height: (x, z) => math.sin(x));
      expect(g.triangleCount, 32);
      for (final n in g.build().normals!) {
        expect(n.y, greaterThan(0));
      }
    });
  });

  group('RenderSystem scene features', () {
    test('Parent chains transforms and Hidden skips the draw', () {
      final scene = Scene3D();
      final cube = cuboidMesh();
      final car = scene.group(position: Vector3(10, 0, 0), rotation: Quaternion.axisAngle(Vector3(0, 1, 0), math.pi / 2));
      final wheel = scene.add(cube, position: Vector3(0, 0, 2), parent: car, surface: Surface(layer: 3));
      final hidden = scene.add(cube);
      scene.setVisible(hidden, false);

      final rec = _Recorder();
      final sys = RenderSystem(device: rec);
      sys.update(scene.world, 0);
      expect(rec.commands.length, 1);
      final cmd = rec.commands.single;
      // +z in car space is +x in the world after a quarter turn about y.
      final p = cmd.model.getTranslation();
      expect(p.x, closeTo(12, 1e-5));
      expect(p.z, closeTo(0, 1e-5));
      expect(cmd.surface!.layer, 3);

      scene.setVisible(hidden, true);
      scene.setPosition(wheel, Vector3.zero());
      sys.update(scene.world, 0);
      expect(rec.commands.length, 2);
    });

    test('every draw of a frame shares one lighting blob', () {
      final scene = Scene3D(lights: <Light>[Light.directional(direction: Vector3(0, 1, 0))]);
      scene.add(cuboidMesh());
      scene.add(cuboidMesh());
      final rec = _Recorder();
      final sys = RenderSystem(device: rec)..cameraPosition = Vector3(0, 0, 5);
      sys.update(scene.world, 0);
      expect(rec.commands.length, 2);
      expect(rec.commands[0].lighting, isNotNull);
      expect(identical(rec.commands[0].lighting, rec.commands[1].lighting), isTrue);
    });
  });

  group('CanvasRenderDevice', () {
    Scene3D cubeScene() {
      final scene = Scene3D(
        camera: Camera(position: Vector3(0, 0, 6), lookAt: Vector3.zero()),
        lights: <Light>[Light.directional(direction: Vector3(0, 0, 1))],
      );
      scene.add((MeshBuilder(color: Vector4(1, 0, 0, 1))..box(Vector3.zero(), Vector3.all(2))).build());
      return scene;
    }

    Future<ui.Image> shoot(Scene3D scene, {int size = 100}) async {
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      canvas.drawRect(Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()), Paint()..color = const Color(0xFF000000));
      scene.render(canvas, Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()));
      return rec.endRecording().toImage(size, size);
    }

    Future<int> pixel(ui.Image img, int x, int y) async {
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final o = (y * img.width + x) * 4;
      return (data.getUint8(o) << 16) | (data.getUint8(o + 1) << 8) | data.getUint8(o + 2);
    }

    testWidgets('culls back faces and draws the lit front', (tester) async {
      await tester.runAsync(() async {
        final scene = cubeScene();
        final img = await shoot(scene);
        // Head on, only the front face (2 triangles) survives culling.
        expect(scene.device.trianglesDrawn, 2);
        expect(scene.device.trianglesCulled, 10);
        final center = await pixel(img, 50, 50);
        expect(center >> 16, greaterThan(200)); // lit red
        expect((center >> 8) & 0xFF, lessThan(90)); // plus a white highlight
        expect(center & 0xFF, lessThan(90));
        expect(await pixel(img, 2, 2), 0); // background untouched
      });
    });

    testWidgets('sorts far to near and layers override depth', (tester) async {
      await tester.runAsync(() async {
        final scene = Scene3D(
          camera: Camera(position: Vector3(0, 0, 6), lookAt: Vector3.zero()),
        );
        Mesh plate(Vector4 c) => (MeshBuilder(color: c)..box(Vector3.zero(), Vector3(2, 2, 0.1))).build();
        final unlit = Surface(unlit: true);
        // Add the near (green) plate first so only sorting can put it on top.
        scene.add(plate(Vector4(0, 1, 0, 1)), position: Vector3(0, 0, 1), surface: unlit);
        final far = Surface(unlit: true);
        scene.add(plate(Vector4(0, 0, 1, 1)), position: Vector3(0, 0, -1), surface: far);
        expect(await pixel(await shoot(scene), 50, 50), 0x00FF00);
        // Lifting the far plate a layer draws it over the near one.
        far.layer = 1;
        expect(await pixel(await shoot(scene), 50, 50), 0x0000FF);
      });
    });

    testWidgets('project matches the rasterized position; shadows and fog draw', (tester) async {
      await tester.runAsync(() async {
        final scene = cubeScene();
        scene.camera.position = Vector3(0, 4, 6);
        const rect = Rect.fromLTWH(0, 0, 100, 100);
        await shoot(scene);
        final c = scene.project(Vector3.zero(), rect)!;
        expect(c.dx, closeTo(50, 1e-3));
        expect(c.dy, closeTo(50, 1e-3));
        expect(scene.project(Vector3(0, 100, 100), rect), isNull); // behind

        scene.device
          ..shadowPlaneY = -1
          ..shadowDirection = Vector3(1, -1, 0)
          ..shadowBlur = 0
          ..shadowOpacity = 1;
        // A white floor under the cube, below the shadow pass.
        scene.add((MeshBuilder()..box(Vector3(0, -1.05, 0), Vector3(12, 0.1, 8))).build(),
            surface: Surface(unlit: true, layer: -1, castsShadow: false));
        final img = await shoot(scene);
        // The light comes from the left, so the floor is white on the left
        // of the cube and shadowed black on its right.
        final floor = scene.project(Vector3(-2, -1, 0), rect)!;
        expect(await pixel(img, floor.dx.round(), floor.dy.round()), 0xFFFFFF);
        final shade = scene.project(Vector3(2, -1, 0), rect)!;
        expect(await pixel(img, shade.dx.round(), shade.dy.round()), 0x000000);

        scene.device
          ..fogColor = Vector3(0, 0, 1)
          ..fogStart = 0
          ..fogEnd = 1;
        final fogged = await shoot(scene);
        expect(await pixel(fogged, 50, 45), 0x0000FF);
      });
    });

    testWidgets('minPixelScale supersamples to the same picture', (tester) async {
      await tester.runAsync(() async {
        final scene = cubeScene()..minPixelScale = 2;
        final img = await shoot(scene);
        expect(scene.device.trianglesDrawn, 2);
        expect(await pixel(img, 50, 50) >> 16, greaterThan(200));
        expect(await pixel(img, 2, 2), 0);
      });
    });

    testWidgets('Scene3DView paints and orbits', (tester) async {
      final scene = cubeScene();
      final orbit = OrbitController(distance: 6, yaw: 0, pitch: 0, damping: 0);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 200, height: 200, child: Scene3DView(scene: scene, orbit: orbit)),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      expect(scene.device.trianglesDrawn, 2);
      await tester.drag(find.byType(Scene3DView), const Offset(-60, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(orbit.yaw, greaterThan(0.3));
      await tester.pump(const Duration(milliseconds: 16));
      // Turned, a second side comes into view.
      expect(scene.device.trianglesDrawn, 4);
    });

    testWidgets('without canvasFallback, no GPU means nothing drawn (the app draws its own)', (tester) async {
      final scene = cubeScene();
      var foreground = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
            width: 200,
            height: 200,
            child: Scene3DView(scene: scene, canvasFallback: false, foreground: (c, s, sc) => foreground++)),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      expect(scene.device.trianglesDrawn, 0, reason: 'the canvas device stayed out of it');
      expect(scene.drawnOnGpu, isFalse);
      expect(foreground, greaterThan(0), reason: 'the foreground still paints');
    });
  });
}

class _Recorder implements DrawTarget {
  List<DrawCommand> commands = <DrawCommand>[];
  @override
  void drawCommands(List<DrawCommand> c) => commands = List<DrawCommand>.of(c);
  @override
  int get lastDrawCount => commands.length;
}

// Regression: the view matrix once held the camera axes in its columns (the
// inverse rotation), which rolled every view that was not axis-aligned.
void cameraViewTests() {
  test('Camera.viewMatrix maps world points into view space', () {
    final cam = Camera(position: Vector3(4, 3, 5), lookAt: Vector3(1, 0.5, -2));
    final view = cam.viewMatrix();
    // The eye is the view-space origin; the target lies straight ahead (-z).
    expect(view.transformed3(cam.position).length, closeTo(0, 1e-4));
    final t = view.transformed3(cam.lookAt);
    expect(t.x, closeTo(0, 1e-4));
    expect(t.y, closeTo(0, 1e-4));
    expect(t.z, closeTo(-(cam.lookAt - cam.position).length, 1e-4));
    // World up stays up on screen (no roll): a point above the target has
    // the same view x and a larger view y.
    final above = view.transformed3(cam.lookAt + Vector3(0, 1, 0));
    expect(above.x, closeTo(0, 1e-4));
    expect(above.y, greaterThan(0.5));
  });
}
