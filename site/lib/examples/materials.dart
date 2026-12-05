// Surfaces and lights: the same sphere six ways, lit by a moving point light
// and a spot light, with a normal-mapped floor.
import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

class Materials {
  Materials() {
    scene.device
      ..envSky = Vector3(0.55, 0.65, 1)
      ..envHorizon = Vector3(0.9, 0.85, 1)
      ..envGround = Vector3(0.08, 0.06, 0.14)
      ..postEffects = PostEffects(bloom: 0.5, vignette: 0.25);

    // A tiled floor: a normal map adds bumps without adding triangles.
    final tiles = ImageTexture.normalFromHeight(128, (u, v) {
      final gx = (u * 4 % 1 - 0.5).abs(), gy = (v * 4 % 1 - 0.5).abs();
      return math.max(gx, gy) > 0.46 ? 0.0 : 0.02;
    });
    scene.add(
      (MeshBuilder(color: Vector4(0.16, 0.18, 0.26, 1))..box(Vector3(0, -0.05, 0), Vector3(14, 0.1, 8))).build(),
      surface: Surface(specular: 0.6, shininess: 40, reflectivity: 0.25, normalMap: tiles, uvScaleU: 3, uvScaleV: 2),
    );

    final ball = (MeshBuilder()..sphere(Vector3.zero(), 0.8, segments: 32, rings: 20)).build();
    final looks = <(int, Surface)>[
      (0xFFE8EDF7, Surface(specular: 0, shininess: 1)), // matte
      (0xFF6FE3FF, Surface(specular: 0.9, shininess: 80)), // glossy
      (0xFFFFC56B, Surface(specular: 1, shininess: 120, reflectivity: 0.85)), // mirror-like
      (0xFFFF7AD9, Surface(emissive: 0.9)), // glowing
      (0xFF8CFFB5, Surface(texture: ImageTexture.checker(cells: 6, b: 0xFF2A6B4A))), // textured
      (0xFF9AA6BF, Surface(unlit: true)), // ignores lights
    ];
    for (int i = 0; i < looks.length; i++) {
      final (hex, surface) = looks[i];
      scene.add(ball,
          position: Vector3(-5 + i * 2.0, 0.8, 0),
          tint: Vector4(((hex >> 16) & 255) / 255, ((hex >> 8) & 255) / 255, (hex & 255) / 255, 1),
          surface: surface);
    }
  }

  final Light lamp = Light.point(position: Vector3(0, 2.5, 2), color: Vector4(1, 0.7, 0.45, 1), intensity: 1.4, radius: 7);

  late final Scene3D scene = Scene3D(
    camera: Camera(fovDegrees: 40),
    ambient: 0.25,
    lights: <Light>[
      Light.directional(direction: Vector3(0.3, 0.8, 0.6), intensity: 0.5),
      lamp,
      Light.spot(
        position: Vector3(-3, 5, 2),
        direction: Vector3(0.4, -1, -0.3),
        innerAngle: 0.25,
        outerAngle: 0.45,
        color: Vector4(0.5, 0.8, 1, 1),
        intensity: 1.2,
        radius: 12,
      ),
    ],
  );

  final OrbitController orbit = OrbitController(target: Vector3(0, 0.6, 0), distance: 16, pitch: 0.32, yaw: 0.2);

  double _t = 0;

  void tick(double dt) {
    _t += dt;
    // Sweep the warm point light back and forth over the row.
    lamp.position.setValues(math.sin(_t * 0.8) * 5.5, 2.2, 1.6);
  }
}
