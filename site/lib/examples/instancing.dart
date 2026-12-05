// Instancing: 4,096 pillars in a single draw call. Each copy has its own
// transform and tint, rewritten every frame to make a ripple.
import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

class Instancing {
  Instancing() {
    final pillar = (MeshBuilder()..box(Vector3(0, 0.5, 0), Vector3(0.9, 1, 0.9))).build();
    field = InstancedMesh(pillar, capacity: n * n);
    for (int i = 0; i < n * n; i++) {
      field.addAt(Vector3.zero());
    }
    // One entity holds the whole batch.
    final e = scene.group();
    scene.world
      ..addComponent(e, field)
      ..addComponent(e, Surface(specular: 0.6, shininess: 30));
  }

  static const int n = 64;
  late final InstancedMesh field;

  final Scene3D scene = Scene3D(
    camera: Camera(fovDegrees: 40, far: 300),
    ambient: 0.35,
    lights: <Light>[
      Light.directional(direction: Vector3(0.4, 0.9, 0.3), intensity: 0.7),
      Light.directional(direction: Vector3(-0.6, 0.3, -0.5), color: Vector4(1, 0.5, 0.85, 1), intensity: 0.35),
    ],
  );

  final OrbitController orbit = OrbitController(distance: 70, pitch: 0.6, yaw: 0.7, maxDistance: 140);

  double _t = 0;

  void tick(double dt) {
    _t += dt;
    for (int z = 0; z < n; z++) {
      for (int x = 0; x < n; x++) {
        final px = x - n / 2, pz = z - n / 2;
        final d = math.sqrt(px * px + pz * pz);
        final h = 1 + 4 * (0.5 + 0.5 * math.sin(d * 0.35 - _t * 2.2));
        final m = Matrix4.translationValues(px, 0, pz)..scaleByDouble(1, h, 1, 1);
        final k = z * n + x;
        field
          ..setTransform(k, m)
          ..setTint(k, Vector4(0.25 + h / 10, 0.55 + h / 14, 1, 1));
      }
    }
  }
}
