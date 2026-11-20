/// Scene graph: a hierarchical tree of [Node]s with local transforms.
///
/// If a car node moves, its wheels, steering wheel, and driver nodes
/// automatically move with it — child world transforms are derived by walking
/// the parent chain.
library;

import 'package:vector_math/vector_math.dart';

/// A node in the scene graph with a local TRS transform relative to its parent.
class Node {
  Node({this.name, this.children = const []});

  final String? name;
  final List<Node> children;
  Node? parent;

  final Vector3 position = Vector3.zero();
  final Quaternion rotation = Quaternion.identity();
  final Vector3 scale = Vector3.all(1.0);

  /// World (absolute) transform composing this node's chain.
  Matrix4 worldTransform() {
    final local = Matrix4.compose(position, rotation, scale);
    if (parent == null) return local;
    return parent!.worldTransform().multiplied(local);
  }

  void add(Node child) {
    child.parent = this;
    children.add(child);
  }
}

/// Root scene owning the top-level nodes.
class Scene {
  final List<Node> roots = <Node>[];

  void add(Node node) {
    node.parent = null;
    roots.add(node);
  }
}
