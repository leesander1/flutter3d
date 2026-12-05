import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a sphere comes out closed, the right size, facing outward', () {
    final c = Vector3(0.1, 0.2, 0.3);
    final m = sdfMesh((p) => sdSphere(p, c, 0.5), Vector3.all(-0.6), Vector3.all(1.2), 0.04);
    final p = m.positions, idx = m.indices!;
    var area = 0.0;
    for (int t = 0; t < idx.length; t += 3) {
      final a = p[idx[t]], b = p[idx[t + 1]], d = p[idx[t + 2]];
      final f = (b - a).cross(d - a);
      area += f.length / 2;
      final mid = (a + b + d) / 3;
      expect(f.dot(mid - c), greaterThan(0), reason: 'faces outward');
    }
    expect(area, closeTo(4 * math.pi * 0.25, 0.08));
    for (final v in p) {
      expect((v - c).length, closeTo(0.5, 0.01));
    }
  });

  test('smooth union blends; capsules and ellipsoids measure right', () {
    expect(smoothUnion(1, 2, 0), 1);
    expect(smoothUnion(0.1, 0.1, 0.2), lessThan(0.1));
    expect(sdCapsule(Vector3(0, 2, 0), Vector3.zero(), Vector3(0, 1, 0), 0.5), closeTo(0.5, 1e-9));
    expect(sdEllipsoid(Vector3(2, 0, 0), Vector3.zero(), Vector3(2, 1, 1)), closeTo(0, 1e-9));
  });
}
