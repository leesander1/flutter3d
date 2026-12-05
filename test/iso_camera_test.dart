import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/src/gpu_scene_common.dart' show kSceneDrawFloats, writeSceneDraw;

void main() {
  test('IsoCamera puts every point on the pixel the iso projection does', () {
    for (final rot in <double>[0, 0.4, math.pi / 2, 2.5]) {
      final p = IsoProjectionMatrix(tileWidth: 48, tileHeight: 24, originX: 300, originY: 120, rotation: rot);
      final cam = IsoCamera(p, viewWidth: 800, viewHeight: 600, boundsMin: Vector3(-2, -2, -2), boundsMax: Vector3(66, 8, 66));
      final vp = cam.viewProjection(800 / 600);
      final f = IsoFrame.of(p);
      for (final w in <Vector3>[Vector3(0, 0, 0), Vector3(10, 2, 33), Vector3(64, 0, 5), Vector3(31.5, 6, 64)]) {
        final c = vp.transformed(Vector4(w.x, w.y, w.z, 1));
        expect(c.w, 1);
        final sx = (c.x * 0.5 + 0.5) * 800, sy = (0.5 - c.y * 0.5) * 600;
        expect(sx, closeTo(f.sx(w.x, w.z), 1e-2));
        expect(sy, closeTo(f.sy(w.x, w.y, w.z), 1e-2));
        expect(c.z, inInclusiveRange(-1.0, 1.0));
      }
      // Nearer the viewer is nearer in depth (smaller z).
      final near = vp.transformed(Vector4(32, 0, 32, 1) + Vector4(f.kx, 1, f.kz, 0));
      final far = vp.transformed(Vector4(32, 0, 32, 1));
      expect(near.z, lessThan(far.z));
      // The eye sits up the viewing direction.
      expect((cam.position - cam.lookAt).normalized().distanceTo(cam.towardViewer), lessThan(1e-5));
    }
  });

  test("the view frustum keeps the whole of an iso camera's depth range", () {
    // Looking at the map's near corner.
    final p = IsoProjectionMatrix(tileWidth: 40, tileHeight: 20, originX: 400, originY: -500);
    final cam = IsoCamera(p, viewWidth: 800, viewHeight: 600, boundsMin: Vector3(-2, -2, -2), boundsMax: Vector3(66, 8, 66));
    final vp = cam.viewProjection(1);
    final f = Frustum.fromMatrix(vp);
    // A point near the viewer's end of the depth range (NDC z below 0).
    final w = Vector3(40, 0, 40);
    final c = vp.transformed(Vector4(w.x, w.y, w.z, 1));
    expect(c.z, lessThan(0));
    expect(c.x.abs() < 1 && c.y.abs() < 1, isTrue);
    expect(f.intersectsSphere(w, 0.1), isTrue);
    // Off screen is still culled.
    expect(f.intersectsSphere(Vector3(60, 0, 0), 0.1), isFalse);
  });

  test('a shadow catcher is flagged to the GPU and never casts', () {
    final s = Surface(shadowCatcher: true);
    final data = Float32List(kSceneDrawFloats);
    writeSceneDraw(
        data,
        0,
        DrawCommand(mesh: Mesh.flat(positions: Float32List(9)), model: Matrix4.identity(), tint: Vector4.all(1), vertexCount: 3),
        s);
    expect(data[51], 1);
  });
}
