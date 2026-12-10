/// What the web and native GPU scene devices share: the layout of the two
/// uniform blocks their shaders read. Keep in step with the `Frame` / `Draw`
/// structs in gpu_scene_device_web.dart and shaders/scene.vert.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' show Matrix4, Vector3, Vector4;

import 'camera.dart';

import 'canvas_render_device.dart';
import 'frustum.dart';
import 'image_texture.dart';
import 'instancing.dart';
import 'morph.dart' show MorphMesh, kMaxGpuMorphTargets;
import 'skinning.dart' show SkinnedMesh, kMaxGpuJoints;
import 'mesh.dart';
import 'lighting.dart';
import 'render_system.dart';
import 'surface.dart';

/// Floats in the per-frame block (1040 bytes): camera matrix, ten vectors,
/// eight lights, then four cascade light matrices and three vectors of
/// shadow-map settings (see [packSceneFrame]).
const int kSceneFrameFloats = 16 + 10 * 4 + 32 * 4 + 4 * 16 + 3 * 4;

/// Most shadow cascades a frame can carry.
const int kMaxShadowCascades = 4;

/// Float offsets of the shadow-map part of the frame block.
const int kFrameCascadeMatrices = 184, kFrameShadowMap = 248, kFrameShadowSplits = 252, kFrameShadowOffsets = 256;

/// Floats in the per-draw block that carry data (352 bytes): the model and
/// normal matrices, tint, surface, map flags and texture transform (52),
/// four morph weights (4), and the normal, roughness, emissive and
/// occlusion maps' own texture transforms (8 each).
const int kSceneDrawFloats = 88;

/// Bytes of the per-draw block.
const int kSceneDrawBytes = kSceneDrawFloats * 4;

/// Fill [f] with the frame block: camera, environment, fog, shadow and up
/// to eight lights, read from [settings] and the commands' lighting.
void packSceneFrame(
    Float32List f, List<DrawCommand> commands, CanvasRenderDevice settings) {
  final vp = settings.viewProjection.storage;
    for (int i = 0; i < 16; i++) {
      f[i] = vp[i];
    }
    LightingUniforms? lighting;
    for (final c in commands) {
      if (c.lighting != null) {
        lighting = c.lighting;
        break;
      }
    }
    final lights = lighting?.lights ?? settings.lights;
    final cam = lighting?.cameraPosition ?? settings.cameraPosition;
    void vec(int at, Vector3 v, [double w = 0]) {
      f[at] = v.x;
      f[at + 1] = v.y;
      f[at + 2] = v.z;
      f[at + 3] = w;
    }

    vec(16, cam, lighting?.ambient ?? settings.ambient);
    vec(20, settings.skyColor);
    vec(24, settings.groundColor);
    vec(28, settings.envSky);
    vec(32, settings.envHorizon);
    vec(36, settings.envGround);
    final fog = settings.fogColor;
    vec(40, fog ?? Vector3.zero(), fog == null ? 0 : 1);
    final n = math.min(lights.length, 8);
    f[44] = settings.fogStart;
    f[45] = settings.fogEnd;
    f[46] = n.toDouble();
    final plane = settings.shadowPlaneY;
    f[48] = plane ?? 0;
    f[49] = settings.shadowOpacity.clamp(0.0, 1.0);
  // Soft edges: the shadow is drawn several times from slightly different
  // light directions; the spread grows with the canvas device's blur.
  f[50] = sceneShadowSpread(settings);
  f[51] = sceneShadowPasses(settings).toDouble();
    final sd = settings.shadowDirection.normalized();
    vec(52, Vector3(sd.x, math.min(sd.y, -1e-3), sd.z));
    for (int i = 0; i < n; i++) {
      final l = lights[i];
      final o = 56 + i * 16;
      final kind = l.isDirectional ? 0.0 : (l.isSpot ? 2.0 : 1.0);
      vec(o, l.isDirectional ? l.direction.normalized() : l.position, kind);
      f[o + 4] = l.color.x * l.intensity;
      f[o + 5] = l.color.y * l.intensity;
      f[o + 6] = l.color.z * l.intensity;
      f[o + 7] = l.radius;
      f[o + 8] = math.cos(l.innerAngle);
      f[o + 9] = math.cos(l.outerAngle);
      vec(o + 12, l.direction);
    }
  // Shadow maps: each cascade's light matrix; then (on, map size per
  // cascade, cascade count, how dark); each cascade's far distance from the
  // camera; and each one's normal offset in world units.
  final cascades = sceneShadowCascades(settings);
  for (int k = 0; k < kMaxShadowCascades; k++) {
    final c = cascades[math.min(k, cascades.length - 1)];
    final m = c.lightMatrix.storage;
    for (int i = 0; i < 16; i++) {
      f[kFrameCascadeMatrices + k * 16 + i] = m[i];
    }
    f[kFrameShadowSplits + k] = k < cascades.length ? c.far : 0;
    f[kFrameShadowOffsets + k] = c.radius / settings.shadowMapSize * 3.0;
  }
  f[kFrameShadowMap] = settings.shadowMaps ? 1 : 0;
  f[kFrameShadowMap + 1] = settings.shadowMapSize.toDouble();
  f[kFrameShadowMap + 2] = cascades.length.toDouble();
  f[kFrameShadowMap + 3] = settings.shadowOpacity.clamp(0.0, 1.0);
}

/// One shadow cascade: the light's view-projection for it, how far from
/// the camera it reaches, and the half-width of the box it covers.
class ShadowCascade {
  ShadowCascade(this.lightMatrix, this.far, this.radius);
  final Matrix4 lightMatrix;
  final double far;
  final double radius;
}

/// The shadow cascades for this frame. One cascade is the fixed box round
/// `shadowCenter`; more are fitted to slices of the camera's view.
List<ShadowCascade> sceneShadowCascades(CanvasRenderDevice settings) {
  final n = settings.shadowCascades.clamp(1, kMaxShadowCascades);
  if (n == 1) {
    return <ShadowCascade>[ShadowCascade(sceneLightMatrix(settings), 1e9, settings.shadowExtent)];
  }
  final inv = Matrix4.zero();
  if (inv.copyInverse(settings.viewProjection) == 0) {
    return <ShadowCascade>[ShadowCascade(sceneLightMatrix(settings), 1e9, settings.shadowExtent)];
  }
  // The four corner rays of the view frustum, near plane to far plane.
  Vector3 unproject(double x, double y, double z) {
    final v = inv.transform(Vector4(x, y, z, 1));
    return Vector3(v.x / v.w, v.y / v.w, v.z / v.w);
  }

  final nearC = <Vector3>[for (final (x, y) in const [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)]) unproject(x, y, -1)];
  final farC = <Vector3>[for (final (x, y) in const [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)]) unproject(x, y, 1)];
  final eye = settings.cameraPosition;
  final forward = ((farC[0] + farC[2]) * 0.5 - (nearC[0] + nearC[2]) * 0.5)..normalize();
  double depthOf(Vector3 p) => (p - eye).dot(forward);
  final near = math.max(1e-3, depthOf((nearC[0] + nearC[2]) * 0.5));
  final far = math.min(settings.shadowDistance, depthOf((farC[0] + farC[2]) * 0.5));
  if (far <= near) {
    return <ShadowCascade>[ShadowCascade(sceneLightMatrix(settings), 1e9, settings.shadowExtent)];
  }
  // A point on corner ray [i] at view depth [d].
  Vector3 at(int i, double d) {
    final dn = depthOf(nearC[i]), df = depthOf(farC[i]);
    final t = (d - dn) / (df - dn);
    return nearC[i] + (farC[i] - nearC[i]) * t;
  }

  final lambda = settings.shadowCascadeSplit.clamp(0.0, 1.0);
  final splits = <double>[
    for (int k = 0; k <= n; k++)
      lambda * near * math.pow(far / near, k / n) + (1 - lambda) * (near + (far - near) * k / n),
  ];
  final dir = settings.shadowDirection.normalized();
  if (dir.x.abs() < 1e-3 && dir.z.abs() < 1e-3) dir.x = 0.02;
  // A fixed light orientation, so the texel grid is stable as the camera
  // moves (snapping the box to it stops shadow edges crawling).
  final lightView = Camera(position: Vector3.zero(), lookAt: dir.clone()).viewMatrix();
  final lightInv = Matrix4.inverted(lightView);
  final out = <ShadowCascade>[];
  for (int k = 0; k < n; k++) {
    final corners = <Vector3>[
      for (int i = 0; i < 4; i++) at(i, splits[k]),
      for (int i = 0; i < 4; i++) at(i, splits[k + 1]),
    ];
    final centre = Vector3.zero();
    for (final c in corners) {
      centre.add(c);
    }
    centre.scale(1 / 8);
    var r = 0.0;
    for (final c in corners) {
      r = math.max(r, c.distanceTo(centre));
    }
    // Round the radius up a little so it doesn't change every frame.
    r = (r * 16).ceilToDouble() / 16;
    final texel = 2 * r / settings.shadowMapSize;
    final inLight = lightView.transformed3(centre.clone());
    inLight
      ..x = (inLight.x / texel).roundToDouble() * texel
      ..y = (inLight.y / texel).roundToDouble() * texel;
    final snapped = lightInv.transformed3(inLight);
    final view = Camera(position: snapped - dir * (r * 2.5), lookAt: snapped).viewMatrix();
    final proj = Camera.orthographicMatrix(left: -r, right: r, bottom: -r, top: r, near: 0.1, far: r * 5);
    out.add(ShadowCascade(proj.multiplied(view), splits[k + 1], r));
  }
  return out;
}

/// The light's view-projection for the shadow map: an orthographic box of
/// half-width `shadowExtent` round `shadowCenter`, looking along
/// `shadowDirection`.
Matrix4 sceneLightMatrix(CanvasRenderDevice settings) {
  final dir = settings.shadowDirection.normalized();
  // The view matrix uses +y as up, so a light pointing straight down needs
  // a nudge to have a sideways axis.
  if (dir.x.abs() < 1e-3 && dir.z.abs() < 1e-3) dir.x = 0.02;
  final e = settings.shadowExtent;
  final eye = settings.shadowCenter - dir * (e * 2.5);
  final view = Camera(position: eye, lookAt: settings.shadowCenter.clone()).viewMatrix();
  final proj = Camera.orthographicMatrix(
      left: -e, right: e, bottom: -e, top: e, near: 0.1, far: e * 5);
  return proj.multiplied(view);
}

/// Copy [frame] into [out] as the frame block for shadow cascade
/// [cascade]'s pass: the same data seen from that cascade's light, with
/// shadows themselves switched off.
void packSceneLightFrame(Float32List frame, Float32List out, [int cascade = 0]) {
  out.setAll(0, frame);
  for (int i = 0; i < 16; i++) {
    out[i] = frame[kFrameCascadeMatrices + cascade * 16 + i];
  }
  out[kFrameShadowMap] = 0; // do not sample the map while drawing it
}

/// How many cascades the frame block [frame] carries.
int sceneCascadeCount(Float32List frame) => frame[kFrameShadowMap + 2].round().clamp(1, kMaxShadowCascades);

/// How far (in radians, roughly) the shadow passes fan out round the light.
double sceneShadowSpread(CanvasRenderDevice settings) =>
    (settings.shadowBlur * 0.011).clamp(0.0, 0.2);

/// Shadow passes per frame: one for a hard edge, eight for a soft one (one
/// stencil bit each).
int sceneShadowPasses(CanvasRenderDevice settings) => settings.shadowMaps
    ? 0 // the shadow map replaces the planar shadow
    : (sceneShadowSpread(settings) > 0 ? 8 : 1);

/// Fill one draw block at float offset [o] of [data]: model matrix, normal
/// matrix, tint, surface and flags. [shadowPass] is null for a normal draw,
/// or which of the shadow passes this copy is flattened for.
void writeSceneDraw(Float32List data, int o, DrawCommand cmd, Surface s,
    {int? shadowPass}) {
  final shadow = shadowPass != null;
    final m = cmd.model.storage;
    for (int i = 0; i < 16; i++) {
      data[o + i] = m[i];
    }
    // Normal matrix rows: the cofactors of the model's upper 3x3.
    final a00 = m[0], a01 = m[4], a02 = m[8];
    final a10 = m[1], a11 = m[5], a12 = m[9];
    final a20 = m[2], a21 = m[6], a22 = m[10];
    final det = a00 * (a11 * a22 - a12 * a21) -
        a01 * (a10 * a22 - a12 * a20) +
        a02 * (a10 * a21 - a11 * a20);
    final sgn = det < 0 ? -1.0 : 1.0;
    data[o + 16] = sgn * (a11 * a22 - a12 * a21);
    data[o + 17] = sgn * (a12 * a20 - a10 * a22);
    data[o + 18] = sgn * (a10 * a21 - a11 * a20);
    data[o + 19] = s.toonBands.toDouble();
    data[o + 20] = sgn * (a02 * a21 - a01 * a22);
    data[o + 21] = sgn * (a00 * a22 - a02 * a20);
    data[o + 22] = sgn * (a01 * a20 - a00 * a21);
    data[o + 24] = sgn * (a01 * a12 - a02 * a11);
    data[o + 25] = sgn * (a02 * a10 - a00 * a12);
    data[o + 26] = sgn * (a00 * a11 - a01 * a10);
    final t = cmd.tint;
    data[o + 28] = t.x;
    data[o + 29] = t.y;
    data[o + 30] = t.z;
    data[o + 31] = t.w;
    data[o + 32] = s.specular;
    data[o + 33] = s.shininess;
    data[o + 34] = s.emissive.clamp(0.0, 1.0);
    data[o + 35] = s.reflectivity;
    data[o + 36] = s.unlit ? 1 : 0;
    data[o + 37] = shadow ? shadowPass + 1.0 : 0;
    // Pull higher layers (and shadows) a hair toward the camera so coplanar
    // decals, ground markings and shadows do not flicker against the ground.
    data[o + 38] = shadow ? 6e-5 : (s.layer * 2e-5 - s.depthBias * 1e-4).clamp(-2e-3, 2e-3);
    data[o + 39] = det < 0 ? 1 : 0;
  // Which maps to use: normal-map strength (0 = none), roughness, emissive,
  // occlusion strength.
  data[o + 40] = s.normalMap == null ? 0 : s.normalScale;
  data[o + 41] = s.roughnessMap == null ? 0 : 1;
  data[o + 42] = s.emissiveMap == null ? 0 : s.emissiveMapStrength;
  data[o + 43] = s.occlusionMap == null ? 0 : s.occlusionStrength.clamp(0.0, 1.0);
  // Texture transform rows: u' = a u + b v + c, v' = d u + e v + f.
  final uv = s.uvMatrix;
  data[o + 44] = uv[0];
  data[o + 45] = uv[1];
  data[o + 46] = uv[2];
  // Bent by the skin matrices in the vertex shader.
  data[o + 47] = cmd.skin != null ? 1 : 0;
  data[o + 48] = uv[3];
  data[o + 49] = uv[4];
  data[o + 50] = uv[5];
  data[o + 51] = s.shadowCatcher ? 1 : 0;
  // Morph weights of the (up to four) targets the vertex shader blends.
  final morph = cmd.morph;
  for (int k = 0; k < 4; k++) {
    data[o + 52 + k] = morph == null ? 0 : morph.gpuWeights[k];
  }
  // Each other map's texture transform (the surface's when it has none).
  var at = o + 56;
  for (final own in <UvTransform?>[s.normalUv, s.roughnessUv, s.emissiveUv, s.occlusionUv]) {
    final x = own?.matrix ?? uv;
    data[at] = x[0];
    data[at + 1] = x[1];
    data[at + 2] = x[2];
    data[at + 3] = 0;
    data[at + 4] = x[3];
    data[at + 5] = x[4];
    data[at + 6] = x[5];
    data[at + 7] = 0;
    at += 8;
  }
  }


/// Floats per vertex in the scene devices' vertex buffer: position 3,
/// normal 3, color 4, uv 2.
const int kSceneVertexFloats = 12;

/// A mesh flattened for upload.
class SceneVertices {
  SceneVertices(this.data, this.count, this.seeThrough, this.center, [this.radius = 0]);

  final Float32List data;

  /// Vertices (three per triangle; indices are expanded).
  final int count;

  /// Any vertex alpha below 1.
  final bool seeThrough;

  /// Middle of the mesh's bounds, for ordering see-through draws.
  final Vector3 center;

  /// Radius of a sphere round [center] holding every vertex (for culling).
  final double radius;
}

SceneVertices packSceneVertices(Mesh mesh) {
  final pos = mesh.positionData, nrm = mesh.normalDataOrComputed, col = mesh.colorData;
  final idx = mesh.indexData;
  final uvs = mesh.uvData;
  final count = idx == null
      ? mesh.vertexCount - mesh.vertexCount % 3
      : idx.length - idx.length % 3;
  final data = Float32List(count * kSceneVertexFloats);
  var seeThrough = false;
  var lx = double.infinity, ly = double.infinity, lz = double.infinity;
  var hx = -double.infinity, hy = -double.infinity, hz = -double.infinity;
  for (int i = 0; i < count; i++) {
    final v = idx == null ? i : idx[i];
    final o = i * kSceneVertexFloats;
    final x = pos[v * 3], y = pos[v * 3 + 1], z = pos[v * 3 + 2];
    data[o] = x;
    data[o + 1] = y;
    data[o + 2] = z;
    data[o + 3] = nrm[v * 3];
    data[o + 4] = nrm[v * 3 + 1];
    data[o + 5] = nrm[v * 3 + 2];
    data[o + 6] = col[v * 4];
    data[o + 7] = col[v * 4 + 1];
    data[o + 8] = col[v * 4 + 2];
    final a = col[v * 4 + 3];
    data[o + 9] = a;
    if (uvs != null && v * 2 + 1 < uvs.length) {
      data[o + 10] = uvs[v * 2];
      data[o + 11] = uvs[v * 2 + 1];
    }
    if (a < 0.999) seeThrough = true;
    if (x < lx) lx = x;
    if (y < ly) ly = y;
    if (z < lz) lz = z;
    if (x > hx) hx = x;
    if (y > hy) hy = y;
    if (z > hz) hz = z;
  }
  final center = count == 0 ? Vector3.zero() : Vector3((lx + hx) / 2, (ly + hy) / 2, (lz + hz) / 2);
  final radius = count == 0
      ? 0.0
      : math.sqrt((hx - lx) * (hx - lx) + (hy - ly) * (hy - ly) + (hz - lz) * (hz - lz)) / 2;
  return SceneVertices(data, count, seeThrough, center, radius);
}

/// Floats per vertex in the skin buffer: four joint indices, four weights.
const int kSceneSkinFloats = 8;

/// Bytes of one draw's skin uniform block: [kMaxGpuJoints] matrices.
const int kSceneSkinBytes = kMaxGpuJoints * 64;

/// [skin]'s joints and weights in the vertex order of
/// [packSceneVertices]([mesh]) (indices expanded into triangles).
Float32List packSceneSkin(Mesh mesh, SkinnedMesh skin) {
  final idx = mesh.indexData;
  final count = idx == null ? mesh.vertexCount - mesh.vertexCount % 3 : idx.length - idx.length % 3;
  final out = Float32List(count * kSceneSkinFloats);
  final j = skin.joints, w = skin.weights;
  for (int i = 0; i < count; i++) {
    final v = idx == null ? i : idx[i];
    final o = i * kSceneSkinFloats;
    for (int k = 0; k < 4; k++) {
      out[o + k] = j[v * 4 + k].toDouble();
      out[o + 4 + k] = w[v * 4 + k];
    }
  }
  return out;
}

/// A bounding sphere in world space.
typedef SceneSphere = ({Vector3 center, double radius});

class _BatchBounds {
  _BatchBounds(this.version, this.center, this.radius, this.copies);
  final int version;
  final Vector3 center;
  final double radius;

  /// Each copy's bounding sphere in the batch's space: x, y, z, radius.
  final Float32List copies;
}

/// The copies of an instanced draw that are on screen, packed for upload.
class SceneVisibleCopies {
  Float32List data = Float32List(0);
  int count = 0;

  /// Bumped whenever [data] changes (re-upload).
  int version = 0;
  int _batchVersion = -1, _hash = 0;
}

final Expando<SceneVisibleCopies> _visibleCopies = Expando<SceneVisibleCopies>('visibleCopies');

/// The copies of [cmd]'s instanced batch whose bounds meet [view] (a mesh
/// with local bounds [center] / [radius]), or null when every copy does
/// (draw the batch as it is). Re-packed only when the set changes.
SceneVisibleCopies? sceneVisibleCopies(DrawCommand cmd, Vector3 center, double radius, Frustum view) {
  final batch = cmd.instances;
  if (batch == null || batch.count == 0) return null;
  sceneDrawSphere(cmd, center, radius); // fills the batch's per-copy bounds
  final copies = _batchBounds[batch]!.copies;
  final m = cmd.model.storage;
  final scale = cmd.model.getMaxScaleOnAxis();
  final keep = <int>[];
  var hash = 17;
  for (int i = 0; i < batch.count; i++) {
    final x = copies[i * 4], y = copies[i * 4 + 1], z = copies[i * 4 + 2];
    final c = Vector3(m[0] * x + m[4] * y + m[8] * z + m[12], m[1] * x + m[5] * y + m[9] * z + m[13],
        m[2] * x + m[6] * y + m[10] * z + m[14]);
    if (view.intersectsSphere(c, copies[i * 4 + 3] * scale)) {
      keep.add(i);
      hash = (hash * 31 + i) & 0x3fffffff;
    }
  }
  if (keep.length == batch.count) return null;
  final v = _visibleCopies[batch] ??= SceneVisibleCopies();
  if (v._batchVersion == batch.version && v._hash == hash && v.count == keep.length) return v;
  if (v.data.length < keep.length * kInstanceFloats) {
    v.data = Float32List(math.max(keep.length, 16) * kInstanceFloats);
  }
  for (int k = 0; k < keep.length; k++) {
    v.data.setRange(k * kInstanceFloats, (k + 1) * kInstanceFloats, batch.data, keep[k] * kInstanceFloats);
  }
  v
    ..count = keep.length
    .._batchVersion = batch.version
    .._hash = hash
    ..version += 1;
  return v;
}

final Expando<_BatchBounds> _batchBounds = Expando<_BatchBounds>('instanceBounds');

/// The world-space sphere [cmd] draws within, given its mesh's local
/// bounds ([center], [radius]). An instanced batch is bounded as a whole
/// (every copy), cached until the batch changes.
SceneSphere sceneDrawSphere(DrawCommand cmd, Vector3 center, double radius) {
  var c = center, r = radius;
  // A posed skin can reach past its rest shape: give it room.
  if (cmd.skin != null) r *= 2;
  final batch = cmd.instances;
  if (batch != null && batch.count > 0) {
    var b = _batchBounds[batch];
    if (b == null || b.version != batch.version) {
      final d = batch.data;
      final spheres = <(Vector3, double)>[];
      final copies = Float32List(batch.count * 4);
      var lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
      for (int i = 0; i < batch.count; i++) {
        final o = i * kInstanceFloats;
        final m = Matrix4.fromFloat32List(Float32List.sublistView(d, o, o + 16));
        final ci = m.transformed3(center.clone());
        final ri = radius * m.getMaxScaleOnAxis();
        spheres.add((ci, ri));
        copies
          ..[i * 4] = ci.x
          ..[i * 4 + 1] = ci.y
          ..[i * 4 + 2] = ci.z
          ..[i * 4 + 3] = ri;
        Vector3.min(lo, ci - Vector3.all(ri), lo);
        Vector3.max(hi, ci + Vector3.all(ri), hi);
      }
      final mid = (lo + hi) * 0.5;
      var rr = 0.0;
      for (final (ci, ri) in spheres) {
        rr = math.max(rr, ci.distanceTo(mid) + ri);
      }
      b = _batchBounds[batch] = _BatchBounds(batch.version, mid, rr, copies);
    }
    c = b.center;
    r = b.radius;
  }
  return (center: cmd.model.transformed3(c.clone()), radius: r * cmd.model.getMaxScaleOnAxis());
}

/// Whether [sphere] can show in shadow cascade [cascade] of [frame]: it
/// overlaps the cascade's box across the light (casters before or behind
/// the box along the light still count, since they cast into it).
bool sceneSphereInCascade(Float32List frame, int cascade, SceneSphere sphere) {
  final m = kFrameCascadeMatrices + cascade * 16;
  final p = sphere.center;
  // Orthographic: clip x, y are linear in position.
  final x = frame[m] * p.x + frame[m + 4] * p.y + frame[m + 8] * p.z + frame[m + 12];
  final y = frame[m + 1] * p.x + frame[m + 5] * p.y + frame[m + 9] * p.z + frame[m + 13];
  // Clip units per world unit across the light.
  final sx = math.sqrt(frame[m] * frame[m] + frame[m + 4] * frame[m + 4] + frame[m + 8] * frame[m + 8]);
  final sy = math.sqrt(frame[m + 1] * frame[m + 1] + frame[m + 5] * frame[m + 5] + frame[m + 9] * frame[m + 9]);
  return x.abs() <= 1 + sphere.radius * sx && y.abs() <= 1 + sphere.radius * sy;
}

/// One level of a texture's mip chain.
class MipLevel {
  MipLevel(this.width, this.height, this.pixels);
  final int width, height;
  final Uint8List pixels;
}

/// [texture] and every smaller level down to 1x1, each a 2x2 box filter of
/// the one before, so a texture seen small does not shimmer.
List<MipLevel> buildMipChain(ImageTexture texture) {
  final levels = <MipLevel>[MipLevel(texture.width, texture.height, texture.pixels)];
  while (levels.last.width > 1 || levels.last.height > 1) {
    final src = levels.last;
    final w = math.max(1, src.width ~/ 2), h = math.max(1, src.height ~/ 2);
    final out = Uint8List(w * h * 4);
    for (int y = 0; y < h; y++) {
      final y0 = math.min(src.height - 1, y * 2), y1 = math.min(src.height - 1, y * 2 + 1);
      for (int x = 0; x < w; x++) {
        final x0 = math.min(src.width - 1, x * 2), x1 = math.min(src.width - 1, x * 2 + 1);
        for (int c = 0; c < 4; c++) {
          out[(y * w + x) * 4 + c] = (src.pixels[(y0 * src.width + x0) * 4 + c] +
                  src.pixels[(y0 * src.width + x1) * 4 + c] +
                  src.pixels[(y1 * src.width + x0) * 4 + c] +
                  src.pixels[(y1 * src.width + x1) * 4 + c] +
                  2) >>
              2;
        }
      }
    }
    levels.add(MipLevel(w, h, out));
  }
  return levels;
}


/// 32-bit words per vertex of the morph buffer: [kMaxGpuMorphTargets]
/// targets' position and normal offsets as half floats (6 each), two to a
/// word.
const int kSceneMorphWords = 12;

/// [value] as IEEE half-float bits (round to nearest, clamped to the
/// largest finite half).
int halfBits(double value) {
  final f = ByteData(4)..setFloat32(0, value);
  final x = f.getUint32(0);
  final sign = (x >> 16) & 0x8000;
  final exp = (x >> 23) & 0xff;
  var mant = x & 0x7fffff;
  if (exp == 0xff) return sign | 0x7c00 | (mant != 0 ? 0x200 : 0); // inf / NaN
  var e = exp - 127 + 15;
  if (e >= 0x1f) return sign | 0x7bff; // too big: the largest finite half
  if (e <= 0) {
    // Subnormal (or zero).
    if (e < -10) return sign;
    mant |= 0x800000;
    final shift = 14 - e;
    var h = mant >> shift;
    if ((mant >> (shift - 1)) & 1 == 1) h++;
    return sign | h;
  }
  var h = (e << 10) | (mant >> 13);
  if ((mant >> 12) & 1 == 1) h++; // round (a carry correctly bumps the exponent)
  if ((h & 0x7fff) >= 0x7c00) return sign | 0x7bff;
  return sign | h;
}

/// The offsets of [morph]'s [MorphMesh.gpuTargets] in the vertex order of
/// [packSceneVertices]([morph.base]): per vertex, target k's position
/// offset then normal offset in halves 6k..6k+5 (half 2i in the low bits of
/// word i). Unused targets are zero.
Uint32List packSceneMorph(MorphMesh morph) {
  final mesh = morph.base;
  final idx = mesh.indexData;
  final count = idx == null ? mesh.vertexCount - mesh.vertexCount % 3 : idx.length - idx.length % 3;
  final out = Uint32List(count * kSceneMorphWords);
  final n = mesh.vertexCount;
  final halves = List<int>.filled(kMaxGpuMorphTargets * 6, 0);
  for (int i = 0; i < count; i++) {
    final v = idx == null ? i : idx[i];
    halves.fillRange(0, halves.length, 0);
    for (int k = 0; k < morph.gpuTargets.length && k < kMaxGpuMorphTargets; k++) {
      final t = morph.targets[morph.gpuTargets[k]];
      final dp = t.positions, dn = t.normals;
      for (int c = 0; c < 3; c++) {
        if (dp != null && dp.length >= n * 3) halves[k * 6 + c] = halfBits(dp[v * 3 + c]);
        if (dn != null && dn.length >= n * 3) halves[k * 6 + 3 + c] = halfBits(dn[v * 3 + c]);
      }
    }
    final o = i * kSceneMorphWords;
    for (int w = 0; w < kSceneMorphWords; w++) {
      out[o + w] = halves[w * 2] | (halves[w * 2 + 1] << 16);
    }
  }
  return out;
}
