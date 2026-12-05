/// The off-road pages' scene: the truck crawling a red-rock trail.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

import 'gladiator.dart';
import 'studio.dart';
import 'vehicle_state.dart';

/// A terrain patch with a trail loop and the truck posed on it.
class TrailScene {
  TrailScene() {
    scene = Scene3D(
      camera: Camera(fovDegrees: 34, near: 0.3, far: 300),
      ambient: 0.4,
      lights: <Light>[
        Light.directional(
            direction: Vector3(0.55, 0.6, 0.35),
            color: Vector4(1, 0.93, 0.8, 1),
            intensity: 0.7),
        Light.directional(
            direction: Vector3(-0.6, 0.4, -0.5),
            color: Vector4(0.6, 0.7, 1, 1),
            intensity: 0.2),
      ],
    );
    scene.minPixelScale = 2;
    scene.device
      ..groundColor = Vector3(0.55, 0.45, 0.42)
      ..envSky = Vector3(0.45, 0.6, 0.85)
      ..envHorizon = Vector3(1, 0.9, 0.8)
      ..envGround = Vector3(0.25, 0.14, 0.1)
      ..fogColor = Vector3(0.09, 0.075, 0.085)
      ..fogStart = 26
      ..fogEnd = 80
      ..shadowDirection = Vector3(-0.55, -0.6, -0.35)
      ..shadowOpacity = 0.4
      ..shadowBlur = 5;
    scene.add(_terrain(),
        surface: Surface(specular: 0, layer: -2, castsShadow: false));
    truck = Gladiator.build(scene, panelEdge: 0.18);
    // Dust kicked up behind each rear wheel.
    for (final x in <double>[kTrackX, -kTrackX]) {
      final at = scene.group(parent: truck.root, position: Vector3(x, 0.15, -kAxleZ - 0.5));
      final dust = ParticleEmitter(
        rate: 14,
        lifetime: 1.8,
        maxParticles: 60,
        velocity: Vector3(0, 0.5, 0),
        spread: Vector3(0.5, 0.3, 0.5),
        gravity: Vector3(0, 0.25, 0),
        drag: 1.2,
        startSize: 0.35,
        endSize: 1.5,
        startColor: Vector4(0.78, 0.5, 0.36, 0.34),
        endColor: Vector4(0.78, 0.55, 0.42, 0),
        seed: x > 0 ? 11 : 23,
      );
      scene.world.addComponent(at, dust);
      _dust.add(dust);
    }
    plateTexture().then(truck.setPlateTexture);
    _marker = scene.add(_markerMesh(),
        surface: Surface(unlit: true, layer: 2, castsShadow: false));
    scene.setVisible(_marker, false);
    orbit.update(scene.camera, 0);
  }

  late final Scene3D scene;
  late final Gladiator truck;
  late final Entity _marker;
  final OrbitController orbit =
      OrbitController(distance: 15, pitch: 0.3, yaw: 2.4, damping: 2.5);

  /// False: a chase camera on the truck. True: a high map view of the loop.
  bool mapView = false;
  double _orbitTime = 0;
  bool? _shownMap;
  final List<ParticleEmitter> _dust = <ParticleEmitter>[];

  static const double size = 64;

  Mesh _terrain() {
    final b = MeshBuilder();
    b.grid(size, size, 72, 72, height: trailHeight, colorAt: (x, y, z) {
      // Sandstone, lighter on the heights, with the trail worn in darker.
      final t = ((y + 1.9) / 3.8).clamp(0.0, 1.0);
      var r = 0.5 + 0.3 * t, g = 0.26 + 0.2 * t, bl = 0.17 + 0.13 * t;
      final d = (math.sqrt(x * x + z * z) - kTrailRadius).abs();
      if (d < 2.1) {
        final k = (1 - d / 2.1);
        final w = k * k * (3 - 2 * k) * 0.55;
        r += (0.3 - r) * w;
        g += (0.19 - g) * w;
        bl += (0.15 - bl) * w;
      }
      // Fade the edge of the patch into the fog color.
      final edge = math.max(x.abs(), z.abs()) / (size / 2);
      final f = ((edge - 0.72) / 0.28).clamp(0.0, 1.0);
      return Vector4(r + (0.09 - r) * f, g + (0.075 - g) * f,
          bl + (0.085 - bl) * f, 1);
    });
    return b.build();
  }

  Mesh _markerMesh() {
    final b = MeshBuilder()..color = Vector4(0.89, 0.13, 0.17, 1);
    b.cylinder(Vector3(0, 5.2, 0), 0.9, 1.6, radiusTop: 0, segments: 4);
    b.withTransform(Matrix4.diagonal3Values(1, -1, 1),
        () => b.cylinder(Vector3(0, -3.6, 0), 0.9, 1.6, radiusTop: 0, segments: 4));
    return b.build();
  }

  /// Trail waypoints (angle round the loop, name) for the map overlay.
  static const List<(double, String)> waypoints = <(double, String)>[
    (0.4, 'Hell’s Gate'),
    (2.1, 'Devil’s Hot Tub'),
    (3.6, 'The Escalator'),
    (5.2, 'Mickey’s Tub'),
  ];

  Vector3 waypointPosition(double angle) {
    final x = math.cos(angle) * kTrailRadius, z = math.sin(angle) * kTrailRadius;
    return Vector3(x, trailHeight(x, z) + 0.6, z);
  }

  void update(VehicleState s, double dt) {
    _orbitTime += dt;
    truck.drive(s.trailMph * 0.44704 * dt, steerAngle: 0.11);
    truck.setLights(headlights: s.headlights, brake: false);
    truck.topOn = s.topOn;
    truck.wave(s.time, 0.25);
    truck.bedCover = s.bedCover;
    truck.doorsOn = s.doorsOn;
    final q = Quaternion.axisAngle(Vector3(0, 1, 0), s.trailYaw) *
        Quaternion.axisAngle(Vector3(1, 0, 0), -s.pitchDeg * math.pi / 180) *
        Quaternion.axisAngle(Vector3(0, 0, 1), s.rollDeg * math.pi / 180);
    final p = Vector3(s.trailX, s.trailY, s.trailZ);
    scene.setRotation(truck.root, q);
    scene.setPosition(truck.root, p);
    scene.device
      ..shadowPlaneY = s.trailY + 0.02
      // Following the truck, three cascades: sharp shadows on and round
      // it, and the dunes shading each other out to 90 m. From the map's
      // height one wide map round the truck is enough.
      ..shadowMaps = true
      ..shadowCascades = mapView ? 1 : 3
      ..shadowDistance = 90
      ..shadowCenter = p
      ..shadowExtent = mapView ? 40 : 12;
    // More dust the faster it crawls; none from the map's height.
    for (final d in _dust) {
      d
        ..emitting = !mapView
        ..rate = 6 + s.trailMph * 1.6;
    }
    scene.setVisible(_marker, mapView);
    scene.setPosition(_marker, p);
    scene.setRotation(_marker, Quaternion.axisAngle(Vector3(0, 1, 0), _orbitTime * 1.5));
    // The map camera sits far above the trail: push the fog out with it.
    scene.device
      ..fogStart = mapView ? 110 : 26
      ..fogEnd = mapView ? 260 : 80;
    if (mapView) {
      orbit
        ..target = Vector3(0, 0, 0)
        ..distance = 78
        ..pitch = 0.95
        ..yaw = 0.5 + _orbitTime * 0.05;
    } else {
      // The truck's heading is -trailAngle; using the angle itself (rather
      // than an atan2 that wraps at +-pi) keeps the chase camera from
      // spinning round once a lap.
      orbit
        ..target = p + Vector3(0, 1.1, 0)
        ..distance = 15
        ..pitch = 0.27
        ..yaw = -s.trailAngle + math.pi * 0.78 + 0.35 * math.sin(_orbitTime * 0.2);
    }
    // Cut, don't fly, when the page switches between chase and map.
    if (_shownMap != mapView) {
      _shownMap = mapView;
      orbit.snap();
    }
  }
}
