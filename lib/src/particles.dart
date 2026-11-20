/// Particles — smoke, dust, sparks.
///
/// A [ParticleEmitter] component spawns short-lived particles from its
/// entity's position; [ParticleSystem] moves them and, each frame, rebuilds
/// one mesh of camera-facing quads per emitter, which the scene draws like
/// any other see-through mesh (after the solid geometry, depth-tested).
///
/// Simulation uses a seeded generator and fixed arrays, so the same seed
/// and the same ticks give the same particles on every machine.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'image_texture.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'render_system.dart';
import 'surface.dart';

/// Spawns particles from the entity it is attached to.
class ParticleEmitter implements Component {
  ParticleEmitter({
    this.rate = 20,
    this.lifetime = 1.5,
    this.maxParticles = 200,
    Vector3? velocity,
    Vector3? spread,
    Vector3? gravity,
    this.drag = 0.6,
    this.startSize = 0.2,
    this.endSize = 0.8,
    Vector4? startColor,
    Vector4? endColor,
    Vector3? area,
    this.seed = 1,
    this.emitting = true,
  })  : velocity = velocity ?? Vector3(0, 1, 0),
        spread = spread ?? Vector3(0.3, 0.3, 0.3),
        gravity = gravity ?? Vector3.zero(),
        startColor = startColor ?? Vector4(1, 1, 1, 0.6),
        endColor = endColor ?? Vector4(1, 1, 1, 0),
        area = area ?? Vector3.zero(),
        _random = math.Random(seed),
        _pos = Float32List(maxParticles * 3),
        _vel = Float32List(maxParticles * 3),
        _age = Float32List(maxParticles),
        _life = Float32List(maxParticles);

  /// Particles spawned per second while [emitting].
  double rate;

  /// Seconds each particle lives.
  double lifetime;
  final int maxParticles;

  /// Starting velocity (world space), plus up to +-[spread] at random.
  Vector3 velocity, spread;

  /// Constant acceleration (use a small +y for smoke, -y for sparks).
  Vector3 gravity;

  /// How quickly particles lose speed (per second; 0 = never).
  double drag;

  /// Width of a particle when it spawns and when it dies.
  double startSize, endSize;

  /// Color (with alpha) when it spawns and when it dies.
  Vector4 startColor, endColor;

  /// Half-size of the box round the emitter that particles spawn inside.
  Vector3 area;
  final int seed;

  /// False stops new particles; the live ones play out.
  bool emitting;

  final math.Random _random;
  final Float32List _pos, _vel, _age, _life;
  int _count = 0;
  double _owed = 0;
  Entity? _drawn;

  /// Live particles.
  int get count => _count;

  /// Spawn [n] particles at once at [at] (a burst).
  void burst(int n, Vector3 at) {
    for (int i = 0; i < n; i++) {
      _spawn(at);
    }
  }

  double _rand(double half) => (_random.nextDouble() * 2 - 1) * half;

  void _spawn(Vector3 at) {
    if (_count >= maxParticles) return;
    final i = _count++;
    _pos[i * 3] = at.x + _rand(area.x);
    _pos[i * 3 + 1] = at.y + _rand(area.y);
    _pos[i * 3 + 2] = at.z + _rand(area.z);
    _vel[i * 3] = velocity.x + _rand(spread.x);
    _vel[i * 3 + 1] = velocity.y + _rand(spread.y);
    _vel[i * 3 + 2] = velocity.z + _rand(spread.z);
    _age[i] = 0;
    _life[i] = lifetime * (0.7 + 0.3 * _random.nextDouble());
  }

  void _step(double dt, Vector3 origin) {
    if (emitting) {
      _owed += rate * dt;
      while (_owed >= 1) {
        _owed -= 1;
        _spawn(origin);
      }
    }
    final keep = drag <= 0 ? 1.0 : math.exp(-drag * dt);
    int i = 0;
    while (i < _count) {
      _age[i] += dt;
      if (_age[i] >= _life[i]) {
        // Fill the hole with the last particle.
        final last = --_count;
        if (i != last) {
          for (int k = 0; k < 3; k++) {
            _pos[i * 3 + k] = _pos[last * 3 + k];
            _vel[i * 3 + k] = _vel[last * 3 + k];
          }
          _age[i] = _age[last];
          _life[i] = _life[last];
        }
        continue;
      }
      for (int k = 0; k < 3; k++) {
        final g = k == 0 ? gravity.x : (k == 1 ? gravity.y : gravity.z);
        _vel[i * 3 + k] = (_vel[i * 3 + k] + g * dt) * keep;
        _pos[i * 3 + k] += _vel[i * 3 + k] * dt;
      }
      i++;
    }
  }
}

/// Simulates every [ParticleEmitter] and keeps its mesh up to date.
class ParticleSystem extends System {
  /// Where the camera is and which way is right and up for it; particles
  /// turn to face it. Set these before [update] (Scene3D does).
  Vector3 cameraRight = Vector3(1, 0, 0), cameraUp = Vector3(0, 1, 0);

  /// How the particle meshes are drawn (unlit, no shadow, above layer 0 so
  /// they come after the ground).
  final Surface surface = Surface(
      unlit: true, castsShadow: false, doubleSided: true, layer: 1, texture: softDisc());

  /// A round sprite: opaque white in the middle, fading to nothing at the
  /// rim. The default particle texture.
  static ImageTexture softDisc({int size = 32}) {
    final px = Uint8List(size * size * 4);
    final mid = (size - 1) / 2;
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        final d = math.sqrt((x - mid) * (x - mid) + (y - mid) * (y - mid)) / mid;
        final a = d >= 1 ? 0.0 : (1 - d * d) * (1 - d * d);
        final o = (y * size + x) * 4;
        px[o] = px[o + 1] = px[o + 2] = 255;
        px[o + 3] = (a * 255).round();
      }
    }
    return ImageTexture(size, size, px, repeat: false);
  }

  static final List<Vector2> _uvCorner = <Vector2>[
    Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0),
  ];

  @override
  void update(World world, double dt) {
    for (final e in world.query<ParticleEmitter>()) {
      final emitter = world.componentOf<ParticleEmitter>(e)!;
      final origin = RenderSystem.modelMatrixOf(world, e).getTranslation();
      emitter._step(dt, origin);
      _rebuild(world, emitter);
    }
  }

  void _rebuild(World world, ParticleEmitter em) {
    // The quads live in world space on their own entity (no transform), so
    // moving the emitter leaves a trail instead of dragging it along.
    var drawn = em._drawn;
    if (drawn == null || world.bagOf(drawn) == null) {
      drawn = em._drawn = world.spawn();
      world.addComponent(drawn, surface);
    }
    final n = em._count;
    // Twelve vertices per particle, written straight into flat arrays.
    final positions = Float32List(n * 36), colors = Float32List(n * 48);
    final normals = Float32List(n * 36), uvs = Float32List(n * 24);
    final normal = cameraRight.cross(cameraUp);
    final rx = cameraRight.x, ry = cameraRight.y, rz = cameraRight.z;
    final ux = cameraUp.x, uy = cameraUp.y, uz = cameraUp.z;
    final c0 = em.startColor, c1 = em.endColor;
    // Corner signs (right, up) round the quad, and their UVs.
    const sr = <double>[-1, 1, 1, -1], su = <double>[-1, -1, 1, 1];
    var v = 0;
    void vertex(double x, double y, double z, double u, double w, double cr, double cg, double cb, double ca) {
      positions
        ..[v * 3] = x
        ..[v * 3 + 1] = y
        ..[v * 3 + 2] = z;
      normals
        ..[v * 3] = normal.x
        ..[v * 3 + 1] = normal.y
        ..[v * 3 + 2] = normal.z;
      uvs
        ..[v * 2] = u
        ..[v * 2 + 1] = w;
      colors
        ..[v * 4] = cr
        ..[v * 4 + 1] = cg
        ..[v * 4 + 2] = cb
        ..[v * 4 + 3] = ca;
      v++;
    }

    for (int i = 0; i < n; i++) {
      final t = (em._age[i] / em._life[i]).clamp(0.0, 1.0);
      final half = (em.startSize + (em.endSize - em.startSize) * t) / 2;
      final cr = c0.x + (c1.x - c0.x) * t, cg = c0.y + (c1.y - c0.y) * t;
      final cb = c0.z + (c1.z - c0.z) * t, ca = c0.w + (c1.w - c0.w) * t;
      final px = em._pos[i * 3], py = em._pos[i * 3 + 1], pz = em._pos[i * 3 + 2];
      // Four triangles round a middle vertex: a GPU device samples the
      // round sprite per pixel, and the canvas device (which only samples
      // at vertices) still gets a bright middle fading to clear corners.
      for (int k = 0; k < 4; k++) {
        final k2 = (k + 1) % 4;
        vertex(px, py, pz, 0.5, 0.5, cr, cg, cb, ca);
        for (final c in <int>[k, k2]) {
          final a = sr[c] * half, b = su[c] * half;
          vertex(px + rx * a + ux * b, py + ry * a + uy * b, pz + rz * a + uz * b, _uvCorner[c].x,
              _uvCorner[c].y, cr, cg, cb, ca);
        }
      }
    }
    final mesh = Mesh.flat(positions: positions, colors: colors, normals: normals, uvs: uvs);
    final render = world.componentOf<MeshRender>(drawn);
    if (render == null) {
      world.addComponent(drawn, MeshRender(mesh));
    } else {
      render.mesh = mesh;
    }
  }
}
