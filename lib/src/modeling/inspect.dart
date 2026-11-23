/// Measure a model: how many triangles and meshes it draws and how big it
/// is, to check a budget and compare against a reference's dimensions.
library;

import 'dart:math' as math;

import '../../flutter3d.dart';

/// What [measureModel] finds.
class ModelStats {
  ModelStats(this.triangles, this.meshes, this.min, this.max);

  /// Triangles and meshes drawn (shared meshes count once per entity).
  final int triangles, meshes;

  /// Corners of the world-space box round every vertex.
  final Vector3 min, max;

  /// Width (x), height (y) and length (z), in metres.
  Vector3 get size => max - min;

  /// "27,412 triangles · 31 meshes · 8.30 L × 11.00 W × 2.84 H m".
  String describe() {
    final s = size;
    return '${_grouped(triangles)} triangles · $meshes meshes · '
        '${s.z.toStringAsFixed(2)} L × ${s.x.toStringAsFixed(2)} W × ${s.y.toStringAsFixed(2)} H m';
  }

  @override
  String toString() => describe();
}

String _grouped(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// Count and measure the meshes under [root] (hidden ones are skipped).
ModelStats measureModel(Scene3D scene, Entity root) {
  final world = scene.world;
  var triangles = 0, meshes = 0;
  final lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
  for (final e in subtreeOf(world, root)) {
    final mesh = drawnMeshOf(world, e);
    if (mesh == null || mesh.vertexCount == 0 || world.componentOf<Hidden>(e) != null) continue;
    meshes++;
    triangles += (mesh.indexData?.length ?? mesh.vertexCount) ~/ 3;
    final m = worldMatrixOf(world, e).storage;
    final p = mesh.positionData;
    for (int i = 0; i < p.length; i += 3) {
      final x = p[i], y = p[i + 1], z = p[i + 2];
      final wx = m[0] * x + m[4] * y + m[8] * z + m[12];
      final wy = m[1] * x + m[5] * y + m[9] * z + m[13];
      final wz = m[2] * x + m[6] * y + m[10] * z + m[14];
      lo.setValues(math.min(lo.x, wx), math.min(lo.y, wy), math.min(lo.z, wz));
      hi.setValues(math.max(hi.x, wx), math.max(hi.y, wy), math.max(hi.z, wz));
    }
  }
  if (meshes == 0) {
    lo.setZero();
    hi.setZero();
  }
  return ModelStats(triangles, meshes, lo, hi);
}
