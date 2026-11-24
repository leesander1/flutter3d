/// Camera — a perspective view/projection pair.
library;

import 'dart:math' as math;
import 'package:vector_math/vector_math.dart';

/// A simple perspective camera.
class Camera {
  Camera({
    Vector3? position,
    Vector3? lookAt,
    this.fovDegrees = 60,
    this.near = 0.1,
    this.far = 100.0,
  })  : position = position ?? Vector3(0, 0, 5),
        lookAt = lookAt ?? Vector3(0, 0, 0);

  Vector3 position;
  Vector3 lookAt;

  /// Which way is up for the camera: world up by default. Tilt it to roll
  /// the view (a chase camera banking with an aircraft). If it lines up
  /// with the view direction, world up is used instead.
  Vector3 up = Vector3(0, 1, 0);

  /// The camera's right and up directions in the world, from [up] (or
  /// world up when [up] lies along the view).
  (Vector3, Vector3) axes() {
    final forward = (lookAt - position).normalized();
    var right = forward.cross(up);
    if (right.length2 < 1e-9) right = forward.cross(Vector3(0, 1, 0));
    if (right.length2 < 1e-9) right = Vector3(1, 0, 0);
    right.normalize();
    return (right, right.cross(forward).normalized());
  }
  double fovDegrees;
  double near;
  double far;

  /// Build the view-projection matrix for [aspect] (width / height).
  Matrix4 viewProjection(double aspect) {
    final fovRad = fovDegrees * math.pi / 180.0;
    final proj = perspectiveMatrix(fovRad, aspect, near, far);
    return proj.multiplied(viewMatrix());
  }

  /// Right-handed view matrix looking from [position] toward [lookAt].
  Matrix4 viewMatrix() {
    final forward = (lookAt - position).normalized();
    final (right, trueUp) = axes();

    // The camera's axes are the ROWS of the rotation (world -> view).
    final m = Matrix4.zero();
    m.setEntry(0, 0, right.x);
    m.setEntry(0, 1, right.y);
    m.setEntry(0, 2, right.z);
    m.setEntry(1, 0, trueUp.x);
    m.setEntry(1, 1, trueUp.y);
    m.setEntry(1, 2, trueUp.z);
    m.setEntry(2, 0, -forward.x);
    m.setEntry(2, 1, -forward.y);
    m.setEntry(2, 2, -forward.z);

    m.setEntry(0, 3, -right.dot(position));
    m.setEntry(1, 3, -trueUp.dot(position));
    m.setEntry(2, 3, forward.dot(position));
    m.setEntry(3, 3, 1.0);
    return m;
  }

  /// Standard OpenGL-style perspective projection matrix.
  ///
  /// Maps view-space z in [-far, -near] (camera looks down -Z) to NDC z in
  /// [-1, 1], with positive w for visible points — exactly what
  /// [Frustum.fromMatrix]'s Gribb/Hartmann plane extraction expects.
  Matrix4 perspectiveMatrix(double fovRad, double aspect, double near, double far) {
    final h = 1.0 / math.tan(fovRad / 2.0);
    final d = far - near;
    final m = Matrix4.zero();
    m
      ..setEntry(0, 0, h / aspect)
      ..setEntry(1, 1, h)
      ..setEntry(2, 2, -(far + near) / d)
      ..setEntry(2, 3, -(2 * far * near) / d)
      ..setEntry(3, 2, -1.0);
    return m;
  }

  /// Standard OpenGL-style orthographic projection matrix.
  ///
  /// Maps world x/y/z inside the [left, right] x [bottom, top] x [near, far]
  /// box to clip-space (NDC) [-1, 1]^3. Depth runs -near (front) to -far
  /// (back), matching the perspective camera's view-space convention so the
  /// iso grid renders on the same depth axis as the perspective path.
  static Matrix4 orthographicMatrix({
    double left = -1,
    double right = 1,
    double bottom = -1,
    double top = 1,
    double near = -1,
    double far = 1,
  }) {
    final m = Matrix4.zero();
    m
      ..setEntry(0, 0, 2.0 / (right - left))
      ..setEntry(1, 1, 2.0 / (top - bottom))
      ..setEntry(2, 2, -2.0 / (far - near))
      ..setEntry(0, 3, -(right + left) / (right - left))
      ..setEntry(1, 3, -(top + bottom) / (top - bottom))
      ..setEntry(2, 3, -(far + near) / (far - near))
      ..setEntry(3, 3, 1.0);
    return m;
  }
}
