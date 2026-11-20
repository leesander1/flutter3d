/// Mesh geometry — vertex data the render device uploads to the GPU.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

/// Mesh geometry: positions, colours, optional normals, UVs and indices.
///
/// Stored as flat typed arrays ([positionData], [colorData], [normalData],
/// [uvData], [indexData]), which is what every render device reads, so a
/// mesh is never re-flattened per device or per frame. Build one either way:
///
/// - `Mesh(positions: [Vector3...], colors: [Vector4...], ...)`: from
///   vector lists (flattened once, on first use);
/// - `Mesh.flat(positions: Float32List, ...)`: from flat arrays, with no
///   per-vertex objects at all (what skinning, morphing and particles use
///   to rebuild meshes every frame).
///
/// The vector-list getters ([positions], [colors], [normals], [uvs],
/// [indices]) work for both; on a flat mesh they are built on first use.
/// Meshes are values: don't change their data after building them (devices
/// cache what they upload per mesh).
///
/// Normals are flat (per-face) unless given. UVs are used when the
/// surface has a texture.
class Mesh {
  Mesh({
    required List<Vector3> positions,
    required List<Vector4> colors,
    List<int>? indices,
    List<Vector3>? normals,
    List<Vector2>? uvs,
  })  : _positions = positions,
        // The lists are kept as given (public names, private storage).
        // ignore: prefer_initializing_formals
        _colors = colors,
        // ignore: prefer_initializing_formals
        _indices = indices,
        _normals = normals,
        _uvs = uvs,
        vertexCount = positions.length,
        hasNormals = normals != null,
        hasUvs = uvs != null;

  /// A mesh straight from flat arrays: [positions] x, y, z per vertex;
  /// [colors] r, g, b, a per vertex (white when null); [normals] x, y, z
  /// and [uvs] u, v per vertex (both optional); [indices] three per
  /// triangle (optional: consecutive triples otherwise). The arrays are
  /// used as given, not copied, and may be shared between meshes.
  Mesh.flat({
    required Float32List positions,
    Float32List? colors,
    Int32List? indices,
    Float32List? normals,
    Float32List? uvs,
  })  : _positionData = positions,
        _colorData = colors,
        _indexData = indices,
        _normalData = normals,
        _uvData = uvs,
        vertexCount = positions.length ~/ 3,
        hasNormals = normals != null,
        hasUvs = uvs != null;

  final int vertexCount;

  /// Whether explicit normals were given (otherwise they are computed).
  final bool hasNormals;

  /// Whether the mesh has UVs.
  final bool hasUvs;

  List<Vector3>? _positions;
  List<Vector4>? _colors;
  List<int>? _indices;
  List<Vector3>? _normals;
  List<Vector2>? _uvs;
  Float32List? _positionData, _colorData, _normalData, _uvData, _computedNormals;
  Int32List? _indexData;
  bool _indexDataDone = false;

  // --- Flat data (what devices read) ---

  /// x, y, z per vertex.
  Float32List get positionData => _positionData ??= _flat3(_positions!);

  /// r, g, b, a per vertex.
  Float32List get colorData => _colorData ??= () {
        final out = Float32List(vertexCount * 4);
        final c = _colors;
        if (c == null) {
          out.fillRange(0, out.length, 1);
          return out;
        }
        for (int i = 0; i < vertexCount && i < c.length; i++) {
          final v = c[i];
          out[i * 4] = v.x;
          out[i * 4 + 1] = v.y;
          out[i * 4 + 2] = v.z;
          out[i * 4 + 3] = v.w;
        }
        return out;
      }();

  /// Explicit normals (x, y, z per vertex), or null; see [normalDataOrComputed].
  Float32List? get normalData => _normalData ??= _normals == null ? null : _flat3(_normals!);

  /// Explicit normals, or smooth normals computed from the triangles.
  Float32List get normalDataOrComputed => normalData ?? (_computedNormals ??= _computeNormalData());

  /// u, v per vertex, or null.
  Float32List? get uvData => _uvData ??= () {
        final u = _uvs;
        if (u == null) return null;
        final out = Float32List(vertexCount * 2);
        for (int i = 0; i < vertexCount && i < u.length; i++) {
          out[i * 2] = u[i].x;
          out[i * 2 + 1] = u[i].y;
        }
        return out;
      }();

  /// Three vertex indices per triangle, or null for consecutive triples.
  Int32List? get indexData {
    if (!_indexDataDone) {
      final i = _indices;
      _indexData ??= i == null ? null : Int32List.fromList(i);
      _indexDataDone = true;
    }
    return _indexData;
  }

  // --- Vector views (built on first use for a flat mesh) ---

  List<Vector3> get positions => _positions ??= _vectors3(_positionData!);
  List<Vector4> get colors => _colors ??= () {
        final d = colorData;
        return List<Vector4>.generate(
            vertexCount, (i) => Vector4(d[i * 4], d[i * 4 + 1], d[i * 4 + 2], d[i * 4 + 3]),
            growable: false);
      }();
  List<int>? get indices => _indices ??= _indexData?.toList(growable: false);

  /// Optional per-vertex normals. When absent, [computeNormals] works them
  /// out from the triangles.
  List<Vector3>? get normals => _normals ??= _normalData == null ? null : _vectors3(_normalData!);

  /// Optional per-vertex UV coordinates, used for texture sampling.
  List<Vector2>? get uvs => _uvs ??= () {
        final d = _uvData;
        if (d == null) return null;
        return List<Vector2>.generate(vertexCount, (i) => Vector2(d[i * 2], d[i * 2 + 1]), growable: false);
      }();

  static Float32List _flat3(List<Vector3> v) {
    final out = Float32List(v.length * 3);
    for (int i = 0; i < v.length; i++) {
      final p = v[i];
      out[i * 3] = p.x;
      out[i * 3 + 1] = p.y;
      out[i * 3 + 2] = p.z;
    }
    return out;
  }

  static List<Vector3> _vectors3(Float32List d) => List<Vector3>.generate(
      d.length ~/ 3, (i) => Vector3(d[i * 3], d[i * 3 + 1], d[i * 3 + 2]),
      growable: false);

  /// A copy of this mesh with [colors] replaced (positions/indices/normals/UVs
  /// shared). Used to apply CPU-side lighting without mutating the source.
  Mesh withColors(List<Vector4> colors) {
    final out = Float32List(vertexCount * 4);
    for (int i = 0; i < vertexCount && i < colors.length; i++) {
      final c = colors[i];
      out[i * 4] = c.x;
      out[i * 4 + 1] = c.y;
      out[i * 4 + 2] = c.z;
      out[i * 4 + 3] = c.w;
    }
    return Mesh.flat(positions: positionData, colors: out, indices: indexData, normals: normalData, uvs: uvData);
  }

  /// Per-vertex normals: explicit ones if present, otherwise computed from
  /// the triangles (each vertex averages the faces it belongs to).
  List<Vector3> computeNormals() => normals ?? _vectors3(normalDataOrComputed);

  Float32List _computeNormalData() {
    final p = positionData;
    final out = Float32List(vertexCount * 3);
    final idx = indexData;
    final triCount = idx == null ? vertexCount ~/ 3 : idx.length ~/ 3;
    for (int t = 0; t < triCount; t++) {
      final a = idx == null ? t * 3 : idx[t * 3];
      final b = idx == null ? t * 3 + 1 : idx[t * 3 + 1];
      final c = idx == null ? t * 3 + 2 : idx[t * 3 + 2];
      final ax = p[a * 3], ay = p[a * 3 + 1], az = p[a * 3 + 2];
      final e1x = p[b * 3] - ax, e1y = p[b * 3 + 1] - ay, e1z = p[b * 3 + 2] - az;
      final e2x = p[c * 3] - ax, e2y = p[c * 3 + 1] - ay, e2z = p[c * 3 + 2] - az;
      var nx = e1y * e2z - e1z * e2y, ny = e1z * e2x - e1x * e2z, nz = e1x * e2y - e1y * e2x;
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len > 1e-9) {
        nx /= len;
        ny /= len;
        nz /= len;
      } else {
        nx = 0;
        ny = 1;
        nz = 0;
      }
      for (final v in <int>[a, b, c]) {
        out[v * 3] += nx;
        out[v * 3 + 1] += ny;
        out[v * 3 + 2] += nz;
      }
    }
    for (int i = 0; i < vertexCount; i++) {
      final x = out[i * 3], y = out[i * 3 + 1], z = out[i * 3 + 2];
      final len = math.sqrt(x * x + y * y + z * z);
      if (len > 1e-9) {
        out[i * 3] = x / len;
        out[i * 3 + 1] = y / len;
        out[i * 3 + 2] = z / len;
      } else {
        out[i * 3] = 0;
        out[i * 3 + 1] = 1;
        out[i * 3 + 2] = 0;
      }
    }
    return out;
  }

  /// Flatten positions + colors into interleaved `[x,y,z,r,g,b,a, ...]`.
  Float32List interleaved() {
    final out = Float32List(vertexCount * 7);
    final p = positionData, c = colorData;
    for (int i = 0; i < vertexCount; i++) {
      final o = i * 7;
      out[o] = p[i * 3];
      out[o + 1] = p[i * 3 + 1];
      out[o + 2] = p[i * 3 + 2];
      out[o + 3] = c[i * 4];
      out[o + 4] = c[i * 4 + 1];
      out[o + 5] = c[i * 4 + 2];
      out[o + 6] = c[i * 4 + 3];
    }
    return out;
  }

  /// Flatten positions + normals + UVs + colors into interleaved
  /// `[x,y,z, nx,ny,nz, u,v, r,g,b, ...]`: 11 floats (44 bytes) per vertex.
  /// UVs default to a full [0,1]x[0,1] quad tile per vertex when absent.
  Float32List interleavedTextured() {
    final p = positionData, n = normalDataOrComputed, c = colorData, uv = uvData;
    final out = Float32List(vertexCount * 11);
    for (int i = 0; i < vertexCount; i++) {
      final o = i * 11;
      out[o] = p[i * 3];
      out[o + 1] = p[i * 3 + 1];
      out[o + 2] = p[i * 3 + 2];
      out[o + 3] = n[i * 3];
      out[o + 4] = n[i * 3 + 1];
      out[o + 5] = n[i * 3 + 2];
      out[o + 6] = uv != null ? uv[i * 2] : (i.isEven ? 0.0 : 1.0);
      out[o + 7] = uv != null ? uv[i * 2 + 1] : ((i ~/ 2).isEven ? 0.0 : 1.0);
      out[o + 8] = c[i * 4];
      out[o + 9] = c[i * 4 + 1];
      out[o + 10] = c[i * 4 + 2];
    }
    return out;
  }
}

/// Build a unit cube (side length 2, centered at origin) with per-face colors.
Mesh cuboidMesh({Vector4? tint}) {
  const t = 1.0;
  final positions = <Vector3>[
    // +Z face
    Vector3(-t, -t, t), Vector3(t, -t, t), Vector3(t, t, t),
    Vector3(-t, -t, t), Vector3(t, t, t), Vector3(-t, t, t),
    // -Z face
    Vector3(-t, -t, -t), Vector3(t, -t, -t), Vector3(t, t, -t),
    Vector3(-t, -t, -t), Vector3(t, t, -t), Vector3(-t, t, -t),
    // +X face
    Vector3(t, -t, -t), Vector3(t, -t, t), Vector3(t, t, t),
    Vector3(t, -t, -t), Vector3(t, t, t), Vector3(t, t, -t),
    // -X face
    Vector3(-t, -t, -t), Vector3(-t, -t, t), Vector3(-t, t, t),
    Vector3(-t, -t, -t), Vector3(-t, t, t), Vector3(-t, t, -t),
    // +Y face
    Vector3(-t, t, -t), Vector3(-t, t, t), Vector3(t, t, t),
    Vector3(-t, t, -t), Vector3(t, t, t), Vector3(t, t, -t),
    // -Y face
    Vector3(-t, -t, -t), Vector3(-t, -t, t), Vector3(t, -t, t),
    Vector3(-t, -t, -t), Vector3(t, -t, t), Vector3(t, -t, -t),
  ];
  final colors = <Vector4>[
    for (int i = 0; i < 6; i++) Vector4(0.9, 0.2, 0.2, 1.0), // +Z red
    for (int i = 0; i < 6; i++) Vector4(0.2, 0.9, 0.2, 1.0), // -Z green
    for (int i = 0; i < 6; i++) Vector4(0.2, 0.2, 0.9, 1.0), // +X blue
    for (int i = 0; i < 6; i++) Vector4(0.9, 0.9, 0.2, 1.0), // -X yellow
    for (int i = 0; i < 6; i++) Vector4(0.2, 0.9, 0.9, 1.0), // +Y cyan
    for (int i = 0; i < 6; i++) Vector4(0.9, 0.2, 0.9, 1.0), // -Y magenta
  ];

  // Flat per-face normals so lighting shades each side distinctly.
  final faceNormals = <Vector3>[
    Vector3(0, 0, 1), // +Z
    Vector3(0, 0, -1), // -Z
    Vector3(1, 0, 0), // +X
    Vector3(-1, 0, 0), // -X
    Vector3(0, 1, 0), // +Y
    Vector3(0, -1, 0), // -Y
  ];
  final normals = <Vector3>[for (final n in faceNormals) for (int i = 0; i < 6; i++) n];

  // Per-face UVs spanning a checkerboard tile in [0,1]x[0,1].
  final uvs = <Vector2>[
    for (final face in <int>[0, 1, 2, 3, 4, 5])
      for (int i = 0; i < 6; i++) _cubeFaceUv(face, i),
  ];

  return Mesh(positions: positions, colors: colors, normals: normals, uvs: uvs);
}

/// UV corner for a cube face, so texture sampling maps each face to a full
/// [0,1]x[0,1] tile. Every cube face shares the same 2-triangle quad layout.
Vector2 _cubeFaceUv(int face, int corner) {
  // corner order matches the 2-triangle quad layout in [cuboidMesh]:
  // tri1 = (0,0)(1,0)(1,1), tri2 = (0,0)(1,1)(0,1).
  final corners = <Vector2>[Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)];
  return corners[corner];
}


/// The geometric normal of a triangle (right-hand rule, unit length).
Vector3 faceNormal(Vector3 a, Vector3 b, Vector3 c) {
  final n = (b - a).cross(c - a);
  final len = n.length;
  return len > 1e-9 ? n / len : Vector3(0, 1, 0);
}
