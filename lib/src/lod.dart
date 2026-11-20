/// Level of detail: simpler meshes for things far from the camera.
///
/// Give an entity a [LevelOfDetail] next to its `MeshRender` (or its
/// `InstancedMesh`): the render system draws the level for the entity's
/// distance from the camera, and nothing past the last level. A batch of
/// copies is split per level copy by copy, so a forest's near trees are
/// detailed and its far ones cheap, still one draw call per level.
///
/// [simplifyMesh] makes the simpler levels from the detailed one, and
/// [LevelOfDetail.generate] does both in one step:
///
///     world.addComponent(tree, LevelOfDetail.generate(treeMesh,
///         distances: [20, 60, 150], ratios: [1, 0.3, 0.08]));
///
/// Skinned and morphed entities ignore it (they always draw their own
/// mesh).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'mesh.dart';

/// One level: [mesh] is drawn while the camera is closer than [until]
/// (world units). A null [mesh] draws nothing (a gap before a farther
/// level, or simply "too far to see").
class LodLevel {
  const LodLevel(this.mesh, this.until);
  final Mesh? mesh;
  final double until;
}

/// Meshes by distance from the camera; see the library comment.
class LevelOfDetail implements Component {
  LevelOfDetail(List<LodLevel> levels, {this.hysteresis = 0.1})
      : levels = List<LodLevel>.unmodifiable(levels) {
    for (int i = 1; i < levels.length; i++) {
      if (levels[i].until <= levels[i - 1].until) {
        throw ArgumentError('levels must be in order of increasing distance');
      }
    }
  }

  /// Levels made by [simplifyMesh]: level i keeps about `ratios[i]` of
  /// [mesh]'s triangles and is drawn up to `distances[i]` (a ratio of 1 is
  /// [mesh] itself). Past the last distance the entity is not drawn; end
  /// with `double.infinity` to keep it.
  factory LevelOfDetail.generate(Mesh mesh,
      {required List<double> distances, required List<double> ratios, double hysteresis = 0.1}) {
    if (distances.length != ratios.length) throw ArgumentError('one ratio per distance');
    return LevelOfDetail(<LodLevel>[
      for (int i = 0; i < distances.length; i++)
        LodLevel(ratios[i] >= 1 ? mesh : simplifyMesh(mesh, ratios[i]), distances[i]),
    ], hysteresis: hysteresis);
  }

  final List<LodLevel> levels;

  /// How far past a switch distance (as a fraction of it) the camera must
  /// go before the level changes back, so an object at the boundary does
  /// not flicker between two levels.
  final double hysteresis;

  /// The level drawn last frame (for a single entity), or -1 past the last.
  int current = 0;

  /// The level for [distance], given the level drawn before ([from]).
  int levelFor(double distance, int from) {
    var i = 0;
    while (i < levels.length && distance >= levels[i].until) {
      i++;
    }
    if (i == levels.length) i = -1;
    if (from == i || from < 0 && i < 0) return i;
    // Stay put while within the hysteresis band of the boundary crossed.
    if (from >= 0 && from < levels.length) {
      final lo = from == 0 ? 0.0 : levels[from - 1].until;
      final hi = levels[from].until;
      if (distance >= lo * (1 - hysteresis) && distance < hi * (1 + hysteresis)) return from;
    } else if (from < 0 && levels.isNotEmpty) {
      if (distance >= levels.last.until * (1 - hysteresis)) return -1;
    }
    return i;
  }

  /// The mesh for [level] (null for -1 or a level without one).
  Mesh? meshOf(int level) => level < 0 || level >= levels.length ? null : levels[level].mesh;
}

/// A simpler version of [mesh] with about [ratio] (0..1) of its triangles,
/// by vertex clustering: vertices are snapped to a grid and each grid cell
/// becomes one vertex, placed where it best keeps the surfaces through it
/// (the least-squares point of their planes). Good for distant levels;
/// thin parts thinner than a cell can vanish, and texture seams blur.
/// Colours and UVs are averaged per cell; normals are recomputed.
Mesh simplifyMesh(Mesh mesh, double ratio) {
  final pos = mesh.positionData;
  final idx = mesh.indexData ?? Int32List.fromList(List<int>.generate(mesh.vertexCount - mesh.vertexCount % 3, (i) => i));
  final triangles = idx.length ~/ 3;
  final target = math.max(1, (triangles * ratio.clamp(0.0, 1.0)).round());
  if (ratio >= 1 || triangles <= target) return mesh;

  final lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
  for (int i = 0; i < mesh.vertexCount; i++) {
    final v = Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]);
    Vector3.min(lo, v, lo);
    Vector3.max(hi, v, hi);
  }
  final extent = math.max(math.max(hi.x - lo.x, hi.y - lo.y), math.max(hi.z - lo.z, 1e-9));

  // Find the cell size that lands nearest the target (fewer cells: fewer
  // triangles survive).
  _Clustered? best;
  var small = extent / 2048, large = extent;
  for (int step = 0; step < 24; step++) {
    final cell = math.sqrt(small * large);
    final c = _cluster(mesh, idx, lo, cell);
    if (best == null || (c.triangles - target).abs() < (best.triangles - target).abs()) best = c;
    if (c.triangles > target) {
      small = cell;
    } else {
      large = cell;
    }
    if ((c.triangles - target).abs() <= target * 0.02) break;
  }
  return best!.build(mesh);
}

class _Clustered {
  _Clustered(this.cellOf, this.cells, this.tris, this.size, this.facing);
  final Int32List cellOf; // vertex -> cell
  final int cells;
  final double size; // the grid's cell size
  List<int> tris; // cell indices, three per triangle
  final List<double> facing; // each kept triangle's original normal (x, y, z)
  int get triangles => tris.length ~/ 3;

  Mesh build(Mesh mesh) {
    final pos = mesh.positionData, col = mesh.colorData, uv = mesh.uvData;
    final n = mesh.vertexCount;
    // Each cell's quadric (sum of its triangles' plane equations, weighted
    // by area) to place its vertex, and its averages as a fallback.
    final q = Float64List(cells * 10);
    final sum = Float64List(cells * 3), count = Int32List(cells);
    final colors = Float32List(cells * 4), uvs = uv == null ? null : Float32List(cells * 2);
    for (int v = 0; v < n; v++) {
      final c = cellOf[v];
      count[c]++;
      for (int k = 0; k < 3; k++) {
        sum[c * 3 + k] += pos[v * 3 + k];
      }
      for (int k = 0; k < 4; k++) {
        colors[c * 4 + k] += col[v * 4 + k];
      }
      if (uv != null) {
        uvs![c * 2] += uv[v * 2];
        uvs[c * 2 + 1] += uv[v * 2 + 1];
      }
    }
    final idx = mesh.indexData ?? Int32List.fromList(List<int>.generate(n - n % 3, (i) => i));
    for (int t = 0; t < idx.length ~/ 3; t++) {
      final a = idx[t * 3], b = idx[t * 3 + 1], c = idx[t * 3 + 2];
      final pa = Vector3(pos[a * 3], pos[a * 3 + 1], pos[a * 3 + 2]);
      final nrm = (Vector3(pos[b * 3], pos[b * 3 + 1], pos[b * 3 + 2]) - pa)
          .cross(Vector3(pos[c * 3], pos[c * 3 + 1], pos[c * 3 + 2]) - pa);
      final area = nrm.length;
      if (area < 1e-12) continue;
      nrm.scale(1 / area);
      final d = -nrm.dot(pa);
      final plane = <double>[nrm.x, nrm.y, nrm.z, d];
      for (final v in <int>[a, b, c]) {
        final o = cellOf[v] * 10;
        var k = 0;
        for (int i = 0; i < 4; i++) {
          for (int j = i; j < 4; j++) {
            q[o + k++] += area * plane[i] * plane[j];
          }
        }
      }
    }
    final out = Float32List(cells * 3);
    final average = Float32List(cells * 3);
    for (int c = 0; c < cells; c++) {
      if (count[c] == 0) continue;
      final ax = sum[c * 3] / count[c], ay = sum[c * 3 + 1] / count[c], az = sum[c * 3 + 2] / count[c];
      for (int k = 0; k < 4; k++) {
        colors[c * 4 + k] /= count[c];
      }
      if (uvs != null) {
        uvs[c * 2] /= count[c];
        uvs[c * 2 + 1] /= count[c];
      }
      // Minimize the quadric: A x = -b, where A is its 3x3 part; regularize
      // toward the average so flat or edge-only cells stay put.
      final o = c * 10;
      const w = 1e-3;
      final a = Matrix3(q[o] + w, q[o + 1], q[o + 2], q[o + 1], q[o + 4] + w, q[o + 5], q[o + 2], q[o + 5], q[o + 7] + w);
      final rhs = Vector3(-q[o + 3] + w * ax, -q[o + 6] + w * ay, -q[o + 8] + w * az);
      final det = a.determinant();
      var p = Vector3(ax, ay, az);
      average
        ..[c * 3] = ax
        ..[c * 3 + 1] = ay
        ..[c * 3 + 2] = az;
      if (det.abs() > 1e-12) {
        final x = (Matrix3.copy(a)..invert()).transformed(rhs);
        // Keep it near the cell (a solve can run off along a near-flat axis).
        if (x.distanceTo(p) < size * 1.5) p = x;
      }
      out[c * 3] = p.x;
      out[c * 3 + 1] = p.y;
      out[c * 3 + 2] = p.z;
    }
    // A triangle the placement turned over (or stood on edge, more than
    // about 80 degrees from how it faced): put its corners back at their
    // cells' averages; one still turned is dropped.
    bool flipped(int t) {
      final a = tris[t * 3], b = tris[t * 3 + 1], c = tris[t * 3 + 2];
      final ux = out[b * 3] - out[a * 3], uy = out[b * 3 + 1] - out[a * 3 + 1], uz = out[b * 3 + 2] - out[a * 3 + 2];
      final vx = out[c * 3] - out[a * 3], vy = out[c * 3 + 1] - out[a * 3 + 1], vz = out[c * 3 + 2] - out[a * 3 + 2];
      final nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
      final fx = facing[t * 3], fy = facing[t * 3 + 1], fz = facing[t * 3 + 2];
      final dot = nx * fx + ny * fy + nz * fz;
      final lens = math.sqrt((nx * nx + ny * ny + nz * nz) * (fx * fx + fy * fy + fz * fz));
      return lens == 0 || dot <= 0.2 * lens;
    }

    for (int pass = 0; pass < 3; pass++) {
      var any = false;
      for (int t = 0; t < tris.length ~/ 3; t++) {
        if (!flipped(t)) continue;
        for (int k = 0; k < 3; k++) {
          final c = tris[t * 3 + k];
          if (out[c * 3] != average[c * 3] || out[c * 3 + 1] != average[c * 3 + 1] || out[c * 3 + 2] != average[c * 3 + 2]) {
            out.setRange(c * 3, c * 3 + 3, average, c * 3);
            any = true;
          }
        }
      }
      if (!any) break;
    }
    tris = <int>[
      for (int t = 0; t < tris.length ~/ 3; t++)
        if (!flipped(t)) ...<int>[tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]],
    ];

    // Compact to the cells that are used.
    final remap = Int32List(cells)..fillRange(0, cells, -1);
    var used = 0;
    for (final c in tris) {
      if (remap[c] < 0) remap[c] = used++;
    }
    final p2 = Float32List(used * 3), c2 = Float32List(used * 4), u2 = uvs == null ? null : Float32List(used * 2);
    for (int c = 0; c < cells; c++) {
      final r = remap[c];
      if (r < 0) continue;
      p2.setRange(r * 3, r * 3 + 3, out, c * 3);
      c2.setRange(r * 4, r * 4 + 4, colors, c * 4);
      if (u2 != null) u2.setRange(r * 2, r * 2 + 2, uvs!, c * 2);
    }
    return Mesh.flat(
      positions: p2,
      colors: c2,
      uvs: u2,
      indices: Int32List.fromList(<int>[for (final c in tris) remap[c]]),
    );
  }
}

_Clustered _cluster(Mesh mesh, Int32List idx, Vector3 lo, double cell) {
  final pos = mesh.positionData;
  final n = mesh.vertexCount;
  final cells = <int, int>{};
  final cellOf = Int32List(n);
  for (int v = 0; v < n; v++) {
    // Grid coordinates are 0..~4096 here, so the key stays exact on the web
    // (no shifts: those are 32-bit there).
    final x = ((pos[v * 3] - lo.x) / cell).floor();
    final y = ((pos[v * 3 + 1] - lo.y) / cell).floor();
    final z = ((pos[v * 3 + 2] - lo.z) / cell).floor();
    final key = (x * 8192 + y) * 8192 + z;
    cellOf[v] = cells.putIfAbsent(key, () => cells.length);
  }
  // Triangles whose corners fall in three different cells survive, once.
  final seen = <(int, int, int)>{};
  final tris = <int>[];
  final facing = <double>[];
  for (int t = 0; t < idx.length ~/ 3; t++) {
    final a = cellOf[idx[t * 3]], b = cellOf[idx[t * 3 + 1]], c = cellOf[idx[t * 3 + 2]];
    if (a == b || b == c || a == c) continue;
    // The same three cells in the same winding: keep one.
    final m = math.min(a, math.min(b, c));
    final (x, y, z) = m == a ? (a, b, c) : (m == b ? (b, c, a) : (c, a, b));
    if (!seen.add((x, y, z))) continue;
    tris..add(a)..add(b)..add(c);
    final i0 = idx[t * 3], i1 = idx[t * 3 + 1], i2 = idx[t * 3 + 2];
    final ux = pos[i1 * 3] - pos[i0 * 3], uy = pos[i1 * 3 + 1] - pos[i0 * 3 + 1], uz = pos[i1 * 3 + 2] - pos[i0 * 3 + 2];
    final vx = pos[i2 * 3] - pos[i0 * 3], vy = pos[i2 * 3 + 1] - pos[i0 * 3 + 1], vz = pos[i2 * 3 + 2] - pos[i0 * 3 + 2];
    facing..add(uy * vz - uz * vy)..add(uz * vx - ux * vz)..add(ux * vy - uy * vx);
  }
  return _Clustered(cellOf, cells.length, tris, cell, facing);
}
