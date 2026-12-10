/// Ink outlines for cartoon models: the "inverted hull" trick.
///
/// A copy of the mesh is pushed out along its normals by the line's width
/// and turned inside out (its triangles' winding reversed). Drawn with the
/// usual back-face culling, the side of the copy facing the camera is
/// dropped and only its far, inner side shows, just past the model's own
/// edges: a solid line round the silhouette and along any fold where the
/// form turns away, with no shader or renderer support needed. It works
/// the same on every render device.
///
/// ```dart
/// final body = sdfMesh(field, lo, hi, 0.006, color: (_) => coat);
/// scene.add(body, parent: g, surface: Surface(specular: 0, toonBands: 2));
/// scene.add(outlineShell(body, 0.008), parent: g, surface: outlineSurface());
/// ```
///
/// The width is in the mesh's own units, so the line keeps a steady
/// thickness on screen under an orthographic camera and thins with
/// distance under a perspective one, as an inked drawing would.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../../flutter3d.dart';

/// The surface for an [outlineShell]: flat colour (no lighting), casting
/// no shadow of its own.
Surface outlineSurface() => Surface(unlit: true, castsShadow: false, specular: 0);

/// An inside-out copy of [mesh] pushed out by [width] along its normals, in
/// [color] (black by default): add it beside the mesh, under the same
/// parent, with [outlineSurface] to ink the mesh's outline.
///
/// Normals are averaged over vertices that share a position, so a mesh
/// with hard edges (split vertices) still gives an unbroken line.
Mesh outlineShell(Mesh mesh, double width, {Vector4? color}) {
  final pos = mesh.positionData;
  final nrm = mesh.normalDataOrComputed;
  final n = mesh.vertexCount;
  // Average the normals of vertices at the same place (to about 0.1 µm of
  // the mesh's units, which joins split seams without joining neighbours).
  final key = <String, int>{};
  final group = Int32List(n);
  final sum = <double>[];
  String at(int i) {
    String r(double v) => (v * 1e4).round().toString();
    return '${r(pos[i * 3])},${r(pos[i * 3 + 1])},${r(pos[i * 3 + 2])}';
  }

  for (int i = 0; i < n; i++) {
    final g = key.putIfAbsent(at(i), () {
      sum.addAll(const <double>[0, 0, 0]);
      return key.length;
    });
    group[i] = g;
    sum[g * 3] += nrm[i * 3];
    sum[g * 3 + 1] += nrm[i * 3 + 1];
    sum[g * 3 + 2] += nrm[i * 3 + 2];
  }
  final out = Float32List(n * 3);
  for (int i = 0; i < n; i++) {
    final g = group[i];
    var x = sum[g * 3], y = sum[g * 3 + 1], z = sum[g * 3 + 2];
    final l = math.sqrt(x * x + y * y + z * z);
    if (l > 1e-12) {
      x /= l;
      y /= l;
      z /= l;
    }
    out[i * 3] = pos[i * 3] + x * width;
    out[i * 3 + 1] = pos[i * 3 + 1] + y * width;
    out[i * 3 + 2] = pos[i * 3 + 2] + z * width;
  }
  // Inside out: every triangle wound the other way.
  final src = mesh.indexData;
  final tris = src?.length ?? n;
  final idx = Int32List(tris);
  for (int t = 0; t + 2 < tris; t += 3) {
    idx[t] = src == null ? t : src[t];
    idx[t + 1] = src == null ? t + 2 : src[t + 2];
    idx[t + 2] = src == null ? t + 1 : src[t + 1];
  }
  final c = color ?? Vector4(0.04, 0.03, 0.03, 1);
  final cols = Float32List(n * 4);
  for (int i = 0; i < n; i++) {
    cols[i * 4] = c.x;
    cols[i * 4 + 1] = c.y;
    cols[i * 4 + 2] = c.z;
    cols[i * 4 + 3] = c.w;
  }
  return Mesh.flat(positions: out, colors: cols, indices: idx);
}
