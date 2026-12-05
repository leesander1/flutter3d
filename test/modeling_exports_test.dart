import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('modeling builds alongside the engine library without clashes', () {
    final b = MeshBuilder();
    beam(b, Vector3.zero(), Vector3(0, 1, 0), 0.1, 0.1);
    tube(b, Vector3.zero(), Vector3(1, 0, 0), 0.05);
    sideExtrude(b, <Vector2>[Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)], 0.5);
    expect(b.build().vertexCount, greaterThan(0));
    expect(keyed(<List<double>>[<double>[0, 1], <double>[1, 3]])(0.5), closeTo(2, 1e-9));
  });
}
