/// Frustum culling — render only what the camera sees.
///
/// The camera's view frustum is the volume of space that ends up on screen. We
/// extract its 6 bounding planes from the view-projection matrix, then test
/// each entity's bounding sphere/AABB against those planes. Anything fully
/// outside all planes is dropped before it reaches the GPU.
library;

import 'dart:math' as math;
import 'package:vector_math/vector_math.dart' show Vector3, Matrix4;

import 'ecs.dart';

/// A plane in normal form: all points `p` where `normal · p + distance = 0`.
/// A point is on the positive side (in front of the plane) when
/// `normal · p + distance > 0`.
class Plane {
  Plane(this.normal, this.distance);

  final Vector3 normal;
  final double distance;

  /// Signed distance of [point] from the plane (positive = in front).
  double signedDistance(Vector3 point) =>
      normal.dot(point) + distance;
}

/// The 6 planes bounding the camera's visible volume.
class Frustum {
  Frustum._(this.left, this.right, this.bottom, this.top, this.near, this.far);

  /// The left, right, bottom, top, near, and far planes.
  final Plane left, right, bottom, top, near, far;

  /// Extract the frustum from a view-projection matrix using the
  /// Gribb/Hartmann fast-plane-extraction trick.
  ///
  /// The matrix is column-major here: element (row, col) lives at
  /// `m[col * 4 + row]`, so row `r` reads `a=m[r]`, `b=m[4+r]`, `c=m[8+r]`,
  /// `d=m[12+r]`. The six planes are linear combinations of the matrix rows
  /// derived from the clip-space tests:
  ///
  ///   x >= -w  ->  row3 + row0   (left)
  ///   x <=  w  ->  row3 - row0   (right)
  ///   y >= -w  ->  row3 + row1   (bottom)
  ///   y <=  w  ->  row3 - row1   (top)
  ///   z >=  0  ->  row2          (near, z in [0, w])
  ///   z <=  w  ->  row3 - row2   (far)
  ///
  /// Each resulting plane is normalized so [Plane.signedDistance] returns a
  /// true signed distance usable against sphere radii and AABB extents.
  factory Frustum.fromMatrix(Matrix4 viewProjection) {
    final m = viewProjection.storage;

    Plane combined(List<double> n, double d) {
      final norm = Vector3(n[0], n[1], n[2]);
      final len = math.sqrt(norm.x * norm.x + norm.y * norm.y + norm.z * norm.z);
      if (len == 0) return Plane(norm, d);
      return Plane(norm / len, d / len);
    }

    final left = combined(<double>[m[3] + m[0], m[7] + m[4], m[11] + m[8]], m[15] + m[12]);
    final right = combined(<double>[m[3] - m[0], m[7] - m[4], m[11] - m[8]], m[15] - m[12]);
    final bottom = combined(<double>[m[3] + m[1], m[7] + m[5], m[11] + m[9]], m[15] + m[13]);
    final top = combined(<double>[m[3] - m[1], m[7] - m[5], m[11] - m[9]], m[15] - m[13]);
    // OpenGL depth (-1..1, as the engine's projections make): near is
    // z >= -w. (z >= 0 cut away a sliver in front of a perspective camera,
    // and the whole near half of an orthographic view.)
    final near = combined(<double>[m[3] + m[2], m[7] + m[6], m[11] + m[10]], m[15] + m[14]);
    final far = combined(<double>[m[3] - m[2], m[7] - m[6], m[11] - m[10]], m[15] - m[14]);
    return Frustum._(left, right, bottom, top, near, far);
  }

  /// True if [sphere] (center + radius) is fully inside or touching the
  /// frustum (i.e. not culled).
  bool intersectsSphere(Vector3 center, double radius) {
    final planes = [left, right, bottom, top, near, far];
    for (final p in planes) {
      if (p.signedDistance(center) < -radius) return false;
    }
    return true;
  }

  /// True if the AABB (min/max corners) is fully inside or touching the
  /// frustum. Uses the "positive vertex" test — cheap, conservative.
  bool intersectsAabb(Vector3 min, Vector3 max) {
    final planes = [left, right, bottom, top, near, far];
    for (final p in planes) {
      final px = p.normal.x >= 0 ? max.x : min.x;
      final py = p.normal.y >= 0 ? max.y : min.y;
      final pz = p.normal.z >= 0 ? max.z : min.z;
      if (p.signedDistance(Vector3(px, py, pz)) < 0) return false;
    }
    return true;
  }
}

/// A bounding volume attached to an entity for culling decisions.
class BoundingVolume extends Component {
  BoundingVolume({Vector3? center, this.radius = 1.0})
      : center = center ?? Vector3.zero();

  final Vector3 center;
  final double radius;
}

/// Marks an entity as visible (in the frustum) after the last cull pass.
class Visible extends Component {
  const Visible();
}

/// Culling system: for every entity with a [BoundingVolume], test it against
/// the camera frustum and attach/remove the [Visible] component accordingly.
class FrustumCullingSystem extends System {
  FrustumCullingSystem();

  /// The frustum to test against. Set this before each cull pass.
  Frustum? frustum;

  @override
  void update(World world, double dt) {
    final f = frustum;
    if (f == null) return;
    for (final entity in world.entities) {
      final bag = world.bagOf(entity);
      if (bag == null) continue;
      final volume = world.componentOf<BoundingVolume>(entity);
      if (volume == null) {
        // No bound → assume visible.
        if (!bag.has<Visible>()) bag.add(const Visible());
        continue;
      }
      final visible = f.intersectsSphere(volume.center, volume.radius);
      if (visible) {
        if (!bag.has<Visible>()) bag.add(const Visible());
      } else {
        bag.remove<Visible>();
      }
    }
  }
}
