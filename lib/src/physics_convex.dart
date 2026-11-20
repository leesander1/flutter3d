part of 'physics.dart';

/// A convex collision shape built from points: rocks, crates with bevels,
/// barrels, wedges, debris. Give it to [RigidBody.convex]; unlike
/// [MeshCollider] it can move.
///
/// The hull is the smallest convex shape holding every point (points
/// inside it are dropped). Points are in the body's local space, around
/// its centre of mass. Up to 64 points.
class ConvexHull {
  ConvexHull(List<Vector3> points) {
    if (points.length < 4) throw ArgumentError('a convex hull needs at least 4 points');
    if (points.length > 64) throw ArgumentError('a convex hull takes at most 64 points');
    _build(points);
  }

  /// A hull from a render [Mesh]'s vertices (at most 64 distinct ones).
  factory ConvexHull.fromMesh(Mesh mesh) {
    final unique = <Vector3>[];
    for (final p in mesh.positions) {
      if (!unique.any((q) => (q - p).length2 < 1e-10)) unique.add(p.clone());
    }
    return ConvexHull(unique);
  }

  /// The hull's corners.
  late final List<Vector3> vertices;

  /// Faces: outward unit normal, plane offset (n . x = d on the face) and
  /// the face's corners (indices into [vertices]) counter-clockwise seen
  /// from outside.
  late final List<({Vector3 normal, double d, List<int> corners})> faces;

  /// Edges as vertex index pairs (each once).
  late final List<(int, int)> edges;

  late final Vector3 boundsMin, boundsMax;

  /// The solid hull's volume, centroid (its centre of mass at uniform
  /// density, in the hull's space) and inertia tensor about the hull's
  /// origin for density 1. A body turns about its position, which is the
  /// hull's origin: build hulls around their centroid for true tumbling.
  late final double volume = _massProperties.$1;
  late final Vector3 centroid = _massProperties.$2;
  late final Matrix3 unitInertia = _massProperties.$3;

  late final (double, Vector3, Matrix3) _massProperties = () {
    // Sum the signed tetrahedra from the origin to each face triangle:
    // covariance C = det(A) * A * Ccanon * A^T per tetrahedron (A's columns
    // its corners), then I = trace(C) * Id - C.
    var vol = 0.0;
    final mid = Vector3.zero();
    final cov = Matrix3.zero();
    final canon = Matrix3(2, 1, 1, 1, 2, 1, 1, 1, 2)..scale(1 / 120);
    for (final f in faces) {
      final c = f.corners;
      for (int k = 1; k + 1 < c.length; k++) {
        var a = vertices[c[0]], b = vertices[c[k]], d = vertices[c[k + 1]];
        if ((b - a).cross(d - a).dot(f.normal) < 0) (b, d) = (d, b); // outward winding
        final m = Matrix3.columns(a, b, d);
        final det = m.determinant();
        vol += det / 6;
        mid.add((a + b + d) * (det / 24));
        cov.add(m.multiplied(canon).multiplied(m.transposed())..scale(det));
      }
    }
    final centre = vol.abs() > 1e-18 ? mid / vol : Vector3.zero();
    final tr = cov.entry(0, 0) + cov.entry(1, 1) + cov.entry(2, 2);
    final inertia = Matrix3.identity()
      ..scale(tr)
      ..sub(cov);
    return (vol, centre, inertia);
  }();

  void _build(List<Vector3> pts) {
    const eps = 1e-6;
    final n = pts.length;
    final scale = pts.fold<double>(0, (m, p) => math.max(m, p.length)) + 1e-9;
    final tol = eps * scale;
    final planes = <({Vector3 normal, double d})>[];
    for (int i = 0; i < n; i++) {
      for (int j = i + 1; j < n; j++) {
        for (int k = j + 1; k < n; k++) {
          var nrm = (pts[j] - pts[i]).cross(pts[k] - pts[i]);
          if (nrm.length2 < tol * tol) continue;
          nrm.normalize();
          var d = nrm.dot(pts[i]);
          var above = false, below = false;
          for (final p in pts) {
            final s = nrm.dot(p) - d;
            if (s > tol) above = true;
            if (s < -tol) below = true;
            if (above && below) break;
          }
          if (above && below) continue;
          if (above) {
            nrm = -nrm;
            d = -d;
          }
          if (planes.any((q) => q.normal.dot(nrm) > 1 - 1e-6 && (q.d - d).abs() < tol * 10)) continue;
          planes.add((normal: nrm, d: d));
        }
      }
    }
    // Keep the points that lie on the hull's surface, and build each face.
    final used = <int>{};
    final faceCorners = <List<int>>[];
    final facePlanes = <({Vector3 normal, double d})>[];
    for (final pl in planes) {
      final on = <int>[for (int i = 0; i < n; i++) if ((pl.normal.dot(pts[i]) - pl.d).abs() <= tol * 10) i];
      // Drop points that sit inside the face polygon (not corners).
      final centre = Vector3.zero();
      for (final i in on) {
        centre.add(pts[i]);
      }
      centre.scale(1 / on.length);
      final u = (pts[on.first] - centre);
      if (u.length2 < 1e-18) continue;
      u.normalize();
      final v = pl.normal.cross(u);
      on.sort((a, b) {
        final pa = pts[a] - centre, pb = pts[b] - centre;
        return math.atan2(pa.dot(v), pa.dot(u)).compareTo(math.atan2(pb.dot(v), pb.dot(u)));
      });
      // Remove collinear middles so each corner is a real corner.
      final corners = <int>[];
      for (int t = 0; t < on.length; t++) {
        final prev = pts[on[(t - 1 + on.length) % on.length]], cur = pts[on[t]], next = pts[on[(t + 1) % on.length]];
        if ((cur - prev).cross(next - cur).dot(pl.normal) > tol * tol) corners.add(on[t]);
      }
      if (corners.length < 3) continue;
      faceCorners.add(corners);
      facePlanes.add(pl);
      used.addAll(corners);
    }
    final index = <int, int>{};
    vertices = <Vector3>[];
    for (final i in used.toList()..sort()) {
      index[i] = vertices.length;
      vertices.add(pts[i].clone());
    }
    faces = [
      for (int f = 0; f < faceCorners.length; f++)
        (
          normal: facePlanes[f].normal,
          d: facePlanes[f].d,
          corners: <int>[for (final i in faceCorners[f]) index[i]!],
        ),
    ];
    final seen = <int>{};
    edges = <(int, int)>[];
    for (final f in faces) {
      for (int t = 0; t < f.corners.length; t++) {
        final a = f.corners[t], b = f.corners[(t + 1) % f.corners.length];
        final lo = a < b ? a : b, hi = a < b ? b : a;
        if (seen.add(lo * 1000 + hi)) edges.add((lo, hi));
      }
    }
    final lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
    for (final p in vertices) {
      Vector3.min(lo, p, lo);
      Vector3.max(hi, p, hi);
    }
    boundsMin = lo;
    boundsMax = hi;
  }
}

/// A convex polyhedron in world space, for the narrow phase.
class _Poly {
  _Poly(this.verts, this.faces, this.edges);

  final List<Vector3> verts;

  /// Outward normals and corner indices.
  final List<({Vector3 normal, List<int> corners})> faces;
  final List<(int, int)> edges;

  /// [min, max] of the vertices along [axis].
  (double, double) project(Vector3 axis) {
    var lo = double.infinity, hi = -double.infinity;
    for (final v in verts) {
      final d = v.dot(axis);
      if (d < lo) lo = d;
      if (d > hi) hi = d;
    }
    return (lo, hi);
  }

  Vector3 get centre {
    final c = Vector3.zero();
    for (final v in verts) {
      c.add(v);
    }
    return c..scale(1 / verts.length);
  }
}

/// [b]'s hull in world space.
_Poly _hullPoly(RigidBody b) {
  final rot = _rotationOf(b);
  final hull = b.convexShape!;
  return _Poly(
    [for (final v in hull.vertices) b.position + rot.transformed(v)],
    [for (final f in hull.faces) (normal: rot.transformed(f.normal), corners: f.corners)],
    hull.edges,
  );
}

/// A box as a polyhedron (to meet hulls).
_Poly _boxPoly(RigidBody b) {
  final c = _boxCorners(b); // index = sx*4 + sy*2 + sz, s in {0: -, 1: +}
  final rot = _rotationOf(b);
  final ax = [rot.getColumn(0), rot.getColumn(1), rot.getColumn(2)];
  return _Poly(c, [
    (normal: -ax[0], corners: <int>[0, 1, 3, 2]),
    (normal: ax[0], corners: <int>[4, 6, 7, 5]),
    (normal: -ax[1], corners: <int>[0, 4, 5, 1]),
    (normal: ax[1], corners: <int>[2, 3, 7, 6]),
    (normal: -ax[2], corners: <int>[0, 2, 6, 4]),
    (normal: ax[2], corners: <int>[1, 5, 7, 3]),
  ], const <(int, int)>[
    (0, 4), (1, 5), (2, 6), (3, 7), // along x
    (0, 2), (1, 3), (4, 6), (5, 7), // along y
    (0, 1), (2, 3), (4, 5), (6, 7), // along z
  ]);
}

/// A triangle as a (flat) polyhedron, with only its front face.
_Poly _trianglePoly(Vector3 a, Vector3 b, Vector3 c, Vector3 n) => _Poly(
      [a, b, c],
      [(normal: n, corners: <int>[0, 1, 2])],
      const <(int, int)>[(0, 1), (1, 2), (2, 0)],
    );

/// Contacts between two convex polyhedra (normal from [a] to [b]):
/// separating axes over both sets of faces and every edge pair, then the
/// incident face clipped against the reference face (or the closest points
/// of the two edges). With [onlyFaceOfA], [a]'s face normal is the contact
/// normal whenever it is nearly as good (a triangle of a mesh: no snagging
/// on inner edges, never pushed out of the back).
List<_ContactPoint> _polyVsPoly(_Poly a, _Poly b, double margin, {bool onlyFaceOfA = false}) {
  final toB = b.centre - a.centre;
  // Separation along [axis], measured outward from [from] toward [to]:
  // a face only separates the shapes in the direction it faces.
  double sep(_Poly from, _Poly to, Vector3 axis) {
    final (_, f1) = from.project(axis);
    final (t0, _) = to.project(axis);
    return t0 - f1;
  }

  var faceA = -double.infinity, faceB = -double.infinity, edge = -double.infinity;
  var fa = 0, fb = 0;
  (int, int)? edgePair;
  Vector3? edgeAxis;
  for (int i = 0; i < a.faces.length; i++) {
    final s = sep(a, b, a.faces[i].normal);
    if (s > margin) return const [];
    if (s > faceA) {
      faceA = s;
      fa = i;
    }
  }
  for (int i = 0; i < b.faces.length; i++) {
    final s = sep(b, a, b.faces[i].normal);
    if (s > margin) return const [];
    if (s > faceB) {
      faceB = s;
      fb = i;
    }
  }
  for (int i = 0; i < a.edges.length; i++) {
    final (a0, a1) = a.edges[i];
    final da = a.verts[a1] - a.verts[a0];
    for (int j = 0; j < b.edges.length; j++) {
      final (b0, b1) = b.edges[j];
      final axis = da.cross(b.verts[b1] - b.verts[b0]);
      final len = axis.length;
      if (len < 1e-6) continue;
      axis.scale(1 / len);
      // Edge axes have no side of their own: take the larger separation
      // of the two directions.
      final up = sep(a, b, axis), down = sep(a, b, -axis);
      if (down > up) axis.negate();
      final s = math.max(up, down);
      if (s > margin) return const [];
      if (s > edge) {
        edge = s;
        edgePair = (i, j);
        edgeAxis = axis;
      }
    }
  }

  const relTol = 0.95, absTol = 0.01;
  final faceMax = math.max(faceA, faceB);
  if (!onlyFaceOfA && edgePair != null && edge > relTol * faceMax + absTol) {
    final n = edgeAxis!; // already points from a to b
    final (ea0, ea1) = a.edges[edgePair.$1];
    final (eb0, eb1) = b.edges[edgePair.$2];
    final (pa, pb) = _closestSegmentSegment(a.verts[ea0], a.verts[ea1], b.verts[eb0], b.verts[eb1]);
    return [_ContactPoint((pa + pb) * 0.5, n, -edge)];
  }

  // Face contact. A triangle (onlyFaceOfA) is always the reference.
  final useB = !onlyFaceOfA && faceB > relTol * faceA + absTol;
  final ref = useB ? b : a, inc = useB ? a : b;
  final refFace = ref.faces[useB ? fb : fa];
  final refN = refFace.normal;
  if (onlyFaceOfA && refN.dot(toB) < -1e-9 && faceA < -1e-9) return const [];
  // The incident face: the one most opposed to the reference normal.
  var best = 0;
  var bestDot = double.infinity;
  for (int i = 0; i < inc.faces.length; i++) {
    final d = inc.faces[i].normal.dot(refN);
    if (d < bestDot) {
      bestDot = d;
      best = i;
    }
  }
  var poly = [for (final i in inc.faces[best].corners) inc.verts[i].clone()];
  final rc = refFace.corners;
  for (int t = 0; t < rc.length; t++) {
    final p0 = ref.verts[rc[t]], p1 = ref.verts[rc[(t + 1) % rc.length]];
    final side = (p1 - p0).cross(refN)..normalize(); // outward from the face
    poly = _clip(poly, side, side.dot(p0));
    if (poly.isEmpty) return const [];
  }
  final refD = refN.dot(ref.verts[rc.first]);
  final n = useB ? -refN : refN.clone();
  final pts = <_ContactPoint>[];
  for (final v in poly) {
    final s = refN.dot(v) - refD;
    if (s > margin) continue;
    pts.add(_ContactPoint(v - refN * (s * 0.5), n, -s));
  }
  return _reduce(pts);
}

/// A sphere against a convex polyhedron (normal from the polyhedron to the
/// sphere).
_ContactPoint? _sphereVsPoly(Vector3 c, double r, _Poly p, double margin) {
  // Inside: out through the nearest face.
  var maxS = -double.infinity;
  ({Vector3 normal, List<int> corners})? maxFace;
  for (final f in p.faces) {
    final s = f.normal.dot(c - p.verts[f.corners.first]);
    if (s > maxS) {
      maxS = s;
      maxFace = f;
    }
  }
  if (maxS <= 0) {
    final depth = r - maxS;
    return _ContactPoint(c - maxFace!.normal * maxS, maxFace.normal.clone(), depth);
  }
  // Outside: the closest point on the surface.
  final q = _closestOnPoly(c, p);
  final d = c - q;
  final dist = d.length;
  final depth = r - dist;
  if (depth < -margin) return null;
  final n = dist > 1e-9 ? d / dist : maxFace!.normal.clone();
  return _ContactPoint(q + n * (-depth * 0.5).clamp(-r, 0.0), n, depth);
}

/// The point of [p]'s surface nearest [c] (for [c] outside it).
Vector3 _closestOnPoly(Vector3 c, _Poly p) {
  Vector3? best;
  var bestD = double.infinity;
  for (final f in p.faces) {
    final v0 = p.verts[f.corners.first];
    // Fan the face into triangles.
    for (int t = 1; t + 1 < f.corners.length; t++) {
      final q = _closestOnTriangle(c, v0, p.verts[f.corners[t]], p.verts[f.corners[t + 1]]);
      final d = (q - c).length2;
      if (d < bestD) {
        bestD = d;
        best = q;
      }
    }
  }
  return best ?? p.centre;
}

/// Distance from [c] to the polyhedron (0 inside).
double _distanceToPoly(Vector3 c, _Poly p) {
  for (final f in p.faces) {
    if (f.normal.dot(c - p.verts[f.corners.first]) > 0) {
      return (c - _closestOnPoly(c, p)).length;
    }
  }
  return 0;
}
