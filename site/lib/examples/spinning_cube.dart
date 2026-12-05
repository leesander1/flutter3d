// The smallest flutter3d scene: a camera, a light and a spinning cube.
import 'package:flutter3d_engine/flutter3d.dart';

class SpinningCube {
  SpinningCube() {
    // A unit cube with rounded edges, coloured once for the whole mesh.
    final mesh = (MeshBuilder(color: Vector4(0.44, 0.89, 1, 1))
          ..roundedBox(Vector3.zero(), Vector3.all(1.6), 0.18))
        .build();
    cube = scene.add(mesh, surface: Surface(specular: 0.8, shininess: 48));
  }

  final Scene3D scene = Scene3D(
    camera: Camera(position: Vector3(3, 2.4, 4), lookAt: Vector3.zero()),
    lights: <Light>[
      Light.directional(direction: Vector3(0.4, 0.8, 0.5), intensity: 0.9),
    ],
  );

  /// Drag to orbit, scroll or pinch to zoom.
  final OrbitController orbit = OrbitController(distance: 6, pitch: 0.4);

  late final Entity cube;
  double _angle = 0;

  /// Called every frame with the seconds since the last one.
  void tick(double dt) {
    _angle += dt;
    scene.setRotation(cube, Quaternion.axisAngle(Vector3(0, 1, 0), _angle));
  }
}
