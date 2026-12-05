/// The 3D world behind the page: four set pieces along a line in space, and
/// a camera that flies between them as the page scrolls.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter3d_engine/flutter3d.dart';

Vector4 _c(int hex, [double a = 1]) => Vector4(
    ((hex >> 16) & 0xFF) / 255, ((hex >> 8) & 0xFF) / 255, (hex & 0xFF) / 255, a);

/// A camera pose and the sky that goes with it.
class Stop {
  const Stop(this.target, this.yaw, this.pitch, this.distance, this.skyTop,
      this.skyBottom);

  final List<double> target;
  final double yaw, pitch, distance;
  final int skyTop, skyBottom;
}

/// One per page section.
const List<Stop> kStops = <Stop>[
  Stop(<double>[0, 0.2, 0], 0.5, 0.16, 13, 0x070B1F, 0x1B1145),
  Stop(<double>[20, 0.6, 0], -0.5, 0.3, 11, 0x06141F, 0x0E3B4A),
  Stop(<double>[40, 0.4, 0], 0.75, 0.5, 15, 0x150A24, 0x4A1640),
  Stop(<double>[84, 0.6, 0], -0.2, 0.2, 17, 0x1A0E12, 0x7A3320),
  Stop(<double>[84, 1.5, 0], 0.9, 0.62, 30, 0x070B1F, 0x1B1145),
];

class AuroraWorld {
  AuroraWorld() {
    scene = Scene3D(
      camera: Camera(fovDegrees: 38, near: 0.3, far: 400),
      ambient: 0.42,
      lights: <Light>[
        Light.directional(direction: Vector3(0.5, 0.7, 0.5), intensity: 0.75),
        Light.directional(
            direction: Vector3(-0.7, 0.2, -0.4),
            color: _c(0x7AA2FF),
            intensity: 0.45),
        Light.directional(
            direction: Vector3(0.1, -0.6, -0.8),
            color: _c(0xFF7AD9),
            intensity: 0.3),
      ],
    );
    scene.device
      ..groundColor = Vector3(0.35, 0.3, 0.55)
      ..envSky = Vector3(0.55, 0.65, 1)
      ..envHorizon = Vector3(1, 0.85, 0.95)
      ..envGround = Vector3(0.1, 0.06, 0.2)
      ..fogStart = 18
      ..fogEnd = 75;
    scene.minPixelScale = 2;
    _buildStars();
    _planet();
    _garden();
    _waves();
    _valley();
    orbit
      ..snap()
      ..update(scene.camera, 0);
  }

  late final Scene3D scene;
  final OrbitController orbit = OrbitController(damping: 3.2);
  double _time = 0;
  bool _started = false;

  final math.Random _rng = math.Random(7);

  // --- Stars: tiny unlit gems scattered along the whole flight path.
  static const int _starCount = 600;
  late final InstancedMesh _stars;
  void _buildStars() {
    final gem = (MeshBuilder()
          ..cylinder(Vector3(0, 0.5, 0), 0.5, 1, radiusTop: 0, segments: 4, smooth: false)
          ..cylinder(Vector3(0, -0.5, 0), 0.0001, 1, radiusTop: 0.5, segments: 4, smooth: false))
        .build();
    // Every star is one copy in a single instanced batch: one draw call.
    _stars = InstancedMesh(gem, capacity: _starCount);
    for (int i = 0; i < _starCount; i++) {
      final x = -25 + _rng.nextDouble() * 135;
      final y = -14 + _rng.nextDouble() * 34;
      final z = -55 + _rng.nextDouble() * 38;
      final s = 0.05 + _rng.nextDouble() * 0.13;
      _stars.addAt(Vector3(x, y, z), scale: Vector3(s, s * 1.5, s));
    }
    final e = scene.group();
    scene.world
      ..addComponent(e, _stars)
      ..addComponent(e, Surface(unlit: true, castsShadow: false, layer: -5));
  }


  // --- 1. A ringed planet with moons.
  late final Entity _planetE, _ringE;
  final List<Entity> _moons = <Entity>[];
  void _planet() {
    // Flat-shaded: low-poly facets catch the light one by one.
    final b = MeshBuilder();
    const seg = 18, rings = 12;
    Vector3 p(int i, int j) {
      final phi = math.pi * j / rings, th = 2 * math.pi * i / seg;
      return Vector3(math.sin(phi) * math.cos(th), math.cos(phi), math.sin(phi) * math.sin(th)) * 2.6;
    }

    for (int j = 0; j < rings; j++) {
      for (int i = 0; i < seg; i++) {
        final t = j / rings;
        final band = math.sin(t * 9 + i * 0.4) * 0.5 + 0.5;
        final col = _mix(_c(0x3B5BFF), _c(0x2CE5D0), band)..w = 1;
        if (j > 0) b.tri(p(i, j), p(i + 1, j), p(i + 1, j + 1), color: col);
        if (j < rings - 1) b.tri(p(i, j), p(i + 1, j + 1), p(i, j + 1), color: col);
      }
    }
    _planetE = scene.add(b.build(),
        surface: Surface(specular: 0.5, shininess: 24, reflectivity: 0.25));
    final ring = MeshBuilder()..color = _c(0xFFC56B);
    ring.withTransform(Matrix4.diagonal3Values(1, 0.06, 1),
        () => ring.torus(Vector3.zero(), 4.3, 0.55, segments: 56, sides: 6));
    ring.withTransform(Matrix4.diagonal3Values(1, 0.06, 1),
        () => ring.torus(Vector3.zero(), 5.4, 0.22, segments: 56, sides: 6, color: _c(0xFF8FB8)));
    _ringE = scene.add(ring.build(),
        rotation: Quaternion.axisAngle(Vector3(1, 0, 0.3).normalized(), 0.42),
        surface: Surface(specular: 0.8, shininess: 40, reflectivity: 0.4, doubleSided: true));
    final moon = (MeshBuilder()..sphere(Vector3.zero(), 1, segments: 12, rings: 8)).build();
    for (final (hex, size) in <(int, double)>[(0xFF7AD9, 0.42), (0xEDEBFF, 0.3), (0x8CFFB5, 0.22)]) {
      _moons.add(scene.add(moon,
          scale: Vector3.all(size),
          tint: _c(hex),
          surface: Surface(specular: 0.6, shininess: 30)));
    }
  }

  // --- 2. A garden of primitives, one material each.
  final List<Entity> _shapes = <Entity>[];
  void _garden() {
    const cx = 20.0;
    // Two stacked discs, each on its own layer: their big cap fans would
    // otherwise interleave in the depth sort.
    final base = MeshBuilder()..color = _c(0x12313B);
    base.cylinder(Vector3(0, -1.75, 0), 5.2, 0.3, segments: 48);
    scene.add(base.build(),
        position: Vector3(cx, 0, 0),
        surface: Surface(specular: 0.4, shininess: 30, reflectivity: 0.2, layer: -2));
    final top = MeshBuilder()..color = _c(0x1A4A57);
    top.cylinder(Vector3(0, -1.5, 0), 4.6, 0.2, segments: 48);
    scene.add(top.build(),
        position: Vector3(cx, 0, 0),
        surface: Surface(specular: 0.4, shininess: 30, reflectivity: 0.2, layer: -1));

    final meshes = <(Mesh, Surface)>[
      (
        (MeshBuilder()..color = _c(0xFF6B8B)..torus(Vector3.zero(), 0.8, 0.32, axis: Vector3(0, 0, 1))).build(),
        Surface(specular: 0.9, shininess: 60, reflectivity: 0.35)
      ),
      (
        (MeshBuilder()
              ..color = _c(0xF2F4FF)
              ..lathe(<Vector2>[
                Vector2(0.001, -1.0), Vector2(0.55, -1.0), Vector2(0.75, -0.5), Vector2(0.4, 0.15),
                Vector2(0.3, 0.6), Vector2(0.5, 1.0), Vector2(0.44, 1.0), Vector2(0.22, 0.6),
              ], segments: 28))
            .build(),
        Surface(specular: 1, shininess: 90, reflectivity: 0.8, doubleSided: true)
      ),
      (
        (MeshBuilder()
              ..color = _c(0x35E0C8)
              ..maxEdge = 0.25
              ..roundedBox(Vector3.zero(), Vector3.all(1.5), 0.3, steps: 4))
            .build(),
        // A quilted face: a normal map (bumps without triangles), with a
        // roughness map that makes the seams matte, and glowing seams.
        Surface(
          specular: 0.8,
          shininess: 60,
          reflectivity: 0.35,
          normalMap: _quilt,
          normalScale: 1.4,
          roughnessMap: _quiltRough,
          emissiveMap: _quiltGlow,
          emissiveMapStrength: 0.9,
        )
      ),
      (
        (MeshBuilder()..color = _c(0xFFD166)..sphere(Vector3.zero(), 0.9)).build(),
        Surface(emissive: 0.75, specular: 0.2)
      ),
      (
        (MeshBuilder()
              ..color = _c(0x8FA8FF, 0.5)
              ..cylinder(Vector3.zero(), 0.85, 1.7, radiusTop: 0, segments: 6, smooth: false))
            .build(),
        Surface(specular: 1, shininess: 80, reflectivity: 0.9, doubleSided: true, castsShadow: false)
      ),
    ];
    for (int i = 0; i < meshes.length; i++) {
      final a = 2 * math.pi * i / meshes.length;
      _shapes.add(scene.add(meshes[i].$1,
          position: Vector3(cx + math.cos(a) * 3.2, 0, math.sin(a) * 3.2),
          surface: meshes[i].$2));
    }
  }

  // --- 3. A field of pillars that ripples.
  // A 32 x 32 field of pillars, all one instanced batch.
  static const int _n = 32;
  late final InstancedMesh _pillars;
  void _waves() {
    final mesh = (MeshBuilder()..cylinder(Vector3(0, 0.5, 0), 0.5, 1, segments: 6, smooth: false)).build();
    _pillars = InstancedMesh(mesh, capacity: _n * _n);
    for (int k = 0; k < _n * _n; k++) {
      _pillars.addAt(Vector3.zero());
    }
    final e = scene.group();
    scene.world
      ..addComponent(e, _pillars)
      ..addComponent(e, Surface(specular: 0.6, shininess: 30, reflectivity: 0.2));
  }


  // --- 4. A valley under a low sun (set well clear of the pillar field:
  // with a depth buffer, overlapping set pieces really do intersect).
  late final Entity _sun;
  void _valley() {
    double h(double x, double z) {
      final ridge = math.pow((z.abs() / 9).clamp(0.0, 1.4), 2) * 3.6;
      return ridge + 0.5 * math.sin(x * 0.5) * math.cos(z * 0.45) + 0.22 * math.sin(x * 1.3 + z) - 1.9;
    }

    final b = MeshBuilder();
    b.grid(40, 26, 54, 36, height: h, smooth: false, colorAt: (x, y, z) {
      final t = ((y + 2.2) / 6).clamp(0.0, 1.0);
      if (t < 0.08) return _c(0x2B6C8F); // river
      if (t < 0.4) return _mix(_c(0x3F8F5B), _c(0xC9A25B), (t - 0.08) / 0.32);
      if (t < 0.75) return _mix(_c(0xC9A25B), _c(0x8A5A44), (t - 0.4) / 0.35);
      return _mix(_c(0x8A5A44), _c(0xFFF4EA), (t - 0.75) / 0.25);
    });
    scene.add(b.build(),
        position: Vector3(84, 0, 0),
        surface: Surface(specular: 0.15, shininess: 12, layer: -2));
    _sun = scene.add((MeshBuilder()..sphere(Vector3.zero(), 2.4, segments: 20, rings: 12)).build(),
        position: Vector3(90, 5.5, -19),
        tint: _c(0xFFB36B),
        surface: Surface(unlit: true, layer: -4, castsShadow: false));
    // A few floating monoliths over the river.
    final stone = (MeshBuilder()..color = _c(0xEDEBFF)..roundedBox(Vector3.zero(), Vector3(0.7, 2.2, 0.7), 0.12)).build();
    for (int i = 0; i < 5; i++) {
      _shapes.add(scene.add(stone,
          position: Vector3(76 + i * 4.0, 0.9 + (i.isEven ? 0.5 : 0), (i - 2) * 0.9),
          surface: Surface(specular: 0.9, shininess: 70, reflectivity: 0.6)));
    }
  }

  /// Advance the animation and aim the camera for scroll position
  /// [progress] (0 = first section, kStops.length - 1 = last). [pointer] is
  /// the mouse offset from the middle of the page, each axis in -1..1.
  /// [sideShift] is 1 on a wide page (subject beside the text) and 0 on a
  /// narrow one (subject above the text, further away).
  void update(double dt, double progress, Vector2 pointer, {double sideShift = 1}) {
    _time += dt;
    final t = _time;

    // Camera: ease between the two nearest stops.
    final i = progress.floor().clamp(0, kStops.length - 2);
    var f = (progress - i).clamp(0.0, 1.0);
    f = f * f * (3 - 2 * f);
    final a = kStops[i], b = kStops[i + 1];
    double lerp(double x, double y) => x + (y - x) * f;
    final yaw = lerp(a.yaw, b.yaw);
    final distance = lerp(a.distance, b.distance);
    // Slide the subject off-centre, away from the text: sections alternate
    // text left / text right, and the last one is centred.
    double sideOf(int k) => k >= kStops.length - 1 ? 0 : (k.isEven ? -1 : 1);
    final side = lerp(sideOf(i), sideOf(i + 1)) * sideShift * distance * 0.19;
    orbit
      ..target = Vector3(lerp(a.target[0], b.target[0]) + math.cos(yaw) * side,
          lerp(a.target[1], b.target[1]) - (1 - sideShift) * distance * 0.1, -math.sin(yaw) * side)
      ..yaw = yaw + pointer.x * -0.18 + math.sin(t * 0.15) * 0.06
      ..pitch = lerp(a.pitch, b.pitch) + pointer.y * 0.08
      ..distance = distance * (1 + (1 - sideShift) * 0.5);
    if (!_started) {
      _started = true;
      orbit.snap();
    }
    final top = _mix(_c(a.skyTop), _c(b.skyTop), f);
    final bottom = _mix(_c(a.skyBottom), _c(b.skyBottom), f);
    skyTop = top;
    skyBottom = bottom;
    scene.device.fogColor = Vector3(
        (top.x + bottom.x) / 2, (top.y + bottom.y) / 2, (top.z + bottom.z) / 2);

    // Planet.
    scene.setRotation(_planetE, Quaternion.axisAngle(Vector3(0.2, 1, 0).normalized(), t * 0.25));
    scene.setRotation(
        _ringE,
        Quaternion.axisAngle(Vector3(1, 0, 0.3).normalized(), 0.42) *
            Quaternion.axisAngle(Vector3(0, 1, 0), t * 0.1));
    for (int k = 0; k < _moons.length; k++) {
      final r = 5.2 + k * 1.5, w = 0.5 - k * 0.11, ph = k * 2.1;
      scene.setPosition(_moons[k],
          Vector3(math.cos(t * w + ph) * r, math.sin(t * w * 1.3 + ph) * 1.2, math.sin(t * w + ph) * r));
    }
    // Stars twinkle.
    for (int k = 0; k < _starCount; k++) {
      final tw = 0.55 + 0.45 * math.sin(t * (0.6 + (k % 7) * 0.23) + k);
      _tint.setValues(tw, tw, tw, 1);
      _stars.setTint(k, _tint);
    }
    // Garden shapes tumble and bob.
    for (int k = 0; k < _shapes.length; k++) {
      final e = _shapes[k];
      final p = scene.transformOf(e).position;
      final baseY = k < 5 ? 0.0 : 0.9 + (k.isEven ? 0.5 : 0);
      scene.setPosition(e, Vector3(p.x, baseY + math.sin(t * 0.9 + k * 1.3) * 0.28, p.z));
      scene.setRotation(
          e,
          Quaternion.axisAngle(Vector3(0, 1, 0), t * (0.5 + k * 0.07)) *
              Quaternion.axisAngle(Vector3(1, 0, 0), k < 5 ? t * 0.3 + k : 0));
    }
    // Pillars ripple out from a wandering centre.
    final ox = math.sin(t * 0.3) * 3, oz = math.cos(t * 0.23) * 3;
    for (int j = 0; j < _n; j++) {
      for (int i2 = 0; i2 < _n; i2++) {
        final x = (i2 - (_n - 1) / 2) * 0.45, z = (j - (_n - 1) / 2) * 0.45;
        final d = math.sqrt((x - ox) * (x - ox) + (z - oz) * (z - oz));
        final hgt = 1.3 + math.sin(d * 0.9 - t * 2.2) * 0.9 + math.sin(x * 0.7 + t) * 0.25;
        final k = j * _n + i2;
        _place.setFromTranslationRotationScale(
            Vector3(40 + x, -2.2, z), Quaternion.identity(), Vector3(0.38, hgt.clamp(0.15, 4), 0.38));
        _pillars.setTransform(k, _place);
        final u = ((hgt - 0.3) / 2.2).clamp(0.0, 1.0);
        _pillars.setTint(k, _mix(_c(0x5B2BFF), _c(0xFF6BD0), u)..w = 1);
      }
    }
    scene.setPosition(_sun, Vector3(90, 5.5 + math.sin(t * 0.2) * 0.4, -19));
  }

  Vector4 skyTop = _c(0x070B1F), skyBottom = _c(0x1B1145);
  final Matrix4 _place = Matrix4.identity();
  final Vector4 _tint = Vector4.zero();
}

// Pillow-shaped cells, four to a face, with grooves between them.
double _cell(double u, double v) {
  final x = (u * 4) % 1, y = (v * 4) % 1;
  return math.sin(x * math.pi) * math.sin(y * math.pi);
}

final ImageTexture _quilt = ImageTexture.normalFromHeight(128, (u, v) => math.sqrt(_cell(u, v)) * 0.03);

ImageTexture _mapFrom(int size, List<int> Function(double groove) rgb) {
  final px = Uint8List(size * size * 4);
  for (int y = 0; y < size; y++) {
    for (int x = 0; x < size; x++) {
      // 1 deep in a groove, 0 on a cushion.
      final groove = (1 - _cell(x / size, y / size) * 6).clamp(0.0, 1.0);
      final c = rgb(groove);
      final o = (y * size + x) * 4;
      px.setRange(o, o + 4, <int>[c[0], c[1], c[2], 255]);
    }
  }
  return ImageTexture(size, size, px);
}

// Roughness in green: grooves matte, cushions glossy.
final ImageTexture _quiltRough = _mapFrom(128, (g) => <int>[0, (40 + g * 215).round(), 0]);

// The grooves glow cyan.
final ImageTexture _quiltGlow = _mapFrom(128, (g) => <int>[0, (g * 200).round(), (g * 255).round()]);

Vector4 _mix(Vector4 a, Vector4 b, double t) => Vector4(
    a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t, a.w + (b.w - a.w) * t);
