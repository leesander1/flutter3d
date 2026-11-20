/// Re-export the vector_math types we build the engine on.
///
/// The engine leans on `vector_math` for the heavy linear algebra so we don't
/// re-invent 4x4 matrices and quaternions. We add a couple of helpers here.
library;

export 'package:vector_math/vector_math.dart' hide Frustum, Plane;

import 'package:vector_math/vector_math.dart';

/// Build a column-major 4x4 matrix from a list of 16 values (row-major input).
Matrix4 mat4FromRowMajor(List<double> rows) {
  final m = Matrix4.zero();
  for (int i = 0; i < 16; i++) {
    m.storage[i] = rows[i];
  }
  return m;
}

/// Create an orthographic projection matrix.
Matrix4 orthographicProjection({
  required double left,
  required double right,
  required double bottom,
  required double top,
  required double near,
  required double far,
}) {
  final m = Matrix4.outer(
    Vector4(2.0 / (right - left), 2.0 / (top - bottom), -2.0 / (far - near), 1.0),
    Vector4.zero(),
  );
  m
    ..setEntry(0, 3, -(right + left) / (right - left))
    ..setEntry(1, 3, -(top + bottom) / (top - bottom))
    ..setEntry(2, 3, -(far + near) / (far - near));
  return m;
}
