/// Painting a mesh in bands of a scalar field: camouflage, stripes,
/// liveries and contour bands with crisp, smooth edges at any mesh density.
library;

import 'package:vector_math/vector_math.dart';

import '../mesh.dart';

/// [mesh] repainted in bands of [field], a value at each point in the
/// mesh's own space. Every triangle is cut exactly where the field crosses
/// a band edge, so the edges are smooth lines, not the staircase that
/// colouring whole faces leaves.
///
/// Without [period], [stops] are the field values where the colour changes
/// (ascending) and [colors] has one more entry: below the first stop,
/// between each pair, and above the last. With [period], the pattern
/// repeats every [period]: [stops] start at 0 and stay under [period], and
/// [colors] has one entry per stop (from that stop to the next, the last
/// running to [period]).
///
/// The field is sampled at the corners and taken as straight within each
/// triangle, so keep it gentle compared with the triangles' size (or give
/// the mesh more triangles). Alpha is kept from the mesh's own colours.
Mesh paintBands(
  Mesh mesh, {
  required double Function(Vector3 p) field,
  required List<double> stops,
  required List<Vector4> colors,
  double? period,
}) {
  assert(period == null ? colors.length == stops.length + 1 : colors.length == stops.length);
  assert(period == null || (stops.isNotEmpty && stops.first == 0));

  Vector4 colorFor(double v) {
    if (period != null) {
      final u = v - (v / period).floorToDouble() * period;
      var k = 0;
      while (k + 1 < stops.length && u >= stops[k + 1]) {
        k++;
      }
      return colors[k];
    }
    var k = 0;
    while (k < stops.length && v >= stops[k]) {
      k++;
    }
    return colors[k];
  }

  // Band edges between [lo] and [hi], ascending.
  List<double> cutsBetween(double lo, double hi) {
    final out = <double>[];
    if (period == null) {
      for (final s in stops) {
        if (s > lo && s < hi) out.add(s);
      }
      return out;
    }
    final first = (lo / period).floor(), last = (hi / period).floor();
    for (int n = first; n <= last; n++) {
      for (final s in stops) {
        final c = n * period + s;
        if (c > lo && c < hi) out.add(c);
      }
    }
    return out;
  }

  final pos = mesh.positions, col = mesh.colors, nrm = mesh.normals, uv = mesh.uvs, idx = mesh.indices;
  final triCount = idx == null ? pos.length ~/ 3 : idx.length ~/ 3;
  final outPos = <Vector3>[], outCol = <Vector4>[];
  final outNrm = nrm == null ? null : <Vector3>[];
  final outUv = uv == null ? null : <Vector2>[];

  for (int t = 0; t < triCount; t++) {
    final ids = <int>[for (int k = 0; k < 3; k++) idx == null ? t * 3 + k : idx[t * 3 + k]];
    final values = <double>[for (final i in ids) field(pos[i])];
    var lo = values[0], hi = values[0];
    for (final v in values) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    // A corner: position, normal, uv, field value, alpha.
    final poly = <_Corner>[
      for (int k = 0; k < 3; k++)
        _Corner(pos[ids[k]], nrm?[ids[k]], uv?[ids[k]], values[k], col[ids[k]].w),
    ];
    final edges = <double>[lo, ...cutsBetween(lo, hi), hi];
    for (int b = 0; b + 1 < edges.length; b++) {
      final a = edges[b], c = edges[b + 1];
      if (edges.length > 2 && c - a < 1e-9) continue;
      final piece = edges.length == 2 ? poly : _clip(_clip(poly, a, true), c, false);
      if (piece.length < 3) continue;
      final colour = colorFor((a + c) / 2);
      for (int k = 1; k + 1 < piece.length; k++) {
        for (final q in <_Corner>[piece[0], piece[k], piece[k + 1]]) {
          outPos.add(q.p);
          outCol.add(Vector4(colour.x, colour.y, colour.z, q.alpha));
          outNrm?.add(q.n!);
          outUv?.add(q.uv!);
        }
      }
    }
  }
  return Mesh(positions: outPos, colors: outCol, normals: outNrm, uvs: outUv);
}

class _Corner {
  _Corner(this.p, this.n, this.uv, this.v, this.alpha);
  final Vector3 p;
  final Vector3? n;
  final Vector2? uv;
  final double v, alpha;

  _Corner lerp(_Corner o, double t) => _Corner(
        p + (o.p - p) * t,
        n == null ? null : ((n! + (o.n! - n!) * t)..normalize()),
        uv == null ? null : uv! + (o.uv! - uv!) * t,
        v + (o.v - v) * t,
        alpha + (o.alpha - alpha) * t,
      );
}

/// The part of convex polygon [poly] with field value at least (or, with
/// [keepAbove] false, at most) [cut].
List<_Corner> _clip(List<_Corner> poly, double cut, bool keepAbove) {
  bool inside(_Corner c) => keepAbove ? c.v >= cut : c.v <= cut;
  final out = <_Corner>[];
  for (int i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    final ia = inside(a), ib = inside(b);
    if (ia) out.add(a);
    if (ia != ib) {
      final t = (cut - a.v) / (b.v - a.v);
      out.add(a.lerp(b, t));
    }
  }
  return out;
}
