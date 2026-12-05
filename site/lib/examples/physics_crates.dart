// Rigid bodies: crates and balls tumble onto the ground and pile up. The
// physics runs at a fixed 20 ticks a second, however fast frames arrive.
import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

class PhysicsCrates {
  PhysicsCrates() {
    scene.device
      ..shadowPlaneY = 0
      ..shadowDirection = Vector3(-0.4, -1, -0.3)
      ..shadowOpacity = 0.45
      ..shadowMaps = true
      ..shadowCenter = Vector3(0, 1, 0)
      ..shadowExtent = 8;
    scene.world.systems.add(PhysicsSystem());
    scene.add(
      (MeshBuilder(color: Vector4(0.13, 0.16, 0.24, 1))..box(Vector3(0, -0.05, 0), Vector3(14, 0.1, 14))).build(),
      surface: Surface(specular: 0.2, castsShadow: false, layer: -1),
    );
    for (int i = 0; i < 18; i++) {
      drop();
    }
  }

  final Scene3D scene = Scene3D(
    camera: Camera(fovDegrees: 40),
    ambient: 0.4,
    lights: <Light>[Light.directional(direction: Vector3(0.4, 1, 0.3), intensity: 0.8)],
  );

  final OrbitController orbit = OrbitController(target: Vector3(0, 1, 0), distance: 15, pitch: 0.45);

  final math.Random _random = math.Random(3);

  // A body's size scales its mesh, so the meshes are unit sized.
  final Mesh _crate = (MeshBuilder(color: Vector4(0.95, 0.64, 0.35, 1))
        ..roundedBox(Vector3.zero(), Vector3.all(1), 0.08))
      .build();
  final Mesh _ball = (MeshBuilder(color: Vector4(0.44, 0.89, 1, 1))..sphere(Vector3.zero(), 0.5)).build();

  /// Drop one crate or ball from above, spinning.
  void drop() {
    double r() => _random.nextDouble() - 0.5;
    final world = scene.world;
    final e = world.spawn();
    final ball = _random.nextDouble() < 0.3;
    final size = 0.6 + _random.nextDouble() * 0.6;
    world.addComponent(
      e,
      RigidBody(
        position: Vector3(r() * 5, 6 + _random.nextDouble() * 6, r() * 5),
        size: Vector3.all(size), // the render scale too
        radius: ball ? size / 2 : null,
        rotation: Quaternion.axisAngle(Vector3(r(), r(), r())..normalize(), r() * 6),
        angularVelocity: Vector3(r(), r(), r()) * 3,
        restitution: 0.3,
      ),
    );
    world.addComponent(e, MeshRender(ball ? _ball : _crate));
    world.addComponent(e, Surface(specular: 0.4, shininess: 24));
  }

  List<({String label, void Function() run})> get actions => <({String label, void Function() run})>[
        (label: 'Drop 10 more', run: () => List<void>.generate(10, (_) => drop())),
      ];

  double _owed = 0;

  void tick(double dt) {
    const step = 1 / 20;
    _owed = math.min(_owed + dt, step * 5);
    while (_owed >= step) {
      _owed -= step;
      scene.world.tick(step);
    }
  }
}
