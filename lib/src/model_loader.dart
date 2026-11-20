/// Blender model import — load Wavefront `.obj` geometry into a [Mesh].
///
/// Blender can export any mesh as `.obj`. This loader parses the standard
/// OBJ lines (`v`, `vn`, `vt`, `f`, `g`/`o`) and builds a colored [Mesh] the
/// engine can render. Faces are triangulated on import and each triangle is
/// tinted from a palette (the base OBJ format carries no per-face color), so
/// the result works with the engine's interleaved `position + color` upload
/// path on every target (io, web, stub).
///
/// The parse is pure Dart — no dependencies, no IO beyond the caller-provided
/// string — so it stays deterministic and web/io portable.
///
///     final model = loadObj(objText);
///     final node = Node()..render = MeshRender(model.mesh);
///     scene.add(node);
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'mesh.dart';

/// A palette of distinct colors used to tint each imported face.
final List<Vector4> kObjFacePalette = <Vector4>[
  Vector4(0.9, 0.25, 0.25, 1.0), // red
  Vector4(0.25, 0.85, 0.25, 1.0), // green
  Vector4(0.25, 0.35, 0.95, 1.0), // blue
  Vector4(0.95, 0.85, 0.25, 1.0), // yellow
  Vector4(0.25, 0.9, 0.9, 1.0), // cyan
  Vector4(0.9, 0.25, 0.9, 1.0), // magenta
  Vector4(0.9, 0.6, 0.2, 1.0), // orange
  Vector4(0.6, 0.6, 0.7, 1.0), // grey
];

/// Result of parsing an OBJ file: the [mesh] plus how many faces were read.
class ObjModel {
  ObjModel({required this.mesh, required this.faceCount});

  final Mesh mesh;
  final int faceCount;
}

/// Parse Wavefront OBJ text into a triangulated, colored [Mesh].
///
/// Supports `v` (positions), `vn` (normals), `vt` (tex coords), `f` (faces,
/// triangulated) and `g`/`o` group markers. Face indices are 1-based per the
/// OBJ spec (negative ones count back from the end) and converted here.
/// Normals and UVs are kept when every face corner has them.
///
/// [normalize] recentres the model and scales it into a unit cube (handy for
/// an export of unknown size); pass false to keep the file's own units.
/// [color] gives every face one color instead of the per-group palette.
ObjModel loadObj(String text, {bool normalize = true, Vector4? color}) {
  final positions = <Vector3>[];
  final normals = <Vector3>[];
  final uvs = <Vector2>[];
  final outPositions = <Vector3>[];
  final outColors = <Vector4>[];
  final outNormals = <Vector3>[];
  final outUvs = <Vector2>[];
  var allNormals = true, allUvs = true;
  var group = 0;
  var faces = 0;

  int? index(String text, int count) {
    if (text.isEmpty) return null;
    final v = int.tryParse(text);
    if (v == null) return null;
    final i = v < 0 ? count + v : v - 1;
    return i >= 0 && i < count ? i : null;
  }

  void addFace(List<String> parts) {
    final idx = <int>[];
    final nIdx = <int?>[];
    final tIdx = <int?>[];
    for (final part in parts) {
      final f = part.split('/');
      final i = index(f[0], positions.length);
      if (i == null) continue;
      idx.add(i);
      tIdx.add(f.length > 1 ? index(f[1], uvs.length) : null);
      nIdx.add(f.length > 2 ? index(f[2], normals.length) : null);
    }
    if (idx.length >= 3) {
      // Triangulate: fan around the first vertex.
      for (int k = 1; k + 1 < idx.length; k++) {
        final faceColor =
            color ?? kObjFacePalette[group % kObjFacePalette.length];
        for (final c in <int>[0, k, k + 1]) {
          outPositions.add(positions[idx[c]].clone());
          outColors.add(faceColor);
          final n = nIdx[c], t = tIdx[c];
          if (n == null) {
            allNormals = false;
          } else {
            outNormals.add(normals[n]);
          }
          if (t == null) {
            allUvs = false;
          } else {
            outUvs.add(uvs[t]);
          }
        }
        faces++;
      }
    }
  }

  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'\s+'));
    final kind = parts[0];
    switch (kind) {
      case 'v':
        positions.add(Vector3(
          double.parse(parts[1]),
          double.parse(parts[2]),
          double.parse(parts[3]),
        ));
        break;
      case 'vn':
        normals.add(Vector3(double.parse(parts[1]), double.parse(parts[2]),
            double.parse(parts[3])));
        break;
      case 'vt':
        uvs.add(Vector2(double.parse(parts[1]),
            parts.length > 2 ? double.parse(parts[2]) : 0));
        break;
      case 'vp':
      case 's':
      case 'l':
      case 'usemtl':
      case 'mtllib':
        break; // ignored
      case 'g':
      case 'o':
        group = parts.length > 1 ? 1 : 0;
        break;
      case 'f':
        addFace(parts.sublist(1));
        break;
      default:
        // Comments ('#') and unknown lines are ignored.
        break;
    }
  }

  final mesh = Mesh(
    positions: outPositions,
    colors: outColors,
    normals: allNormals && outNormals.length == outPositions.length
        ? outNormals
        : null,
    uvs: allUvs && outUvs.length == outPositions.length ? outUvs : null,
  );

  // Normalize into a roughly unit cube (Blender exports arbitrary scale).
  if (normalize && mesh.positions.isNotEmpty) {
    var minX = mesh.positions.first.x;
    var minY = mesh.positions.first.y;
    var minZ = mesh.positions.first.z;
    var maxX = minX, maxY = minY, maxZ = minZ;
    for (final p in mesh.positions) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.z < minZ) minZ = p.z;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
      if (p.z > maxZ) maxZ = p.z;
    }
    final cx = (minX + maxX) / 2.0;
    final cy = (minY + maxY) / 2.0;
    final cz = (minZ + maxZ) / 2.0;
    final sx = maxX - minX;
    final sy = maxY - minY;
    final sz = maxZ - minZ;
    final scale = math.max(math.max(sx, sy), math.max(sz, 1e-9));
    for (final p in mesh.positions) {
      p
        ..x = (p.x - cx) / scale
        ..y = (p.y - cy) / scale
        ..z = (p.z - cz) / scale;
    }
  }

  return ObjModel(mesh: mesh, faceCount: faces);
}

/// An ECS component attaching a [Mesh] to an entity so it can be drawn.
class MeshRender implements Component {
  MeshRender(this.mesh, {this.tint});

  /// The mesh to draw. Mutable so a lighting/material system can swap in a
  /// shaded copy (see `lighting.dart`) without changing the source mesh.
  Mesh mesh;

  /// Optional per-entity color multiplier (rgba). Null = leave mesh colors
  /// as-is (white tint).
  Vector4? tint;
}
