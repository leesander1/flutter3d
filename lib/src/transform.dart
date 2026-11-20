/// A local-space transform (position / rotation / scale) that can compose
/// into a 4x4 model matrix.
library;

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';

/// A mutable TRS (translate-rotate-scale) transform.
///
/// Reading a component returns a copy — assign back to move anything
/// (mirrors Flutter Scene's convention so accidental no-op edits are caught).
class Transform implements Component {
  Transform({
    Vector3? position,
    Quaternion? rotation,
    Vector3? scale,
  })  : // Copies: the setters write into these in place, so sharing the
        // caller's vectors would move whatever else holds them.
        _position = position?.clone() ?? Vector3.zero(),
        _rotation = rotation?.clone() ?? Quaternion.identity(),
        _scale = scale?.clone() ?? Vector3.all(1.0);

  final Vector3 _position;
  final Quaternion _rotation;
  final Vector3 _scale;

  Vector3 get position => _position.clone();
  set position(Vector3 value) => _position.setFrom(value);

  Quaternion get rotation => _rotation.clone();
  set rotation(Quaternion value) => _rotation.setFrom(value);

  Vector3 get scale => _scale.clone();
  set scale(Vector3 value) => _scale.setFrom(value);

  /// Compose into a column-major 4x4 model matrix.
  Matrix4 toMatrix() => Matrix4.compose(_position, _rotation, _scale);
}

/// Places an entity's [Transform] inside another entity's: the child moves,
/// turns and scales with [entity] (a wheel under its car, a door on its
/// hinge). [RenderSystem] walks the chain when it builds the model matrix.
class Parent implements Component {
  const Parent(this.entity);

  /// The entity whose transform this one is relative to.
  final Entity entity;
}

/// Marks an entity as not drawn (its children still are).
class Hidden implements Component {
  const Hidden();
}
