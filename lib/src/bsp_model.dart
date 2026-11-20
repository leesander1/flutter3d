/// Depth-tree models — low-poly models that draw in a correct order
/// without a depth buffer.
///
/// A [BspModel] is a list of [BspPart]s (groups of flat polygon [BspFace]s)
/// plus a binary space partition over them ([BspNode], built by [buildBsp]):
/// every inner node is a plane with some parts behind it and some in front,
/// and parts that straddle a plane are cut along it. Walking the tree
/// far-side-first ([walkBackToFront]) visits the parts back to front from
/// any eye point, exactly, with no per-frame sorting.
///
/// [BspModelBuilder] is the small modeller that makes them: boxes, frustums,
/// gables, cylinders, lathes, beams and sheets under a nested transform.
///
/// This came out of the Polis city-builder, where it draws every building
/// and unit. Model space there: one tile is the unit square centred on the
/// origin, y is up, and a model's front faces +z.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'mesh.dart';

/// One flat polygon of a model.
class BspFace {
  BspFace(this.v, this.color,
      {this.team = false,
      this.twoSided = false,
      this.ribs = 0,
      this.edges = -1,
      List<double>? ribLines}) {
    _derive();
    this.ribLines = ribLines ?? _makeRibs();
  }

  /// Vertex positions as flat x, y, z triples (wound CCW seen from outside).
  final List<double> v;

  /// Base ARGB color (ignored when [team] is set).
  final int color;

  /// Painted in the owning player's color instead of [color].
  final bool team;

  /// A thin sheet (flag, sail, awning) visible from both sides.
  final bool twoSided;

  /// Roof-tile ribs: this many lines are inked across a quad, running from
  /// edge 0-1 to edge 3-2 (eave to ridge). 0 = plain.
  final int ribs;

  /// Bit i set = the edge from vertex i to i+1 is a real model edge (inked).
  /// Cleared bits are seams made when the depth tree split a face. -1 = all.
  final int edges;

  /// Rib line segments in model space (x0, y0, z0, x1, y1, z1 each), or null.
  List<double>? ribLines;

  double nx = 0, ny = 1, nz = 0;
  double cx = 0, cy = 0, cz = 0;

  /// Twice the polygon area; ~0 for a degenerate sliver.
  double area2 = 0;

  int get count => v.length ~/ 3;

  List<double>? _makeRibs() {
    if (ribs < 2 || count != 4) return null;
    final out = <double>[];
    for (int k = 1; k < ribs; k++) {
      final t = k / ribs;
      for (int a = 0; a < 3; a++) {
        out.add(v[a] + (v[3 + a] - v[a]) * t);
      }
      for (int a = 0; a < 3; a++) {
        out.add(v[9 + a] + (v[6 + a] - v[9 + a]) * t);
      }
    }
    return out;
  }

  void _derive() {
    final n = count;
    double ax = 0, ay = 0, az = 0, sx = 0, sy = 0, sz = 0;
    for (int i = 0; i < n; i++) {
      final j = (i + 1) % n;
      final x0 = v[i * 3], y0 = v[i * 3 + 1], z0 = v[i * 3 + 2];
      final x1 = v[j * 3], y1 = v[j * 3 + 1], z1 = v[j * 3 + 2];
      ax += (y0 - y1) * (z0 + z1);
      ay += (z0 - z1) * (x0 + x1);
      az += (x0 - x1) * (y0 + y1);
      sx += x0;
      sy += y0;
      sz += z0;
    }
    final len = math.sqrt(ax * ax + ay * ay + az * az);
    area2 = len;
    if (len > 0) {
      nx = ax / len;
      ny = ay / len;
      nz = az / len;
    }
    cx = sx / n;
    cy = sy / n;
    cz = sz / n;
  }
}

/// A group of faces that is drawn as one unit. Convex parts need no internal
/// sorting once back faces are culled; [sorted] parts (lathes, hulls) sort
/// their faces back-to-front.
class BspPart {
  BspPart(this.faces, {this.sorted = false, this.shadow = true}) {
    double sx = 0, sy = 0, sz = 0;
    for (final f in faces) {
      sx += f.cx;
      sy += f.cy;
      sz += f.cz;
      final v = f.v;
      for (int i = 0; i < v.length; i += 3) {
        if (v[i] < minX) minX = v[i];
        if (v[i] > maxX) maxX = v[i];
        if (v[i + 1] < minY) minY = v[i + 1];
        if (v[i + 1] > maxY) maxY = v[i + 1];
        if (v[i + 2] < minZ) minZ = v[i + 2];
        if (v[i + 2] > maxZ) maxZ = v[i + 2];
      }
    }
    final n = faces.isEmpty ? 1 : faces.length;
    cx = sx / n;
    cy = sy / n;
    cz = sz / n;
  }

  final List<BspFace> faces;
  final bool sorted;
  final bool shadow;
  double cx = 0, cy = 0, cz = 0;
  double minX = double.infinity, minY = double.infinity, minZ = double.infinity;
  double maxX = -double.infinity,
      maxY = -double.infinity,
      maxZ = -double.infinity;
}

/// Depth tree over a model's parts: every inner node is a plane that
/// separates the parts behind it from the parts in front, so walking the tree
/// far-side-first draws the model in a correct back-to-front order from any
/// camera angle. Parts that straddle a plane are cut along it.
class BspNode {
  BspNode.leaf(this.parts)
      : nx = 0,
        ny = 0,
        nz = 0,
        d = 0,
        back = null,
        front = null;
  BspNode.split(this.nx, this.ny, this.nz, this.d, this.back, this.front)
      : parts = const <BspPart>[];

  final List<BspPart> parts;
  final double nx, ny, nz, d;
  final BspNode? back, front;

  bool get isLeaf => back == null;
}

const double _eps = 1e-5;

/// The piece of [f] on one side of the plane n·p = d ([side] +1 keeps
/// n·p >= d, -1 keeps n·p <= d). Returns [f] itself when nothing is cut off.
BspFace? _clipFace(
    BspFace f, double nx, double ny, double nz, double d, double side) {
  final n = f.count;
  final v = f.v;
  final dist = List<double>.filled(n, 0);
  bool anyIn = false, anyOut = false;
  for (int i = 0; i < n; i++) {
    final t = (nx * v[i * 3] + ny * v[i * 3 + 1] + nz * v[i * 3 + 2] - d) * side;
    dist[i] = t;
    if (t > _eps) anyIn = true;
    if (t < -_eps) anyOut = true;
  }
  if (!anyOut) return f;
  if (!anyIn) return null;
  final pts = <double>[];
  int flags = 0, m = 0;
  void emit(double x, double y, double z, bool real) {
    pts
      ..add(x)
      ..add(y)
      ..add(z);
    if (real) flags |= 1 << m;
    m++;
  }

  for (int i = 0; i < n; i++) {
    final j = (i + 1) % n;
    final da = dist[i], db = dist[j];
    final real = i < 62 && (f.edges & (1 << i)) != 0;
    final ax = v[i * 3], ay = v[i * 3 + 1], az = v[i * 3 + 2];
    final bx = v[j * 3], by = v[j * 3 + 1], bz = v[j * 3 + 2];
    final t = da / (da - db);
    if (da >= -_eps) {
      if (db >= -_eps) {
        emit(ax, ay, az, real);
      } else if (da > _eps) {
        emit(ax, ay, az, real);
        emit(ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t, false);
      } else {
        emit(ax, ay, az, false);
      }
    } else if (db > _eps) {
      emit(ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t, real);
    }
  }
  if (m < 3) return null;
  List<double>? ribs;
  final rl = f.ribLines;
  if (rl != null) {
    ribs = <double>[];
    for (int i = 0; i + 5 < rl.length; i += 6) {
      double x0 = rl[i], y0 = rl[i + 1], z0 = rl[i + 2];
      double x1 = rl[i + 3], y1 = rl[i + 4], z1 = rl[i + 5];
      final da = (nx * x0 + ny * y0 + nz * z0 - d) * side;
      final db = (nx * x1 + ny * y1 + nz * z1 - d) * side;
      if (da < 0 && db < 0) continue;
      if (da < 0 || db < 0) {
        final t = da / (da - db);
        final ix = x0 + (x1 - x0) * t, iy = y0 + (y1 - y0) * t;
        final iz = z0 + (z1 - z0) * t;
        if (da < 0) {
          x0 = ix;
          y0 = iy;
          z0 = iz;
        } else {
          x1 = ix;
          y1 = iy;
          z1 = iz;
        }
      }
      ribs
        ..add(x0)
        ..add(y0)
        ..add(z0)
        ..add(x1)
        ..add(y1)
        ..add(z1);
    }
    if (ribs.isEmpty) ribs = null;
  }
  final out = BspFace(pts, f.color,
      team: f.team, twoSided: f.twoSided, edges: flags, ribLines: ribs);
  if (out.area2 < 1e-9) return null;
  return out;
}

/// The piece of [p] on one side of a plane, or null when nothing is left.
/// With [cap], a convex solid cut by a horizontal plane gets a lid.
BspPart? clipPart(BspPart p, double nx, double ny, double nz, double d, double side,
    {bool cap = false}) {
  final faces = <BspFace>[];
  bool changed = false;
  BspFace? cutFace;
  for (final f in p.faces) {
    final c = _clipFace(f, nx, ny, nz, d, side);
    if (!identical(c, f)) {
      changed = true;
      if (c != null) cutFace ??= f;
    }
    if (c != null) faces.add(c);
  }
  if (!changed) return p;
  if (faces.isEmpty) return null;
  if (cap && p.faces.length >= 4 && cutFace != null) {
    // Lid: the cut points ordered around their centroid.
    final pts = <List<double>>[];
    for (final f in faces) {
      final v = f.v;
      for (int i = 0; i < v.length; i += 3) {
        final t = nx * v[i] + ny * v[i + 1] + nz * v[i + 2] - d;
        if (t.abs() > 2 * _eps) continue;
        bool dup = false;
        for (final q in pts) {
          if ((q[0] - v[i]).abs() + (q[2] - v[i + 2]).abs() < 1e-4) {
            dup = true;
            break;
          }
        }
        if (!dup) pts.add(<double>[v[i], v[i + 1], v[i + 2]]);
      }
    }
    if (pts.length >= 3) {
      double mx = 0, mz = 0;
      for (final q in pts) {
        mx += q[0];
        mz += q[2];
      }
      mx /= pts.length;
      mz /= pts.length;
      // Clockwise in (x, z) winds counter-clockwise seen from above.
      pts.sort((a, b) => math
          .atan2(b[2] - mz, b[0] - mx)
          .compareTo(math.atan2(a[2] - mz, a[0] - mx)));
      final flat = <double>[];
      for (final q in pts) {
        flat.addAll(q);
      }
      // Raw masonry on top of an unfinished wall, whatever its finish.
      final lid = BspFace(flat, cutFace.team ? 0xFFD8CDB4 : _blend(cutFace.color, 0xFFB9A98C, 0.45));
      if (lid.area2 > 1e-9) faces.add(lid);
    }
  }
  return BspPart(faces, sorted: p.sorted, shadow: p.shadow);
}

int _blend(int a, int b, double t) {
  int ch(int s) =>
      (((a >> s) & 255) + (((b >> s) & 255) - ((a >> s) & 255)) * t).round();
  return 0xFF000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

/// Build the depth tree for a set of parts.
BspNode buildBsp(List<BspPart> parts, [int depth = 0]) {
  if (parts.length <= 1 || depth > 48 || parts.length > 900) {
    return BspNode.leaf(parts);
  }
  double bnx = 0, bny = 0, bnz = 0, bd = 0;
  int best = 1 << 30;

  // Extent of a part along a general normal.
  final lo = List<double>.filled(parts.length, 0);
  final hi = List<double>.filled(parts.length, 0);

  void score(double nx, double ny, double nz, double d, int axis) {
    int nb = 0, nf = 0, ns = 0;
    for (int i = 0; i < parts.length; i++) {
      final p = parts[i];
      double a, b;
      if (axis == 0) {
        a = p.minX - d;
        b = p.maxX - d;
      } else if (axis == 1) {
        a = p.minY - d;
        b = p.maxY - d;
      } else if (axis == 2) {
        a = p.minZ - d;
        b = p.maxZ - d;
      } else {
        a = lo[i] - d;
        b = hi[i] - d;
      }
      if (a >= -_eps) {
        nf++;
      } else if (b <= _eps) {
        nb++;
      } else {
        ns++;
      }
    }
    if (nb + ns == 0 || nf + ns == 0) return;
    if (ns == 0 && (nb == 0 || nf == 0)) return;
    final s = ns * 12 + (nb - nf).abs();
    if (s < best) {
      best = s;
      bnx = nx;
      bny = ny;
      bnz = nz;
      bd = d;
    }
  }

  final seen = <int>{};
  for (final p in parts) {
    final c = <double>[p.minX, p.maxX, p.minY, p.maxY, p.minZ, p.maxZ];
    for (int k = 0; k < 6; k++) {
      final axis = k >> 1;
      if (!seen.add(axis * 4000003 + (c[k] * 20000).round())) continue;
      score(axis == 0 ? 1 : 0, axis == 1 ? 1 : 0, axis == 2 ? 1 : 0, c[k], axis);
    }
  }
  if (best >= 12) {
    // No clean axis-aligned separator: try the slanted faces of solids too
    // (roof slopes, rotated props, round columns).
    final seenG = <int>{};
    for (final p in parts) {
      if (p.sorted) continue;
      for (final f in p.faces) {
        final ax = f.nx.abs(), ay = f.ny.abs(), az = f.nz.abs();
        if (ax > 0.999 || ay > 0.999 || az > 0.999) continue;
        final d = f.nx * f.cx + f.ny * f.cy + f.nz * f.cz;
        final key = (f.nx * 500).round() * 73856093 ^
            (f.ny * 500).round() * 19349663 ^
            (f.nz * 500).round() * 83492791 ^
            (d * 5000).round() * 2971215073;
        if (!seenG.add(key)) continue;
        for (int i = 0; i < parts.length; i++) {
          double a = double.infinity, b = -double.infinity;
          for (final g in parts[i].faces) {
            final v = g.v;
            for (int k = 0; k < v.length; k += 3) {
              final t = f.nx * v[k] + f.ny * v[k + 1] + f.nz * v[k + 2];
              if (t < a) a = t;
              if (t > b) b = t;
            }
          }
          lo[i] = a;
          hi[i] = b;
        }
        score(f.nx, f.ny, f.nz, d, 3);
        if (best < 12) break;
      }
      if (best < 12) break;
    }
  }
  if (best == 1 << 30) return BspNode.leaf(parts);

  final back = <BspPart>[], front = <BspPart>[];
  for (final p in parts) {
    double a = double.infinity, b = -double.infinity;
    for (final g in p.faces) {
      final v = g.v;
      for (int k = 0; k < v.length; k += 3) {
        final t = bnx * v[k] + bny * v[k + 1] + bnz * v[k + 2] - bd;
        if (t < a) a = t;
        if (t > b) b = t;
      }
    }
    if (a >= -_eps) {
      front.add(p);
    } else if (b <= _eps) {
      back.add(p);
    } else {
      final pb = clipPart(p, bnx, bny, bnz, bd, -1);
      final pf = clipPart(p, bnx, bny, bnz, bd, 1);
      if (pb != null) back.add(pb);
      if (pf != null) front.add(pf);
    }
  }
  if (back.isEmpty || front.isEmpty) return BspNode.leaf(parts);
  return BspNode.split(bnx, bny, bnz, bd, buildBsp(back, depth + 1),
      buildBsp(front, depth + 1));
}

/// A complete model: an unordered list of parts plus its depth tree.
class BspModel {
  BspModel(this.parts);
  final List<BspPart> parts;

  BspNode? _tree;

  /// Depth tree used to draw the parts in a correct order (built lazily).
  BspNode get tree => _tree ??= buildBsp(parts);

  int get faceCount {
    int n = 0;
    for (final p in parts) {
      n += p.faces.length;
    }
    return n;
  }
}

class _Raw {
  _Raw(this.p, this.color, {this.team = false});
  List<double> p;
  final int color;
  final bool team;
  int ribs = 0;
  bool hasHint = false;
  double hx = 0, hy = 0, hz = 0;

  _Raw hint(double x, double y, double z) {
    hasHint = true;
    hx = x;
    hy = y;
    hz = z;
    return this;
  }
}

/// Procedural low-poly mesh builder: boxes, frustums, gables, cylinders,
/// lathes (domes, cones, tree canopies), beams and flat sheets, with a nested
/// translate / yaw / uniform-scale transform.
class BspModelBuilder {
  final List<BspPart> parts = <BspPart>[];

  // Current transform: x' = a*x + b*z + tx, z' = c*x + d*z + tz, y' = sy*y + ty.
  double _a = 1, _b = 0, _c = 0, _d = 1, _sy = 1, _tx = 0, _ty = 0, _tz = 0;

  BspModel build() => BspModel(parts);

  /// Run [body] with a nested transform (translate, then yaw about Y, then
  /// uniform scale). Local +z maps to world (sin yaw, cos yaw).
  void xf(double dx, double dy, double dz, void Function() body,
      {double yaw = 0, double scale = 1}) {
    final oa = _a, ob = _b, oc = _c, od = _d;
    final osy = _sy, otx = _tx, oty = _ty, otz = _tz;
    final cs = math.cos(yaw) * scale, sn = math.sin(yaw) * scale;
    _a = oa * cs - ob * sn;
    _b = oa * sn + ob * cs;
    _c = oc * cs - od * sn;
    _d = oc * sn + od * cs;
    _tx = oa * dx + ob * dz + otx;
    _tz = oc * dx + od * dz + otz;
    _ty = osy * dy + oty;
    _sy = osy * scale;
    body();
    _a = oa;
    _b = ob;
    _c = oc;
    _d = od;
    _sy = osy;
    _tx = otx;
    _ty = oty;
    _tz = otz;
  }

  void _commit(List<_Raw> raws,
      {bool sorted = false, bool twoSided = false, bool shadow = true}) {
    // BspPart centroid (local space) for the convex outward test.
    double px = 0, py = 0, pz = 0;
    int pn = 0;
    for (final r in raws) {
      for (int i = 0; i < r.p.length; i += 3) {
        px += r.p[i];
        py += r.p[i + 1];
        pz += r.p[i + 2];
        pn++;
      }
    }
    if (pn == 0) return;
    px /= pn;
    py /= pn;
    pz /= pn;

    final faces = <BspFace>[];
    for (final r in raws) {
      // Drop consecutive duplicate points (cones / pyramids collapse a ring).
      final src = r.p;
      final pts = <double>[];
      final n0 = src.length ~/ 3;
      for (int i = 0; i < n0; i++) {
        final x = src[i * 3], y = src[i * 3 + 1], z = src[i * 3 + 2];
        if (pts.isNotEmpty) {
          final k = pts.length - 3;
          if ((pts[k] - x).abs() + (pts[k + 1] - y).abs() +
                  (pts[k + 2] - z).abs() <
              1e-9) {
            continue;
          }
        }
        pts
          ..add(x)
          ..add(y)
          ..add(z);
      }
      while (pts.length >= 6) {
        final k = pts.length - 3;
        if ((pts[k] - pts[0]).abs() + (pts[k + 1] - pts[1]).abs() +
                (pts[k + 2] - pts[2]).abs() <
            1e-9) {
          pts.removeRange(k, k + 3);
        } else {
          break;
        }
      }
      final n = pts.length ~/ 3;
      if (n < 3) continue;

      // Newell normal + centroid in local space.
      double ax = 0, ay = 0, az = 0, fx = 0, fy = 0, fz = 0;
      for (int i = 0; i < n; i++) {
        final j = (i + 1) % n;
        final x0 = pts[i * 3], y0 = pts[i * 3 + 1], z0 = pts[i * 3 + 2];
        final x1 = pts[j * 3], y1 = pts[j * 3 + 1], z1 = pts[j * 3 + 2];
        ax += (y0 - y1) * (z0 + z1);
        ay += (z0 - z1) * (x0 + x1);
        az += (x0 - x1) * (y0 + y1);
        fx += x0;
        fy += y0;
        fz += z0;
      }
      if (ax * ax + ay * ay + az * az < 1e-16) continue;
      fx /= n;
      fy /= n;
      fz /= n;
      final hx = r.hasHint ? r.hx : fx - px;
      final hy = r.hasHint ? r.hy : fy - py;
      final hz = r.hasHint ? r.hz : fz - pz;
      final flip = !twoSided && (ax * hx + ay * hy + az * hz) < 0;

      final out = List<double>.filled(n * 3, 0);
      for (int i = 0; i < n; i++) {
        final s = flip ? n - 1 - i : i;
        final x = pts[s * 3], y = pts[s * 3 + 1], z = pts[s * 3 + 2];
        out[i * 3] = _a * x + _b * z + _tx;
        out[i * 3 + 1] = _sy * y + _ty;
        out[i * 3 + 2] = _c * x + _d * z + _tz;
      }
      faces.add(BspFace(out, r.color,
          team: r.team, twoSided: twoSided, ribs: r.ribs));
    }
    if (faces.isEmpty) return;
    parts.add(BspPart(faces, sorted: sorted, shadow: shadow));
  }

  /// Convex shell between two rings of equal point count.
  void _loft(List<double> bottom, List<double> top, int color,
      {bool team = false,
      bool capTop = true,
      bool capBottom = false,
      int? capColor,
      bool shadow = true}) {
    final n = bottom.length ~/ 3;
    final raws = <_Raw>[];
    for (int i = 0; i < n; i++) {
      final j = (i + 1) % n;
      raws.add(_Raw(<double>[
        bottom[i * 3], bottom[i * 3 + 1], bottom[i * 3 + 2],
        bottom[j * 3], bottom[j * 3 + 1], bottom[j * 3 + 2],
        top[j * 3], top[j * 3 + 1], top[j * 3 + 2],
        top[i * 3], top[i * 3 + 1], top[i * 3 + 2],
      ], color, team: team));
    }
    if (capTop) raws.add(_Raw(List<double>.of(top), capColor ?? color, team: team && capColor == null));
    if (capBottom) raws.add(_Raw(List<double>.of(bottom), capColor ?? color, team: team && capColor == null));
    _commit(raws, shadow: shadow);
  }

  /// Axis-aligned box.
  void box(double x0, double y0, double z0, double x1, double y1, double z1,
      int color,
      {bool team = false, bool shadow = true}) {
    _loft(<double>[x0, y0, z0, x1, y0, z0, x1, y0, z1, x0, y0, z1],
        <double>[x0, y1, z0, x1, y1, z0, x1, y1, z1, x0, y1, z1], color,
        team: team, shadow: shadow);
  }

  /// Box centered on (cx, cz) with half extents (hx, hz).
  void cbox(double cx, double cz, double y0, double y1, double hx, double hz,
      int color,
      {bool team = false, bool shadow = true}) {
    box(cx - hx, y0, cz - hz, cx + hx, y1, cz + hz, color,
        team: team, shadow: shadow);
  }

  /// Rectangular frustum (top half extents may be 0 for a pyramid / ridge).
  void frustum(double cx, double cz, double y0, double y1, double hx0,
      double hz0, double hx1, double hz1, int color,
      {bool team = false}) {
    _loft(<double>[
      cx - hx0, y0, cz - hz0, cx + hx0, y0, cz - hz0,
      cx + hx0, y0, cz + hz0, cx - hx0, y0, cz + hz0,
    ], <double>[
      cx - hx1, y1, cz - hz1, cx + hx1, y1, cz - hz1,
      cx + hx1, y1, cz + hz1, cx - hx1, y1, cz + hz1,
    ], color, team: team);
  }

  /// Gable (pitched) roof over a rectangle. [alongX] puts the ridge along x
  /// (gable ends face ±x); otherwise the ridge runs along z.
  void gable(double x0, double z0, double x1, double z1, double y0, double h,
      int color,
      {int? endColor, bool alongX = true, bool team = false}) {
    final e = endColor ?? color;
    final yr = y0 + h;
    final raws = <_Raw>[];
    final ribs = (((alongX ? x1 - x0 : z1 - z0).abs()) / 0.085).round();
    if (alongX) {
      final zm = (z0 + z1) / 2;
      raws
        ..add(_Raw(<double>[x0, y0, z1, x1, y0, z1, x1, yr, zm, x0, yr, zm], color, team: team)..ribs = ribs)
        ..add(_Raw(<double>[x0, y0, z0, x1, y0, z0, x1, yr, zm, x0, yr, zm], color, team: team)..ribs = ribs)
        ..add(_Raw(<double>[x0, y0, z0, x0, y0, z1, x0, yr, zm], e))
        ..add(_Raw(<double>[x1, y0, z0, x1, y0, z1, x1, yr, zm], e));
    } else {
      final xm = (x0 + x1) / 2;
      raws
        ..add(_Raw(<double>[x1, y0, z0, x1, y0, z1, xm, yr, z1, xm, yr, z0], color, team: team)..ribs = ribs)
        ..add(_Raw(<double>[x0, y0, z0, x0, y0, z1, xm, yr, z1, xm, yr, z0], color, team: team)..ribs = ribs)
        ..add(_Raw(<double>[x0, y0, z0, x1, y0, z0, xm, yr, z0], e))
        ..add(_Raw(<double>[x0, y0, z1, x1, y0, z1, xm, yr, z1], e));
    }
    _commit(raws);
  }

  List<double> _ring(double cx, double y, double cz, double r, int n) {
    final out = <double>[];
    for (int i = 0; i < n; i++) {
      final a = (i + 0.5) / n * math.pi * 2;
      out
        ..add(cx + math.cos(a) * r)
        ..add(y)
        ..add(cz + math.sin(a) * r);
    }
    return out;
  }

  /// Vertical n-gon cylinder / cone (r1 = 0) / tapered column.
  void cyl(double cx, double cz, double y0, double y1, double r0, double r1,
      int n, int color,
      {bool team = false, int? capColor}) {
    _loft(_ring(cx, y0, cz, r0, n), _ring(cx, y1, cz, r1, n), color,
        team: team, capColor: capColor);
  }

  /// Vertical elliptical n-gon cylinder (bodies, skirts): radii (rx, rz) at
  /// the bottom and at the top.
  void cylE(double cx, double cz, double y0, double y1, double rx0, double rz0,
      double rx1, double rz1, int n, int color,
      {bool team = false}) {
    final a = <double>[], b = <double>[];
    for (int i = 0; i < n; i++) {
      final t = (i + 0.5) / n * math.pi * 2;
      final c = math.cos(t), s = math.sin(t);
      a..add(cx + c * rx0)..add(y0)..add(cz + s * rz0);
      b..add(cx + c * rx1)..add(y1)..add(cz + s * rz1);
    }
    _loft(a, b, color, team: team, capBottom: true);
  }

  /// Cylinder lying along the x axis (logs, axles, wheels).
  void cylX(double x0, double x1, double cy, double cz, double r, int n,
      int color,
      {bool team = false, int? capColor}) {
    final a = <double>[], b = <double>[];
    for (int i = 0; i < n; i++) {
      final t = (i + 0.5) / n * math.pi * 2;
      final y = cy + math.cos(t) * r, z = cz + math.sin(t) * r;
      a..add(x0)..add(y)..add(z);
      b..add(x1)..add(y)..add(z);
    }
    _loft(a, b, color, team: team, capBottom: true, capColor: capColor);
  }

  /// Cylinder lying along the z axis (shields, wheels facing ±z).
  void cylZ(double z0, double z1, double cx, double cy, double r, int n,
      int color,
      {bool team = false, int? capColor}) {
    final a = <double>[], b = <double>[];
    for (int i = 0; i < n; i++) {
      final t = (i + 0.5) / n * math.pi * 2;
      final x = cx + math.cos(t) * r, y = cy + math.sin(t) * r;
      a..add(x)..add(y)..add(z0);
      b..add(x)..add(y)..add(z1);
    }
    _loft(a, b, color, team: team, capBottom: true, capColor: capColor);
  }

  /// Surface of revolution about the vertical axis through (cx, cz).
  /// [profile] is a bottom-to-top list of (radius, height) pairs.
  void lathe(double cx, double cz, List<double> profile, int n, int color,
      {bool team = false}) {
    final raws = <_Raw>[];
    final rings = profile.length ~/ 2;
    for (int k = 0; k + 1 < rings; k++) {
      final r0 = profile[k * 2], y0 = profile[k * 2 + 1];
      final r1 = profile[k * 2 + 2], y1 = profile[k * 2 + 3];
      final dr = r1 - r0, dy = y1 - y0;
      for (int i = 0; i < n; i++) {
        final a0 = i / n * math.pi * 2, a1 = (i + 1) / n * math.pi * 2;
        final am = (a0 + a1) / 2;
        final c0 = math.cos(a0), s0 = math.sin(a0);
        final c1 = math.cos(a1), s1 = math.sin(a1);
        raws.add(_Raw(<double>[
          cx + c0 * r0, y0, cz + s0 * r0,
          cx + c1 * r0, y0, cz + s1 * r0,
          cx + c1 * r1, y1, cz + s1 * r1,
          cx + c0 * r1, y1, cz + s0 * r1,
        ], color, team: team)
            .hint(math.cos(am) * dy, -dr, math.sin(am) * dy));
      }
    }
    _commit(raws, sorted: true);
  }

  /// Square-section beam between two arbitrary points (spears, crane jibs,
  /// catapult arms, oars).
  void beam(double x0, double y0, double z0, double x1, double y1, double z1,
      double t, int color,
      {bool team = false}) {
    double dx = x1 - x0, dy = y1 - y0, dz = z1 - z0;
    final len = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 1e-9) return;
    dx /= len;
    dy /= len;
    dz /= len;
    // u = d × up (or d × x when d is near-vertical); w = u × d.
    double ux, uy, uz;
    if (dy.abs() > 0.92) {
      ux = 0;
      uy = dz;
      uz = -dy;
    } else {
      ux = -dz;
      uy = 0;
      uz = dx;
    }
    final ul = math.sqrt(ux * ux + uy * uy + uz * uz);
    ux /= ul;
    uy /= ul;
    uz /= ul;
    final wx = uy * dz - uz * dy, wy = uz * dx - ux * dz, wz = ux * dy - uy * dx;
    List<double> ring(double x, double y, double z) => <double>[
          x - ux * t - wx * t, y - uy * t - wy * t, z - uz * t - wz * t,
          x + ux * t - wx * t, y + uy * t - wy * t, z + uz * t - wz * t,
          x + ux * t + wx * t, y + uy * t + wy * t, z + uz * t + wz * t,
          x - ux * t + wx * t, y - uy * t + wy * t, z - uz * t + wz * t,
        ];
    _loft(ring(x0, y0, z0), ring(x1, y1, z1), color,
        team: team, capBottom: true);
  }

  /// A flat two-sided sheet (flag, sail, awning).
  void poly(List<double> pts, int color, {bool team = false}) {
    _commit(<_Raw>[_Raw(pts, color, team: team)], twoSided: true);
  }

  /// A custom part from explicit faces, each `[points, color, team(0/1),
  /// hintX, hintY, hintZ]`; faces are depth-sorted at draw time.
  void shell(List<List<Object>> faces) {
    final raws = <_Raw>[];
    for (final f in faces) {
      raws.add(_Raw(f[0] as List<double>, f[1] as int, team: (f[2] as int) == 1)
          .hint(f[3] as double, f[4] as double, f[5] as double));
    }
    _commit(raws, sorted: true);
  }
}

/// Visit [node]'s parts back to front as seen from the eye at
/// ([ex], [ey], [ez]) in model space.
void walkBackToFront(BspNode node, double ex, double ey, double ez,
    void Function(BspPart part) visit) {
  if (node.isLeaf) {
    for (final p in node.parts) {
      visit(p);
    }
    return;
  }
  final eyeInFront = node.nx * ex + node.ny * ey + node.nz * ez >= node.d;
  // The half the eye is not in is further away: draw it first.
  walkBackToFront(eyeInFront ? node.back! : node.front!, ex, ey, ez, visit);
  walkBackToFront(eyeInFront ? node.front! : node.back!, ex, ey, ez, visit);
}

// ---------------------------------------------------------------------------
// Drawing depth-tree models with the scene's render devices.

/// Draws a [BspModel] on an entity. On the canvas device its depth tree gives
/// an exact back-to-front order, so intersecting or uneven parts never draw in
/// the wrong order; GPU devices draw the same triangles with their depth
/// buffer.
class BspModelRender implements Component {
  BspModelRender(this.model, {this.teamColor = 0xFF2F6FD6, this.tint});

  BspModel model;

  /// Color (0xAARRGGBB) for faces marked `team`.
  int teamColor;

  /// Optional rgba multiplier, like `MeshRender.tint`.
  Vector4? tint;
}

/// A [BspModel] as triangles, with where each part's triangles are.
class BspMeshData {
  BspMeshData._(this.mesh, this.tree, this._ranges);

  final Mesh mesh;
  final BspNode tree;
  final Map<BspPart, (int, int)> _ranges;

  /// Triangle indices of [mesh] in back-to-front order for an eye at
  /// ([ex], [ey], [ez]) in model space: parts in depth-tree order, and the
  /// faces of a `sorted` part by their distance from the eye.
  Int32List orderFrom(double ex, double ey, double ez, [Int32List? reuse]) {
    final n = mesh.vertexCount ~/ 3;
    final out = reuse != null && reuse.length >= n ? reuse : Int32List(n);
    var k = 0;
    walkBackToFront(tree, ex, ey, ez, (part) {
      final range = _ranges[part];
      if (range == null) return;
      final (first, count) = range;
      if (!part.sorted) {
        for (int t = first; t < first + count; t++) {
          out[k++] = t;
        }
        return;
      }
      // Far triangles first, by their middle's distance from the eye.
      final p = mesh.positions;
      double d(int t) {
        final a = p[t * 3], b = p[t * 3 + 1], c = p[t * 3 + 2];
        final x = (a.x + b.x + c.x) / 3 - ex, y = (a.y + b.y + c.y) / 3 - ey, z = (a.z + b.z + c.z) / 3 - ez;
        return x * x + y * y + z * z;
      }

      final ts = List<int>.generate(count, (i) => first + i)..sort((a, b) => d(b).compareTo(d(a)));
      for (final t in ts) {
        out[k++] = t;
      }
    });
    return out;
  }
}

final Expando<Map<int, BspMeshData>> _bspMeshes = Expando<Map<int, BspMeshData>>('bspMesh');

/// The triangles of [model] (team faces in [teamColor]), built once and
/// cached.
BspMeshData bspMeshOf(BspModel model, {int teamColor = 0xFF2F6FD6}) {
  final byTeam = _bspMeshes[model] ??= <int, BspMeshData>{};
  return byTeam[teamColor] ??= _flatten(model, teamColor);
}

BspMeshData _flatten(BspModel model, int teamColor) {
  final positions = <Vector3>[], normals = <Vector3>[], colors = <Vector4>[];
  final ranges = <BspPart, (int, int)>{};
  Vector4 rgba(int c) => Vector4(((c >> 16) & 0xFF) / 255, ((c >> 8) & 0xFF) / 255, (c & 0xFF) / 255, ((c >> 24) & 0xFF) / 255);
  void part(BspPart p) {
    if (ranges.containsKey(p)) return;
    final first = positions.length ~/ 3;
    for (final f in p.faces) {
      final v = f.v, n = f.count;
      if (n < 3) continue;
      final col = rgba(f.team ? teamColor : f.color);
      final nrm = Vector3(f.nx, f.ny, f.nz);
      Vector3 at(int i) => Vector3(v[i * 3], v[i * 3 + 1], v[i * 3 + 2]);
      for (int i = 1; i + 1 < n; i++) {
        positions..add(at(0))..add(at(i))..add(at(i + 1));
        normals..add(nrm)..add(nrm)..add(nrm);
        colors..add(col)..add(col)..add(col);
        if (f.twoSided) {
          final back = -nrm;
          positions..add(at(0))..add(at(i + 1))..add(at(i));
          normals..add(back)..add(back)..add(back);
          colors..add(col)..add(col)..add(col);
        }
      }
    }
    ranges[p] = (first, positions.length ~/ 3 - first);
  }

  void leaves(BspNode node) {
    if (node.isLeaf) {
      node.parts.forEach(part);
    } else {
      leaves(node.back!);
      leaves(node.front!);
    }
  }

  final tree = model.tree;
  leaves(tree);
  return BspMeshData._(Mesh(positions: positions, colors: colors, normals: normals), tree, ranges);
}
