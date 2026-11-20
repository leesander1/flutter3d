part of 'physics.dart';

/// A triangle-mesh collision shape for static geometry: level floors, ramps,
/// rocks, building shells. Give it to [RigidBody.mesh].
///
/// Triangles are one-sided: their front faces counter-clockwise (the same
/// winding the renderer treats as front-facing). Bodies resting on or
/// sliding along the front are pushed out through it; a body wholly behind
/// a triangle passes through.
///
/// Dynamic bodies collide with it as spheres, capsules or boxes. Mesh
/// colliders themselves never move under physics (use them on static
/// bodies), but the body's position and rotation place them in the world.
class MeshCollider {
  MeshCollider(List<Vector3> vertices, List<int> indices, {double? cellSize})
      : vertices = List.unmodifiable(vertices.map((v) => v.clone())),
        indices = List.unmodifiable(indices) {
    if (indices.length % 3 != 0) {
      throw ArgumentError('indices must describe whole triangles');
    }
    _build(cellSize);
  }

  /// A collider from a render [Mesh]'s positions and triangle indices.
  factory MeshCollider.fromMesh(Mesh mesh) => MeshCollider(
        mesh.positions,
        mesh.indices ?? List.generate(mesh.positions.length - mesh.positions.length % 3, (i) => i),
      );

  /// Vertex positions, in the body's local space.
  final List<Vector3> vertices;

  /// Three indices per triangle.
  final List<int> indices;

  int get triangleCount => indices.length ~/ 3;

  late final List<Vector3> _normals;
  late final Vector3 boundsMin;
  late final Vector3 boundsMax;
  late final double _cell;
  final Map<int, List<int>> _grid = {};

  void _build(double? cellSize) {
    final n = triangleCount;
    _normals = List.generate(n, (t) {
      final a = vertices[indices[t * 3]], b = vertices[indices[t * 3 + 1]], c = vertices[indices[t * 3 + 2]];
      final x = (b - a).cross(c - a);
      return x.length > 0 ? x.normalized() : Vector3(0, 1, 0);
    });
    final lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
    var edge = 0.0;
    for (int t = 0; t < n; t++) {
      for (int k = 0; k < 3; k++) {
        final v = vertices[indices[t * 3 + k]];
        Vector3.min(lo, v, lo);
        Vector3.max(hi, v, hi);
        edge += (vertices[indices[t * 3 + (k + 1) % 3]] - v).length;
      }
    }
    boundsMin = n == 0 ? Vector3.zero() : lo;
    boundsMax = n == 0 ? Vector3.zero() : hi;
    _cell = cellSize ?? (n == 0 ? 1.0 : math.max(edge / (n * 3) * 2, 1e-3));
    for (int t = 0; t < n; t++) {
      final (a, b) = _triBounds(t);
      _forCells(a, b, (key) => _grid.putIfAbsent(key, () => []).add(t));
    }
  }

  (Vector3, Vector3) _triBounds(int t) {
    final a = vertices[indices[t * 3]], b = vertices[indices[t * 3 + 1]], c = vertices[indices[t * 3 + 2]];
    final lo = a.clone(), hi = a.clone();
    Vector3.min(lo, b, lo);
    Vector3.min(lo, c, lo);
    Vector3.max(hi, b, hi);
    Vector3.max(hi, c, hi);
    return (lo, hi);
  }

  void _forCells(Vector3 lo, Vector3 hi, void Function(int key) visit) {
    final x0 = (lo.x / _cell).floor(), x1 = (hi.x / _cell).floor();
    final y0 = (lo.y / _cell).floor(), y1 = (hi.y / _cell).floor();
    final z0 = (lo.z / _cell).floor(), z1 = (hi.z / _cell).floor();
    // A huge query box: fall back to every cell that exists.
    if ((x1 - x0 + 1) * (y1 - y0 + 1) * (z1 - z0 + 1) > 4096) {
      _grid.keys.toList().forEach(visit);
      return;
    }
    for (int x = x0; x <= x1; x++) {
      for (int y = y0; y <= y1; y++) {
        for (int z = z0; z <= z1; z++) {
          visit(((x * 73856093) ^ (y * 19349663) ^ (z * 83492791)) & 0x3fffffff);
        }
      }
    }
  }

  /// Indices of triangles whose bounds may overlap the local box lo..hi.
  List<int> trianglesNear(Vector3 lo, Vector3 hi) {
    final seen = <int>{};
    _forCells(lo, hi, (key) {
      final list = _grid[key];
      if (list == null) return;
      for (final t in list) {
        if (seen.contains(t)) continue;
        final (a, b) = _triBounds(t);
        if (a.x > hi.x || b.x < lo.x || a.y > hi.y || b.y < lo.y || a.z > hi.z || b.z < lo.z) continue;
        seen.add(t);
      }
    });
    return seen.toList()..sort();
  }
}

/// Contacts of [other] (body b) against the static mesh body [m] (body a).
List<_ContactPoint> _meshContacts(RigidBody m, RigidBody other, double margin) {
  final shape = m.meshShape!;
  final rot = _rotationOf(m);
  final inv = rot.transposed();
  // The other body's bounds, in the mesh's local space.
  final bb = other.aabb();
  final corners = [
    for (final x in [bb.min.x, bb.max.x])
      for (final y in [bb.min.y, bb.max.y])
        for (final z in [bb.min.z, bb.max.z]) inv.transformed(Vector3(x, y, z) - m.position),
  ];
  final lo = corners.first.clone(), hi = corners.first.clone();
  for (final c in corners) {
    Vector3.min(lo, c, lo);
    Vector3.max(hi, c, hi);
  }
  lo.sub(Vector3.all(margin));
  hi.add(Vector3.all(margin));

  final pts = <_ContactPoint>[];
  final hull = other.shape == BodyShape.convex ? _hullPoly(other) : null;
  for (final t in shape.trianglesNear(lo, hi)) {
    final a = m.position + rot.transformed(shape.vertices[shape.indices[t * 3]]);
    final b = m.position + rot.transformed(shape.vertices[shape.indices[t * 3 + 1]]);
    final c = m.position + rot.transformed(shape.vertices[shape.indices[t * 3 + 2]]);
    final n = rot.transformed(shape._normals[t]);
    switch (other.shape) {
      case BodyShape.sphere:
        final p = _sphereVsTriangle(other.position, other.radius!, a, b, c, n, margin);
        if (p != null) pts.add(p);
      case BodyShape.capsule:
        final (p, q) = _capsuleSegment(other);
        final r = other.radius!;
        pts.addAll(_segmentContacts(
          p, q, r, margin,
          (center) => _sphereVsTriangle(center, r, a, b, c, n, margin),
          (center) => (center - _closestOnTriangle(center, a, b, c)).length,
        ));
      case BodyShape.box:
        pts.addAll(_boxVsTriangle(other, a, b, c, n, margin));
      case BodyShape.convex:
        pts.addAll(_polyVsPoly(_trianglePoly(a, b, c, n), hull!, margin, onlyFaceOfA: true));
      case BodyShape.mesh:
        break;
    }
  }
  // Points from neighbouring triangles often coincide; merge them.
  final merged = <_ContactPoint>[];
  for (final p in pts) {
    final i = merged.indexWhere((o) => (o.point - p.point).length2 < 1e-4);
    if (i < 0) {
      merged.add(p);
    } else if (p.depth > merged[i].depth) {
      merged[i] = p;
    }
  }
  return _reduce(merged);
}
