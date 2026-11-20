/// Picking — find what is under a screen point in a perspective scene.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import 'camera.dart';
import 'ecs.dart';
import 'instancing.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'render_system.dart';
import 'morph.dart' show MorphMesh;
import 'skinning.dart' show SkinnedMesh;
import 'transform.dart';

/// A ray in world space.
class PickRay {
  PickRay(this.origin, this.direction);

  final Vector3 origin;

  /// Unit length.
  final Vector3 direction;

  Vector3 at(double distance) => origin + direction * distance;
}

/// What a ray hit.
class PickHit {
  PickHit(this.entity, this.distance, this.point, [this.instance = -1]);

  final Entity entity;

  /// Which copy of an [InstancedMesh] was hit, or -1 for a plain mesh.
  final int instance;

  /// Distance from the ray's origin, in world units.
  final double distance;

  /// The hit point in world space.
  final Vector3 point;
}

/// The world-space ray through a point of the view. [x] and [y] run 0..1
/// across the viewport from its top-left corner; [aspect] is width / height.
PickRay screenRay(Camera camera, double x, double y, double aspect) {
  final inverse = Matrix4.inverted(camera.viewProjection(aspect));
  final nx = x * 2 - 1, ny = 1 - y * 2;
  Vector3 unproject(double z) {
    final v = inverse.transform(Vector4(nx, ny, z, 1));
    return Vector3(v.x / v.w, v.y / v.w, v.z / v.w);
  }

  final near = unproject(-1), far = unproject(1);
  // Start at the eye so hit distances are measured from the camera.
  return PickRay(camera.position.clone(), (far - near)..normalize());
}

/// Distance along the ray to triangle a-b-c, or null for a miss
/// (Moller-Trumbore; both faces count).
double? rayTriangle(Vector3 origin, Vector3 dir, Vector3 a, Vector3 b, Vector3 c) {
  final e1 = b - a, e2 = c - a;
  final p = dir.cross(e2);
  final det = e1.dot(p);
  if (det.abs() < 1e-12) return null;
  final inv = 1 / det;
  final t = origin - a;
  final u = t.dot(p) * inv;
  if (u < 0 || u > 1) return null;
  final q = t.cross(e1);
  final v = dir.dot(q) * inv;
  if (v < 0 || u + v > 1) return null;
  final d = e2.dot(q) * inv;
  return d > 1e-9 ? d : null;
}

/// Local-space bounds of each mesh, so most entities are rejected with one
/// sphere test.
final Expando<_Bounds> _bounds = Expando<_Bounds>('pickBounds');

class _Bounds {
  _Bounds(Mesh mesh) : center = Vector3.zero() {
    final p = mesh.positionData;
    final n = mesh.vertexCount;
    if (n == 0) {
      radius = 0;
      return;
    }
    var lx = p[0], ly = p[1], lz = p[2], hx = lx, hy = ly, hz = lz;
    for (int i = 1; i < n; i++) {
      final x = p[i * 3], y = p[i * 3 + 1], z = p[i * 3 + 2];
      if (x < lx) lx = x;
      if (y < ly) ly = y;
      if (z < lz) lz = z;
      if (x > hx) hx = x;
      if (y > hy) hy = y;
      if (z > hz) hz = z;
    }
    center.setValues((lx + hx) / 2, (ly + hy) / 2, (lz + hz) / 2);
    var r2 = 0.0;
    for (int i = 0; i < n; i++) {
      final dx = p[i * 3] - center.x, dy = p[i * 3 + 1] - center.y, dz = p[i * 3 + 2] - center.z;
      r2 = math.max(r2, dx * dx + dy * dy + dz * dz);
    }
    radius = math.sqrt(r2);
  }

  final Vector3 center;
  late final double radius;
}

/// The nearest drawn entity [ray] hits, or null. Entities marked [Hidden]
/// are skipped, as are any [where] rejects.
PickHit? pickEntity(World world, PickRay ray, {bool Function(Entity e)? where}) {
  PickHit? best;
  void test(Entity e, Mesh mesh, Matrix4 model, int instance) {
    if (mesh.vertexCount < 3) return;
    final inverse = Matrix4.zero();
    if (inverse.copyInverse(model) == 0) return; // collapsed to nothing
    // Work in the mesh's own space: one matrix per object, not per vertex.
    final o = inverse.transformed3(ray.origin);
    final toward = inverse.transformed3(ray.origin + ray.direction) - o;
    final stretch = toward.length; // local units per world unit along the ray
    if (stretch < 1e-12) return;
    final d = toward / stretch;

    final b = _bounds[mesh] ??= _Bounds(mesh);
    final oc = b.center - o;
    final along = oc.dot(d);
    if (oc.length2 - along * along > b.radius * b.radius) return;

    final idx = mesh.indexData;
    final pos = mesh.positionData;
    final count = idx?.length ?? mesh.vertexCount;
    final pa = Vector3.zero(), pb = Vector3.zero(), pc = Vector3.zero();
    void at(Vector3 out, int v) => out.setValues(pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2]);
    for (int i = 0; i + 2 < count; i += 3) {
      at(pa, idx == null ? i : idx[i]);
      at(pb, idx == null ? i + 1 : idx[i + 1]);
      at(pc, idx == null ? i + 2 : idx[i + 2]);
      final t = rayTriangle(o, d, pa, pb, pc);
      if (t == null) continue;
      final worldDistance = t / stretch;
      if (best == null || worldDistance < best!.distance) {
        best = PickHit(e, worldDistance, ray.at(worldDistance), instance);
      }
    }
  }

  for (final e in world.query<MeshRender>()) {
    if (world.componentOf<Hidden>(e) != null) continue;
    if (where != null && !where(e)) continue;
    var mesh = world.componentOf<MeshRender>(e)!.mesh;
    // A shape the GPU blends or bends is still in its rest shape here.
    final morph = world.componentOf<MorphMesh>(e);
    if (morph != null && morph.onGpu) mesh = morph.current;
    final skin = world.componentOf<SkinnedMesh>(e);
    if (skin != null && skin.onGpu) mesh = skin.deformed(mesh);
    test(e, mesh, RenderSystem.modelMatrixOf(world, e), -1);
  }
  for (final e in world.query<InstancedMesh>()) {
    if (world.componentOf<Hidden>(e) != null) continue;
    if (where != null && !where(e)) continue;
    final batch = world.componentOf<InstancedMesh>(e)!;
    final model = RenderSystem.modelMatrixOf(world, e);
    for (int i = 0; i < batch.count; i++) {
      test(e, batch.mesh, model.multiplied(batch.transformAt(i)), i);
    }
  }
  return best;
}
