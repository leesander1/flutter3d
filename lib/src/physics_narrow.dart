part of 'physics.dart';

// Narrow phase: contact points between two shapes.
//
// Every routine returns contact points whose normal points from body `a` to
// body `b` (pushing `b` along the normal separates them). A point's `depth`
// is the penetration: positive when overlapping, slightly negative for a
// "speculative" point that is still within the contact margin.

/// One contact point between two bodies.
class _ContactPoint {
  _ContactPoint(this.point, this.normal, this.depth);

  /// World position of the contact.
  final Vector3 point;

  /// Unit normal from body a toward body b.
  final Vector3 normal;

  /// Penetration depth (positive = overlapping).
  final double depth;
}

/// Body rotation as a matrix: the same rotation the renderer applies
/// (`Matrix4.compose`). vector_math's `Quaternion.rotate` applies the
/// inverse, so the physics code works with this matrix instead.
Matrix3 _rotationOf(RigidBody b) => b.rotation.asRotationMatrix();

/// World direction of a body-local vector.
Vector3 _toWorld(RigidBody b, Vector3 local) => _rotationOf(b).transformed(local);

/// The world-space end points of a capsule's core segment.
(Vector3, Vector3) _capsuleSegment(RigidBody b) {
  final up = _toWorld(b, Vector3(0, b.capsuleHalfHeight, 0));
  return (b.position - up, b.position + up);
}

/// Closest point to [p] on the segment [a]..[b], and its parameter.
(Vector3, double) _closestOnSegment(Vector3 p, Vector3 a, Vector3 b) {
  final ab = b - a;
  final len2 = ab.length2;
  if (len2 < 1e-12) return (a.clone(), 0.0);
  final t = ((p - a).dot(ab) / len2).clamp(0.0, 1.0);
  return (a + ab * t, t);
}

/// Closest points between segments p1..q1 and p2..q2
/// (Ericson, Real-Time Collision Detection 5.1.9).
(Vector3, Vector3) _closestSegmentSegment(
    Vector3 p1, Vector3 q1, Vector3 p2, Vector3 q2) {
  final d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2;
  final a = d1.length2, e = d2.length2, f = d2.dot(r);
  double s, t;
  if (a <= 1e-12 && e <= 1e-12) return (p1.clone(), p2.clone());
  if (a <= 1e-12) {
    s = 0;
    t = (f / e).clamp(0.0, 1.0);
  } else {
    final c = d1.dot(r);
    if (e <= 1e-12) {
      t = 0;
      s = (-c / a).clamp(0.0, 1.0);
    } else {
      final b = d1.dot(d2);
      final denom = a * e - b * b;
      s = denom > 1e-12 ? ((b * f - c * e) / denom).clamp(0.0, 1.0) : 0.0;
      t = (b * s + f) / e;
      if (t < 0) {
        t = 0;
        s = (-c / a).clamp(0.0, 1.0);
      } else if (t > 1) {
        t = 1;
        s = ((b - c) / a).clamp(0.0, 1.0);
      }
    }
  }
  return (p1 + d1 * s, p2 + d2 * t);
}

/// Contact between a sphere at [ca] radius [ra] (body a) and one at [cb]
/// radius [rb] (body b), or null when farther apart than [margin].
_ContactPoint? _spherePoints(Vector3 ca, double ra, Vector3 cb, double rb, double margin) {
  final d = cb - ca;
  final dist = d.length;
  final depth = ra + rb - dist;
  if (depth < -margin) return null;
  final n = dist > 1e-9 ? d / dist : Vector3(0, 1, 0);
  return _ContactPoint(ca + n * (ra - depth * 0.5), n, depth);
}

/// Sphere (center [c], radius [r]) against an oriented box. The normal
/// points from the box toward the sphere.
_ContactPoint? _sphereVsBox(Vector3 c, double r, RigidBody box, double margin) {
  final rot = _rotationOf(box);
  final h = box.size * 0.5;
  final local = rot.transposed().transformed(c - box.position);
  final closest = Vector3(
    local.x.clamp(-h.x, h.x),
    local.y.clamp(-h.y, h.y),
    local.z.clamp(-h.z, h.z),
  );
  final delta = local - closest;
  final dist2 = delta.length2;
  Vector3 nLocal;
  double depth;
  if (dist2 > 1e-18) {
    final dist = math.sqrt(dist2);
    depth = r - dist;
    if (depth < -margin) return null;
    nLocal = delta / dist;
  } else {
    // Center inside the box: leave through the nearest face.
    final dx = h.x - local.x.abs();
    final dy = h.y - local.y.abs();
    final dz = h.z - local.z.abs();
    if (dx <= dy && dx <= dz) {
      nLocal = Vector3(local.x < 0 ? -1 : 1, 0, 0);
      depth = r + dx;
    } else if (dy <= dz) {
      nLocal = Vector3(0, local.y < 0 ? -1 : 1, 0);
      depth = r + dy;
    } else {
      nLocal = Vector3(0, 0, local.z < 0 ? -1 : 1);
      depth = r + dz;
    }
  }
  final n = rot.transformed(nLocal);
  final onBox = box.position + rot.transformed(closest);
  return _ContactPoint(onBox + n * (-depth * 0.5).clamp(-r, 0.0), n, depth);
}

/// Contacts of a capsule-like segment (radius [r]) against a shape that
/// answers sphere queries: tested at both ends and at the point of the
/// segment nearest the shape (the distance is convex along the segment, so
/// a golden-section search finds it). [sphereAt] returns the contact for a
/// sphere at a point, normal from the other shape toward the segment.
List<_ContactPoint> _segmentContacts(
  Vector3 p, Vector3 q, double r, double margin,
  _ContactPoint? Function(Vector3 center) sphereAt,
  double Function(Vector3 center) distanceAt,
) {
  final ts = <double>[0, 1];
  // Golden-section search for the nearest point along the segment.
  const g = 0.6180339887498949;
  var lo = 0.0, hi = 1.0;
  var x1 = hi - g * (hi - lo), x2 = lo + g * (hi - lo);
  var f1 = distanceAt(p + (q - p) * x1), f2 = distanceAt(p + (q - p) * x2);
  for (int i = 0; i < 24; i++) {
    if (f1 < f2) {
      hi = x2;
      x2 = x1;
      f2 = f1;
      x1 = hi - g * (hi - lo);
      f1 = distanceAt(p + (q - p) * x1);
    } else {
      lo = x1;
      x1 = x2;
      f1 = f2;
      x2 = lo + g * (hi - lo);
      f2 = distanceAt(p + (q - p) * x2);
    }
  }
  ts.add((lo + hi) * 0.5);
  final out = <_ContactPoint>[];
  for (final t in ts) {
    final c = sphereAt(p + (q - p) * t);
    if (c == null || c.depth < -margin) continue;
    // Skip near-duplicates (the nearest point is often an end).
    if (out.any((o) => (o.point - c.point).length2 < r * r * 0.04)) {
      continue;
    }
    out.add(c);
  }
  return out;
}

/// Distance from [p] to an oriented box (0 inside).
double _distanceToBox(Vector3 p, RigidBody box) {
  final local = _rotationOf(box).transposed().transformed(p - box.position);
  final h = box.size * 0.5;
  final dx = math.max(local.x.abs() - h.x, 0.0);
  final dy = math.max(local.y.abs() - h.y, 0.0);
  final dz = math.max(local.z.abs() - h.z, 0.0);
  return math.sqrt(dx * dx + dy * dy + dz * dz);
}

/// The 8 corners of an oriented box.
List<Vector3> _boxCorners(RigidBody b) {
  final rot = _rotationOf(b);
  final h = b.size * 0.5;
  return [
    for (final sx in const [-1.0, 1.0])
      for (final sy in const [-1.0, 1.0])
        for (final sz in const [-1.0, 1.0])
          b.position + rot.transformed(Vector3(sx * h.x, sy * h.y, sz * h.z)),
  ];
}

/// Keep at most four points, chosen to cover the contact patch: the
/// deepest, the one farthest from it, the one farthest from that line, and
/// the one farthest from those three.
List<_ContactPoint> _reduce(List<_ContactPoint> input) {
  // Merge points that coincide (within 1 mm), keeping the deeper.
  final pts = <_ContactPoint>[];
  for (final p in input) {
    final i = pts.indexWhere((o) => (o.point - p.point).length2 < 1e-6);
    if (i < 0) {
      pts.add(p);
    } else if (p.depth > pts[i].depth) {
      pts[i] = p;
    }
  }
  if (pts.length <= 4) return pts;
  var first = pts[0];
  for (final p in pts) {
    if (p.depth > first.depth) first = p;
  }
  _ContactPoint best(double Function(_ContactPoint) score) {
    var b = pts[0];
    var s = score(b);
    for (final p in pts) {
      final v = score(p);
      if (v > s) {
        s = v;
        b = p;
      }
    }
    return b;
  }

  final second = best((p) => (p.point - first.point).length2);
  final line = second.point - first.point;
  final third = best((p) => line.cross(p.point - first.point).length2);
  final fourth = best((p) => math.min(
      (p.point - first.point).length2,
      math.min((p.point - second.point).length2, (p.point - third.point).length2)));
  return [first, second, third, fourth];
}

// ---------------------------------------------------------------------------
// Box vs box: separating axes, then clip the incident face against the
// reference face (face contacts) or join the closest edges (edge contacts).

List<_ContactPoint> _boxVsBox(RigidBody a, RigidBody b, double margin) {
  final ra = _rotationOf(a), rb = _rotationOf(b);
  final ua = [ra.getColumn(0), ra.getColumn(1), ra.getColumn(2)];
  final ub = [rb.getColumn(0), rb.getColumn(1), rb.getColumn(2)];
  final ea = a.size * 0.5, eb = b.size * 0.5;
  final t = b.position - a.position;

  double extent(List<Vector3> u, Vector3 e, Vector3 axis) =>
      e.x * u[0].dot(axis).abs() + e.y * u[1].dot(axis).abs() + e.z * u[2].dot(axis).abs();

  // Best (largest) separation for each class of axis.
  var faceA = -double.infinity, faceB = -double.infinity, edge = -double.infinity;
  int faceAIndex = 0, faceBIndex = 0, edgeI = 0, edgeJ = 0;
  Vector3 edgeAxis = Vector3(1, 0, 0);
  for (int i = 0; i < 3; i++) {
    final s = t.dot(ua[i]).abs() - (ea[i] + extent(ub, eb, ua[i]));
    if (s > margin) return const [];
    if (s > faceA) {
      faceA = s;
      faceAIndex = i;
    }
  }
  for (int i = 0; i < 3; i++) {
    final s = t.dot(ub[i]).abs() - (eb[i] + extent(ua, ea, ub[i]));
    if (s > margin) return const [];
    if (s > faceB) {
      faceB = s;
      faceBIndex = i;
    }
  }
  for (int i = 0; i < 3; i++) {
    for (int j = 0; j < 3; j++) {
      final axis = ua[i].cross(ub[j]);
      final len = axis.length;
      if (len < 1e-5) continue; // parallel edges: covered by the face axes
      axis.scale(1 / len);
      final s = t.dot(axis).abs() - (extent(ua, ea, axis) + extent(ub, eb, axis));
      if (s > margin) return const [];
      if (s > edge) {
        edge = s;
        edgeI = i;
        edgeJ = j;
        edgeAxis = axis;
      }
    }
  }

  // Prefer face contacts (more stable): an edge axis must separate clearly
  // more (penetrate clearly less) than the best face axis. Separations are
  // negative when overlapping, so scaling the face value by 0.95 makes it
  // slightly less negative, and the edge has to beat that.
  const relTol = 0.95, absTol = 0.01;
  final faceMax = math.max(faceA, faceB);
  if (edge > relTol * faceMax + absTol) {
    final n = t.dot(edgeAxis) < 0 ? -edgeAxis : edgeAxis;
    // The edge of a nearest b, and the edge of b nearest a.
    var ca = a.position.clone();
    var cb = b.position.clone();
    for (int k = 0; k < 3; k++) {
      if (k != edgeI) ca += ua[k] * (ea[k] * (ua[k].dot(n) > 0 ? 1 : -1));
      if (k != edgeJ) cb += ub[k] * (eb[k] * (ub[k].dot(n) > 0 ? -1 : 1));
    }
    final (pa, pb) = _closestSegmentSegment(
        ca - ua[edgeI] * ea[edgeI], ca + ua[edgeI] * ea[edgeI],
        cb - ub[edgeJ] * eb[edgeJ], cb + ub[edgeJ] * eb[edgeJ]);
    final depth = -edge;
    return [_ContactPoint((pa + pb) * 0.5, n, depth)];
  }

  // Face contact: pick the reference box.
  final useB = faceB > relTol * faceA + absTol;
  final ref = useB ? b : a;
  final inc = useB ? a : b;
  final uRef = useB ? ub : ua, uInc = useB ? ua : ub;
  final eRef = useB ? eb : ea, eInc = useB ? ea : eb;
  final axis = useB ? faceBIndex : faceAIndex;
  final towardInc = inc.position - ref.position;
  final refN = uRef[axis].dot(towardInc) < 0 ? -uRef[axis] : uRef[axis].clone();
  final refCenter = ref.position + refN * eRef[axis];

  // Incident face: the face of inc most opposed to refN.
  var k = 0;
  var bestDot = -1.0;
  for (int i = 0; i < 3; i++) {
    final d = uInc[i].dot(refN).abs();
    if (d > bestDot) {
      bestDot = d;
      k = i;
    }
  }
  final incN = uInc[k].dot(refN) > 0 ? -uInc[k] : uInc[k].clone();
  final incCenter = inc.position + incN * eInc[k];
  final k1 = (k + 1) % 3, k2 = (k + 2) % 3;
  final s1 = uInc[k1] * eInc[k1], s2 = uInc[k2] * eInc[k2];
  var poly = <Vector3>[
    incCenter + s1 + s2,
    incCenter - s1 + s2,
    incCenter - s1 - s2,
    incCenter + s1 - s2,
  ];

  // Clip against the four side planes of the reference face.
  for (int i = 0; i < 3; i++) {
    if (i == axis) continue;
    for (final sign in const [1.0, -1.0]) {
      final pn = uRef[i] * sign;
      final offset = pn.dot(ref.position) + eRef[i];
      poly = _clip(poly, pn, offset);
      if (poly.isEmpty) return const [];
    }
  }

  // Keep the points at or below the reference face (within the margin).
  final n = useB ? -refN : refN; // a -> b
  final pts = <_ContactPoint>[];
  for (final v in poly) {
    final sep = refN.dot(v - refCenter);
    if (sep > margin) continue;
    // Halfway between the incident point and the reference face.
    pts.add(_ContactPoint(v - refN * (sep * 0.5), n, -sep));
  }
  return _reduce(pts);
}

/// Sutherland-Hodgman: keep the part of [poly] where `n . x <= offset`.
List<Vector3> _clip(List<Vector3> poly, Vector3 n, double offset) {
  final out = <Vector3>[];
  for (int i = 0; i < poly.length; i++) {
    final p = poly[i], q = poly[(i + 1) % poly.length];
    final dp = n.dot(p) - offset, dq = n.dot(q) - offset;
    if (dp <= 0) out.add(p);
    // A strict crossing only: a corner lying on the plane is kept once,
    // not again as an "intersection" (duplicate points skew the solver).
    if ((dp < 0 && dq > 0) || (dp > 0 && dq < 0)) {
      out.add(p + (q - p) * (dp / (dp - dq)));
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Ground (flat plane or height function).

/// The ground's height and upward unit normal at (x, z).
(double, Vector3) _groundAt(double Function(double x, double z)? height, double x, double z) {
  if (height == null) return (0.0, Vector3(0, 1, 0));
  const e = 0.05;
  final dx = (height(x + e, z) - height(x - e, z)) / (2 * e);
  final dz = (height(x, z + e) - height(x, z - e)) / (2 * e);
  return (height(x, z), Vector3(-dx, 1, -dz)..normalize());
}

/// Contact of a sphere at [c] radius [r] with the ground.
_ContactPoint? _sphereVsGround(
    Vector3 c, double r, double Function(double x, double z)? height, double margin) {
  var (h, n) = _groundAt(height, c.x, c.z);
  var x = c.x, z = c.z;
  if (height != null) {
    // Re-sample under the sphere's lowest point on the slope, and measure
    // to the tangent plane there.
    final low = c - n * r;
    x = low.x;
    z = low.z;
    (h, n) = _groundAt(height, x, z);
  }
  final sep = (c - Vector3(x, h, z)).dot(n) - r;
  if (sep > margin) return null;
  return _ContactPoint(c - n * (r + sep * 0.5), n, -sep);
}

/// Contacts of [b] with the ground, normal pointing up (ground is body a).
List<_ContactPoint> _groundContacts(
    RigidBody b, double Function(double x, double z)? height, double margin) {
  switch (b.shape) {
    case BodyShape.sphere:
      final c = _sphereVsGround(b.position, b.radius!, height, margin);
      return c == null ? const [] : [c];
    case BodyShape.capsule:
      final (p, q) = _capsuleSegment(b);
      return [
        for (final end in [p, q])
          if (_sphereVsGround(end, b.radius!, height, margin) case final c?) c,
      ];
    case BodyShape.box:
      final pts = <_ContactPoint>[];
      for (final v in _boxCorners(b)) {
        final (h, n) = _groundAt(height, v.x, v.z);
        final sep = (v.y - h) * n.y;
        if (sep > margin) continue;
        pts.add(_ContactPoint(v - n * (sep * 0.5), n, -sep));
      }
      return _reduce(pts);
    case BodyShape.convex:
      final pts = <_ContactPoint>[];
      for (final v in _hullPoly(b).verts) {
        final (h, n) = _groundAt(height, v.x, v.z);
        final sep = (v.y - h) * n.y;
        if (sep > margin) continue;
        pts.add(_ContactPoint(v - n * (sep * 0.5), n, -sep));
      }
      return _reduce(pts);
    case BodyShape.mesh:
      return const [];
  }
}

// ---------------------------------------------------------------------------
// Triangles (mesh colliders).

/// Closest point on triangle a, b, c to p (Ericson 5.1.5).
Vector3 _closestOnTriangle(Vector3 p, Vector3 a, Vector3 b, Vector3 c) {
  final ab = b - a, ac = c - a, ap = p - a;
  final d1 = ab.dot(ap), d2 = ac.dot(ap);
  if (d1 <= 0 && d2 <= 0) return a.clone();
  final bp = p - b;
  final d3 = ab.dot(bp), d4 = ac.dot(bp);
  if (d3 >= 0 && d4 <= d3) return b.clone();
  final vc = d1 * d4 - d3 * d2;
  if (vc <= 0 && d1 >= 0 && d3 <= 0) return a + ab * (d1 / (d1 - d3));
  final cp = p - c;
  final d5 = ab.dot(cp), d6 = ac.dot(cp);
  if (d6 >= 0 && d5 <= d6) return c.clone();
  final vb = d5 * d2 - d1 * d6;
  if (vb <= 0 && d2 >= 0 && d6 <= 0) return a + ac * (d2 / (d2 - d6));
  final va = d3 * d6 - d5 * d4;
  if (va <= 0 && (d4 - d3) >= 0 && (d5 - d6) >= 0) {
    return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)));
  }
  final denom = 1 / (va + vb + vc);
  return a + ab * (vb * denom) + ac * (vc * denom);
}

/// A sphere against one triangle (normal from the triangle to the sphere).
/// Triangles are one-sided: a sphere wholly behind one is ignored, and one
/// partly behind is pushed out through the front.
_ContactPoint? _sphereVsTriangle(
    Vector3 c, double r, Vector3 a, Vector3 b, Vector3 tc, Vector3 faceN, double margin) {
  final planeDist = (c - a).dot(faceN);
  if (planeDist < -r || planeDist > r + margin) return null;
  final q = _closestOnTriangle(c, a, b, tc);
  final d = c - q;
  final dist = d.length;
  if (planeDist >= 0) {
    final depth = r - dist;
    if (depth < -margin) return null;
    final n = dist > 1e-9 ? d / dist : faceN.clone();
    return _ContactPoint(q + n * (-depth * 0.5).clamp(-r, 0.0), n, depth);
  }
  // Behind the plane: only when the centre projects inside the face.
  final proj = c - faceN * planeDist;
  if ((proj - q).length2 > 1e-10) return null;
  final depth = r - planeDist;
  return _ContactPoint(proj, faceN.clone(), depth);
}

/// Points of a triangle's plane that lie inside it (barycentric test with a
/// small tolerance).
bool _insideTriangle(Vector3 p, Vector3 a, Vector3 b, Vector3 c, Vector3 n) {
  const tol = 1e-4;
  return (b - a).cross(p - a).dot(n) >= -tol &&
      (c - b).cross(p - b).dot(n) >= -tol &&
      (a - c).cross(p - c).dot(n) >= -tol;
}

/// A box against one triangle (normal from the triangle to the box).
List<_ContactPoint> _boxVsTriangle(
    RigidBody box, Vector3 a, Vector3 b, Vector3 c, Vector3 faceN, double margin) {
  final rot = _rotationOf(box);
  final u = [rot.getColumn(0), rot.getColumn(1), rot.getColumn(2)];
  final e = box.size * 0.5;
  final tri = [a, b, c];
  final edges = [b - a, c - b, a - c];

  // Separating axes: the face normal, the box faces, and the edge crosses.
  final axes = <Vector3>[faceN.clone(), ...u.map((v) => v.clone())];
  for (final ed in edges) {
    for (final ax in u) {
      final x = ed.cross(ax);
      final len = x.length;
      if (len > 1e-6) axes.add(x / len);
    }
  }
  Vector3? bestN;
  var bestDepth = double.infinity;
  double faceDepth = double.infinity;
  for (int i = 0; i < axes.length; i++) {
    var n = axes[i];
    // Orient from the triangle toward the box.
    final triMid = (a + b + c) / 3.0;
    if (n.dot(box.position - triMid) < 0) {
      if (i == 0) continue; // never push a box out through the back face
      n = -n;
    }
    final r = e.x * u[0].dot(n).abs() + e.y * u[1].dot(n).abs() + e.z * u[2].dot(n).abs();
    final boxMin = box.position.dot(n) - r;
    final triMax = math.max(a.dot(n), math.max(b.dot(n), c.dot(n)));
    final depth = triMax - boxMin;
    if (depth < -margin) return const [];
    if (i == 0) faceDepth = depth;
    if (depth < bestDepth) {
      bestDepth = depth;
      bestN = n;
    }
  }
  if (bestN == null) return const [];
  // Prefer the triangle's own normal (avoids snagging on inner edges).
  final useFace = faceDepth <= bestDepth + 0.02;
  final n = useFace ? faceN.clone() : bestN;
  final depthAlong = useFace ? faceDepth : bestDepth;

  final pts = <_ContactPoint>[];
  final triMax = math.max(a.dot(n), math.max(b.dot(n), c.dot(n)));
  for (final v in _boxCorners(box)) {
    final sep = v.dot(n) - triMax;
    if (sep > margin) continue;
    final onPlane = v - faceN * (v - a).dot(faceN);
    if (!_insideTriangle(onPlane, a, b, c, faceN)) continue;
    pts.add(_ContactPoint(v - n * (sep * 0.5), n, -sep));
  }
  // Triangle corners inside the box (a small triangle under a big box).
  final inv = rot.transposed();
  for (final t in tri) {
    final l = inv.transformed(t - box.position);
    if (l.x.abs() > e.x + margin || l.y.abs() > e.y + margin || l.z.abs() > e.z + margin) {
      continue;
    }
    final r = e.x * u[0].dot(n).abs() + e.y * u[1].dot(n).abs() + e.z * u[2].dot(n).abs();
    final depth = t.dot(n) - (box.position.dot(n) - r);
    pts.add(_ContactPoint(t.clone(), n, math.min(depth, depthAlong)));
  }
  if (pts.isEmpty) {
    // Edge against edge: one point between the nearest features.
    final mid = (a + b + c) / 3.0;
    final local = inv.transformed(mid - box.position);
    final clamped = Vector3(local.x.clamp(-e.x, e.x), local.y.clamp(-e.y, e.y), local.z.clamp(-e.z, e.z));
    final onBox = box.position + rot.transformed(clamped);
    pts.add(_ContactPoint(_closestOnTriangle(onBox, a, b, c), n, depthAlong));
  }
  return _reduce(pts);
}
