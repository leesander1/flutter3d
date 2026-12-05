/// The landing page's 3D world: set pieces along a line, built from the
/// Showroom's models, and a camera that flies between them as the page
/// scrolls.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter3d_engine/flutter3d.dart';
// ignore: implementation_imports
import 'package:showroom/src/carnival.dart';
// ignore: implementation_imports
import 'package:showroom/src/escalade.dart';
// ignore: implementation_imports
import 'package:showroom/src/fighter_jet.dart';
// ignore: implementation_imports
import 'package:showroom/src/fire_truck.dart';
// ignore: implementation_imports
import 'package:showroom/src/helicopter.dart';

Vector4 _c(int hex, [double a = 1]) =>
    Vector4(((hex >> 16) & 0xFF) / 255, ((hex >> 8) & 0xFF) / 255, (hex & 0xFF) / 255, a);

Vector4 _mix(Vector4 a, Vector4 b, double t) => a + (b - a) * t;

/// A camera pose and the sky behind it.
class Stop {
  const Stop(this.x, this.y, this.yaw, this.pitch, this.distance, this.skyTop, this.skyBottom);
  final double x, y, yaw, pitch, distance;
  final int skyTop, skyBottom;
}

/// One per page section.
const List<Stop> kStops = <Stop>[
  Stop(0, 2.4, 0.95, 0.12, 40, 0x060A18, 0x16203F), // the jet
  Stop(44, 1.4, -0.55, 0.3, 40, 0x07101C, 0x103447), // models from code
  Stop(88, 1.8, 0.6, 0.38, 34, 0x0C0A1E, 0x33204F), // physics
  Stop(132, 3.2, -0.35, 0.16, 36, 0x150A14, 0x4A2028), // lights & materials
  Stop(66, 2, 0.5, 0.7, 130, 0x060A18, 0x16203F), // everything
];

class HomeWorld {
  HomeWorld() {
    scene = Scene3D(
      camera: Camera(fovDegrees: 34, near: 0.3, far: 600),
      ambient: 0.38,
      lights: <Light>[
        Light.directional(direction: Vector3(0.5, 0.8, 0.45), intensity: 0.7),
        Light.directional(direction: Vector3(-0.7, 0.25, -0.4), color: _c(0x7AA2FF), intensity: 0.4),
        Light.directional(direction: Vector3(0.15, 0.3, -0.9), color: _c(0xFFA36B), intensity: 0.25),
        _heliLamp,
        _orbLamp,
      ],
    );
    scene.minPixelScale = 2;
    scene.device
      ..groundColor = Vector3(0.3, 0.32, 0.45)
      ..envSky = Vector3(0.5, 0.6, 0.95)
      ..envHorizon = Vector3(0.9, 0.85, 1)
      ..envGround = Vector3(0.05, 0.05, 0.1)
      ..shadowPlaneY = 0
      ..shadowDirection = Vector3(-0.35, -1, -0.3)
      ..shadowOpacity = 0.5
      ..shadowBlur = 6
      ..shadowMaps = true
      ..shadowExtent = 16
      ..postEffects = PostEffects(bloom: 0.35, bloomThreshold: 0.9, vignette: 0.3);
    scene.world.systems.add(PhysicsSystem());

    _floor();
    _jetPad();
    _carLoop();
    _cratePile();
    _lightsSet();

    orbit
      ..snap()
      ..update(scene.camera, 0);
  }

  late final Scene3D scene;
  final OrbitController orbit = OrbitController(damping: 3);
  final math.Random _rng = math.Random(11);
  double _time = 0;
  bool _started = false;

  /// The sky colours for the page to paint behind the scene.
  Vector4 skyTop = _c(0x060A18), skyBottom = _c(0x16203F);

  // ------------------------------------------------------------ the floor

  static final Vector4 _gridTint = _c(0x1B2A4D);

  void _floor() {
    scene.add(
      (MeshBuilder(color: _c(0x0B1122))..box(Vector3(66, -0.05, 0), Vector3(420, 0.1, 160))).build(),
      surface: Surface(specular: 0.35, shininess: 30, reflectivity: 0.18, layer: -3, castsShadow: false),
    );
    // Faint glowing grid lines, every one of them in one instanced draw.
    final line = (MeshBuilder()..box(Vector3.zero(), Vector3(1, 0.02, 0.06))).build();
    final grid = InstancedMesh(line, capacity: 200);
    for (int i = -40; i <= 40; i++) {
      grid.addAt(Vector3(66, 0.005, i * 2.0), scale: Vector3(300, 1, 1), tint: _gridTint);
    }
    for (int i = -60; i <= 60; i++) {
      grid.addAt(Vector3(66 + i * 2.0, 0.005, 0),
          rotation: Quaternion.axisAngle(Vector3(0, 1, 0), math.pi / 2), scale: Vector3(160, 1, 1), tint: _gridTint);
    }
    final e = scene.group();
    scene.world
      ..addComponent(e, grid)
      ..addComponent(e, Surface(unlit: true, castsShadow: false, layer: -2));
  }

  // ------------------------------------------------------------ 0. the jet

  late final FighterJet _jet;

  void _jetPad() {
    scene.add(
      (MeshBuilder(color: _c(0x141C33))..cylinder(Vector3(0, 0.02, 0), 11, 0.04, segments: 64)).build(),
      surface: Surface(specular: 0.6, shininess: 50, reflectivity: 0.3, layer: -1, castsShadow: false),
    );
    _jet = FighterJet(scene)..build();
    scene.setRotation(_jet.root, Quaternion.axisAngle(Vector3(0, 1, 0), -0.5));
    _jet.afterburner(true);
  }

  // --------------------------------------------- 1. models built in code

  late final FireTruck _truck;
  final List<(Vehicle, double radius, double speed, double phase)> _cars = <(Vehicle, double, double, double)>[];

  void _carLoop() {
    _truck = FireTruck(scene)..build();
    scene
      ..setPosition(_truck.root, Vector3(44, 0, 0))
      ..setRotation(_truck.root, Quaternion.axisAngle(Vector3(0, 1, 0), 2.3));
    _cars
      ..add(((Escalade(scene)..build()), 10.5, 3.2, 0))
      ..add(((Carnival(scene)..build()), 10.5, 3.2, math.pi));
  }

  void _driveCars(double dt) {
    for (final (car, r, speed, phase) in _cars) {
      final a = phase + _time * speed / r;
      scene
        ..setPosition(car.root, Vector3(44 + math.cos(a) * r, 0, math.sin(a) * r))
        // Heading along the circle: +z is the car's forward.
        ..setRotation(car.root, Quaternion.axisAngle(Vector3(0, 1, 0), math.atan2(-math.sin(a), math.cos(a))));
      car
        ..drive(speed * dt, steerAngle: -0.28)
        ..tick(dt);
    }
    _truck.tick(dt);
  }

  // ------------------------------------------------------------ 2. physics

  final List<RigidBody> _bodies = <RigidBody>[];
  double _dropClock = 0;

  void _cratePile() {
    final crate = (MeshBuilder()..roundedBox(Vector3.zero(), Vector3.all(1), 0.08)).build();
    final ball = (MeshBuilder()..sphere(Vector3.zero(), 0.5, segments: 20, rings: 14)).build();
    const colours = <int>[0xFFA36B, 0x6FE3FF, 0xFF7AD9, 0xE8EDF7, 0x8CFFB5];
    for (int i = 0; i < 46; i++) {
      final round = i % 4 == 0;
      final size = 0.7 + _rng.nextDouble() * 0.7;
      final body = RigidBody(
        size: Vector3.all(size),
        radius: round ? size / 2 : null,
        restitution: 0.3,
      );
      _respawn(body, high: true);
      _bodies.add(body);
      final e = scene.world.spawn();
      scene.world
        ..addComponent(e, body)
        ..addComponent(e, MeshRender(round ? ball : crate, tint: _c(colours[i % colours.length])))
        ..addComponent(e, Surface(specular: 0.5, shininess: 30));
    }
  }

  int _next = 0;

  void _respawn(RigidBody b, {bool high = false}) {
    double r() => _rng.nextDouble() - 0.5;
    b.position.setValues(88 + r() * 3.5, (high ? 4 + _rng.nextDouble() * 40 : 9 + _rng.nextDouble() * 3), r() * 3.5);
    b.previousPosition.setFrom(b.position);
    b.velocity.setZero();
    b.angularVelocity.setValues(r() * 4, r() * 4, r() * 4);
    b.rotation.setAxisAngle(Vector3(r(), r(), r())..normalize(), r() * 6);
    b.previousRotation.setFrom(b.rotation);
    b.sleeping = false;
  }

  double _owed = 0;

  void _stepPhysics(double dt) {
    // Keep it raining: every so often the oldest body jumps back up top.
    _dropClock += dt;
    if (_dropClock > 0.35) {
      _dropClock = 0;
      _respawn(_bodies[_next]);
      _next = (_next + 1) % _bodies.length;
    }
    // A ball that rolls away from the pile (towards the cars, which are not
    // physics bodies and so can't stop it) drops back in from the top.
    for (final b in _bodies) {
      final dx = b.position.x - 88, dz = b.position.z;
      if (dx * dx + dz * dz > 9 * 9 || b.position.y < -5) _respawn(b);
    }
    const step = 1 / 30;
    _owed = math.min(_owed + dt, step * 4);
    while (_owed >= step) {
      _owed -= step;
      scene.world.tick(step);
    }
  }

  // ------------------------------------------- 3. lights and materials

  late final Helicopter _heli;
  final Light _heliLamp = Light.point(position: Vector3(132, 2, 0), color: _c(0xFF7AD9), intensity: 1.2, radius: 9);
  final Light _orbLamp = Light.point(position: Vector3(132, 1, 4), color: _c(0x6FE3FF), intensity: 1.2, radius: 9);
  final List<Entity> _orbs = <Entity>[];

  void _lightsSet() {
    _heli = Helicopter(scene)..build();
    _heli.rotorRate = 12;
    final ball = (MeshBuilder()..sphere(Vector3.zero(), 0.7, segments: 28, rings: 18)).build();
    final looks = <(int, Surface)>[
      (0xE8EDF7, Surface(specular: 1, shininess: 120, reflectivity: 0.9)),
      (0xFF7AD9, Surface(emissive: 1)),
      (0x6FE3FF, Surface(specular: 0.9, shininess: 70)),
      (0xFFA36B, Surface(emissive: 1)),
      (0x8CFFB5, Surface(specular: 0.2, shininess: 4)),
      (0xFFD580, Surface(specular: 1, shininess: 140, reflectivity: 0.7)),
    ];
    for (final (hex, s) in looks) {
      _orbs.add(scene.add(ball, tint: _c(hex), surface: s));
    }
  }

  void _animateLights(double t, double dt) {
    final hover = 3.4 + math.sin(t * 0.9) * 0.35;
    scene
      ..setPosition(_heli.root, Vector3(132, hover, 0))
      ..setRotation(
          _heli.root,
          Quaternion.axisAngle(Vector3(0, 1, 0), 0.6 + math.sin(t * 0.25) * 0.5) *
              Quaternion.axisAngle(Vector3(1, 0, 0), 0.06 + math.sin(t * 0.7) * 0.03));
    _heli.tick(dt);
    for (int k = 0; k < _orbs.length; k++) {
      final a = t * 0.45 + k * 2 * math.pi / _orbs.length;
      scene.setPosition(_orbs[k], Vector3(132 + math.cos(a) * 7.5, 1 + math.sin(t * 1.3 + k) * 0.4, math.sin(a) * 7.5));
    }
    _heliLamp.position.setValues(132 + math.cos(t * 0.7) * 5, 1.5, math.sin(t * 0.7) * 5);
    _orbLamp.position.setValues(132 + math.cos(-t * 0.5 + 2) * 6, 2.2, math.sin(-t * 0.5 + 2) * 6);
  }

  // ------------------------------------------------------------- update

  /// Advance everything and aim the camera for scroll position [progress]
  /// (0 = first section, kStops.length - 1 = last). [pointer] is the mouse
  /// offset from the page's middle, each axis -1..1; [sideShift] is 1 when
  /// the text sits beside the subject and 0 when it sits over it.
  void update(double dt, double progress, Vector2 pointer, {double sideShift = 1}) {
    dt = math.min(dt, 0.05);
    _time += dt;
    final t = _time;

    final i = progress.floor().clamp(0, kStops.length - 2);
    var f = (progress - i).clamp(0.0, 1.0);
    f = f * f * (3 - 2 * f);
    final a = kStops[i], b = kStops[i + 1];
    double lerp(double x, double y) => x + (y - x) * f;
    final yaw = lerp(a.yaw, b.yaw) + t * 0.025;
    final distance = lerp(a.distance, b.distance);
    // Slide the subject away from the text: sections alternate text left
    // and right, and the last one is centred.
    double sideOf(int k) => k >= kStops.length - 1 ? 0 : (k.isEven ? -1 : 1);
    final side = lerp(sideOf(i), sideOf(i + 1)) * sideShift * distance * 0.22;
    // On a phone the text sits low over the scene: lower the aim so the
    // subject rides in the top half of the screen.
    final lift = (1 - sideShift) * distance * 0.2;
    final target = Vector3(lerp(a.x, b.x) + math.cos(yaw) * side, lerp(a.y, b.y) - lift, -math.sin(yaw) * side);
    orbit
      ..target = target
      ..yaw = yaw + pointer.x * -0.15
      ..pitch = lerp(a.pitch, b.pitch) + pointer.y * 0.06
      ..distance = distance * (1 + (1 - sideShift) * 0.45);
    if (!_started) {
      _started = true;
      orbit.snap();
    }

    final top = _mix(_c(a.skyTop), _c(b.skyTop), f);
    final bottom = _mix(_c(a.skyBottom), _c(b.skyBottom), f);
    skyTop = top;
    skyBottom = bottom;
    scene.device
      ..fogColor = Vector3(bottom.x, bottom.y, bottom.z)
      ..fogStart = distance * 1.1
      ..fogEnd = distance * 3.2
      ..shadowCenter = Vector3(lerp(a.x, b.x), 0, 0)
      ..shadowExtent = math.min(16 + distance * 0.2, 40);

    _jet.tick(dt);
    _driveCars(dt);
    _stepPhysics(dt);
    _animateLights(t, dt);
  }
}
