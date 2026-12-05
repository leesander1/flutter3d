import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter_test/flutter_test.dart';

double _area(Mesh m) {
  var a = 0.0;
  final p = m.positions;
  for (int i = 0; i + 2 < p.length; i += 3) {
    a += (p[i + 1] - p[i]).cross(p[i + 2] - p[i]).length / 2;
  }
  return a;
}

void main() {
  final red = Vector4(1, 0, 0, 1), blue = Vector4(0, 0, 1, 1);

  test('cuts triangles exactly on band edges and keeps the area', () {
    final quad = (MeshBuilder()..color = Vector4(1, 1, 1, 1)..grid(2, 2, 1, 1)).build();
    final painted = paintBands(quad, field: (p) => p.x, stops: <double>[0.3], colors: <Vector4>[red, blue]);
    expect(_area(painted), closeTo(_area(quad), 1e-6));
    expect(painted.positions.length, greaterThan(quad.positions.length));
    final p = painted.positions, c = painted.colors;
    for (int i = 0; i < p.length; i += 3) {
      final mid = (p[i] + p[i + 1] + p[i + 2]) / 3;
      expect(c[i], mid.x < 0.3 ? red : blue, reason: 'triangle at $mid');
      // Every corner lies on one side of the cut, or on it.
      for (int k = 0; k < 3; k++) {
        expect(mid.x < 0.3 ? p[i + k].x <= 0.3 + 1e-6 : p[i + k].x >= 0.3 - 1e-6, isTrue);
      }
    }
  });

  test('repeats with a period', () {
    final quad = (MeshBuilder()..color = Vector4(1, 1, 1, 0.5)..grid(4, 4, 1, 1)).build();
    final painted = paintBands(quad, field: (p) => p.z, stops: <double>[0, 0.5], colors: <Vector4>[red, blue], period: 1);
    final p = painted.positions, c = painted.colors;
    var reds = 0, blues = 0;
    for (int i = 0; i < p.length; i += 3) {
      final z = (p[i].z + p[i + 1].z + p[i + 2].z) / 3;
      final u = z - z.floorToDouble();
      expect(c[i].xyz, (u < 0.5 ? red : blue).xyz);
      expect(c[i].w, 0.5); // alpha kept
      u < 0.5 ? reds++ : blues++;
    }
    expect(reds, greaterThan(0));
    expect(blues, greaterThan(0));
    expect(_area(painted), closeTo(16, 1e-6));
  });
}
