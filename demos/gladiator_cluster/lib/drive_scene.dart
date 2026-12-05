/// The gauge cluster's centre view: the truck on a night road.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

import 'gladiator.dart';
import 'studio.dart';
import 'vehicle_state.dart';

/// A chase-camera scene whose road scrolls with the truck's speed.
class DriveScene {
  DriveScene() : scene = buildStudio(floor: false) {
    truck = Gladiator.build(scene, panelEdge: 0.22);
    plateTexture().then(truck.setPlateTexture);
    scene.device
      ..fogColor = Vector3(0.02, 0.02, 0.022)
      ..fogStart = 16
      ..fogEnd = 70
      ..shadowOpacity = 0.6
      ..shadowExtent = 7;
    _buildRoad();
    orbit.update(scene.camera, 0);
  }

  final Scene3D scene;
  late final Gladiator truck;
  final OrbitController orbit = OrbitController(
    target: Vector3(0, 1.0, 1.5),
    yaw: math.pi,
    pitch: 0.2,
    distance: 12.5,
    damping: 3,
  );

  static const double _dashGap = 9, _lineGap = 6;
  static const int _dashCount = 14, _lineCount = 22;
  final List<Entity> _dashes = <Entity>[];
  final List<Entity> _lines = <Entity>[];
  double _lane = 0;

  void _buildRoad() {
    final flat = Surface(unlit: true, layer: -3, castsShadow: false);
    final marks = Surface(unlit: true, layer: -2, castsShadow: false);
    // Asphalt, split along its length so the fog fades it smoothly.
    final road = MeshBuilder()..maxEdge = 6;
    road.quad(Vector3(-5.6, 0, -30), Vector3(-5.6, 0, 110), Vector3(5.6, 0, 110),
        Vector3(5.6, 0, -30),
        color: Vector4(0.085, 0.085, 0.09, 1));
    scene.add(road.build(), surface: flat);
    // Solid edge lines.
    final edge = MeshBuilder()..maxEdge = 6;
    for (final x in <double>[-5.3, 5.3]) {
      edge.quad(Vector3(x - 0.09, 0.01, -30), Vector3(x - 0.09, 0.01, 110),
          Vector3(x + 0.09, 0.01, 110), Vector3(x + 0.09, 0.01, -30),
          color: Vector4(0.89, 0.13, 0.17, 1));
    }
    scene.add(edge.build(), surface: marks);
    // Lane dashes and cross lines that scroll toward the camera.
    final dash = (MeshBuilder()
          ..quad(Vector3(-0.08, 0.01, -1.6), Vector3(-0.08, 0.01, 1.6),
              Vector3(0.08, 0.01, 1.6), Vector3(0.08, 0.01, -1.6),
              color: Vector4(0.85, 0.9, 1, 1)))
        .build();
    for (int i = 0; i < _dashCount; i++) {
      _dashes.add(scene.add(dash, position: Vector3(-1.85, 0, 0), surface: marks));
      _dashes.add(scene.add(dash, position: Vector3(1.85, 0, 0), surface: marks));
    }
    final line = (MeshBuilder()
          ..quad(Vector3(-26, 0, -0.035), Vector3(-26, 0, 0.035),
              Vector3(26, 0, 0.035), Vector3(26, 0, -0.035),
              color: Vector4(0.34, 0.07, 0.08, 1)))
        .build();
    final under = Surface(unlit: true, layer: -4, castsShadow: false);
    for (int i = 0; i < _lineCount; i++) {
      _lines.add(scene.add(line, surface: under));
    }
    // The pool of light the headlamps throw on the road.
    final beam = MeshBuilder();
    beam.grid(5.2, 16, 6, 10, colorAt: (x, y, z) {
      final along = (z + 8) / 16; // 0 at the bumper, 1 far ahead
      final across = 1 - (x.abs() / 2.6);
      final a = (1 - along) * (1 - along) * across.clamp(0.0, 1.0) * 0.3;
      return Vector4(1, 0.96, 0.82, a);
    });
    _beam = scene.add(beam.build(),
        position: Vector3(0, 0.02, 10.6),
        surface: Surface(unlit: true, layer: -1, castsShadow: false));
  }

  late final Entity _beam;

  /// Match the scene to [state] for this frame.
  void update(VehicleState state, double dt) {
    truck.drive(state.speedMph * 0.44704 * dt, steerAngle: state.steer);
    truck.setLights(
        headlights: state.headlights,
        brake: state.braking,
        signal: state.leftSignal || state.rightSignal);
    scene.setVisible(_beam, state.headlights);
    truck.topOn = state.topOn;
    truck.wave(state.time, state.speedMph / 70);
    truck.bedCover = state.bedCover;
    truck.doorsOn = state.doorsOn;

    // The truck holds still; the world slides back under it.
    final travelled = state.roadMetres;
    for (int i = 0; i < _dashes.length; i++) {
      final k = i ~/ 2;
      final z = _wrap(k * _dashGap - travelled, _dashCount * _dashGap) - 24;
      scene.setPosition(_dashes[i], Vector3(i.isEven ? -1.85 : 1.85, 0, z));
    }
    for (int i = 0; i < _lines.length; i++) {
      final z = _wrap(i * _lineGap - travelled, _lineCount * _lineGap) - 24;
      scene.setPosition(_lines[i], Vector3(0, 0, z));
    }

    // Lean into the lane and let the camera trail the steering a little.
    _lane += (state.steer * 3.2 - _lane) * math.min(1, dt * 1.5);
    final lean = Quaternion.axisAngle(Vector3(0, 1, 0), state.steer * 0.35) *
        Quaternion.axisAngle(Vector3(0, 0, 1), -state.steer * 0.12) *
        Quaternion.axisAngle(Vector3(1, 0, 0), state.accel * 0.0022);
    scene.setRotation(truck.root, lean);
    scene.setPosition(truck.root, Vector3(_lane, 0, 0));
    orbit
      ..yaw = math.pi + state.steer * 0.5
      ..distance = 12.5 + state.speedMph * 0.025
      ..target = Vector3(_lane * 0.7, 1.0, 1.5);
  }

  static double _wrap(double v, double span) => ((v % span) + span) % span;
}
