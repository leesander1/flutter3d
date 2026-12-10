import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('outlineShell pushes every vertex out and turns the mesh inside out', () {
    final cube = (MeshBuilder()..box(Vector3.zero(), Vector3.all(1))).build();
    final shell = outlineShell(cube, 0.1);
    expect(shell.vertexCount, cube.vertexCount);
    final p = cube.positionData, q = shell.positionData;
    for (int i = 0; i < cube.vertexCount; i++) {
      final a = Vector3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2]);
      final b = Vector3(q[i * 3], q[i * 3 + 1], q[i * 3 + 2]);
      // Out from the centre by the width along the corner's averaged
      // normal (the cube's split corners must stay joined).
      expect(b.length, greaterThan(a.length));
      expect((b - a).length, closeTo(0.1, 1e-5));
    }
    // Each triangle's winding is reversed.
    final ci = cube.indexData, si = shell.indexData!;
    for (int t = 0; t < si.length; t += 3) {
      final a = ci == null ? t : ci[t], b = ci == null ? t + 1 : ci[t + 1], c = ci == null ? t + 2 : ci[t + 2];
      expect(<int>[si[t], si[t + 1], si[t + 2]], <int>[a, c, b]);
    }
  });

  test('toonBands defaults to smooth shading', () {
    expect(Surface().toonBands, 0);
    expect(Surface(toonBands: 3).toonBands, 3);
  });
}
