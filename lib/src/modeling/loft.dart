/// Lofted surfaces: a cross-section swept along z, the way car bodies are
/// shaped. Every vehicle body in the showroom is built with these.
library;

import 'dart:math' as math;

import '../../flutter3d.dart';

/// A smooth function of z through keyframes `[z, value]` (any order):
/// cubic Hermite with Catmull-Rom tangents, flat beyond the ends.
double Function(double) keyed(List<List<double>> keys) {
  final k = [...keys]..sort((a, b) => a[0].compareTo(b[0]));
  final n = k.length;
  double slope(int i) {
    if (i <= 0 || i >= n - 1) return 0;
    return (k[i + 1][1] - k[i - 1][1]) / (k[i + 1][0] - k[i - 1][0]);
  }

  return (z) {
    if (z <= k.first[0]) return k.first[1];
    if (z >= k.last[0]) return k.last[1];
    var i = 0;
    while (z > k[i + 1][0]) {
      i++;
    }
    final x0 = k[i][0], x1 = k[i + 1][0], h = x1 - x0;
    final t = (z - x0) / h, t2 = t * t, t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * k[i][1] +
        (t3 - 2 * t2 + t) * h * slope(i) +
        (-2 * t3 + 3 * t2) * k[i + 1][1] +
        (t3 - t2) * h * slope(i + 1);
  };
}

/// A Catmull-Rom curve through [points], [steps] samples per span; the
/// ends are kept. Points listed in [sharp] (by index) stay corners.
List<Vector2> smoothPolyline(List<Vector2> points, {int steps = 3, Set<int> sharp = const <int>{}}) {
  final n = points.length;
  if (n < 3) return points;
  final out = <Vector2>[points.first];
  for (int i = 0; i < n - 1; i++) {
    final p1 = points[i], p2 = points[i + 1];
    final p0 = (i == 0 || sharp.contains(i)) ? p1 * 2 - p2 : points[i - 1];
    final p3 = (i + 2 >= n || sharp.contains(i + 1)) ? p2 * 2 - p1 : points[i + 2];
    for (int s = 1; s <= steps; s++) {
      final t = s / steps, t2 = t * t, t3 = t2 * t;
      out.add((p1 * 2 + (p2 - p0) * t + (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2 + (p1 * 3 - p0 - p2 * 3 + p3) * t3) * 0.5);
    }
  }
  return out;
}

/// Where one quad of a loft goes: which builder, in which color.
typedef LoftPick = (MeshBuilder, Vector4?) Function(double z, double s, Vector3 centre);

/// Sweep a half cross-section along z and mirror it across x = 0.
///
/// [half] gives, for a station z, the section's +x half as points from the
/// bottom centre (x = 0) round to the top centre (x = 0); it is mirrored to
/// make the -x half, so the full ring is closed. Every station must return
/// the same number of points. Two stations at the same z make a vertical
/// wall between their sections (a wheel arch edge, say).
///
/// [pick] chooses the builder and color for each quad from its centre:
/// z, s (0 at the bottom centre, 1 at the top centre, by point index along
/// the half section) and the quad's centre point.
///
/// [capStart] and [capEnd] close the first and last station with a flat
/// face in that builder and color.
void loftMirrored(
  List<double> stations,
  List<Vector2> Function(double z) half,
  LoftPick pick, {
  (MeshBuilder, Vector4?)? capStart,
  (MeshBuilder, Vector4?)? capEnd,
  double creaseDegrees = 28,
}) {
  final rings = <List<Vector3>>[];
  final ss = <double>[];
  for (final z in stations) {
    final h = half(z);
    final m = h.length;
    // Full ring: +x half bottom→top, then -x half top→bottom (skipping the
    // shared centre points).
    final ring = <Vector3>[for (final p in h) Vector3(p.x, p.y, z)];
    for (int i = m - 2; i >= 1; i--) {
      ring.add(Vector3(-h[i].x, h[i].y, z));
    }
    rings.add(ring);
    if (ss.isEmpty) {
      for (int i = 0; i < ring.length; i++) {
        ss.add(i <= m - 1 ? i / (m - 1) : (2 * (m - 1) - i) / (m - 1));
      }
    }
  }
  final n = rings.first.length;
  final cosCrease = math.cos(creaseDegrees * math.pi / 180);

  // Tangent across the section at each point (closed ring).
  Vector3 across(List<Vector3> r, int j) {
    final a = r[(j - 1 + n) % n], b = r[(j + 1) % n];
    final d = b - a;
    return d.length2 < 1e-12 ? Vector3(1, 0, 0) : d.normalized();
  }

  // Tangent along z for strip k (k -> k+1) at point j.
  Vector3? along(int k, int j) {
    if (k < 0 || k >= rings.length - 1) return null;
    final d = rings[k + 1][j] - rings[k][j];
    return d.length2 < 1e-10 ? null : d.normalized();
  }

  Vector3 normalAt(int k, int j, int strip) {
    // The along-tangent of this strip, blended with the neighbouring strip
    // when the surface bends gently there.
    var t = along(strip, j) ?? Vector3(0, 0, 1);
    final other = strip == k ? along(k - 1, j) : along(k, j);
    if (other != null && other.dot(t) > cosCrease) t = (t + other)..normalize();
    final nrm = t.cross(across(rings[k], j));
    if (nrm.length2 < 1e-12) return Vector3(0, 1, 0);
    nrm.normalize();
    // Point away from the section's middle.
    final p = rings[k][j];
    final out = Vector3(p.x, p.y - _midY(rings[k]), 0);
    if (out.length2 > 1e-9 && nrm.dot(out) < 0) nrm.negate();
    return nrm;
  }

  for (int k = 0; k < rings.length - 1; k++) {
    final r0 = rings[k], r1 = rings[k + 1];
    for (int j = 0; j < n; j++) {
      final j1 = (j + 1) % n;
      final a = r0[j], b = r0[j1], c = r1[j1], d = r1[j];
      if ((a - d).length2 < 1e-10 && (b - c).length2 < 1e-10) continue;
      final na = normalAt(k, j, k), nb = normalAt(k, j1, k);
      final nc = normalAt(k + 1, j1, k), nd = normalAt(k + 1, j, k);
      final centre = (a + b + c + d) * 0.25;
      final sMid = j1 == 0 ? ss[j] : (ss[j] + ss[j1]) / 2;
      final (builder, color) = pick(centre.z, sMid, centre);
      _tri(builder, a, b, c, na, nb, nc, color);
      _tri(builder, a, c, d, na, nc, nd, color);
    }
  }

  void cap(List<Vector3> ring, (MeshBuilder, Vector4?) target, bool front) {
    final pts = <Vector2>[for (final p in ring) Vector2(p.x, p.y)];
    final z = ring.first.z;
    final nrm = Vector3(0, 0, front ? 1 : -1);
    for (final t in triangulate(pts)) {
      final a = ring[t[0]], b = ring[t[1]], c = ring[t[2]];
      _tri(target.$1, a, b, c, nrm, nrm, nrm, target.$2, faceZ: z);
    }
  }

  if (capStart != null) cap(rings.first, capStart, false);
  if (capEnd != null) cap(rings.last, capEnd, true);
}

double _midY(List<Vector3> ring) {
  var lo = double.infinity, hi = -double.infinity;
  for (final p in ring) {
    lo = math.min(lo, p.y);
    hi = math.max(hi, p.y);
  }
  return (lo + hi) / 2;
}

/// Emit a smooth triangle wound so its face points along its normals.
void _tri(
  MeshBuilder b,
  Vector3 p0,
  Vector3 p1,
  Vector3 p2,
  Vector3 n0,
  Vector3 n1,
  Vector3 n2,
  Vector4? color, {
  double? faceZ,
}) {
  final face = (p1 - p0).cross(p2 - p0);
  if (face.length2 < 1e-14) return;
  if (face.dot(n0 + n1 + n2) < 0) {
    b.triSmooth(p0, p2, p1, n0, n2, n1, color: color);
  } else {
    b.triSmooth(p0, p1, p2, n0, n1, n2, color: color);
  }
}

/// A plain sweep of an open [profile] (not mirrored), for parts like the
/// canopy whose section is already whole: every station returns the same
/// number of points.
///
/// Normals face away from [outwardFrom] (in the section's x/y), or, with
/// [outwardAt], from a point given per station. Use that when the
/// sections move about along the sweep (a swept, tapered wing): with one
/// fixed point, a section far from it gets some normals flipped and some
/// not, and the triangles between them come out inside out.
void loftOpen(
  List<double> stations,
  List<Vector2> Function(double z) profile,
  LoftPick pick, {
  double creaseDegrees = 28,
  Vector3? outwardFrom,
  Vector2 Function(double z)? outwardAt,
}) {
  final rings = <List<Vector3>>[
    for (final z in stations) <Vector3>[for (final p in profile(z)) Vector3(p.x, p.y, z)],
  ];
  final n = rings.first.length;
  final cosCrease = math.cos(creaseDegrees * math.pi / 180);
  Vector3 across(List<Vector3> r, int j) {
    final a = r[math.max(j - 1, 0)], b = r[math.min(j + 1, n - 1)];
    final d = b - a;
    return d.length2 < 1e-12 ? Vector3(1, 0, 0) : d.normalized();
  }

  Vector3? along(int k, int j) {
    if (k < 0 || k >= rings.length - 1) return null;
    final d = rings[k + 1][j] - rings[k][j];
    return d.length2 < 1e-10 ? null : d.normalized();
  }

  final fixed = outwardFrom ?? Vector3(0, 0, 0);
  final centres = <Vector2>[
    for (final z in stations) outwardAt?.call(z) ?? Vector2(fixed.x, fixed.y),
  ];
  Vector3 normalAt(int k, int j, int strip) {
    var t = along(strip, j) ?? Vector3(0, 0, 1);
    final other = strip == k ? along(k - 1, j) : along(k, j);
    if (other != null && other.dot(t) > cosCrease) t = (t + other)..normalize();
    final nrm = t.cross(across(rings[k], j));
    if (nrm.length2 < 1e-12) return Vector3(0, 1, 0);
    nrm.normalize();
    final p = rings[k][j], c = centres[k];
    final out = Vector3(p.x - c.x, p.y - c.y, 0);
    if (out.length2 > 1e-9 && nrm.dot(out) < 0) nrm.negate();
    return nrm;
  }

  for (int k = 0; k < rings.length - 1; k++) {
    final r0 = rings[k], r1 = rings[k + 1];
    for (int j = 0; j < n - 1; j++) {
      final a = r0[j], b = r0[j + 1], c = r1[j + 1], d = r1[j];
      if ((a - d).length2 < 1e-10 && (b - c).length2 < 1e-10) continue;
      final na = normalAt(k, j, k), nb = normalAt(k, j + 1, k);
      final nc = normalAt(k + 1, j + 1, k), nd = normalAt(k + 1, j, k);
      final centre = (a + b + c + d) * 0.25;
      final (builder, color) = pick(centre.z, (j + 0.5) / (n - 1), centre);
      _tri(builder, a, b, c, na, nb, nc, color);
      _tri(builder, a, c, d, na, nc, nd, color);
    }
  }
}

/// Stations from [z0] to [z1] (either order) about [step] apart, plus any
/// [extra] stations; sorted ascending. A value listed twice in [extra]
/// stays twice (a wall).
List<double> stationsBetween(double z0, double z1, double step, {List<double> extra = const <double>[]}) {
  final lo = math.min(z0, z1), hi = math.max(z0, z1);
  final count = math.max(1, ((hi - lo) / step).ceil());
  final out = <double>[for (int i = 0; i <= count; i++) lo + (hi - lo) * i / count];
  // Drop regular stations that would sit right on top of an extra one.
  out.removeWhere((z) => extra.any((e) => (e - z).abs() < step * 0.3));
  out.addAll(extra);
  out.sort();
  return out;
}

/// Lay a flat [outline] onto a curved surface: the outline is triangulated,
/// split until no edge is longer than [maxEdge], and every point is mapped
/// through [place] to a surface point and normal. Used for lamps, intakes
/// and trim that must follow the body's curves with crisp edges.
void decal(
  MeshBuilder b,
  List<Vector2> outline,
  (Vector3, Vector3) Function(Vector2 p) place, {
  double maxEdge = 0.03,
  Vector4? color,
}) {
  // Drop repeated points (a clamped section has some); they break the
  // triangulation.
  final pts = <Vector2>[];
  for (final p in outline) {
    if (pts.isEmpty || pts.last.distanceToSquared(p) > 1e-8) pts.add(p);
  }
  while (pts.length > 2 && pts.first.distanceToSquared(pts.last) <= 1e-8) {
    pts.removeLast();
  }
  // triangulate() wants a counter-clockwise outline.
  var area = 0.0;
  for (int i = 0; i < pts.length; i++) {
    final p = pts[i], q = pts[(i + 1) % pts.length];
    area += p.x * q.y - q.x * p.y;
  }
  outline = area >= 0 ? pts : pts.reversed.toList();
  // Each point is placed once, however many triangles share it.
  final placed = <(double, double), (Vector3, Vector3)>{};
  (Vector3, Vector3) at(Vector2 p) => placed.putIfAbsent((p.x, p.y), () => place(p));
  final m2 = maxEdge * maxEdge;
  // Halve the longest edge until every edge is under [maxEdge]. (Splitting
  // all three edges at once turns a long sliver into thousands of
  // needlessly tiny triangles.)
  void split(Vector2 a, Vector2 c1, Vector2 c2, int depth) {
    final ab = a.distanceToSquared(c1), bc = c1.distanceToSquared(c2), ca = c2.distanceToSquared(a);
    final longest = math.max(ab, math.max(bc, ca));
    if (depth < 24 && longest > m2) {
      if (longest == ab) {
        final m = (a + c1) * 0.5;
        split(a, m, c2, depth + 1);
        split(m, c1, c2, depth + 1);
      } else if (longest == bc) {
        final m = (c1 + c2) * 0.5;
        split(a, c1, m, depth + 1);
        split(a, m, c2, depth + 1);
      } else {
        final m = (c2 + a) * 0.5;
        split(a, c1, m, depth + 1);
        split(m, c1, c2, depth + 1);
      }
      return;
    }
    final (pa, na) = at(a);
    final (pb, nb) = at(c1);
    final (pc, nc) = at(c2);
    _tri(b, pa, pb, pc, na, nb, nc, color);
  }

  for (final t in triangulate(outline)) {
    split(outline[t[0]], outline[t[1]], outline[t[2]], 0);
  }
}

/// A strip decal between two polylines of the same length, [lower] and
/// [upper] (points in the surface's own 2D coordinates, matched pair by
/// pair), laid as one quad per pair of points. Use it for stripes, panel
/// lines and other long, thin marks: a long sliver given to [decal] is
/// split thousands of times to get its short side under `maxEdge`.
void bandDecal(
  MeshBuilder b,
  List<Vector2> lower,
  List<Vector2> upper,
  (Vector3, Vector3) Function(Vector2 p) place, {
  Vector4? color,
}) {
  for (int i = 0; i + 1 < lower.length; i++) {
    final (p0, n0) = place(lower[i]);
    final (p1, n1) = place(lower[i + 1]);
    final (p2, n2) = place(upper[i + 1]);
    final (p3, n3) = place(upper[i]);
    _tri(b, p0, p1, p2, n0, n1, n2, color);
    _tri(b, p0, p2, p3, n0, n2, n3, color);
  }
}

/// The part of a closed polygon below (or, with [above], above) the line
/// y = [cut].
List<Vector2> clipY(List<Vector2> poly, double cut, {bool above = false}) {
  bool inside(Vector2 p) => above ? p.y >= cut : p.y <= cut;
  final out = <Vector2>[];
  for (int i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    if (inside(a)) out.add(a);
    if (inside(a) != inside(b)) {
      final t = (cut - a.y) / (b.y - a.y);
      out.add(Vector2(a.x + (b.x - a.x) * t, cut));
    }
  }
  return out;
}

/// The full closed outline (both halves) of a mirrored half section.
List<Vector2> mirroredOutline(List<Vector2> half) => <Vector2>[
  ...half,
  for (int i = half.length - 2; i >= 1; i--) Vector2(-half[i].x, half[i].y),
];
