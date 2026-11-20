/// Procedural mesh builder — models made in code, no asset files.
///
/// [MeshBuilder] collects triangles (position + normal + color) and turns
/// them into a [Mesh]. It has the primitives a low-poly modeller needs:
/// boxes, wedges, cylinders, spheres, tori, extruded outlines, lathed
/// profiles and height-field grids, all placed through a transform stack.
///
/// Conventions: right-handed, y up, front faces wound counter-clockwise seen
/// from outside. Colors are rgba in 0..1; an alpha below 1 makes glass.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import 'mesh.dart';

/// Builds a [Mesh] from primitives.
class MeshBuilder {
  MeshBuilder({Vector4? color}) : color = color ?? Vector4(1, 1, 1, 1);

  /// The color given to the faces added next.
  Vector4 color;

  final List<Vector3> _positions = <Vector3>[];
  final List<Vector3> _normals = <Vector3>[];
  final List<Vector4> _colors = <Vector4>[];
  final List<Vector2> _uvs = <Vector2>[];
  static final Vector2 _noUv = Vector2.zero();

  final List<Matrix4> _stack = <Matrix4>[];
  Matrix4 _m = Matrix4.identity();
  bool _flip = false;

  /// Triangles added so far.
  int get triangleCount => _positions.length ~/ 3;

  /// Apply [m] to everything added until the matching [pop].
  void push(Matrix4 m) {
    _stack.add(_m);
    _m = _m.multiplied(m);
    _flip = _m.determinant() < 0;
  }

  /// Shorthand for [push] with a translation.
  void pushTranslate(double x, double y, double z) =>
      push(Matrix4.translationValues(x, y, z));

  void pop() {
    _m = _stack.removeLast();
    _flip = _m.determinant() < 0;
  }

  /// Run [body] with [m] pushed.
  void withTransform(Matrix4 m, void Function() body) {
    push(m);
    body();
    pop();
  }

  /// Optional bend applied to every point before the transform stack (taper
  /// a hood, bow a roof). Normals are left as they were, so keep it gentle.
  Vector3 Function(Vector3 p)? warp;

  /// Like [warp], but applied after the transform stack, in the builder's
  /// own space: one bend for a whole assembly whatever each part's
  /// transform (narrow a cabin toward its roof, tuck a body in at the sill).
  Vector3 Function(Vector3 p)? postWarp;

  Vector3 _point(Vector3 p) {
    final w = warp;
    final q = _m.transformed3(w == null ? p : w(p));
    final after = postWarp;
    return after == null ? q : after(q);
  }

  Vector3 _dir(Vector3 n) {
    final s = _m.storage;
    final x = s[0] * n.x + s[4] * n.y + s[8] * n.z;
    final y = s[1] * n.x + s[5] * n.y + s[9] * n.z;
    final z = s[2] * n.x + s[6] * n.y + s[10] * n.z;
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-12) return Vector3(0, 1, 0);
    return Vector3(x / len, y / len, z / len);
  }

  void _emit(Vector3 a, Vector3 b, Vector3 c, Vector3 na, Vector3 nb,
      Vector3 nc, Vector4 col,
      [Vector2? ta, Vector2? tb, Vector2? tc]) {
    final ua = ta ?? _noUv, ub = tb ?? _noUv, uc = tc ?? _noUv;
    // Inputs are already in world (builder) space. A mirrored transform
    // reverses the winding, so swap two corners to keep faces outward.
    if (_flip) {
      _positions..add(a)..add(c)..add(b);
      _normals..add(na)..add(nc)..add(nb);
      _uvs..add(ua)..add(uc)..add(ub);
    } else {
      _positions..add(a)..add(b)..add(c);
      _normals..add(na)..add(nb)..add(nc);
      _uvs..add(ua)..add(ub)..add(uc);
    }
    _colors..add(col)..add(col)..add(col);
  }

  /// When above 0, flat faces are split until no edge is longer than this.
  ///
  /// A canvas device orders triangles by depth instead of using a depth
  /// buffer, and that only works well when triangles are of similar size, so
  /// give large panels a [maxEdge] around a tenth of the model's length.
  double maxEdge = 0;

  /// A flat triangle, with optional texture coordinates per corner.
  void tri(Vector3 a, Vector3 b, Vector3 c,
      {Vector4? color, Vector2? ta, Vector2? tb, Vector2? tc}) {
    final pa = _point(a), pb = _point(b), pc = _point(c);
    var n = faceNormal(pa, pb, pc);
    if (_flip) n = -n;
    _flatTri(pa, pb, pc, n, color ?? this.color, 0, ta ?? _noUv, tb ?? _noUv,
        tc ?? _noUv);
  }

  void _flatTri(Vector3 a, Vector3 b, Vector3 c, Vector3 n, Vector4 col,
      int depth, Vector2 ta, Vector2 tb, Vector2 tc) {
    if (maxEdge > 0 && depth < 6) {
      final m2 = maxEdge * maxEdge;
      if (a.distanceToSquared(b) > m2 ||
          b.distanceToSquared(c) > m2 ||
          c.distanceToSquared(a) > m2) {
        final ab = (a + b) * 0.5, bc = (b + c) * 0.5, ca = (c + a) * 0.5;
        final tab = (ta + tb) * 0.5, tbc = (tb + tc) * 0.5, tca = (tc + ta) * 0.5;
        _flatTri(a, ab, ca, n, col, depth + 1, ta, tab, tca);
        _flatTri(ab, b, bc, n, col, depth + 1, tab, tb, tbc);
        _flatTri(ca, bc, c, n, col, depth + 1, tca, tbc, tc);
        _flatTri(ab, bc, ca, n, col, depth + 1, tab, tbc, tca);
        return;
      }
    }
    _emit(a, b, c, n, n, n, col, ta, tb, tc);
  }

  /// A triangle with a normal per corner (smooth shading).
  void triSmooth(Vector3 a, Vector3 b, Vector3 c, Vector3 na, Vector3 nb,
      Vector3 nc,
      {Vector4? color, Vector2? ta, Vector2? tb, Vector2? tc}) {
    _emit(_point(a), _point(b), _point(c), _dir(na), _dir(nb), _dir(nc),
        color ?? this.color, ta, tb, tc);
  }

  /// A flat quad a-b-c-d (counter-clockwise seen from outside). Its UVs put
  /// a texture upright on it: a is the image's bottom-left corner, b its
  /// bottom-right, c its top-right and d its top-left.
  void quad(Vector3 a, Vector3 b, Vector3 c, Vector3 d, {Vector4? color}) {
    // Split into a grid of cells no longer than maxEdge on a side (one cell
    // when maxEdge is off).
    final pa = _point(a), pb = _point(b), pc = _point(c), pd = _point(d);
    final nu = maxEdge <= 0
        ? 1
        : (math.max(pa.distanceTo(pb), pd.distanceTo(pc)) / maxEdge)
            .ceil()
            .clamp(1, 64);
    final nv = maxEdge <= 0
        ? 1
        : (math.max(pb.distanceTo(pc), pa.distanceTo(pd)) / maxEdge)
            .ceil()
            .clamp(1, 64);
    var n = faceNormal(pa, pb, pc);
    if (n.length2 < 0.5) n = faceNormal(pa, pc, pd);
    if (_flip) n = -n;
    final col = color ?? this.color;
    Vector3 at(int i, int j) {
      final u = i / nu, v = j / nv;
      final lo = pa + (pb - pa) * u;
      final hi = pd + (pc - pd) * u;
      return lo + (hi - lo) * v;
    }

    for (int j = 0; j < nv; j++) {
      for (int i = 0; i < nu; i++) {
        final p00 = at(i, j), p10 = at(i + 1, j);
        final p11 = at(i + 1, j + 1), p01 = at(i, j + 1);
        final t00 = Vector2(i / nu, 1 - j / nv);
        final t10 = Vector2((i + 1) / nu, 1 - j / nv);
        final t11 = Vector2((i + 1) / nu, 1 - (j + 1) / nv);
        final t01 = Vector2(i / nu, 1 - (j + 1) / nv);
        _emit(p00, p10, p11, n, n, n, col, t00, t10, t11);
        _emit(p00, p11, p01, n, n, n, col, t00, t11, t01);
      }
    }
  }

  void _quadSmooth(Vector3 a, Vector3 b, Vector3 c, Vector3 d, Vector3 na,
      Vector3 nb, Vector3 nc, Vector3 nd, Vector4? color,
      [Vector2? ta, Vector2? tb, Vector2? tc, Vector2? td]) {
    triSmooth(a, b, c, na, nb, nc, color: color, ta: ta, tb: tb, tc: tc);
    triSmooth(a, c, d, na, nc, nd, color: color, ta: ta, tb: tc, tc: td);
  }

  /// An axis-aligned box.
  void box(Vector3 center, Vector3 size, {Vector4? color}) =>
      wedge(center, size, color: color);

  /// A box whose top face can be pulled in: [insetFront] from +z,
  /// [insetBack] from -z and [insetSide] from both x sides. Makes cabs,
  /// windscreens, roofs and ramps.
  void wedge(
    Vector3 center,
    Vector3 size, {
    double insetFront = 0,
    double insetBack = 0,
    double insetSide = 0,
    Vector4? color,
  }) {
    final hx = size.x / 2, hy = size.y / 2, hz = size.z / 2;
    final cx = center.x, cy = center.y, cz = center.z;
    final tx = hx - insetSide;
    // Bottom corners (y-), then top corners (y+): -x-z, +x-z, +x+z, -x+z.
    final b0 = Vector3(cx - hx, cy - hy, cz - hz);
    final b1 = Vector3(cx + hx, cy - hy, cz - hz);
    final b2 = Vector3(cx + hx, cy - hy, cz + hz);
    final b3 = Vector3(cx - hx, cy - hy, cz + hz);
    final t0 = Vector3(cx - tx, cy + hy, cz - hz + insetBack);
    final t1 = Vector3(cx + tx, cy + hy, cz - hz + insetBack);
    final t2 = Vector3(cx + tx, cy + hy, cz + hz - insetFront);
    final t3 = Vector3(cx - tx, cy + hy, cz + hz - insetFront);
    quad(b3, b2, t2, t3, color: color); // front (+z)
    quad(b1, b0, t0, t1, color: color); // back (-z)
    quad(b2, b1, t1, t2, color: color); // right (+x)
    quad(b0, b3, t3, t0, color: color); // left (-x)
    if (tx > 1e-9 && (size.z - insetFront - insetBack) > 1e-9) {
      quad(t3, t2, t1, t0, color: color); // top
    }
    quad(b0, b1, b2, b3, color: color); // bottom
  }

  /// A box with rounded edges and corners, smooth-shaded: [radius] is the
  /// edge round, [steps] the facets across each quarter-round.
  void roundedBox(Vector3 center, Vector3 size, double radius,
      {int steps = 2, Vector4? color}) {
    final h = <double>[size.x / 2, size.y / 2, size.z / 2];
    final r = math.min(radius, math.min(h[0], math.min(h[1], h[2])));
    if (r <= 1e-6) {
      box(center, size, color: color);
      return;
    }
    // Stops along one axis: tight through the rounds, even across the flat.
    List<double> stops(double half) {
      final flat = half - r;
      final out = <double>[];
      for (int i = steps; i >= 1; i--) {
        out.add(-flat - r * math.tan(math.pi / 4 * i / steps));
      }
      final n = maxEdge > 0 ? (2 * flat / maxEdge).ceil().clamp(1, 64) : 1;
      for (int i = 0; i <= n; i++) {
        out.add(-flat + 2 * flat * i / n);
      }
      for (int i = 1; i <= steps; i++) {
        out.add(flat + r * math.tan(math.pi / 4 * i / steps));
      }
      return out;
    }

    final c = <double>[center.x, center.y, center.z];
    // Each face: axes (u, v, w) in cyclic order, on the +w and -w sides.
    for (int w = 0; w < 3; w++) {
      final u = (w + 1) % 3, v = (w + 2) % 3;
      final su = stops(h[u]), sv = stops(h[v]);
      for (final sign in <double>[1, -1]) {
        Vector3 nrm(double a, double b) {
          final p = <double>[0, 0, 0];
          p[u] = a;
          p[v] = b;
          p[w] = sign * h[w];
          final d = <double>[0, 0, 0];
          for (int k = 0; k < 3; k++) {
            final lim = h[k] - r;
            d[k] = p[k] - p[k].clamp(-lim, lim);
          }
          return Vector3(d[0], d[1], d[2])..normalize();
        }

        Vector3 pos(double a, double b, Vector3 n) {
          final p = <double>[0, 0, 0];
          p[u] = a;
          p[v] = b;
          p[w] = sign * h[w];
          final q = <double>[0, 0, 0];
          for (int k = 0; k < 3; k++) {
            final lim = h[k] - r;
            q[k] = c[k] + p[k].clamp(-lim, lim);
          }
          return Vector3(q[0] + n.x * r, q[1] + n.y * r, q[2] + n.z * r);
        }

        // One copy of the texture per face, upright and not mirrored.
        Vector2 uv(double a, double b) {
          var tu = ((a + h[u]) / (2 * h[u])).clamp(0.0, 1.0);
          if (sign < 0) tu = 1 - tu;
          return Vector2(tu, 1 - ((b + h[v]) / (2 * h[v])).clamp(0.0, 1.0));
        }

        for (int j = 0; j + 1 < sv.length; j++) {
          for (int i = 0; i + 1 < su.length; i++) {
            final n00 = nrm(su[i], sv[j]), n10 = nrm(su[i + 1], sv[j]);
            final n11 = nrm(su[i + 1], sv[j + 1]), n01 = nrm(su[i], sv[j + 1]);
            final p00 = pos(su[i], sv[j], n00), p10 = pos(su[i + 1], sv[j], n10);
            final p11 = pos(su[i + 1], sv[j + 1], n11);
            final p01 = pos(su[i], sv[j + 1], n01);
            final t00 = uv(su[i], sv[j]), t10 = uv(su[i + 1], sv[j]);
            final t11 = uv(su[i + 1], sv[j + 1]), t01 = uv(su[i], sv[j + 1]);
            if (sign > 0) {
              _quadSmooth(p00, p10, p11, p01, n00, n10, n11, n01, color, t00,
                  t10, t11, t01);
            } else {
              _quadSmooth(p00, p01, p11, p10, n00, n01, n11, n10, color, t00,
                  t01, t11, t10);
            }
          }
        }
      }
    }
  }

  /// A cylinder (or cone, with [radiusTop]) of [length] along [axis],
  /// centered on [center].
  void cylinder(
    Vector3 center,
    double radius,
    double length, {
    Vector3? axis,
    double? radiusTop,
    int segments = 24,
    bool smooth = true,
    bool caps = true,
    Vector4? color,
    Vector4? capColor,
  }) {
    final a = (axis ?? Vector3(0, 1, 0)).normalized();
    // Two unit vectors square to the axis.
    final ref = a.y.abs() < 0.9 ? Vector3(0, 1, 0) : Vector3(1, 0, 0);
    final u = a.cross(ref).normalized();
    final v = a.cross(u).normalized();
    final r1 = radiusTop ?? radius;
    final lo = center - a * (length / 2);
    final hi = center + a * (length / 2);
    final slope = (radius - r1) / length;
    Vector3 ring(Vector3 c, double r, double t) =>
        c + u * (math.cos(t) * r) + v * (math.sin(t) * r);
    Vector3 normalAt(double t) =>
        (u * math.cos(t) + v * math.sin(t) + a * slope).normalized();
    for (int i = 0; i < segments; i++) {
      // u x v = axis, so angles grow counter-clockwise seen from +axis; t0
      // is the later angle so each quad below winds outward.
      final t0 = 2 * math.pi * (i + 1) / segments;
      final t1 = 2 * math.pi * i / segments;
      final p0 = ring(lo, radius, t1), p1 = ring(lo, radius, t0);
      final p2 = ring(hi, r1, t0), p3 = ring(hi, r1, t1);
      // The texture wraps once round the wall: u round it, v from 1 at the
      // base to 0 at the top.
      final u1 = (i + 1) / segments, u0 = i / segments;
      final n0 = smooth ? normalAt(t1) : faceNormal(p0, p1, p2);
      final n1 = smooth ? normalAt(t0) : n0;
      _quadSmooth(p0, p1, p2, p3, n0, n1, n1, n0, color, Vector2(u1, 1),
          Vector2(u0, 1), Vector2(u0, 0), Vector2(u1, 0));
      if (caps) {
        final cc = capColor ?? color;
        if (r1 > 1e-9) tri(hi, p3, p2, color: cc);
        if (radius > 1e-9) tri(lo, p1, p0, color: cc);
      }
    }
  }

  /// A UV sphere.
  void sphere(Vector3 center, double radius,
      {int segments = 24, int rings = 14, Vector4? color}) {
    Vector3 dir(int i, int j) {
      final phi = math.pi * j / rings; // 0 = north pole
      final th = 2 * math.pi * i / segments;
      return Vector3(math.sin(phi) * math.cos(th), math.cos(phi),
          math.sin(phi) * math.sin(th));
    }

    for (int j = 0; j < rings; j++) {
      for (int i = 0; i < segments; i++) {
        final n00 = dir(i, j), n10 = dir(i + 1, j);
        final n01 = dir(i, j + 1), n11 = dir(i + 1, j + 1);
        final p00 = center + n00 * radius, p10 = center + n10 * radius;
        final p01 = center + n01 * radius, p11 = center + n11 * radius;
        // Equirectangular: u round the equator, v from the north pole down.
        final t00 = Vector2(i / segments, j / rings);
        final t10 = Vector2((i + 1) / segments, j / rings);
        final t01 = Vector2(i / segments, (j + 1) / rings);
        final t11 = Vector2((i + 1) / segments, (j + 1) / rings);
        if (j > 0) {
          triSmooth(p00, p10, p11, n00, n10, n11,
              color: color, ta: t00, tb: t10, tc: t11);
        }
        if (j < rings - 1) {
          triSmooth(p00, p11, p01, n00, n11, n01,
              color: color, ta: t00, tb: t11, tc: t01);
        }
      }
    }
  }

  /// A torus around [axis]: [radius] to the tube's center, [tube] its
  /// thickness.
  void torus(
    Vector3 center,
    double radius,
    double tube, {
    Vector3? axis,
    int segments = 32,
    int sides = 12,
    Vector4? color,
  }) {
    final a = (axis ?? Vector3(0, 1, 0)).normalized();
    final ref = a.y.abs() < 0.9 ? Vector3(0, 1, 0) : Vector3(1, 0, 0);
    final u = a.cross(ref).normalized();
    final v = a.cross(u).normalized();
    Vector3 nrm(int i, int j) {
      final th = 2 * math.pi * i / segments;
      final ph = 2 * math.pi * j / sides;
      final out = u * math.cos(th) + v * math.sin(th);
      return out * math.cos(ph) + a * math.sin(ph);
    }

    Vector3 pos(int i, int j) {
      final th = 2 * math.pi * i / segments;
      final out = u * math.cos(th) + v * math.sin(th);
      return center + out * radius + nrm(i, j) * tube;
    }

    for (int i = 0; i < segments; i++) {
      for (int j = 0; j < sides; j++) {
        _quadSmooth(
            pos(i + 1, j), pos(i, j), pos(i, j + 1), pos(i + 1, j + 1),
            nrm(i + 1, j), nrm(i, j), nrm(i, j + 1), nrm(i + 1, j + 1), color,
            Vector2((i + 1) / segments, j / sides),
            Vector2(i / segments, j / sides),
            Vector2(i / segments, (j + 1) / sides),
            Vector2((i + 1) / segments, (j + 1) / sides));
      }
    }
  }

  /// Extrude a flat [outline] (points in the local x/y plane, any winding,
  /// may be concave) by [depth] along z, centered on z = 0.
  ///
  /// Corners that turn by less than [smoothAngle] radians are shaded as one
  /// curved wall instead of two flat ones, so an outline rounded with
  /// [filletOutline] reads as a smooth bend. [bevel] chamfers the rim where
  /// the wall meets each cap, which catches a highlight along the edge.
  void extrude(List<Vector2> outline, double depth,
      {Vector4? color,
      Vector4? capColor,
      double smoothAngle = 0,
      double bevel = 0}) {
    final pts = _ccw(outline);
    final n = pts.length;
    if (n < 3) return;
    final h = depth / 2;
    final bv = math.min(bevel, h * 0.9);
    // Outward normal of each edge i -> i+1 (the outline is counter-clockwise).
    final en = List<Vector2>.generate(n, (i) {
      final d = pts[(i + 1) % n] - pts[i];
      final len = math.max(d.length, 1e-12);
      return Vector2(d.y / len, -d.x / len);
    });
    // Normal at each point for the edge leaving it and the edge entering it:
    // shared (averaged) across a gentle corner, separate across a sharp one.
    final cosLimit = math.cos(smoothAngle);
    Vector2 at(int point, int edge) {
      final prev = en[(point + n - 1) % n], next = en[point];
      if (smoothAngle > 0 && prev.dot(next) >= cosLimit) {
        return (prev + next)..normalize();
      }
      return en[edge];
    }

    // Inset outline for the bevelled rim.
    final inner = bv <= 0
        ? pts
        : List<Vector2>.generate(n, (i) {
            final a = en[(i + n - 1) % n], b = en[i];
            final m = a + b;
            final len = m.length;
            if (len < 1e-9) return pts[i];
            // Mitre: step along the bisector far enough that both edges
            // move in by bv (capped so a needle corner cannot fly off).
            final cosHalf = math.sqrt(((1 + a.dot(b)) / 2).clamp(0.08, 1.0));
            return pts[i] - m * (bv / cosHalf / len);
          });

    // Texture coordinates: the wall wraps the texture once round the
    // outline (u by distance along it, v from the front face to the back);
    // each cap takes one copy laid flat over the outline's bounds.
    final along = List<double>.filled(n + 1, 0);
    for (int i = 0; i < n; i++) {
      along[i + 1] = along[i] + pts[i].distanceTo(pts[(i + 1) % n]);
    }
    final perimeter = math.max(along[n], 1e-12);
    double vAt(double z) => depth <= 0 ? 0 : ((h - z) / depth).clamp(0.0, 1.0);

    for (int i = 0; i < n; i++) {
      final j = (i + 1) % n;
      final p = pts[i], q = pts[j];
      final np = at(i, i), nq = at(j, i);
      final n3p = Vector3(np.x, np.y, 0), n3q = Vector3(nq.x, nq.y, 0);
      final zf = h - bv, zb = -(h - bv);
      final up = along[i] / perimeter, uq = along[i + 1] / perimeter;
      _quadSmooth(Vector3(p.x, p.y, zf), Vector3(p.x, p.y, zb),
          Vector3(q.x, q.y, zb), Vector3(q.x, q.y, zf), n3p, n3p, n3q, n3q,
          color, Vector2(up, vAt(zf)), Vector2(up, vAt(zb)),
          Vector2(uq, vAt(zb)), Vector2(uq, vAt(zf)));
      if (bv > 0) {
        final ip = inner[i], iq = inner[j];
        const s = 0.70710678;
        final fp = Vector3(np.x * s, np.y * s, s);
        final fq = Vector3(nq.x * s, nq.y * s, s);
        final bp = Vector3(np.x * s, np.y * s, -s);
        final bq = Vector3(nq.x * s, nq.y * s, -s);
        _quadSmooth(Vector3(ip.x, ip.y, h), Vector3(p.x, p.y, zf),
            Vector3(q.x, q.y, zf), Vector3(iq.x, iq.y, h), fp, fp, fq, fq,
            color, Vector2(up, 0), Vector2(up, vAt(zf)), Vector2(uq, vAt(zf)),
            Vector2(uq, 0));
        _quadSmooth(Vector3(p.x, p.y, zb), Vector3(ip.x, ip.y, -h),
            Vector3(iq.x, iq.y, -h), Vector3(q.x, q.y, zb), bp, bp, bq, bq,
            color, Vector2(up, vAt(zb)), Vector2(up, 1), Vector2(uq, 1),
            Vector2(uq, vAt(zb)));
      }
    }
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final p in inner) {
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.y);
      maxY = math.max(maxY, p.y);
    }
    final w = math.max(maxX - minX, 1e-12), ht = math.max(maxY - minY, 1e-12);
    // Front cap reads left to right; the back cap is seen from behind, so
    // its u runs the other way and the image is not mirrored.
    Vector2 front(Vector2 p) => Vector2((p.x - minX) / w, 1 - (p.y - minY) / ht);
    Vector2 back(Vector2 p) => Vector2(1 - (p.x - minX) / w, 1 - (p.y - minY) / ht);
    final cc = capColor ?? color;
    for (final t in triangulate(inner)) {
      final a = inner[t[0]], b = inner[t[1]], c = inner[t[2]];
      tri(Vector3(a.x, a.y, h), Vector3(b.x, b.y, h), Vector3(c.x, c.y, h),
          color: cc, ta: front(a), tb: front(b), tc: front(c));
      tri(Vector3(a.x, a.y, -h), Vector3(c.x, c.y, -h), Vector3(b.x, b.y, -h),
          color: cc, ta: back(a), tb: back(c), tc: back(b));
    }
  }

  /// Spin a [profile] (x = radius, y = height, listed bottom to top) around
  /// the y axis.
  void lathe(List<Vector2> profile,
      {int segments = 32, bool smooth = true, Vector4? color}) {
    final n = profile.length;
    if (n < 2) return;
    // Outward 2D normals of the profile, averaged at each point.
    final pn = List<Vector2>.generate(n, (i) {
      final a = profile[i == 0 ? 0 : i - 1];
      final b = profile[i == n - 1 ? n - 1 : i + 1];
      final d = b - a;
      final len = d.length;
      return len < 1e-12 ? Vector2(1, 0) : Vector2(d.y / len, -d.x / len);
    });
    Vector3 p(int k, double th) => Vector3(
        profile[k].x * math.cos(th), profile[k].y, profile[k].x * math.sin(th));
    Vector3 nn(int k, double th) =>
        Vector3(pn[k].x * math.cos(th), pn[k].y, pn[k].x * math.sin(th));
    for (int i = 0; i < segments; i++) {
      final t0 = 2 * math.pi * i / segments;
      final t1 = 2 * math.pi * (i + 1) / segments;
      for (int k = 0; k < n - 1; k++) {
        final a = p(k, t1), b = p(k, t0), c = p(k + 1, t0), d = p(k + 1, t1);
        // u round the axis, v from 1 at the profile's first point to 0 at
        // its last.
        final u0 = i / segments, u1 = (i + 1) / segments;
        final v0 = 1 - k / (n - 1), v1 = 1 - (k + 1) / (n - 1);
        final flat = smooth ? null : faceNormal(a, b, c);
        _quadSmooth(a, b, c, d, flat ?? nn(k, t1), flat ?? nn(k, t0),
            flat ?? nn(k + 1, t0), flat ?? nn(k + 1, t1), color,
            Vector2(u1, v0), Vector2(u0, v0), Vector2(u0, v1), Vector2(u1, v1));
      }
    }
  }

  /// A height-field sheet of [nx] x [nz] cells spanning [width] x [depth] on
  /// the x/z plane, centered on the origin. [height] gives y at (x, z);
  /// [colorAt] may color each vertex from (x, y, z).
  void grid(
    double width,
    double depth,
    int nx,
    int nz, {
    double Function(double x, double z)? height,
    Vector4 Function(double x, double y, double z)? colorAt,
    bool smooth = true,
  }) {
    final h = height ?? (double x, double z) => 0.0;
    final w = nx + 1;
    final pos = List<Vector3>.generate(w * (nz + 1), (k) {
      final i = k % w, j = k ~/ w;
      final x = -width / 2 + width * i / nx;
      final z = -depth / 2 + depth * j / nz;
      return Vector3(x, h(x, z), z);
    });
    final nrm = List<Vector3>.generate(pos.length, (_) => Vector3.zero());
    void face(int a, int b, int c) {
      final n = faceNormal(pos[a], pos[b], pos[c]);
      nrm[a] += n;
      nrm[b] += n;
      nrm[c] += n;
    }

    for (int j = 0; j < nz; j++) {
      for (int i = 0; i < nx; i++) {
        final a = j * w + i, b = a + 1, c = a + w, d = c + 1;
        face(a, c, d);
        face(a, d, b);
      }
    }
    for (final n in nrm) {
      n.normalize();
    }
    Vector4 col(Vector3 p) => colorAt?.call(p.x, p.y, p.z) ?? color;
    // One texture across the whole sheet.
    Vector2 uv(int k) => Vector2((k % w) / nx, (k ~/ w) / nz);
    void out(int a, int b, int c) {
      if (smooth) {
        final pa = _point(pos[a]), pb = _point(pos[b]), pc = _point(pos[c]);
        // One color per corner so height tints blend across the sheet.
        final na = _dir(nrm[a]), nb = _dir(nrm[b]), nc = _dir(nrm[c]);
        if (_flip) {
          _positions..add(pa)..add(pc)..add(pb);
          _normals..add(na)..add(nc)..add(nb);
          _colors..add(col(pos[a]))..add(col(pos[c]))..add(col(pos[b]));
          _uvs..add(uv(a))..add(uv(c))..add(uv(b));
        } else {
          _positions..add(pa)..add(pb)..add(pc);
          _normals..add(na)..add(nb)..add(nc);
          _colors..add(col(pos[a]))..add(col(pos[b]))..add(col(pos[c]));
          _uvs..add(uv(a))..add(uv(b))..add(uv(c));
        }
      } else {
        final mid = (pos[a] + pos[b] + pos[c]) / 3.0;
        tri(pos[a], pos[b], pos[c], color: col(mid));
      }
    }

    for (int j = 0; j < nz; j++) {
      for (int i = 0; i < nx; i++) {
        final a = j * w + i, b = a + 1, c = a + w, d = c + 1;
        out(a, c, d);
        out(a, d, b);
      }
    }
  }

  /// Append every triangle of [mesh], through the current transform.
  void addMesh(Mesh mesh, {Vector4? tint}) {
    final normals = mesh.computeNormals();
    final idx = mesh.indices;
    final count = idx?.length ?? mesh.vertexCount;
    for (int i = 0; i + 2 < count; i += 3) {
      final a = idx == null ? i : idx[i];
      final b = idx == null ? i + 1 : idx[i + 1];
      final c = idx == null ? i + 2 : idx[i + 2];
      var col = mesh.colors[a];
      if (tint != null) {
        col = Vector4(
            col.x * tint.x, col.y * tint.y, col.z * tint.z, col.w * tint.w);
      }
      triSmooth(mesh.positions[a], mesh.positions[b], mesh.positions[c],
          normals[a], normals[b], normals[c],
          color: col);
    }
  }

  /// The finished mesh.
  Mesh build() => Mesh(
        positions: List<Vector3>.of(_positions),
        colors: List<Vector4>.of(_colors),
        normals: List<Vector3>.of(_normals),
        uvs: List<Vector2>.of(_uvs),
      );
}

/// Round the corners of a closed [outline] with arcs of [radius] ([steps]
/// segments each). A corner too tight for the radius gets a smaller arc.
/// Pass [radii] to give each corner its own radius (0 keeps it sharp).
List<Vector2> filletOutline(List<Vector2> outline, double radius,
    {int steps = 5, List<double>? radii}) {
  final n = outline.length;
  final out = <Vector2>[];
  for (int i = 0; i < n; i++) {
    final p = outline[i];
    final a = outline[(i + n - 1) % n], b = outline[(i + 1) % n];
    final da = a - p, db = b - p;
    final la = da.length, lb = db.length;
    final r0 = radii == null ? radius : radii[i];
    if (r0 <= 0 || la < 1e-9 || lb < 1e-9) {
      out.add(p);
      continue;
    }
    final ua = da / la, ub = db / lb;
    final cosT = ua.dot(ub).clamp(-1.0, 1.0);
    final half = math.acos(cosT) / 2; // half the corner's inside angle
    final tanH = math.tan(half);
    if (tanH < 1e-6 || half > math.pi / 2 - 1e-4) {
      out.add(p);
      continue;
    }
    // Distance from the corner to where the arc touches each edge.
    var t = r0 / tanH;
    final cap = math.min(la, lb) * 0.48;
    if (t > cap) t = cap;
    final r = t * tanH;
    final bis = (ua + ub)..normalize();
    final centre = p + bis * (r / math.sin(half));
    final start = p + ua * t, end = p + ub * t;
    final a0 = math.atan2(start.y - centre.y, start.x - centre.x);
    var a1 = math.atan2(end.y - centre.y, end.x - centre.x);
    var sweep = a1 - a0;
    while (sweep > math.pi) {
      sweep -= 2 * math.pi;
    }
    while (sweep < -math.pi) {
      sweep += 2 * math.pi;
    }
    for (int k = 0; k <= steps; k++) {
      final ang = a0 + sweep * k / steps;
      out.add(Vector2(centre.x + math.cos(ang) * r, centre.y + math.sin(ang) * r));
    }
  }
  return out;
}

List<Vector2> _ccw(List<Vector2> pts) {
  double area = 0;
  for (int i = 0; i < pts.length; i++) {
    final p = pts[i], q = pts[(i + 1) % pts.length];
    area += p.x * q.y - q.x * p.y;
  }
  return area >= 0 ? pts : pts.reversed.toList();
}

/// Triangulate a simple polygon wound counter-clockwise (ear clipping).
/// Returns index triples into [pts].
List<List<int>> triangulate(List<Vector2> pts) {
  final out = <List<int>>[];
  final idx = List<int>.generate(pts.length, (i) => i);
  double cross(Vector2 o, Vector2 a, Vector2 b) =>
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  bool inside(Vector2 p, Vector2 a, Vector2 b, Vector2 c) =>
      cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0;
  int guard = 0;
  while (idx.length > 3 && guard++ < 10000) {
    bool clipped = false;
    for (int i = 0; i < idx.length; i++) {
      final ia = idx[(i + idx.length - 1) % idx.length];
      final ib = idx[i];
      final ic = idx[(i + 1) % idx.length];
      final a = pts[ia], b = pts[ib], c = pts[ic];
      if (cross(a, b, c) <= 1e-12) continue; // reflex or flat corner
      bool ear = true;
      for (final k in idx) {
        if (k == ia || k == ib || k == ic) continue;
        if (inside(pts[k], a, b, c)) {
          ear = false;
          break;
        }
      }
      if (!ear) continue;
      out.add(<int>[ia, ib, ic]);
      idx.removeAt(i);
      clipped = true;
      break;
    }
    if (!clipped) idx.removeAt(0); // degenerate outline: drop a point
  }
  if (idx.length == 3) out.add(<int>[idx[0], idx[1], idx[2]]);
  return out;
}
