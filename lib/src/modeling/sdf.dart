/// Organic shapes from signed distance fields: animals, characters,
/// rocks, anything that should be one smooth, seamless surface rather than
/// parts that visibly overlap.
///
/// Describe the shape as a field (negative inside, positive outside) built
/// from primitives ([sdEllipsoid], [sdCapsule], [sdSphere]) blended with
/// [smoothUnion], add surface detail by nudging the distance (fur, bumps),
/// and [sdfMesh] turns it into a dense, smooth-shaded mesh.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import '../mesh.dart';

/// Distance to a sphere of radius [r] at [c].
double sdSphere(Vector3 p, Vector3 c, double r) {
  final x = p.x - c.x, y = p.y - c.y, z = p.z - c.z;
  return math.sqrt(x * x + y * y + z * z) - r;
}

/// Approximate distance to an ellipsoid at [c] with radii [r] (exact on
/// the surface, good enough nearby for blending and meshing).
double sdEllipsoid(Vector3 p, Vector3 c, Vector3 r) {
  // (Plain arithmetic: fields are sampled millions of times, and vector
  // temporaries would dominate.)
  final ax = (p.x - c.x) / r.x, ay = (p.y - c.y) / r.y, az = (p.z - c.z) / r.z;
  final k0 = math.sqrt(ax * ax + ay * ay + az * az);
  final bx = ax / r.x, by = ay / r.y, bz = az / r.z;
  final k1 = math.sqrt(bx * bx + by * by + bz * bz);
  if (k1 < 1e-12) return -math.min(r.x, math.min(r.y, r.z));
  return k0 * (k0 - 1) / k1;
}

/// Distance to a capsule: a segment [a]–[b] thickened to radius [ra] at
/// [a] and [rb] at [b] (a rounded cone when they differ).
double sdCapsule(Vector3 p, Vector3 a, Vector3 b, double ra, [double? rb]) {
  final px = p.x - a.x, py = p.y - a.y, pz = p.z - a.z;
  final bx = b.x - a.x, by = b.y - a.y, bz = b.z - a.z;
  final h = ((px * bx + py * by + pz * bz) / (bx * bx + by * by + bz * bz)).clamp(0.0, 1.0);
  final r = ra + ((rb ?? ra) - ra) * h;
  final dx = px - bx * h, dy = py - by * h, dz = pz - bz * h;
  return math.sqrt(dx * dx + dy * dy + dz * dz) - r;
}

/// The union of two fields blended over [k] metres: where they meet, the
/// surfaces flow into each other like clay instead of creasing.
double smoothUnion(double a, double b, double k) {
  if (k <= 0) return math.min(a, b);
  final h = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
  return b + (a - b) * h - k * h * (1 - h);
}

/// A mesh of the surface where [field] is zero, sampled on a grid of
/// [cell]-sized cubes over the box [min]–[max] (marching tetrahedra), with
/// normals from the field's gradient so it shades smoothly. [color] gives
/// each vertex its colour from its position (white when null).
///
/// Cost grows with the box's volume over [cell]³: a model a metre across
/// at 8 mm builds in about a second.
Mesh sdfMesh(
  double Function(Vector3 p) field,
  Vector3 min,
  Vector3 max,
  double cell, {
  Vector4 Function(Vector3 p)? color,
}) {
  final nx = ((max.x - min.x) / cell).ceil(), ny = ((max.y - min.y) / cell).ceil(), nz = ((max.z - min.z) / cell).ceil();
  final sx = nx + 1, sy = ny + 1;
  final sz = nz + 1;
  final values = Float64List(sx * sy * sz);
  final p = Vector3.zero();
  double sample(int i, int j, int k) {
    p.setValues(min.x + i * cell, min.y + j * cell, min.z + k * cell);
    return field(p);
  }

  // A coarse pass first, every [block] cells: only blocks that may hold the
  // surface are sampled finely; the rest just take the coarse sign. (The
  // primitives give distances, so a block whose corners are all well
  // clear of the surface can't contain it.)
  const block = 4;
  final bx = (nx + block - 1) ~/ block, by = (ny + block - 1) ~/ block, bz = (nz + block - 1) ~/ block;
  final cx = bx + 1, cy = by + 1;
  final coarse = Float64List(cx * cy * (bz + 1));
  for (int k = 0; k <= bz; k++) {
    for (int j = 0; j <= by; j++) {
      for (int i = 0; i <= bx; i++) {
        coarse[(k * cy + j) * cx + i] = sample(math.min(i * block, nx), math.min(j * block, ny), math.min(k * block, nz));
      }
    }
  }
  final reach = block * cell * 2.5;
  final busy = Uint8List(bx * by * bz);
  for (int k = 0; k < bz; k++) {
    for (int j = 0; j < by; j++) {
      for (int i = 0; i < bx; i++) {
        var near = false;
        for (int c = 0; c < 8 && !near; c++) {
          final v = coarse[((k + (c >> 2)) * cy + j + ((c >> 1) & 1)) * cx + i + (c & 1)];
          if (v.abs() < reach) near = true;
        }
        if (near) busy[(k * by + j) * bx + i] = 1;
      }
    }
  }
  // Whether any block touching grid point (i, j, k) is busy.
  bool busyAt(int i, int j, int k) {
    final k0 = math.max(0, (k - 1) ~/ block), k1 = math.min(bz - 1, k ~/ block);
    final j0 = math.max(0, (j - 1) ~/ block), j1 = math.min(by - 1, j ~/ block);
    final i0 = math.max(0, (i - 1) ~/ block), i1 = math.min(bx - 1, i ~/ block);
    for (int kk = k0; kk <= k1; kk++) {
      for (int jj = j0; jj <= j1; jj++) {
        for (int ii = i0; ii <= i1; ii++) {
          if (busy[(kk * by + jj) * bx + ii] == 1) return true;
        }
      }
    }
    return false;
  }

  for (int k = 0; k < sz; k++) {
    for (int j = 0; j < sy; j++) {
      for (int i = 0; i < sx; i++) {
        final g = (k * sy + j) * sx + i;
        if (busyAt(i, j, k)) {
          values[g] = sample(i, j, k);
        } else {
          final c = coarse[((k ~/ block) * cy + j ~/ block) * cx + i ~/ block];
          values[g] = c < 0 ? -reach : reach;
        }
      }
    }
  }

  final positions = <Vector3>[], normals = <Vector3>[], colors = <Vector4>[];
  final indices = <int>[];
  final cache = <int, int>{};
  final total = values.length;
  Vector3 gridPoint(int g) {
    final i = g % sx, j = (g ~/ sx) % sy, k = g ~/ (sx * sy);
    return Vector3(min.x + i * cell, min.y + j * cell, min.z + k * cell);
  }

  // The surface's vertex on the grid edge between points a and b.
  int vertex(int a, int b) {
    final key = a < b ? a * total + b : b * total + a;
    final hit = cache[key];
    if (hit != null) return hit;
    final va = values[a], vb = values[b];
    final t = va / (va - vb);
    final pa = gridPoint(a), pb = gridPoint(b);
    final v = pa + (pb - pa) * t;
    // The gradient from four samples on a tetrahedron round the point.
    final e = cell * 0.25;
    final f1 = field(Vector3(v.x + e, v.y - e, v.z - e)), f2 = field(Vector3(v.x - e, v.y - e, v.z + e));
    final f3 = field(Vector3(v.x - e, v.y + e, v.z - e)), f4 = field(Vector3(v.x + e, v.y + e, v.z + e));
    final n = Vector3(f1 - f2 - f3 + f4, -f1 - f2 + f3 + f4, -f1 + f2 - f3 + f4);
    if (n.length2 < 1e-20) n.setValues(0, 1, 0);
    n.normalize();
    final index = positions.length;
    positions.add(v);
    normals.add(n);
    colors.add(color?.call(v) ?? Vector4(1, 1, 1, 1));
    cache[key] = index;
    return index;
  }

  void triangle(int a, int b, int c) {
    if (a == b || b == c || a == c) return;
    // Face outward: the same way as the field's gradient.
    final f = (positions[b] - positions[a]).cross(positions[c] - positions[a]);
    if (f.dot(normals[a] + normals[b] + normals[c]) >= 0) {
      indices.addAll(<int>[a, b, c]);
    } else {
      indices.addAll(<int>[a, c, b]);
    }
  }

  // Each cube as six tetrahedra round its main diagonal (corner 0 to 6).
  const tets = <List<int>>[
    <int>[0, 5, 1, 6], <int>[0, 1, 2, 6], <int>[0, 2, 3, 6],
    <int>[0, 3, 7, 6], <int>[0, 7, 4, 6], <int>[0, 4, 5, 6],
  ];
  final corner = List<int>.filled(8, 0);
  for (int k = 0; k < nz; k++) {
    for (int j = 0; j < ny; j++) {
      for (int i = 0; i < nx; i++) {
        final g = (k * sy + j) * sx + i;
        corner[0] = g;
        corner[1] = g + 1;
        corner[2] = g + sx + 1;
        corner[3] = g + sx;
        corner[4] = g + sx * sy;
        corner[5] = g + sx * sy + 1;
        corner[6] = g + sx * sy + sx + 1;
        corner[7] = g + sx * sy + sx;
        var inside = 0;
        for (final c in corner) {
          if (values[c] < 0) inside++;
        }
        if (inside == 0 || inside == 8) continue;
        for (final tet in tets) {
          final v = <int>[for (final t in tet) corner[t]];
          final ins = <int>[for (final x in v) if (values[x] < 0) x];
          final outs = <int>[for (final x in v) if (values[x] >= 0) x];
          if (ins.isEmpty || outs.isEmpty) continue;
          if (ins.length == 1) {
            triangle(vertex(ins[0], outs[0]), vertex(ins[0], outs[1]), vertex(ins[0], outs[2]));
          } else if (outs.length == 1) {
            triangle(vertex(outs[0], ins[0]), vertex(outs[0], ins[1]), vertex(outs[0], ins[2]));
          } else {
            final a = vertex(ins[0], outs[0]), b = vertex(ins[0], outs[1]);
            final c = vertex(ins[1], outs[1]), d = vertex(ins[1], outs[0]);
            triangle(a, b, c);
            triangle(a, c, d);
          }
        }
      }
    }
  }
  return Mesh(positions: positions, colors: colors, normals: normals, indices: indices);
}
