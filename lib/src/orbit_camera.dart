/// Orbit camera rig — turn, tilt and zoom a [Camera] around a target.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import 'camera.dart';

/// Keeps a [Camera] on a sphere around [target] and eases it toward the pose
/// you ask for, so drags and scripted moves both come out smooth.
class OrbitController {
  OrbitController({
    Vector3? target,
    this.yaw = 0.6,
    this.pitch = 0.3,
    this.distance = 8,
    this.minPitch = -1.4,
    this.maxPitch = 1.4,
    this.minDistance = 1,
    this.maxDistance = 200,
    this.damping = 8,
  })  : target = target ?? Vector3.zero(),
        _yaw = yaw,
        _pitch = pitch,
        _distance = distance,
        _target = (target ?? Vector3.zero()).clone();

  /// Where the camera is heading (set these; [update] eases toward them).
  Vector3 target;
  double yaw, pitch, distance;

  double minPitch, maxPitch, minDistance, maxDistance;

  /// How fast the camera catches up (per second; 0 = jump straight there).
  double damping;

  double _yaw, _pitch, _distance;
  final Vector3 _target;

  /// The eased pose the camera is actually at.
  double get currentYaw => _yaw;
  double get currentPitch => _pitch;
  double get currentDistance => _distance;

  /// Turn by a drag of ([dx], [dy]) logical pixels.
  void drag(double dx, double dy, {double sensitivity = 0.008}) {
    yaw -= dx * sensitivity;
    pitch = (pitch + dy * sensitivity).clamp(minPitch, maxPitch);
  }

  /// Zoom by [factor] (above 1 moves away).
  void zoom(double factor) {
    distance = (distance * factor).clamp(minDistance, maxDistance);
  }

  /// Skip the easing and put the camera at the requested pose now.
  void snap() {
    _yaw = yaw;
    _pitch = pitch;
    _distance = distance;
    _target.setFrom(target);
  }

  /// Ease toward the requested pose over [dt] seconds and write [camera].
  void update(Camera camera, double dt) {
    final k = damping <= 0 ? 1.0 : 1 - math.exp(-damping * dt);
    _yaw += (yaw - _yaw) * k;
    _pitch += (pitch - _pitch) * k;
    _distance += (distance - _distance) * k;
    _target.x += (target.x - _target.x) * k;
    _target.y += (target.y - _target.y) * k;
    _target.z += (target.z - _target.z) * k;
    final cp = math.cos(_pitch);
    camera.lookAt = _target.clone();
    camera.position = Vector3(
      _target.x + math.sin(_yaw) * cp * _distance,
      _target.y + math.sin(_pitch) * _distance,
      _target.z + math.cos(_yaw) * cp * _distance,
    );
  }
}
