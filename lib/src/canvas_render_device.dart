/// Canvas render device — the engine's 3D pipeline on a Flutter [Canvas].
///
/// A [DrawTarget] that needs no shader bundle and no GPU context, so the
/// same scene draws on web (any renderer), desktop, mobile and in
/// `flutter test`. It takes the draw list [RenderSystem] resolves and, per
/// frame:
///
///  1. transforms every vertex (model -> world -> clip -> screen),
///  2. lights it (hemisphere ambient, Lambert diffuse, Blinn-Phong specular,
///     a cheap environment reflection, fog) from the same [Light] list the
///     GPU backends use,
///  3. drops back faces and off-screen triangles,
///  4. orders what is left back to front with a radix sort (no depth buffer
///     on a Canvas), honoring [Surface.layer],
///  5. submits it all as one [ui.Vertices] batch per layer group.
///
/// Optional planar shadows are projected onto [shadowPlaneY] and drawn as a
/// single blurred layer.
///
/// All per-frame work runs on reused typed buffers: once the buffers have
/// grown to the scene's size a frame allocates nothing but the final
/// [ui.Vertices] objects.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:vector_math/vector_math.dart' show Matrix4, Vector3, Vector4;

import 'image_texture.dart';
import 'instancing.dart';
import 'lighting.dart';
import 'post_effects.dart';
import 'mesh.dart';
import 'render_system.dart' show DrawCommand, DrawTarget;
import 'surface.dart';

/// A [Mesh]'s flat arrays, as the canvas pipeline reads them (shared with
/// the mesh, not copied).
class _FlatMesh {
  _FlatMesh(Mesh mesh)
      : count = mesh.vertexCount,
        pos = mesh.positionData,
        nrm = mesh.normalDataOrComputed,
        col = mesh.colorData,
        uv = mesh.uvData,
        tris = _whole(mesh.indexData);

  static Int32List? _whole(Int32List? idx) =>
      idx == null || idx.length % 3 == 0 ? idx : Int32List.sublistView(idx, 0, idx.length - idx.length % 3);

  final int count;
  final Float32List pos, nrm, col;

  /// u, v per vertex, or null when the mesh has no UVs.
  final Float32List? uv;

  /// Index triples, or null for consecutive triples.
  final Int32List? tris;

  int get triangleCount => tris == null ? count ~/ 3 : tris!.length ~/ 3;
}

/// Draws [DrawCommand]s onto a [ui.Canvas].
class CanvasRenderDevice implements DrawTarget {
  CanvasRenderDevice();

  /// The camera's view-projection matrix (set each frame).
  Matrix4 viewProjection = Matrix4.identity();

  /// Lights used by commands that carry no [DrawCommand.lighting].
  List<Light> lights = <Light>[];

  /// Camera position used by commands that carry no lighting blob.
  Vector3 cameraPosition = Vector3.zero();

  /// Ambient strength used by commands that carry no lighting blob.
  double ambient = 0.3;

  /// Ambient tint from above and from below (hemisphere light).
  Vector3 skyColor = Vector3(1, 1, 1);
  Vector3 groundColor = Vector3(0.45, 0.45, 0.5);

  /// What reflective surfaces ([Surface.reflectivity]) mirror: the color
  /// straight up, at the horizon and straight down.
  Vector3 envSky = Vector3(0.75, 0.82, 0.95);
  Vector3 envHorizon = Vector3(1, 1, 1);
  Vector3 envGround = Vector3(0.12, 0.12, 0.14);

  /// Distance fog: geometry fades to [fogColor] between [fogStart] and
  /// [fogEnd] (view depth). Null = no fog.
  Vector3? fogColor;
  double fogStart = 10;
  double fogEnd = 60;

  /// Post-processing for the finished frame (bloom, tone mapping, grading,
  /// ambient occlusion...), or null for none. See [PostEffects]: this
  /// canvas device applies only its exposure, grading and vignette.
  PostEffects? postEffects;

  /// The camera's projection, for the GPU devices' screen-space effects:
  /// x and y scale (P00, P11), near and far. `Scene3D` keeps it current.
  Vector4 projectionInfo = Vector4(1, 1, 0.1, 100);

  /// Height of the ground plane that receives shadows, or null for none.
  double? shadowPlaneY;

  /// Direction the shadow-casting light travels (pointing down).
  Vector3 shadowDirection = Vector3(-0.4, -1, -0.3);
  double shadowOpacity = 0.35;

  /// Blur radius of the shadow in logical pixels.
  double shadowBlur = 5;

  /// GPU scene devices only: cast shadows with a shadow map instead of the
  /// flat [shadowPlaneY] projection, so objects shadow themselves, each
  /// other and uneven ground. (This canvas device ignores it and keeps the
  /// planar shadow when [shadowPlaneY] is set.)
  bool shadowMaps = false;

  /// Middle of the area the shadow map covers (usually what the camera
  /// looks at) and half its width in world units. Smaller is sharper.
  Vector3 shadowCenter = Vector3.zero();
  double shadowExtent = 12;

  /// Shadow map resolution in pixels (square), per cascade.
  int shadowMapSize = 2048;

  /// Cascaded shadow maps (1 to 4). With 1, the map covers the fixed box of
  /// [shadowCenter] / [shadowExtent]. With more, the camera's view out to
  /// [shadowDistance] is split into that many slices, nearer slices
  /// smaller and so sharper, each covered by its own map that follows the
  /// camera: crisp shadows close up and shadows far away in a big scene.
  int shadowCascades = 1;

  /// How far from the camera cascaded shadows reach (world units).
  double shadowDistance = 80;

  /// How the cascade slices are spaced: 0 = equal depths, 1 = each slice
  /// a constant factor deeper than the last (more detail close up).
  double shadowCascadeSplit = 0.7;

  /// Draw back-to-front outlines instead of filled triangles (debug).
  bool wireframe = false;

  final List<DrawCommand> _commands = <DrawCommand>[];
  final Expando<_FlatMesh> _flat = Expando<_FlatMesh>('flatMesh');

  // Per-command vertex scratch.
  Float32List _sx = Float32List(1024), _sy = Float32List(1024);
  Float32List _sd = Float32List(1024); // view depth
  Float32List _sz = Float32List(1024); // depth-buffer depth, 0 (near) .. 1
  Float32List _wp = Float32List(1024 * 3); // world position
  Int32List _vc = Int32List(1024); // shaded ARGB
  Uint8List _ok = Uint8List(1024); // in front of the near plane
  Uint8List _need = Uint8List(1024); // used by a triangle that will draw

  // Per-frame triangle buffers.
  Float32List _tp = Float32List(6 * 2048); // screen xy * 3
  Int32List _tc = Int32List(3 * 2048);
  Float32List _td = Float32List(2048); // depth
  Float32List _tz = Float32List(3 * 2048); // depth-buffer depth per corner
  Float32List _tw = Float32List(3 * 2048); // 1 / w per corner
  Int32List _tl = Int32List(2048); // layer
  Uint32List _key = Uint32List(2048);
  Uint32List _ia = Uint32List(2048), _ib = Uint32List(2048);
  final Int32List _bucket = Int32List(256);
  final Float32List _texel = Float32List(4);

  /// Sample [map] for vertex [i]: at its own transform [xf] of the raw
  /// UVs, or at ([tu], [tv]) (the surface's transform) when it has none.
  void _sampleAt(ImageTexture map, List<double>? xf, Float32List uv, int i, double tu, double tv) {
    if (xf == null) {
      map.sample(tu, tv, _texel);
      return;
    }
    final u = uv[i * 2], v = uv[i * 2 + 1];
    map.sample(xf[0] * u + xf[1] * v + xf[2], xf[3] * u + xf[4] * v + xf[5], _texel);
  }
  Int32List? _bspOrder;

  Vector3 _camPos(DrawCommand cmd) => cmd.lighting?.cameraPosition ?? cameraPosition;
  Float32List _outP = Float32List(6 * 2048);
  Int32List _outC = Int32List(3 * 2048);
  Float32List _shadow = Float32List(6 * 1024);
  int _n = 0, _ns = 0;

  // Prepared lights: 14 doubles each.
  Float64List _lt = Float64List(14 * 8);
  int _lightCount = 0;
  LightingUniforms? _preparedFor;
  double _amb = 0.3, _specScale = 1;
  double _camX = 0, _camY = 0, _camZ = 0;

  int _lastDrawCount = 0;

  /// Triangles submitted by the last [paint].
  int trianglesDrawn = 0;

  /// Triangles dropped (back-facing, behind the camera or off screen).
  int trianglesCulled = 0;

  @override
  int get lastDrawCount => _lastDrawCount;

  @override
  void drawCommands(List<DrawCommand> commands) {
    _lastDrawCount = commands.length;
    _commands.clear();
    for (final cmd in commands) {
      final batch = cmd.instances;
      if (batch == null) {
        _commands.add(cmd);
        continue;
      }
      // No instancing on a canvas: one draw per copy.
      final d = batch.data;
      for (int i = 0; i < batch.count; i++) {
        final o = i * kInstanceFloats;
        final copy = Matrix4.zero();
        for (int k = 0; k < 16; k++) {
          copy.storage[k] = d[o + k];
        }
        _commands.add(DrawCommand(
          mesh: cmd.mesh,
          model: cmd.model.multiplied(copy),
          tint: Vector4(cmd.tint.x * d[o + 16], cmd.tint.y * d[o + 17], cmd.tint.z * d[o + 18], cmd.tint.w * d[o + 19]),
          vertexCount: cmd.vertexCount,
          lighting: cmd.lighting,
          surface: cmd.surface,
        ));
      }
    }
  }

  /// Forget the queued draw list (an empty scene draws nothing).
  void clear() {
    _commands.clear();
    _lastDrawCount = 0;
  }

  /// Project a world point to [viewport] pixels, or null when it is behind
  /// the camera. Use it to pin Flutter widgets to 3D points.
  ui.Offset? project(Vector3 world, ui.Rect viewport) {
    final m = viewProjection.storage;
    final x = m[0] * world.x + m[4] * world.y + m[8] * world.z + m[12];
    final y = m[1] * world.x + m[5] * world.y + m[9] * world.z + m[13];
    final w = m[3] * world.x + m[7] * world.y + m[11] * world.z + m[15];
    if (w <= 1e-6) return null;
    return ui.Offset(
      viewport.left + (x / w * 0.5 + 0.5) * viewport.width,
      viewport.top + (0.5 - y / w * 0.5) * viewport.height,
    );
  }

  void _growVerts(int n) {
    if (_sx.length >= n) return;
    final cap = math.max(n, _sx.length * 2);
    _sx = Float32List(cap);
    _sy = Float32List(cap);
    _sd = Float32List(cap);
    _sz = Float32List(cap);
    _wp = Float32List(cap * 3);
    _vc = Int32List(cap);
    _ok = Uint8List(cap);
    _need = Uint8List(cap);
  }

  void _growTris(int n) {
    if (_td.length >= n) return;
    final cap = math.max(n, _td.length * 2);
    _tp = Float32List(cap * 6)..setRange(0, _n * 6, _tp);
    _tc = Int32List(cap * 3)..setRange(0, _n * 3, _tc);
    _td = Float32List(cap)..setRange(0, _n, _td);
    _tz = Float32List(cap * 3)..setRange(0, _n * 3, _tz);
    _tw = Float32List(cap * 3)..setRange(0, _n * 3, _tw);
    _tl = Int32List(cap)..setRange(0, _n, _tl);
    _key = Uint32List(cap);
    _ia = Uint32List(cap);
    _ib = Uint32List(cap);
    _outP = Float32List(cap * 6);
    _outC = Int32List(cap * 3);
  }

  void _growShadow(int n) {
    if (_shadow.length >= n * 6) return;
    final cap = math.max(n, (_shadow.length ~/ 6) * 2);
    _shadow = Float32List(cap * 6)..setRange(0, _ns * 6, _shadow);
  }

  void _prepareLights(LightingUniforms? u) {
    if (u != null && identical(u, _preparedFor)) return;
    _preparedFor = u;
    final List<Light> list = u?.lights ?? lights;
    final cam = u?.cameraPosition ?? cameraPosition;
    _camX = cam.x;
    _camY = cam.y;
    _camZ = cam.z;
    _amb = u?.ambient ?? ambient;
    _specScale = 1;
    if (_lt.length < list.length * 14) _lt = Float64List(list.length * 14);
    _lightCount = list.length;
    for (int i = 0; i < list.length; i++) {
      final l = list[i];
      final o = i * 14;
      final kind = l.isDirectional ? 0.0 : (l.isSpot ? 2.0 : 1.0);
      _lt[o] = kind;
      if (l.isDirectional) {
        // `direction` points from the surface toward the light (the same
        // convention the CPU `shade()` uses).
        final d = l.direction;
        final len = math.max(d.length, 1e-12);
        _lt[o + 1] = d.x / len;
        _lt[o + 2] = d.y / len;
        _lt[o + 3] = d.z / len;
      } else {
        _lt[o + 1] = l.position.x;
        _lt[o + 2] = l.position.y;
        _lt[o + 3] = l.position.z;
      }
      _lt[o + 4] = l.color.x * l.intensity;
      _lt[o + 5] = l.color.y * l.intensity;
      _lt[o + 6] = l.color.z * l.intensity;
      _lt[o + 7] = l.radius;
      _lt[o + 8] = math.cos(l.innerAngle);
      _lt[o + 9] = math.cos(l.outerAngle);
      _lt[o + 10] = l.direction.x;
      _lt[o + 11] = l.direction.y;
      _lt[o + 12] = l.direction.z;
    }
  }

  /// Draw the queued commands into [viewport].
  void paint(ui.Canvas canvas, ui.Rect viewport) {
    _gather(viewport);
    _draw(canvas, viewport);
  }

  /// Transform, cull and light the queued commands into the frame's
  /// triangle list (screen positions, colours, depths and layers).
  void _gather(ui.Rect viewport) {
    _n = 0;
    _ns = 0;
    trianglesCulled = 0;
    _preparedFor = null;
    final vp = viewProjection.storage;
    // An orthographic projection keeps w = 1, so sort by clip z instead.
    final ortho = vp[3] == 0 && vp[7] == 0 && vp[11] == 0;
    final shadowY = shadowPlaneY;
    double slx = 0, sly = -1, slz = 0;
    if (shadowY != null) {
      final d = shadowDirection.normalized();
      slx = d.x;
      sly = d.y < -1e-3 ? d.y : -1e-3;
      slz = d.z;
    }
    final vw = viewport.width, vh = viewport.height;
    final vl = viewport.left, vt = viewport.top;
    final fog = fogColor;

    for (final cmd in _commands) {
      // A skin meant for a GPU's vertex shader: bend it here instead.
      if (cmd.surface?.shadowCatcher ?? false) continue;
      final mesh = cmd.cpuMesh;
      final flat = _flat[mesh] ??= _FlatMesh(mesh);
      final nv = flat.count;
      if (nv == 0) continue;
      _growVerts(nv);
      _prepareLights(cmd.lighting);
      final s = cmd.surface ?? Surface.standard;
      final m = cmd.model.storage;

      // Normal matrix = inverse transpose of the model's upper 3x3 (the
      // cofactor matrix; the scale it carries is normalized away below).
      final a00 = m[0], a01 = m[4], a02 = m[8];
      final a10 = m[1], a11 = m[5], a12 = m[9];
      final a20 = m[2], a21 = m[6], a22 = m[10];
      var n00 = a11 * a22 - a12 * a21;
      var n01 = a12 * a20 - a10 * a22;
      var n02 = a10 * a21 - a11 * a20;
      var n10 = a02 * a21 - a01 * a22;
      var n11 = a00 * a22 - a02 * a20;
      var n12 = a01 * a20 - a00 * a21;
      var n20 = a01 * a12 - a02 * a11;
      var n21 = a02 * a10 - a00 * a12;
      var n22 = a00 * a11 - a01 * a10;
      final det = a00 * n00 + a01 * n01 + a02 * n02;
      final mirrored = det < 0;
      if (mirrored) {
        n00 = -n00; n01 = -n01; n02 = -n02;
        n10 = -n10; n11 = -n11; n12 = -n12;
        n20 = -n20; n21 = -n21; n22 = -n22;
      }

      final tint = cmd.tint;
      final tr = tint.x, tg = tint.y, tb = tint.z, ta = tint.w;
      final emissive = s.emissive.clamp(0.0, 1.0);
      final spec = s.specular * _specScale;
      final shin = s.shininess;
      final refl = s.reflectivity;
      final unlit = s.unlit;
      // Cartoon shading: even sky light and the lamps' light in flat steps
      // (here per vertex, so the steps' edges follow the mesh).
      final bands = s.toonBands;
      final pos = flat.pos, nrm = flat.nrm, col = flat.col;
      final texture = s.texture;
      final glow = s.emissiveMap;
      final glowK = s.emissiveMapStrength;
      final occlusion = s.occlusionMap;
      final occlusionK = s.occlusionStrength.clamp(0.0, 1.0);
      final xf = s.hasUvTransform ? s.uvMatrix : null;
      // Maps with their own transform read at their own coordinates.
      final aoXf = s.occlusionUv?.matrix, glowXf = s.emissiveUv?.matrix;
      final uv = flat.uv;
      final skr = skyColor.x, skg = skyColor.y, skb = skyColor.z;
      final grr = groundColor.x, grg = groundColor.y, grb = groundColor.z;

      for (int i = 0; i < nv; i++) {
        final px = pos[i * 3], py = pos[i * 3 + 1], pz = pos[i * 3 + 2];
        final wx = a00 * px + a01 * py + a02 * pz + m[12];
        final wy = a10 * px + a11 * py + a12 * pz + m[13];
        final wz = a20 * px + a21 * py + a22 * pz + m[14];
        _wp[i * 3] = wx;
        _wp[i * 3 + 1] = wy;
        _wp[i * 3 + 2] = wz;
        final cx = vp[0] * wx + vp[4] * wy + vp[8] * wz + vp[12];
        final cy = vp[1] * wx + vp[5] * wy + vp[9] * wz + vp[13];
        final cz = vp[2] * wx + vp[6] * wy + vp[10] * wz + vp[14];
        final cw = vp[3] * wx + vp[7] * wy + vp[11] * wz + vp[15];
        if (cw <= 1e-4) {
          _ok[i] = 0;
          continue;
        }
        _ok[i] = 1;
        _sx[i] = vl + (cx / cw * 0.5 + 0.5) * vw;
        _sy[i] = vt + (0.5 - cy / cw * 0.5) * vh;
        final depth = ortho ? cz : cw;
        _sd[i] = depth;
        // The depth a depth buffer keeps: the GPU devices' 0..1 range.
        _sz[i] = ortho ? (cz + 1) * 0.5 : (cz / cw + 1) * 0.5;

        _need[i] = 0;
      }

      // Triangles.
      final tris = flat.tris;
      final nt = flat.triangleCount;
      // A depth-tree model: its triangles go out in the tree's back-to-front
      // order, all at the depth of the model's middle, so the (stable) sort
      // keeps them in that order and only places the model as a whole.
      final bsp = cmd.bsp;
      Int32List? order;
      var treeDepth = 0.0;
      if (bsp != null) {
        final inv = Matrix4.zero()..copyInverse(cmd.model);
        final eye = inv.transformed3(_camPos(cmd));
        order = _bspOrder = bsp.orderFrom(eye.x, eye.y, eye.z, _bspOrder);
        final c = cmd.model.getTranslation();
        treeDepth = ortho
            ? vp[2] * c.x + vp[6] * c.y + vp[10] * c.z + vp[14]
            : vp[3] * c.x + vp[7] * c.y + vp[11] * c.z + vp[15];
      }
      _growTris(_n + nt);
      final cull = !s.doubleSided;
      final layer = s.layer;
      final bias = s.depthBias;
      // The GPU devices' pull toward the camera for higher layers and
      // biased surfaces, in 0..1 depth units.
      final pull = (layer * 2e-5 - bias * 1e-4).clamp(-2e-3, 2e-3);
      final casts = shadowY != null && s.castsShadow;
      final firstTri = _n;
      if (casts) _growShadow(_ns + nt);
      for (int q = 0; q < nt; q++) {
        final t = order == null ? q : order[q];
        final i0 = tris == null ? t * 3 : tris[t * 3];
        final i1 = tris == null ? t * 3 + 1 : tris[t * 3 + 1];
        final i2 = tris == null ? t * 3 + 2 : tris[t * 3 + 2];
        if (casts) {
          // Keep the half of the mesh that faces the light: a closed mesh
          // casts the same outline with half the triangles.
          final ax = _wp[i0 * 3], ay = _wp[i0 * 3 + 1], az = _wp[i0 * 3 + 2];
          final bx = _wp[i1 * 3], by = _wp[i1 * 3 + 1], bz = _wp[i1 * 3 + 2];
          final cx = _wp[i2 * 3], cy = _wp[i2 * 3 + 1], cz = _wp[i2 * 3 + 2];
          final ux = bx - ax, uy = by - ay, uz = bz - az;
          final wx = cx - ax, wy = cy - ay, wz = cz - az;
          final fx = uy * wz - uz * wy;
          final fy = uz * wx - ux * wz;
          final fz = ux * wy - uy * wx;
          var facing = -(fx * slx + fy * sly + fz * slz);
          if (mirrored) facing = -facing;
          if (facing > 0 || s.doubleSided) {
            final o = _ns * 6;
            if (_shadowPoint(ax, ay, az, shadowY, slx, sly, slz, vp, o, vl, vt, vw, vh) &&
                _shadowPoint(bx, by, bz, shadowY, slx, sly, slz, vp, o + 2, vl, vt, vw, vh) &&
                _shadowPoint(cx, cy, cz, shadowY, slx, sly, slz, vp, o + 4, vl, vt, vw, vh)) {
              _ns++;
            }
          }
        }
        if (_ok[i0] == 0 || _ok[i1] == 0 || _ok[i2] == 0) {
          trianglesCulled++;
          continue;
        }
        final x0 = _sx[i0], y0 = _sy[i0];
        final x1 = _sx[i1], y1 = _sy[i1];
        final x2 = _sx[i2], y2 = _sy[i2];
        // Screen y points down, so a front face has negative area here.
        var area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
        if (mirrored) area = -area;
        if (cull && area >= 0) {
          trianglesCulled++;
          continue;
        }
        if ((x0 < vl && x1 < vl && x2 < vl) ||
            (y0 < vt && y1 < vt && y2 < vt) ||
            (x0 > vl + vw && x1 > vl + vw && x2 > vl + vw) ||
            (y0 > vt + vh && y1 > vt + vh && y2 > vt + vh)) {
          trianglesCulled++;
          continue;
        }
        final o = _n * 6;
        _tp[o] = x0;
        _tp[o + 1] = y0;
        _tp[o + 2] = x1;
        _tp[o + 3] = y1;
        _tp[o + 4] = x2;
        _tp[o + 5] = y2;
        // Remember the corners; they are lit below, once culling is done.
        _tc[_n * 3] = i0;
        _tc[_n * 3 + 1] = i1;
        _tc[_n * 3 + 2] = i2;
        _need[i0] = 1;
        _need[i1] = 1;
        _need[i2] = 1;
        _td[_n] = (order == null ? (_sd[i0] + _sd[i1] + _sd[i2]) / 3 : treeDepth) + bias;
        final c = _n * 3;
        _tz[c] = _sz[i0] - pull;
        _tz[c + 1] = _sz[i1] - pull;
        _tz[c + 2] = _sz[i2] - pull;
        _tw[c] = ortho ? 1 : 1 / _sd[i0];
        _tw[c + 1] = ortho ? 1 : 1 / _sd[i1];
        _tw[c + 2] = ortho ? 1 : 1 / _sd[i2];
        _tl[_n] = layer;
        _n++;
      }
      if (_n == firstTri) continue;

      // Light only the vertices a surviving triangle uses: about half of a
      // closed mesh faces away and never needs it.
      for (int i = 0; i < nv; i++) {
        if (_need[i] == 0) continue;
        final wx = _wp[i * 3], wy = _wp[i * 3 + 1], wz = _wp[i * 3 + 2];
        final depth = _sd[i];
        var r = col[i * 4] * tr, g = col[i * 4 + 1] * tg;
        var b = col[i * 4 + 2] * tb;
        var a = col[i * 4 + 3] * ta;
        // The surface's texture transform applies to every map.
        var tu = 0.0, tv = 0.0;
        if (uv != null) {
          tu = uv[i * 2];
          tv = uv[i * 2 + 1];
          if (xf != null) {
            final u0 = tu;
            tu = xf[0] * u0 + xf[1] * tv + xf[2];
            tv = xf[3] * u0 + xf[4] * tv + xf[5];
          }
        }
        if (texture != null && uv != null) {
          // No per-pixel texturing on a canvas batch: take the texel at the
          // vertex and let it blend across the triangle.
          texture.sample(tu, tv, _texel);
          r *= _texel[0];
          g *= _texel[1];
          b *= _texel[2];
          a *= _texel[3];
        }
        if (!unlit) {
          final lx = nrm[i * 3], ly = nrm[i * 3 + 1], lz = nrm[i * 3 + 2];
          var nx = n00 * lx + n01 * ly + n02 * lz;
          var ny = n10 * lx + n11 * ly + n12 * lz;
          var nz = n20 * lx + n21 * ly + n22 * lz;
          final nl = math.sqrt(nx * nx + ny * ny + nz * nz);
          if (nl > 1e-12) {
            nx /= nl;
            ny /= nl;
            nz /= nl;
          }
          var vx = _camX - wx, vy = _camY - wy, vz = _camZ - wz;
          final vlen = math.sqrt(vx * vx + vy * vy + vz * vz);
          if (vlen > 1e-12) {
            vx /= vlen;
            vy /= vlen;
            vz /= vlen;
          }
          // Hemisphere ambient.
          final up = bands > 0 ? 0.7 : ny * 0.5 + 0.5;
          var ao = 1.0;
          if (occlusion != null && uv != null && occlusionK > 0) {
            _sampleAt(occlusion, aoXf, uv, i, tu, tv);
            ao = 1 - occlusionK + occlusionK * _texel[0];
          }
          var dr = _amb * (grr + (skr - grr) * up) * ao;
          var dg = _amb * (grg + (skg - grg) * up) * ao;
          var db = _amb * (grb + (skb - grb) * up) * ao;
          var sr = 0.0, sg = 0.0, sb = 0.0;
          // The lamps' light alone, and all of it as if square on (for the
          // cartoon bands).
          var lr0 = 0.0, lg0 = 0.0, lb0 = 0.0, fr = 0.0, fg = 0.0, fb = 0.0;
          for (int k = 0; k < _lightCount; k++) {
            final o = k * 14;
            double dx, dy, dz, att = 1;
            if (_lt[o] == 0) {
              dx = _lt[o + 1];
              dy = _lt[o + 2];
              dz = _lt[o + 3];
            } else {
              dx = _lt[o + 1] - wx;
              dy = _lt[o + 2] - wy;
              dz = _lt[o + 3] - wz;
              final dist = math.sqrt(dx * dx + dy * dy + dz * dz);
              if (dist < 1e-9) continue;
              dx /= dist;
              dy /= dist;
              dz /= dist;
              final radius = _lt[o + 7];
              if (radius > 0) {
                if (dist >= radius) continue;
                final t = dist / radius;
                final f = 1 - t * t;
                att = f * f;
              }
              if (_lt[o] == 2) {
                final c = -(dx * _lt[o + 10] + dy * _lt[o + 11] + dz * _lt[o + 12]);
                final ci = _lt[o + 8], co = _lt[o + 9];
                if (c < co) continue;
                if (c < ci) {
                  final t = (c - co) / (ci - co);
                  att *= t * t * (3 - 2 * t);
                }
              }
            }
            final ndl = nx * dx + ny * dy + nz * dz;
            final lr = _lt[o + 4], lg = _lt[o + 5], lb = _lt[o + 6];
            fr += lr * att;
            fg += lg * att;
            fb += lb * att;
            if (ndl <= 0) continue;
            final dk = ndl * att;
            lr0 += lr * dk;
            lg0 += lg * dk;
            lb0 += lb * dk;
            if (spec > 0) {
              var hx = dx + vx, hy = dy + vy, hz = dz + vz;
              final hl = math.sqrt(hx * hx + hy * hy + hz * hz);
              if (hl > 1e-12) {
                hx /= hl;
                hy /= hl;
                hz /= hl;
                final ndh = nx * hx + ny * hy + nz * hz;
                if (ndh > 0) {
                  final sk = math.pow(ndh, shin).toDouble() * att * spec;
                  sr += lr * sk;
                  sg += lg * sk;
                  sb += lb * sk;
                }
              }
            }
          }
          if (bands > 0) {
            // One set of bands for all the lamps together (as a drawing
            // has one light).
            final x = (lr0 + lg0 + lb0) / math.max(fr + fg + fb, 1e-4) * bands;
            final fl = x.floorToDouble();
            final e = ((x - fl - 0.4) / 0.2).clamp(0.0, 1.0);
            // The darkest band keeps 45% of the light, as a drawing's
            // shading only tones the colour down.
            final k = 0.45 + 0.55 * (math.min(fl, bands - 1.0) + e * e * (3 - 2 * e) + (x >= bands ? 1 : 0)) / bands;
            lr0 = fr * k;
            lg0 = fg * k;
            lb0 = fb * k;
          }
          dr += lr0;
          dg += lg0;
          db += lb0;
          if (refl > 0) {
            // Mirror the view ray and look up a three-band sky.
            final ndv = nx * vx + ny * vy + nz * vz;
            final ry = 2 * ndv * ny - vy;
            final f = 1 - (ndv < 0 ? 0.0 : ndv);
            final fres = refl * (0.25 + 0.75 * f * f * f);
            double er, eg, eb;
            if (ry >= 0) {
              final t = ry > 1 ? 1.0 : ry;
              er = envHorizon.x + (envSky.x - envHorizon.x) * t;
              eg = envHorizon.y + (envSky.y - envHorizon.y) * t;
              eb = envHorizon.z + (envSky.z - envHorizon.z) * t;
            } else {
              final t = ry < -1 ? 1.0 : -ry;
              er = envHorizon.x + (envGround.x - envHorizon.x) * t;
              eg = envHorizon.y + (envGround.y - envHorizon.y) * t;
              eb = envHorizon.z + (envGround.z - envHorizon.z) * t;
            }
            sr += er * fres;
            sg += eg * fres;
            sb += eb * fres;
          }
          final lit = 1 - emissive;
          r = r * (dr * lit + emissive) + sr * lit;
          g = g * (dg * lit + emissive) + sg * lit;
          b = b * (db * lit + emissive) + sb * lit;
        }
        if (glow != null && uv != null) {
          _sampleAt(glow, glowXf, uv, i, tu, tv);
          r += _texel[0] * glowK;
          g += _texel[1] * glowK;
          b += _texel[2] * glowK;
        }
        if (fog != null) {
          var f = (depth - fogStart) / (fogEnd - fogStart);
          f = f < 0 ? 0 : (f > 1 ? 1 : f);
          r += (fog.x - r) * f;
          g += (fog.y - g) * f;
          b += (fog.z - b) * f;
        }
        final ir = r <= 0 ? 0 : (r >= 1 ? 255 : (r * 255).toInt());
        final ig = g <= 0 ? 0 : (g >= 1 ? 255 : (g * 255).toInt());
        final ib = b <= 0 ? 0 : (b >= 1 ? 255 : (b * 255).toInt());
        final ia = a <= 0 ? 0 : (a >= 1 ? 255 : (a * 255).toInt());
        _vc[i] = (ia << 24) | (ir << 16) | (ig << 8) | ib;
      }
      for (int k = firstTri * 3; k < _n * 3; k++) {
        _tc[k] = _vc[_tc[k]];
      }
    }

    trianglesDrawn = _n;
  }

  /// Sort the gathered triangles back to front and draw them.
  void _draw(ui.Canvas canvas, ui.Rect viewport) {
    if (_n == 0) return;
    final split = _sort();

    canvas.save();
    canvas.clipRect(viewport);
    final post = postEffects;
    if (post != null && !wireframe) {
      canvas.saveLayer(viewport, ui.Paint()..colorFilter = ui.ColorFilter.matrix(post.colorMatrix));
    }
    final paint = ui.Paint();
    if (wireframe) {
      paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const ui.Color(0xFFFFFFFF);
      final path = ui.Path();
      for (int i = 0; i < _n; i++) {
        final o = i * 6;
        path
          ..moveTo(_outP[o], _outP[o + 1])
          ..lineTo(_outP[o + 2], _outP[o + 3])
          ..lineTo(_outP[o + 4], _outP[o + 5])
          ..close();
      }
      canvas.drawPath(path, paint);
      canvas.restore();
      return;
    }
    if (split > 0) _submit(canvas, paint, 0, split);
    if (_ns > 0) {
      final a = (shadowOpacity.clamp(0.0, 1.0) * 255).round();
      final layerPaint = ui.Paint()..color = ui.Color.fromARGB(a, 0, 0, 0);
      if (shadowBlur > 0) {
        layerPaint.imageFilter =
            ui.ImageFilter.blur(sigmaX: shadowBlur, sigmaY: shadowBlur);
      }
      canvas.saveLayer(viewport, layerPaint);
      canvas.drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles,
            Float32List.sublistView(_shadow, 0, _ns * 6)),
        ui.BlendMode.src,
        ui.Paint()..color = const ui.Color(0xFF000000),
      );
      canvas.restore();
    }
    if (split < _n) _submit(canvas, paint, split, _n);
    if (post != null) {
      if (post.vignette > 0) {
        final a = (post.vignette.clamp(0.0, 1.0) * 255).round();
        canvas.drawRect(
            viewport,
            ui.Paint()
              ..blendMode = ui.BlendMode.srcATop
              ..shader = ui.Gradient.radial(viewport.center, viewport.longestSide * 0.62,
                  <ui.Color>[const ui.Color(0x00000000), ui.Color.fromARGB(a, 0, 0, 0)], <double>[0.45, 1]));
      }
      canvas.restore();
    }
    canvas.restore();
  }

  // ------------------------------------------------- depth-buffered frames

  /// Draw the queued commands into a [width] x [height] image with a depth
  /// buffer, the way the GPU devices do: every pixel shows the nearest
  /// surface, so intersecting and overlapping parts (windows and stripes on
  /// a curved body, thin fins, decals) come out right, where [paint]'s
  /// back-to-front sort of whole triangles can get them wrong.
  ///
  /// The lighting is [paint]'s (per vertex); the depth test and the pull
  /// of higher layers and biased surfaces match the GPU devices. Opaque
  /// triangles go first; translucent ones (glass) after them, far to near,
  /// tested against the depth but not writing it. [background] paints
  /// behind (in [width] x [height] units), then layers below 0, then the
  /// planar shadow, then the rest. It renders at [supersample] times the
  /// size and scales down, to smooth the edges.
  ///
  /// It runs on the CPU and is too slow for every frame: it is for stills
  /// (previews, icons, tests).
  Future<ui.Image> renderImage(int width, int height,
      {int supersample = 2, void Function(ui.Canvas canvas, ui.Rect rect)? background}) async {
    final ss = math.max(1, supersample);
    final w = width * ss, h = height * ss;
    final big = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    _gather(big);

    // Which triangles go in which pass: below layer 0, then the rest; each
    // opaque first, then translucent far to near.
    final below = <int>[], belowGlass = <int>[], main = <int>[], mainGlass = <int>[];
    for (int i = 0; i < _n; i++) {
      final c = i * 3;
      final glass = ((_tc[c] >>> 24) & 0xFF) < 255 || ((_tc[c + 1] >>> 24) & 0xFF) < 255 || ((_tc[c + 2] >>> 24) & 0xFF) < 255;
      if (_tl[i] < 0) {
        (glass ? belowGlass : below).add(i);
      } else {
        (glass ? mainGlass : main).add(i);
      }
    }
    int farFirst(int a, int b) => _td[b].compareTo(_td[a]);
    belowGlass.sort(farFirst);
    mainGlass.sort(farFirst);

    final depth = Float32List(w * h)..fillRange(0, w * h, double.infinity);
    final under = Uint8List(w * h * 4), over = Uint8List(w * h * 4);
    for (final i in below) {
      _fill(i, under, depth, w, h, write: true);
    }
    for (final i in belowGlass) {
      _fill(i, under, depth, w, h, write: false);
    }
    for (final i in main) {
      _fill(i, over, depth, w, h, write: true);
    }
    for (final i in mainGlass) {
      _fill(i, over, depth, w, h, write: false);
    }
    final underImage = below.isEmpty && belowGlass.isEmpty ? null : await _image(under, w, h);
    final overImage = await _image(over, w, h);

    // Put the frame together at the big size: background, below, shadow,
    // the rest; with the post effects' grade over the scene.
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec, big);
    if (background != null) {
      canvas.save();
      canvas.scale(ss.toDouble());
      background(canvas, ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
      canvas.restore();
    }
    final post = postEffects;
    if (post != null) canvas.saveLayer(big, ui.Paint()..colorFilter = ui.ColorFilter.matrix(post.colorMatrix));
    if (underImage != null) canvas.drawImage(underImage, ui.Offset.zero, ui.Paint());
    if (_ns > 0) {
      final a = (shadowOpacity.clamp(0.0, 1.0) * 255).round();
      final layerPaint = ui.Paint()..color = ui.Color.fromARGB(a, 0, 0, 0);
      if (shadowBlur > 0) {
        layerPaint.imageFilter = ui.ImageFilter.blur(sigmaX: shadowBlur * ss, sigmaY: shadowBlur * ss);
      }
      canvas.saveLayer(big, layerPaint);
      canvas.drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_shadow, 0, _ns * 6)),
        ui.BlendMode.src,
        ui.Paint()..color = const ui.Color(0xFF000000),
      );
      canvas.restore();
    }
    canvas.drawImage(overImage, ui.Offset.zero, ui.Paint());
    if (post != null) {
      if (post.vignette > 0) {
        final a = (post.vignette.clamp(0.0, 1.0) * 255).round();
        canvas.drawRect(
            big,
            ui.Paint()
              ..blendMode = ui.BlendMode.srcATop
              ..shader = ui.Gradient.radial(big.center, big.longestSide * 0.62,
                  <ui.Color>[const ui.Color(0x00000000), ui.Color.fromARGB(a, 0, 0, 0)], <double>[0.45, 1]));
      }
      canvas.restore();
    }
    final picture = rec.endRecording();
    final full = await picture.toImage(w, h);
    picture.dispose();
    underImage?.dispose();
    overImage.dispose();
    if (ss == 1) return full;
    // Scale down to the asked size.
    final rec2 = ui.PictureRecorder();
    ui.Canvas(rec2).drawImageRect(full, big, ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium);
    final p2 = rec2.endRecording();
    final out = await p2.toImage(width, height);
    p2.dispose();
    full.dispose();
    return out;
  }

  /// Fill triangle [i] into [rgba] (straight alpha) against [depth]: each
  /// pixel whose centre it covers and where it is nearer than what is
  /// there. Opaque triangles [write] their depth; translucent ones blend
  /// over and leave it.
  void _fill(int i, Uint8List rgba, Float32List depth, int w, int h, {required bool write}) {
    final o = i * 6, c = i * 3;
    final x0 = _tp[o], y0 = _tp[o + 1], x1 = _tp[o + 2], y1 = _tp[o + 3], x2 = _tp[o + 4], y2 = _tp[o + 5];
    final area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    if (area.abs() < 1e-12) return;
    final minX = math.max(0, math.min(x0, math.min(x1, x2)).floor());
    final maxX = math.min(w - 1, math.max(x0, math.max(x1, x2)).ceil());
    final minY = math.max(0, math.min(y0, math.min(y1, y2)).floor());
    final maxY = math.min(h - 1, math.max(y0, math.max(y1, y2)).ceil());
    if (minX > maxX || minY > maxY) return;
    final inv = 1 / area;
    final z0 = _tz[c], z1 = _tz[c + 1], z2 = _tz[c + 2];
    final q0 = _tw[c], q1 = _tw[c + 1], q2 = _tw[c + 2];
    final c0 = _tc[c], c1 = _tc[c + 1], c2 = _tc[c + 2];
    double ch(int v, int shift) => ((v >>> shift) & 0xFF).toDouble();
    final a0 = ch(c0, 24), r0 = ch(c0, 16), g0 = ch(c0, 8), b0 = ch(c0, 0);
    final a1 = ch(c1, 24), r1 = ch(c1, 16), g1 = ch(c1, 8), b1 = ch(c1, 0);
    final a2 = ch(c2, 24), r2 = ch(c2, 16), g2 = ch(c2, 8), b2 = ch(c2, 0);
    // Barycentric weights as edge functions of the pixel centre: each
    // steps by a constant per pixel across and per row down.
    final dw0x = (y1 - y2) * inv, dw0y = (x2 - x1) * inv;
    final dw1x = (y2 - y0) * inv, dw1y = (x0 - x2) * inv;
    final sx = minX + 0.5, sy = minY + 0.5;
    var row0 = ((x1 - sx) * (y2 - sy) - (x2 - sx) * (y1 - sy)) * inv;
    var row1 = ((x2 - sx) * (y0 - sy) - (x0 - sx) * (y2 - sy)) * inv;
    const eps = -1e-7;
    for (int py = minY; py <= maxY; py++) {
      var e0 = row0, e1 = row1;
      var idx = py * w + minX;
      for (int px = minX; px <= maxX; px++, idx++, e0 += dw0x, e1 += dw1x) {
        final e2 = 1 - e0 - e1;
        if (e0 < eps || e1 < eps || e2 < eps) continue;
        final z = e0 * z0 + e1 * z1 + e2 * z2;
        if (z >= depth[idx]) continue;
        // Perspective-correct colour: weight each corner by its 1 / w.
        final p0 = e0 * q0, p1 = e1 * q1, p2 = e2 * q2;
        final k = 1 / (p0 + p1 + p2);
        final r = (p0 * r0 + p1 * r1 + p2 * r2) * k;
        final g = (p0 * g0 + p1 * g1 + p2 * g2) * k;
        final b = (p0 * b0 + p1 * b1 + p2 * b2) * k;
        final a = (p0 * a0 + p1 * a1 + p2 * a2) * k;
        final at = idx * 4;
        if (write) {
          depth[idx] = z;
          rgba[at] = r.round();
          rgba[at + 1] = g.round();
          rgba[at + 2] = b.round();
          rgba[at + 3] = a.round();
        } else {
          // Straight-alpha "over".
          final sa = a / 255, da = rgba[at + 3] / 255;
          final oa = sa + da * (1 - sa);
          if (oa <= 0) continue;
          final kd = da * (1 - sa);
          rgba[at] = ((r * sa + rgba[at] * kd) / oa).round().clamp(0, 255);
          rgba[at + 1] = ((g * sa + rgba[at + 1] * kd) / oa).round().clamp(0, 255);
          rgba[at + 2] = ((b * sa + rgba[at + 2] * kd) / oa).round().clamp(0, 255);
          rgba[at + 3] = (oa * 255).round().clamp(0, 255);
        }
      }
      row0 += dw0y;
      row1 += dw1y;
    }
  }

  static Future<ui.Image> _image(Uint8List rgba, int w, int h) async {
    // The buffers hold straight alpha; images want it premultiplied.
    for (int o = 0; o < rgba.length; o += 4) {
      final al = rgba[o + 3];
      if (al == 255) continue;
      rgba[o] = (rgba[o] * al + 127) ~/ 255;
      rgba[o + 1] = (rgba[o + 1] * al + 127) ~/ 255;
      rgba[o + 2] = (rgba[o + 2] * al + 127) ~/ 255;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final descriptor = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }

  bool _shadowPoint(double x, double y, double z, double planeY, double lx,
      double ly, double lz, Float32List vp, int o, double vl, double vt,
      double vw, double vh) {
    final t = (y - planeY) / -ly;
    final px = x + lx * t, pz = z + lz * t;
    final cx = vp[0] * px + vp[4] * planeY + vp[8] * pz + vp[12];
    final cy = vp[1] * px + vp[5] * planeY + vp[9] * pz + vp[13];
    final cw = vp[3] * px + vp[7] * planeY + vp[11] * pz + vp[15];
    if (cw <= 1e-4) return false;
    _shadow[o] = vl + (cx / cw * 0.5 + 0.5) * vw;
    _shadow[o + 1] = vt + (0.5 - cy / cw * 0.5) * vh;
    return true;
  }

  void _submit(ui.Canvas canvas, ui.Paint paint, int from, int to) {
    canvas.drawVertices(
      ui.Vertices.raw(
        ui.VertexMode.triangles,
        Float32List.sublistView(_outP, from * 6, to * 6),
        colors: Int32List.sublistView(_outC, from * 3, to * 3),
      ),
      ui.BlendMode.dst,
      paint,
    );
  }

  /// Order the frame's triangles by layer, then far to near, into the output
  /// buffers. Returns how many sit below layer 0 (drawn before shadows).
  int _sort() {
    final n = _n;
    var lo = double.infinity, hi = double.negativeInfinity;
    for (int i = 0; i < n; i++) {
      final d = _td[i];
      if (d < lo) lo = d;
      if (d > hi) hi = d;
    }
    final scale = hi > lo ? 0xFFFFFF / (hi - lo) : 0.0;
    int below = 0;
    for (int i = 0; i < n; i++) {
      final l = _tl[i];
      if (l < 0) below++;
      final lk = (l + 128).clamp(0, 255);
      final q = ((_td[i] - lo) * scale).toInt();
      _key[i] = (lk << 24) | (0xFFFFFF - q);
      _ia[i] = i;
    }
    // LSD radix sort on the 32-bit key, a byte at a time.
    var src = _ia, dst = _ib;
    for (int shift = 0; shift < 32; shift += 8) {
      _bucket.fillRange(0, 256, 0);
      for (int i = 0; i < n; i++) {
        _bucket[(_key[src[i]] >> shift) & 0xFF]++;
      }
      int sum = 0;
      for (int b = 0; b < 256; b++) {
        final c = _bucket[b];
        _bucket[b] = sum;
        sum += c;
      }
      for (int i = 0; i < n; i++) {
        final v = src[i];
        dst[_bucket[(_key[v] >> shift) & 0xFF]++] = v;
      }
      final t = src;
      src = dst;
      dst = t;
    }
    for (int i = 0; i < n; i++) {
      final s = src[i] * 6, o = i * 6;
      _outP[o] = _tp[s];
      _outP[o + 1] = _tp[s + 1];
      _outP[o + 2] = _tp[s + 2];
      _outP[o + 3] = _tp[s + 3];
      _outP[o + 4] = _tp[s + 4];
      _outP[o + 5] = _tp[s + 5];
      final sc = src[i] * 3, oc = i * 3;
      _outC[oc] = _tc[sc];
      _outC[oc + 1] = _tc[sc + 1];
      _outC[oc + 2] = _tc[sc + 2];
    }
    return below;
  }
}
