// Particles: a campfire. Each emitter is a component on an entity; it spawns,
// moves and fades its own particles, and the scene draws them as soft
// billboards.
import 'dart:math' as math;

import 'package:flutter3d/flutter3d.dart';

class Campfire {
  Campfire() {
    scene.add(
      (MeshBuilder(color: Vector4(0.1, 0.12, 0.18, 1))..cylinder(Vector3(0, -0.1, 0), 6, 0.2, segments: 48)).build(),
      surface: Surface(specular: 0.1, layer: -1, castsShadow: false),
    );
    // A ring of stones and a few crossed logs.
    final stone = (MeshBuilder(color: Vector4(0.45, 0.47, 0.55, 1))..sphere(Vector3.zero(), 0.28, segments: 8, rings: 6)).build();
    for (int i = 0; i < 10; i++) {
      final a = i / 10 * 2 * math.pi;
      scene.add(stone, position: Vector3(math.cos(a) * 1.1, 0.08, math.sin(a) * 1.1), scale: Vector3(1, 0.7, 1));
    }
    final log = (MeshBuilder(color: Vector4(0.42, 0.26, 0.16, 1))
          ..cylinder(Vector3.zero(), 0.12, 1.6, axis: Vector3(1, 0, 0), segments: 10))
        .build();
    for (int i = 0; i < 3; i++) {
      scene.add(log,
          position: Vector3(0, 0.15 + i * 0.06, 0), rotation: Quaternion.axisAngle(Vector3(0, 1, 0), i * math.pi / 3));
    }

    final fire = scene.group(position: Vector3(0, 0.3, 0));
    scene.world
      ..addComponent(
        fire,
        ParticleEmitter(
          rate: 90,
          lifetime: 0.9,
          maxParticles: 160,
          velocity: Vector3(0, 1.8, 0),
          spread: Vector3(0.35, 0.4, 0.35),
          area: Vector3(0.5, 0, 0.5),
          startSize: 0.5,
          endSize: 0.1,
          startColor: Vector4(1, 0.75, 0.3, 0.95),
          endColor: Vector4(1, 0.2, 0.05, 0),
        ),
      )
      ..addComponent(scene.group(position: Vector3(0, 1.4, 0)), smoke);
  }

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

  late final Light glow = Light.point(position: Vector3(0, 0.8, 0), color: Vector4(1, 0.55, 0.25, 1), intensity: 1.6, radius: 6);

  late final Scene3D scene = Scene3D(
    camera: Camera(fovDegrees: 40),
    ambient: 0.18,
    lights: <Light>[Light.directional(direction: Vector3(-0.3, 0.6, -0.5), color: Vector4(0.5, 0.6, 1, 1), intensity: 0.3), glow],
  );

  final OrbitController orbit = OrbitController(target: Vector3(0, 0.8, 0), distance: 7, pitch: 0.3);

  final math.Random _random = math.Random(9);

  List<({String label, void Function() run})> get actions => <({String label, void Function() run})>[
        (label: smoke.emitting ? 'Put out the smoke' : 'Let it smoke', run: () => smoke.emitting = !smoke.emitting),
        (label: 'Throw on a log', run: () => smoke.burst(30, Vector3(0, 1.4, 0))),
      ];

  void tick(double dt) {
    // The firelight flickers.
    final k = 0.8 + _random.nextDouble() * 0.4;
    glow.color.setValues(k, 0.55 * k, 0.25 * k, 1);
  }
}
