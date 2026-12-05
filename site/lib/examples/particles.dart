// Particles: a campfire. Each emitter is a component on an entity; it spawns,
// moves and fades its own particles, and the scene draws them as soft
// billboards. The stones, logs and embers are built in code too: shapes
// pushed about by a little noise and painted per face.
import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

class Campfire {
  Campfire() {
    final rnd = math.Random(4);
    final up = Vector3(0, 1, 0);

    scene.add(_ground(), surface: Surface(specular: 0.02, layer: -1, castsShadow: false));

    // A ring of stones, each its own shape.
    for (int i = 0; i < 12; i++) {
      final a = (i + rnd.nextDouble() * 0.3) / 12 * 2 * math.pi;
      final r = 1.3 + rnd.nextDouble() * 0.1;
      final size = 0.2 + rnd.nextDouble() * 0.11;
      scene.add(_rock(i, size),
          position: Vector3(math.cos(a) * r, size * 0.3, math.sin(a) * r),
          rotation: Quaternion.axisAngle(up, rnd.nextDouble() * 2 * math.pi),
          surface: Surface(specular: 0.12, shininess: 14));
    }

    // A bed of coals: the glowing ones are lit from within.
    scene.add(_coals(), surface: embers);

    // Two logs lying across the coals, and a teepee of split logs over them.
    final wood = Surface(specular: 0.05, shininess: 8);
    for (final (a, y) in <(double, double)>[(0.5, 0.1), (2.1, 0.17)]) {
      scene.add(_log(10 + a.round(), 0.12, 1.5),
          position: Vector3(-math.cos(a) * 0.75, y, -math.sin(a) * 0.75),
          rotation: Quaternion.fromTwoVectors(up, Vector3(math.cos(a), 0, math.sin(a))),
          surface: wood);
    }
    const sticks = 4;
    for (int i = 0; i < sticks; i++) {
      final a = (i + rnd.nextDouble() * 0.4) / sticks * 2 * math.pi;
      final foot = Vector3(math.cos(a) * 0.85, 0.02, math.sin(a) * 0.85);
      final top = Vector3(math.cos(a + 2.4) * 0.08, 0.8 + rnd.nextDouble() * 0.12, math.sin(a + 2.4) * 0.08);
      final along = top - foot;
      scene.add(_log(i, 0.075 + rnd.nextDouble() * 0.03, along.length + 0.12),
          position: foot, rotation: Quaternion.fromTwoVectors(up, along.normalized()), surface: wood);
    }

    scene.world
      ..addComponent(scene.group(position: Vector3(0, 0.35, 0)), flames)
      ..addComponent(scene.group(position: Vector3(0, 0.3, 0)), core)
      ..addComponent(scene.group(position: Vector3(0, 0.6, 0)), sparks)
      ..addComponent(scene.group(position: Vector3(0, 1.6, 0)), smoke);
  }

  /// Orange tongues of flame, licking up through the logs.
  final ParticleEmitter flames = ParticleEmitter(
    rate: 110,
    lifetime: 0.95,
    maxParticles: 200,
    velocity: Vector3(0, 2.2, 0),
    spread: Vector3(0.3, 0.5, 0.3),
    area: Vector3(0.4, 0, 0.4),
    startSize: 0.7,
    endSize: 0.08,
    startColor: Vector4(1, 0.55, 0.15, 0.9),
    endColor: Vector4(0.9, 0.12, 0.02, 0),
  );

  /// A hotter, yellow-white core low in the fire.
  final ParticleEmitter core = ParticleEmitter(
    rate: 60,
    lifetime: 0.5,
    maxParticles: 60,
    velocity: Vector3(0, 1.4, 0),
    spread: Vector3(0.15, 0.3, 0.15),
    area: Vector3(0.25, 0, 0.25),
    startSize: 0.4,
    endSize: 0.1,
    startColor: Vector4(1, 0.92, 0.6, 0.95),
    endColor: Vector4(1, 0.5, 0.1, 0),
    seed: 3,
  );

  /// Sparks: tiny, quick and drifting up on the heat.
  final ParticleEmitter sparks = ParticleEmitter(
    rate: 10,
    lifetime: 1.6,
    maxParticles: 90,
    velocity: Vector3(0, 2.6, 0),
    spread: Vector3(0.7, 0.9, 0.7),
    gravity: Vector3(0.15, 0.4, 0),
    drag: 1.2,
    area: Vector3(0.3, 0.1, 0.3),
    startSize: 0.06,
    endSize: 0.02,
    startColor: Vector4(1, 0.85, 0.45, 1),
    endColor: Vector4(1, 0.3, 0.05, 0),
    seed: 5,
  );

  /// Smoke rises above the flames and drifts with the wind.
  final ParticleEmitter smoke = ParticleEmitter(
    rate: 14,
    lifetime: 3.5,
    maxParticles: 80,
    velocity: Vector3(0.3, 1.1, 0),
    spread: Vector3(0.2, 0.2, 0.2),
    startSize: 0.4,
    endSize: 1.8,
    startColor: Vector4(0.4, 0.4, 0.45, 0.35),
    endColor: Vector4(0.3, 0.3, 0.35, 0),
    seed: 2,
  );

  /// The coals glow on their own; [tick] makes them breathe.
  final Surface embers = Surface(emissive: 1, specular: 0, castsShadow: false);

  late final Light glow = Light.point(position: Vector3(0, 0.7, 0), color: Vector4(1, 0.55, 0.25, 1), intensity: 1.8, radius: 7);

  late final Scene3D scene = Scene3D(
    camera: Camera(fovDegrees: 40),
    ambient: 0.14,
    lights: <Light>[Light.directional(direction: Vector3(-0.3, 0.6, -0.5), color: Vector4(0.5, 0.6, 1, 1), intensity: 0.25), glow],
  );

  final OrbitController orbit = OrbitController(target: Vector3(0, 0.7, 0), distance: 6, pitch: 0.35);

  final math.Random _random = math.Random(9);
  double _flicker = 1;

  List<({String label, void Function() run})> get actions => <({String label, void Function() run})>[
        (label: smoke.emitting ? 'Put out the smoke' : 'Let it smoke', run: () => smoke.emitting = !smoke.emitting),
        (
          label: 'Throw on a log',
          run: () {
            sparks.burst(50, Vector3(0, 0.6, 0));
            smoke.burst(30, Vector3(0, 1.6, 0));
          }
        ),
      ];

  void tick(double dt) {
    // The firelight flickers, and the coals pulse with it, a little slower.
    final k = 0.8 + _random.nextDouble() * 0.4;
    _flicker += (k - _flicker) * math.min(1, dt * 12);
    glow.color.setValues(_flicker, 0.55 * _flicker, 0.25 * _flicker, 1);
    embers.emissive = 0.75 + (_flicker - 0.8) * 0.8;
  }
}

// ---- Shapes -----------------------------------------------------------------

/// Packed dirt, with ash and scorch marks under the fire.
Mesh _ground() {
  final b = MeshBuilder();
  const rings = 30, spokes = 72, radius = 6.0;
  Vector3 at(int j, int i) {
    final r = radius * math.pow(j / rings, 1.4);
    final a = i / spokes * 2 * math.pi;
    return Vector3(math.cos(a) * r, 0, math.sin(a) * r);
  }

  Vector4 paint(Vector3 p) {
    final d = math.sqrt(p.x * p.x + p.z * p.z) + _fbm(p * 1.5) * 0.35 - 0.17;
    final grain = _fbm(p * 4 + Vector3(7, 0, 3));
    final earth = _mix(Vector4(0.2, 0.15, 0.11, 1), Vector4(0.29, 0.22, 0.15, 1), grain);
    if (d < 0.95) return _mix(Vector4(0.33, 0.32, 0.3, 1), Vector4(0.18, 0.17, 0.16, 1), grain); // ash
    if (d < 1.7) return _mix(Vector4(0.07, 0.06, 0.05, 1), earth, ((d - 0.95) / 0.75) * ((d - 0.95) / 0.75)); // scorch
    // Fade into the dark at the edge.
    return _mix(earth, Vector4(0.06, 0.07, 0.1, 1), ((d - 3.5) / 2.5).clamp(0.0, 1.0));
  }

  final n = Vector3(0, 1, 0);
  for (int j = 0; j < rings; j++) {
    for (int i = 0; i < spokes; i++) {
      final a = at(j, i), b2 = at(j, i + 1), c = at(j + 1, i + 1), d = at(j + 1, i);
      final col = paint((a + c) * 0.5);
      void face(Vector3 p, Vector3 q, Vector3 r) =>
          (q - p).cross(r - p).y > 0 ? b.triSmooth(p, q, r, n, n, n, color: col) : b.triSmooth(p, r, q, n, n, n, color: col);
      if (j > 0) face(a, d, c);
      face(a, c, b2);
    }
  }
  return b.build();
}

/// A lumpy, flat-bottomed stone, mottled grey and sooted low down.
Mesh _rock(int seed, double radius) {
  final b = MeshBuilder();
  final o = Vector3(seed * 3.7, seed * 1.3, seed * 5.1);
  final tone = 0.36 + (seed % 4) * 0.04;
  _sheet(b,
      rows: 14,
      cols: 20,
      poles: true,
      at: (s, t) {
        final phi = s * math.pi, th = t * 2 * math.pi;
        final dir = Vector3(math.sin(phi) * math.cos(th), math.cos(phi), math.sin(phi) * math.sin(th));
        final r = radius * (0.7 + 0.7 * _fbm(dir * 1.1 + o) + 0.2 * _fbm(dir * 3.5 + o));
        final p = dir * r..y *= 0.72;
        if (p.y < -radius * 0.3) p.y = -radius * 0.3 + (p.y + radius * 0.3) * 0.15;
        return p;
      },
      paint: (p, n) {
        final m = _fbm(p * 9 + o);
        var c = _mix(Vector4(tone * 0.8, tone * 0.78, tone * 0.74, 1), Vector4(tone * 1.25, tone * 1.2, tone * 1.1, 1), m);
        if (n.y > 0.55) c = _mix(c, Vector4(0.5, 0.47, 0.42, 1), 0.3); // dust on top
        final soot = ((-p.y / radius) + 0.3).clamp(0.0, 1.0);
        return _mix(c, Vector4(0.08, 0.07, 0.07, 1), soot * 0.6);
      },
      outward: (p) => p);
  return b.build();
}

/// A log [length] long up +y from its foot: ridged bark, a sawn foot showing
/// its rings, and charred black towards the burning end.
Mesh _log(int seed, double radius, double length) {
  final b = MeshBuilder();
  final o = Vector3(seed * 2.9, 0, seed * 4.3);
  final bend = Vector2(math.cos(seed * 1.7), math.sin(seed * 1.7)) * (radius * 0.6);
  Vector3 axis(double s) => Vector3(bend.x * math.sin(s * math.pi), s * length, bend.y * math.sin(s * math.pi));
  double ridge(double th, double y) => math.pow((math.sin(th * 7 + _fbm(Vector3(y * 3, 0, 0) + o) * 5)).abs(), 0.6).toDouble();
  double rad(double th, double s) =>
      radius * (0.9 + 0.08 * ridge(th, s * length) + 0.06 * _fbm(Vector3(math.cos(th) * 2, s * length * 2, math.sin(th) * 2) + o));

  _sheet(b,
      rows: 14,
      cols: 16,
      at: (s, t) {
        final th = t * 2 * math.pi;
        return axis(s) + Vector3(math.cos(th), 0, math.sin(th)) * rad(th, s);
      },
      paint: (p, n) {
        final s = (p.y / length).clamp(0.0, 1.0);
        final th = math.atan2(n.z, n.x);
        final crack = ridge(th, p.y) < 0.35;
        final grain = _fbm(p * 8 + o);
        var c = _mix(Vector4(0.24, 0.16, 0.1, 1), Vector4(0.36, 0.25, 0.15, 1), grain);
        if (crack) c = c * 0.45..w = 1;
        // Charred from about halfway up, glowing in the cracks near the top.
        final char = ((s - 0.45) / 0.35 + (grain - 0.5) * 0.6).clamp(0.0, 1.0);
        c = _mix(c, Vector4(0.05, 0.045, 0.04, 1), char);
        if (crack && s > 0.75) c = _mix(c, Vector4(1, 0.35, 0.06, 1), (s - 0.75) * 3);
        return c;
      },
      outward: (p) => p - axis((p.y / length).clamp(0.0, 1.0)));

  // The sawn foot: pale wood in growth rings, bark at the rim.
  const steps = 16;
  final down = Vector3(0, -1, 0);
  for (int k = 0; k < 4; k++) {
    final ring = k.isEven ? Vector4(0.58, 0.43, 0.27, 1) : Vector4(0.47, 0.33, 0.2, 1);
    for (int i = 0; i < steps; i++) {
      Vector3 at(int i, double f) {
        final th = i / steps * 2 * math.pi;
        return Vector3(math.cos(th), 0, math.sin(th)) * (rad(th, 0) * f);
      }

      final f0 = k / 4, f1 = (k + 1) / 4;
      final a = at(i, f0), b2 = at(i + 1, f0), c = at(i + 1, f1), d = at(i, f1);
      if (k > 0) b.triSmooth(a, b2, c, down, down, down, color: ring);
      b.triSmooth(a, c, d, down, down, down, color: ring);
    }
  }
  return b.build();
}

/// A heap of coals: glowing orange ones among black charcoal.
Mesh _coals() {
  final b = MeshBuilder();
  final rnd = math.Random(12);
  for (int i = 0; i < 46; i++) {
    final a = rnd.nextDouble() * 2 * math.pi, d = math.sqrt(rnd.nextDouble()) * 0.7;
    final size = 0.05 + rnd.nextDouble() * 0.07;
    final hot = rnd.nextDouble() < 0.6 - d * 0.5;
    final o = Vector3(i * 1.9, 0, i * 3.1);
    b.pushTranslate(math.cos(a) * d, size * 0.4, math.sin(a) * d);
    _sheet(b,
        rows: 5,
        cols: 7,
        poles: true,
        at: (s, t) {
          final phi = s * math.pi, th = t * 2 * math.pi;
          final dir = Vector3(math.sin(phi) * math.cos(th), math.cos(phi) * 0.7, math.sin(phi) * math.sin(th));
          return dir * (size * (0.75 + 0.5 * _fbm(dir * 2 + o)));
        },
        paint: (p, n) {
          final m = _fbm(p * 40 + o);
          if (!hot) return _mix(Vector4(0.03, 0.03, 0.03, 1), Vector4(0.12, 0.11, 0.1, 1), m);
          // Glowing, with dark crust where it has cooled.
          return m < 0.4
              ? Vector4(0.12, 0.04, 0.02, 1)
              : _mix(Vector4(0.85, 0.18, 0.02, 1), Vector4(1, 0.6, 0.15, 1), (m - 0.4) / 0.6);
        },
        outward: (p) => p);
    b.pop();
  }
  return b.build();
}

/// A smooth sheet over a (rows x cols) grid of [at](s, t), s and t in 0..1,
/// t wrapping round. With [poles], the first and last rows are single points.
/// Normals are averaged from the faces, so lumps shade properly; each face
/// is painted by [paint] at its middle. [outward] points away from the
/// inside, to wind each face the right way.
void _sheet(
  MeshBuilder b, {
  required int rows,
  required int cols,
  required Vector3 Function(double s, double t) at,
  required Vector4 Function(Vector3 p, Vector3 n) paint,
  required Vector3 Function(Vector3 p) outward,
  bool poles = false,
}) {
  int key(int j, int i) => poles && (j == 0 || j == rows) ? j * cols : j * cols + i % cols;
  final points = <int, Vector3>{};
  for (int j = 0; j <= rows; j++) {
    for (int i = 0; i < cols; i++) {
      points[key(j, i)] ??= at(j / rows, i / cols);
    }
  }
  final normals = <int, Vector3>{};
  final faces = <List<int>>[];
  for (int j = 0; j < rows; j++) {
    for (int i = 0; i < cols; i++) {
      final q = <int>[key(j, i), key(j, i + 1), key(j + 1, i + 1), key(j + 1, i)];
      for (final f in <List<int>>[
        <int>[q[0], q[1], q[2]],
        <int>[q[0], q[2], q[3]]
      ]) {
        final a = points[f[0]]!, c1 = points[f[1]]!, c2 = points[f[2]]!;
        var n = (c1 - a).cross(c2 - a);
        if (n.length2 < 1e-16) continue;
        if (n.dot(outward((a + c1 + c2) / 3)) < 0) {
          f.setAll(1, <int>[f[2], f[1]]);
          n = -n;
        }
        faces.add(f);
        for (final k in f) {
          normals.update(k, (v) => v + n, ifAbsent: () => n.clone());
        }
      }
    }
  }
  for (final f in faces) {
    final a = points[f[0]]!, c1 = points[f[1]]!, c2 = points[f[2]]!;
    final mid = (a + c1 + c2) / 3;
    final face = (c1 - a).cross(c2 - a).normalized();
    b.triSmooth(a, c1, c2, normals[f[0]]!.normalized(), normals[f[1]]!.normalized(), normals[f[2]]!.normalized(),
        color: paint(mid, face));
  }
}

// ---- Noise ------------------------------------------------------------------

double _hash(double x, double y, double z) {
  final h = math.sin(x * 127.1 + y * 311.7 + z * 74.7) * 43758.5453;
  return h - h.floorToDouble();
}

/// Smooth value noise, 0..1.
double _noise(Vector3 p) {
  final x0 = p.x.floorToDouble(), y0 = p.y.floorToDouble(), z0 = p.z.floorToDouble();
  double f(double t) => t * t * (3 - 2 * t);
  final fx = f(p.x - x0), fy = f(p.y - y0), fz = f(p.z - z0);
  double lerp(double a, double b, double t) => a + (b - a) * t;
  double h(double i, double j, double k) => _hash(x0 + i, y0 + j, z0 + k);
  return lerp(
    lerp(lerp(h(0, 0, 0), h(1, 0, 0), fx), lerp(h(0, 1, 0), h(1, 1, 0), fx), fy),
    lerp(lerp(h(0, 0, 1), h(1, 0, 1), fx), lerp(h(0, 1, 1), h(1, 1, 1), fx), fy),
    fz,
  );
}

/// Three octaves of [_noise], 0..1.
double _fbm(Vector3 p) => (_noise(p) * 4 + _noise(p * 2.1) * 2 + _noise(p * 4.3)) / 7;

Vector4 _mix(Vector4 a, Vector4 b, double t) => a + (b - a) * t.clamp(0.0, 1.0);
