import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Transform, Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

class _Recorder implements DrawTarget {
  List<DrawCommand> commands = <DrawCommand>[];
  @override
  void drawCommands(List<DrawCommand> c) => commands = List<DrawCommand>.of(c);
  @override
  int get lastDrawCount => commands.length;
}

void main() {
  test('InstancedMesh adds, edits, removes and grows', () {
    final batch = InstancedMesh(cuboidMesh(), capacity: 2);
    final v0 = batch.version;
    final a = batch.addAt(Vector3(1, 0, 0));
    final b = batch.addAt(Vector3(2, 0, 0), tint: Vector4(1, 0, 0, 1));
    batch.addAt(Vector3(3, 0, 0)); // past the capacity: grows
    expect(batch.count, 3);
    expect(batch.version, greaterThan(v0));
    expect(batch.transformAt(b).getTranslation().x, 2);
    expect(batch.data[b * kInstanceFloats + 17], 0); // red tint: green 0
    batch.setTransform(a, Matrix4.translationValues(9, 0, 0));
    expect(batch.transformAt(a).getTranslation().x, 9);
    batch.removeAt(a); // the last copy (x = 3) moves into slot 0
    expect(batch.count, 2);
    expect(batch.transformAt(0).getTranslation().x, 3);
    batch.clear();
    expect(batch.count, 0);
  });

  test('RenderSystem draws a batch as one command and skips empty or hidden ones', () {
    final world = World();
    final e = world.spawn();
    world.addComponent(e, Transform(position: Vector3(0, 5, 0)));
    final batch = InstancedMesh(cuboidMesh());
    for (int i = 0; i < 100; i++) {
      batch.addAt(Vector3(i.toDouble(), 0, 0));
    }
    world.addComponent(e, batch);
    world.addComponent(e, Surface(layer: 2));
    final empty = world.spawn();
    world.addComponent(empty, InstancedMesh(cuboidMesh()));
    final rec = _Recorder();
    final sys = RenderSystem(device: rec)..update(world, 0);
    expect(rec.commands.length, 1);
    final cmd = rec.commands.single;
    expect(identical(cmd.instances, batch), isTrue);
    expect(cmd.model.getTranslation().y, 5); // the entity's own transform
    expect(cmd.surface!.layer, 2);
    world.addComponent(e, const Hidden());
    sys.update(world, 0);
    expect(rec.commands, isEmpty);
  });

  testWidgets('canvas device draws each copy, with its tint', (tester) async {
    await tester.runAsync(() async {
      final scene = Scene3D(camera: Camera(position: Vector3(0, 0, 10), lookAt: Vector3.zero()));
      final square = (MeshBuilder()
            ..quad(Vector3(-0.5, -0.5, 0), Vector3(0.5, -0.5, 0), Vector3(0.5, 0.5, 0), Vector3(-0.5, 0.5, 0)))
          .build();
      final batch = InstancedMesh(square)
        ..addAt(Vector3(-2, 0, 0), tint: Vector4(1, 0, 0, 1))
        ..addAt(Vector3(2, 0, 0), tint: Vector4(0, 0, 1, 1));
      final e = scene.group();
      scene.world.addComponent(e, batch);
      scene.world.addComponent(e, Surface(unlit: true));
      final rec = ui.PictureRecorder();
      scene.render(Canvas(rec), const Rect.fromLTWH(0, 0, 200, 100));
      expect(scene.device.trianglesDrawn, 4); // two copies, two triangles each
      final img = await rec.endRecording().toImage(200, 100);
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      int at(Vector3 p) {
        final s = scene.project(p, const Rect.fromLTWH(0, 0, 200, 100))!;
        final o = (s.dy.round() * 200 + s.dx.round()) * 4;
        return (data.getUint8(o) << 16) | data.getUint8(o + 2);
      }

      expect(at(Vector3(-2, 0, 0)), 0xFF0000);
      expect(at(Vector3(2, 0, 0)), 0x0000FF);
    });
  });

  test('picking finds the copy under the ray', () {
    final scene = Scene3D(camera: Camera(position: Vector3(0, 0, 10), lookAt: Vector3.zero()));
    final batch = InstancedMesh((MeshBuilder()..box(Vector3.zero(), Vector3.all(1))).build())
      ..addAt(Vector3(-2, 0, 0))
      ..addAt(Vector3(0, 0, 0))
      ..addAt(Vector3(2, 0, 0));
    final e = scene.group(position: Vector3(0, 0, 1));
    scene.world.addComponent(e, batch);
    final hit = scene.pick(const Offset(50, 50), const Rect.fromLTWH(0, 0, 100, 100))!;
    expect(hit.entity, e);
    expect(hit.instance, 1);
    expect(hit.distance, closeTo(8.5, 1e-3)); // front face at z = 1.5
  });
}
