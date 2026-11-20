/// A from-scratch 3D rigid-body physics engine.
///
/// - Shapes: spheres, oriented boxes, capsules, and static triangle meshes
///   ([MeshCollider]), plus a flat ground plane or a terrain height function.
/// - Contacts: up to four points per pair (box faces are clipped against
///   each other), so boxes rest flat, tip over edges and stack.
/// - Solver: sequential impulses with warm starting, restitution, rotation
///   from off-centre hits, and Coulomb friction (the friction force at each
///   contact is capped at mu x its normal force) between all bodies.
/// - Also: swept collision for fast movers, sleeping with wake propagation,
///   a spatial-hash broad phase, collision layers, raycasts, and point /
///   distance / hinge joints.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'mesh.dart';

part 'physics_convex.dart';
part 'physics_mesh.dart';
part 'physics_narrow.dart';
part 'physics_solver.dart';

Vector3 _vecAbs(Vector3 v) => Vector3(v.x.abs(), v.y.abs(), v.z.abs());

/// Rotation whose matrix maps [from] onto [to] (handles the antiparallel case).
Quaternion _rotBetween(Vector3 from, Vector3 to) {
  final f = from.normalized();
  final t = to.normalized();
  final d = f.dot(t).clamp(-1.0, 1.0);
  if (d > 0.9999) return Quaternion.identity();
  if (d < -0.9999) {
    final perp = f.x.abs() > 0.9 ? Vector3(0, 1, 0) : Vector3(1, 0, 0);
    final n = f.cross(perp).normalized();
    return Quaternion.axisAngle(n, math.pi);
  }
  return Quaternion.axisAngle(f.cross(t).normalized(), math.acos(d));
}

/// An axis-aligned bounding box.
class Aabb {
  Aabb(this.min, this.max);

  final Vector3 min;
  final Vector3 max;

  Vector3 get center => (min + max) * 0.5;

  /// True if this and [other] overlap in all three axes.
  bool intersects(Aabb other) {
    return min.x <= other.max.x && max.x >= other.min.x &&
        min.y <= other.max.y && max.y >= other.min.y &&
        min.z <= other.max.z && max.z >= other.min.z;
  }

  /// Overlap depth along axis [i] (0=x, 1=y, 2=z). Positive when overlapping.
  double overlapOnAxis(int i, Aabb other) {
    return math.min(max[i], other.max[i]) - math.max(min[i], other.min[i]);
  }
}

/// The collision shape of a [RigidBody].
enum BodyShape { sphere, box, capsule, mesh, convex }

/// A rigid body: dynamic or static (mass 0 / dynamic false).
///
/// Its shape is a box of [size] (full extents) unless [radius] is set: then
/// a sphere, or a capsule when [capsuleHalfHeight] is above zero (a segment
/// of that half-length along the body's local y axis, rounded by [radius]).
/// A static body with a [meshShape] collides as that triangle mesh; a body
/// with a [convexShape] as that convex hull (and may move).
class RigidBody extends Component {
  RigidBody({
    Vector3? position,
    Vector3? velocity,
    Vector3? angularVelocity,
    Vector3? size,
    double? mass,
    double? restitution,
    double? friction,
    double? angularRestitution,
    double? angularDamping,
    Quaternion? rotation,
    bool? dynamic,
    this.radius,
    double? capsuleHalfHeight,
    this.meshShape,
    this.convexShape,
    int? collisionLayer,
    int? collisionMask,
    bool? deriveRestitutionFromFriction,
  })  : position = position ?? Vector3.zero(),
        velocity = velocity ?? Vector3.zero(),
        angularVelocity = angularVelocity ?? Vector3.zero(),
        size = size ?? Vector3.all(1.0),
        mass = mass ?? 1.0,
        restitution = restitution ?? (deriveRestitutionFromFriction ?? false ? materialRestitution(friction ?? 0.35) : null),
        friction = friction ?? 0.35,
        angularRestitution = angularRestitution ?? 0.0,
        angularDamping = angularDamping ?? 0.01,
        rotation = rotation ?? Quaternion.identity(),
        dynamic = dynamic ?? true,
        capsuleHalfHeight = capsuleHalfHeight ?? 0.0,
        collisionLayer = collisionLayer ?? 1,
        collisionMask = collisionMask ?? -1 {
    previousPosition = this.position.clone();
    previousRotation = this.rotation.clone();
  }

  /// A static box.
  RigidBody.static({Vector3? position, Vector3? size, Quaternion? rotation})
      : this(position: position, size: size, rotation: rotation, mass: 0.0, dynamic: false);

  /// A capsule: a segment of half-length [halfHeight] along local y, rounded
  /// by [radius]. Its total height is `2 * (halfHeight + radius)`.
  RigidBody.capsule({
    required double radius,
    required double halfHeight,
    Vector3? position,
    Quaternion? rotation,
    Vector3? velocity,
    double? mass,
    double? friction,
    double? restitution,
    bool? dynamic,
    int? collisionLayer,
    int? collisionMask,
  }) : this(
          radius: radius,
          capsuleHalfHeight: halfHeight,
          position: position,
          rotation: rotation,
          velocity: velocity,
          mass: mass,
          friction: friction,
          restitution: restitution,
          dynamic: dynamic,
          collisionLayer: collisionLayer,
          collisionMask: collisionMask,
        );

  /// A moving (or static) convex shape: a rock, a bevelled crate, debris.
  /// [size] is set to the hull's bounds (it scales the mesh when the body
  /// is drawn without a Transform).
  RigidBody.convex(
    ConvexHull hull, {
    Vector3? position,
    Quaternion? rotation,
    Vector3? velocity,
    double? mass,
    double? friction,
    double? restitution,
    bool? dynamic,
    int? collisionLayer,
    int? collisionMask,
  }) : this(
          convexShape: hull,
          size: hull.boundsMax - hull.boundsMin,
          position: position,
          rotation: rotation,
          velocity: velocity,
          mass: mass,
          friction: friction,
          restitution: restitution,
          dynamic: dynamic,
          collisionLayer: collisionLayer,
          collisionMask: collisionMask,
        );

  /// Static triangle-mesh geometry placed at [position] / [rotation].
  RigidBody.mesh(
    MeshCollider shape, {
    Vector3? position,
    Quaternion? rotation,
    double? friction,
    double? restitution,
    int? collisionLayer,
    int? collisionMask,
  }) : this(
          meshShape: shape,
          position: position,
          rotation: rotation,
          friction: friction,
          restitution: restitution,
          mass: 0.0,
          dynamic: false,
          collisionLayer: collisionLayer,
          collisionMask: collisionMask,
        );

  Vector3 position;
  Vector3 velocity;
  Vector3 angularVelocity;

  /// Full extents of the collision box (and the render scale of a body
  /// drawn without a Transform).
  Vector3 size;

  double mass;

  /// Bounciness (0 = plastic, 1 = perfectly elastic); null uses the system's.
  double? restitution;

  /// Coulomb friction coefficient. Two bodies use the geometric mean of
  /// theirs; on the ground a body uses its own.
  double friction;

  /// How much spin about the contact normal survives a hard ground bounce
  /// (the spin is reversed and scaled by this).
  double angularRestitution;
  double angularDamping;

  Quaternion rotation;

  bool dynamic;

  /// Sphere (or capsule) radius; null for a box.
  double? radius;

  /// Half the length of a capsule's core segment; 0 for a sphere.
  double capsuleHalfHeight;

  /// Triangle-mesh shape (static bodies only).
  MeshCollider? meshShape;

  /// Convex hull shape (static or moving).
  ConvexHull? convexShape;

  int collisionLayer;
  int collisionMask;

  bool sleeping = false;

  /// Pose from the previous tick (used for CCD).
  late Vector3 previousPosition;
  late Quaternion previousRotation;

  bool get isStatic => !dynamic || mass == 0;

  BodyShape get shape {
    if (meshShape != null) return BodyShape.mesh;
    if (convexShape != null) return BodyShape.convex;
    if (radius != null) return capsuleHalfHeight > 0 ? BodyShape.capsule : BodyShape.sphere;
    return BodyShape.box;
  }

  /// Maps a friction coefficient to a restitution coefficient.
  static double materialRestitution(double friction) {
    return 1.0 - friction.clamp(0.0, 1.0);
  }

  /// Apply an instantaneous linear impulse (velocity change).
  void applyImpulse(Vector3 impulse) {
    if (isStatic) return;
    velocity += impulse * inverseMass;
  }

  /// Apply a continuous force over [dt] seconds (defaults to 1 tick).
  void applyForce(Vector3 force, [double dt = 1.0]) {
    if (isStatic) return;
    velocity += force * inverseMass * dt;
  }

  /// Apply an instantaneous angular impulse (angular velocity change).
  void applyTorque(Vector3 torque) {
    if (isStatic) return;
    angularVelocity += torque;
  }

  /// Apply an impulse at a world point: changes linear and angular velocity.
  void applyImpulseAtPoint(Vector3 impulse, Vector3 point) {
    if (isStatic) return;
    velocity += impulse * inverseMass;
    final r = point - position;
    angularVelocity += r.cross(impulse) * inverseMass;
  }

  double get inverseMass => isStatic ? 0.0 : 1.0 / mass;

  /// Scalar inverse angular inertia (used by the joint solver). Boxes use
  /// the smallest half-extent so joints never over-tighten.
  double get invInertia {
    if (isStatic) return 0.0;
    final r = radius ?? math.min(math.min(size.x, size.y), size.z) * 0.5;
    if (r <= 0) return 0.0;
    return 1.0 / (mass * r * r);
  }

  /// World-space AABB for this body.
  Aabb aabb() {
    final rot = rotation.asRotationMatrix();
    switch (shape) {
      case BodyShape.sphere:
        final r = radius!;
        return Aabb(position - Vector3.all(r), position + Vector3.all(r));
      case BodyShape.capsule:
        final up = _vecAbs(rot.transformed(Vector3(0, capsuleHalfHeight, 0)));
        final ex = up + Vector3.all(radius!);
        return Aabb(position - ex, position + ex);
      case BodyShape.box:
        final h = size * 0.5;
        final x = _vecAbs(rot.getColumn(0) * h.x);
        final y = _vecAbs(rot.getColumn(1) * h.y);
        final z = _vecAbs(rot.getColumn(2) * h.z);
        final ex = x + y + z;
        return Aabb(position - ex, position + ex);
      case BodyShape.mesh:
        final m = meshShape!;
        final lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
        for (final x in [m.boundsMin.x, m.boundsMax.x]) {
          for (final y in [m.boundsMin.y, m.boundsMax.y]) {
            for (final z in [m.boundsMin.z, m.boundsMax.z]) {
              final p = position + rot.transformed(Vector3(x, y, z));
              Vector3.min(lo, p, lo);
              Vector3.max(hi, p, hi);
            }
          }
        }
        return Aabb(lo, hi);
      case BodyShape.convex:
        final lo = Vector3.all(double.infinity), hi = Vector3.all(-double.infinity);
        for (final v in convexShape!.vertices) {
          final p = position + rot.transformed(v);
          Vector3.min(lo, p, lo);
          Vector3.max(hi, p, hi);
        }
        return Aabb(lo, hi);
    }
  }
}

/// A constraint (joint) between two rigid bodies. Subclasses define the
/// geometric target each tick keeps satisfied by corrective impulses.
///
/// Bodies are referenced by their ECS entity id so the system can look them up
/// via [World.componentOf]. Either body may be static (mass 0); a joint then
/// only ever moves the dynamic side.
abstract class PhysicsJoint extends Component {
  PhysicsJoint(this.a, this.b, {this.active = true});

  /// Entity id of the first body.
  final int a;
  /// Entity id of the second body.
  final int b;

  /// When false the joint is skipped this tick (can be toggled to "break" it).
  bool active;
}

/// Holds two anchor points together (a ball/socket joint). The anchors move
/// with their bodies, so the constraint is that both anchors must coincide.
class PointJoint extends PhysicsJoint {
  PointJoint(super.a, super.b, this.anchorA, this.anchorB, {super.active});

  /// Anchor point on body [a], in body-local space (offset from its center).
  final Vector3 anchorA;
  /// Anchor point on body [b], in body-local space (offset from its center).
  final Vector3 anchorB;

  /// Maximum impulse the joint may apply per tick (0 = unlimited).
  double maxForce = 0.0;
}

/// Keeps the world-space distance between two bodies fixed (a rigid rod).
class DistanceJoint extends PhysicsJoint {
  DistanceJoint(super.a, super.b, this.length, {super.active});

  /// Rest length of the rod.
  final double length;

  /// Stiffness of the correction (0..1); 1 snaps instantly, lower is springy.
  double stiffness = 1.0;
}

/// Constrains two bodies to share a rotation axis and stay pinned at an anchor
/// point (a hinge).
///
/// The hinge's [angle] is how far [b] has turned about the axis relative to
/// [a] since the joint's first tick (counter-clockwise looking down the
/// axis is positive). [lowerAngle] / [upperAngle] stop it there (a door that
/// opens 110 degrees one way); a motor ([motorSpeed], [maxMotorTorque])
/// drives it at a speed with limited strength (a powered wheel, a winch, a
/// door closer), and keeps its bodies awake while running.
class HingeJoint extends PhysicsJoint {
  HingeJoint(super.a, super.b,
      {required this.axisA,
      required this.axisB,
      required this.anchorA,
      required this.anchorB,
      this.lowerAngle,
      this.upperAngle,
      this.motorSpeed = 0,
      this.maxMotorTorque = 0,
      super.active}) {
    if (lowerAngle != null && upperAngle != null && lowerAngle! > upperAngle!) {
      throw ArgumentError('lowerAngle must not be above upperAngle');
    }
  }

  /// Limits on [angle] (radians), or null for none on that side.
  double? lowerAngle, upperAngle;

  /// Target turning speed of [b] relative to [a] about the axis (rad/s),
  /// reached with at most [maxMotorTorque] (N m); a torque of 0 is no motor.
  double motorSpeed, maxMotorTorque;

  /// Whether the motor is on.
  bool get motorOn => maxMotorTorque > 0;

  /// The current hinge angle (radians, in -pi..pi), updated each tick.
  double get angle => _angle;
  double _angle = 0;

  // The bodies' relative rotation at the joint's first tick: angle 0.
  Quaternion? _rest;

  /// Make the bodies' current relative rotation angle 0.
  void resetAngle() => _rest = null;

  /// Hinge axis in body [a]'s local space.
  final Vector3 axisA;
  /// Hinge axis in body [b]'s local space.
  final Vector3 axisB;
  /// Anchor on body [a] (local space).
  final Vector3 anchorA;
  /// Anchor on body [b] (local space).
  final Vector3 anchorB;

  /// How strongly the axes are forced to align (0..1).
  double stiffness = 1.0;
  /// Maximum angular impulse per tick (0 = unlimited).
  double maxTorque = 0.0;
}

/// A pair of bodies whose contacts are being solved this tick.
typedef _Pair = ({RigidBody a, RigidBody b});

/// The physics system: integrates and resolves collisions each tick.
///
/// Each tick: gravity, contact detection, a velocity solve (impulses with
/// friction and restitution), position integration, swept collision for
/// fast movers, a position pass that removes any remaining overlap, joints,
/// and sleep.
class PhysicsSystem extends System {
  PhysicsSystem({
    Vector3? gravity,
    this.cellSize = 2.0,
    this.iterations = 4,
    this.maxIterations = 32,
    this.restSpeed = 1.0,
    this.sleepSpeed = 0.1,
    this.sleepFrames = 30,
    this.restitution = 0.3,
    this.angularRestitution = 0.0,
    this.friction = 0.35,
    this._onCollide,
  })  : gravity = gravity ?? Vector3(0, -9.81, 0);

  final Vector3 gravity;
  double cellSize;

  /// Solver effort: the velocity solve runs `max(2 * iterations, 8)` passes
  /// (more for tall stacks, see [maxIterations]) and the overlap pass runs
  /// [iterations] passes.
  int iterations;

  /// Upper bound on the solver's passes (in [iterations] units) when a tall
  /// stack asks for more: two passes per layer of bodies resting on each
  /// other, up to this.
  int maxIterations;

  /// Impacts slower than this settle instead of bouncing.
  double restSpeed;
  double sleepSpeed;
  int sleepFrames;
  double restitution;
  double angularRestitution;

  /// Default friction for the ground (bodies carry their own).
  double friction;
  bool enableGroundPlane = true;
  int rayMask = -1;

  /// How close (in metres) two shapes must be before they make contact
  /// points. A small positive margin keeps resting contacts steady.
  double contactMargin = 0.02;

  /// Overlaps deeper than this (metres) are pushed straight apart at the end
  /// of the tick; shallower ones are eased out by the solver over a few
  /// ticks, which keeps stacks steady.
  double deepOverlap = 0.05;

  /// Terrain under the bodies: the ground's height at (x, z). When set it
  /// replaces the flat `y = 0` plane (with [enableGroundPlane] still on).
  double Function(double x, double z)? groundHeight;

  void Function(ContactEvent event)? _onCollide;
  final Map<RigidBody, int> _entityOf = {};

  /// Pairs of bodies connected by an active joint. These are excluded from
  /// collision so the constraint solver is not fighting the contact solver.
  final Set<String> _jointedPairs = {};

  /// The bodies of each active joint (they share an island).
  final List<(RigidBody, RigidBody)> _jointBodies = [];

  // Bodies on a running hinge motor: their islands do not sleep.
  final Set<RigidBody> _drivenBodies = {};

  /// Impulses from last tick, by pair, for warm starting.
  Map<String, List<_CachedPoint>> _cache = {};
  Map<String, _CachedPatch> _patchCache = {};

  /// Bodies touching anything (ground or another body) this tick.
  final Set<RigidBody> _touching = {};

  final Map<RigidBody, int> _sleepFrames = {};

  /// Stands in for the ground plane / terrain in the solver.
  final RigidBody _ground = RigidBody.static();

  set onCollide(void Function(ContactEvent event)? cb) => _onCollide = cb;

  /// Advance the world by [dt] seconds.
  @override
  void update(World world, double dt) {
    if (dt <= 0) return;
    final bodies = _bodies(world);
    _entityOf.clear();
    for (final e in world.query<RigidBody>()) {
      final b = world.componentOf<RigidBody>(e);
      if (b != null) _entityOf[b] = e;
    }
    _collectJointedPairs(world);
    final order = {for (int i = 0; i < bodies.length; i++) bodies[i]: i};

    // 1) Forces: gravity and damping change velocities.
    for (final b in bodies) {
      b.previousPosition = b.position.clone();
      b.previousRotation = b.rotation.clone();
      if (b.isStatic || b.sleeping) continue;
      b.velocity += gravity * dt;
      b.angularVelocity *= (1.0 - b.angularDamping * dt).clamp(0.0, 1.0);
    }

    // 2) Contacts at the current poses.
    final terrain = groundHeight;
    final pairs = _broadPhase(bodies, order);
    final found = <(_Pair, List<_ContactPoint>)>[];
    for (final pair in pairs) {
      if (pair.a.isStatic && pair.b.isStatic) continue;
      final pts = _contactsBetween(pair.a, pair.b, contactMargin);
      if (pts.isNotEmpty) found.add((pair, pts));
    }
    final groundFound = <(RigidBody, List<_ContactPoint>)>[];
    if (enableGroundPlane) {
      for (final b in bodies) {
        if (b.isStatic) continue;
        // Look ahead by how far the body can travel this tick, so a fast,
        // tumbling body meets the ground with whichever corner reaches it
        // first instead of sinking in and being pushed back out.
        final bb = b.aabb();
        final reach = (bb.max - bb.min).length * 0.5;
        final ahead = (b.velocity.length + b.angularVelocity.length * reach) * dt;
        final pts = _groundContacts(b, terrain, contactMargin + ahead);
        if (pts.isNotEmpty) groundFound.add((b, pts));
      }
    }

    // Wake sleepers hit hard enough, and everything resting on them.
    _touching.clear();
    final woken = <RigidBody>[];
    final adjacency = <RigidBody, List<RigidBody>>{};
    for (final (pair, _) in found) {
      final a = pair.a, b = pair.b;
      _touching..add(a)..add(b);
      adjacency.putIfAbsent(a, () => []).add(b);
      adjacency.putIfAbsent(b, () => []).add(a);
      if ((a.velocity - b.velocity).length <= sleepSpeed) continue;
      for (final x in [a, b]) {
        if (!x.isStatic && x.sleeping) {
          x.sleeping = false;
          _sleepFrames[x] = 0;
          woken.add(x);
        }
      }
    }
    for (final (b, _) in groundFound) {
      _touching.add(b);
    }
    while (woken.isNotEmpty) {
      final body = woken.removeLast();
      for (final next in adjacency[body] ?? const <RigidBody>[]) {
        if (!next.isStatic && next.sleeping) {
          next.sleeping = false;
          _sleepFrames[next] = 0;
          woken.add(next);
        }
      }
    }

    // 3) Velocity solve.
    final solverBodies = <RigidBody, _SolverBody>{};
    _SolverBody sb(RigidBody b) => solverBodies.putIfAbsent(b, () => _SolverBody(b, b.isStatic || b.sleeping));
    final contacts = <_SolverContact>[];
    final keys = <String>[];
    final nextCache = <String, List<_CachedPoint>>{};
    final groundBounce = <RigidBody, Vector3>{};
    for (final (pair, pts) in found) {
      final a = sb(pair.a), b = sb(pair.b);
      if (a.invMass == 0 && b.invMass == 0) continue;
      final key = _pairKey(pair.a, pair.b);
      final f = math.sqrt(pair.a.friction * pair.b.friction);
      contacts.add(_prepare(a, b, pts, f, _restitution(pair.a, pair.b), dt, _cache[key], _patchCache[key]));
      keys.add(key);
    }
    final ground = sb(_ground);
    for (final (body, pts) in groundFound) {
      final b = sb(body);
      if (b.invMass == 0) continue;
      final key = 'ground:${body.hashCode}';
      final c = _prepare(ground, b, pts, body.friction, body.restitution ?? restitution, dt, _cache[key], _patchCache[key]);
      if (c.impactSpeed > restSpeed) groundBounce[body] = pts.first.normal;
      contacts.add(c);
      keys.add(key);
    }
    // Tall stacks need more passes: a push has to travel from the ground
    // through every layer. Count the layers (contact hops from a static
    // body or the ground) and give the solver two passes per layer.
    var layers = 0;
    if (contacts.isNotEmpty) {
      final depth = <_SolverBody, int>{};
      final links = <_SolverBody, List<_SolverBody>>{};
      final queue = <_SolverBody>[];
      for (final c in contacts) {
        links.putIfAbsent(c.a, () => <_SolverBody>[]).add(c.b);
        links.putIfAbsent(c.b, () => <_SolverBody>[]).add(c.a);
        for (final (x, y) in <(_SolverBody, _SolverBody)>[(c.a, c.b), (c.b, c.a)]) {
          if (x.invMass == 0 && y.invMass > 0 && !depth.containsKey(y)) {
            depth[y] = 1;
            queue.add(y);
          }
        }
      }
      for (int q = 0; q < queue.length; q++) {
        final d = depth[queue[q]]!;
        if (d > layers) layers = d;
        for (final n in links[queue[q]]!) {
          if (n.invMass > 0 && !depth.containsKey(n)) {
            depth[n] = d + 1;
            queue.add(n);
          }
        }
      }
    }
    _warmStart(contacts);
    // Joints are solved with the contacts, so they push and turn bodies
    // with the right momentum (positions are corrected again after).
    final joints = <_JointConstraint>[];
    for (final e in world.entities) {
      for (final j in <PhysicsJoint?>[
        world.componentOf<PointJoint>(e),
        world.componentOf<DistanceJoint>(e),
        world.componentOf<HingeJoint>(e),
      ]) {
        if (j == null || !j.active) continue;
        final a = world.componentOf<RigidBody>(j.a), b = world.componentOf<RigidBody>(j.b);
        if (a == null || b == null) continue;
        final c = _prepareJoint(sb(a), sb(b), j, dt);
        if (c != null) joints.add(c);
      }
    }
    final passes = math.min(math.max(math.max(2 * iterations, 8), 2 * layers), 2 * maxIterations);
    for (int i = 0; i < passes; i++) {
      _solveVelocities(contacts, reverse: i.isOdd);
      _solveJoints(joints);
    }
    final nextPatch = <String, _CachedPatch>{};
    for (int i = 0; i < contacts.length; i++) {
      final c = contacts[i];
      nextCache[keys[i]] = [
        for (final p in c.points) _CachedPoint(p.localA, p.jn, p.t1 * p.jt1 + p.t2 * p.jt2),
      ];
      if (c.patch) nextPatch[keys[i]] = _CachedPatch(c.pt1 * c.pjt1 + c.pt2 * c.pjt2, c.pjTwist);
    }
    _cache = nextCache;
    _patchCache = nextPatch;
    // A hard ground bounce reverses spin about the normal by angularRestitution.
    groundBounce.forEach((b, n) {
      final spin = b.angularVelocity.dot(n);
      b.angularVelocity.addScaled(n, -spin * (1 + b.angularRestitution));
    });

    // Overlap removal (split impulses).
    for (int i = 0; i < passes; i++) {
      _solvePush(contacts, dt, 0.8);
    }

    // 4) Integrate positions and rotations (plus this tick's push).
    for (final b in bodies) {
      if (b.isStatic || b.sleeping) continue;
      final s = solverBodies[b];
      final v = s == null ? b.velocity : b.velocity + s.pushV;
      final w = s == null ? b.angularVelocity : b.angularVelocity + s.pushW;
      b.position += v * dt;
      if (w.length2 > 0) {
        final dq = Quaternion.dq(b.rotation, w * dt);
        b.rotation = (b.rotation.clone()..add(dq)).normalized();
      }
    }

    // 5) Swept collision: stop fast movers at the first thing they would
    //    have passed through this tick.
    _sweepFastBodies(bodies, dt);

    // 6) Deep overlaps (bodies spawned inside each other, a hard landing)
    //    are pushed straight out; shallow ones were left to the split
    //    impulses above.
    for (int it = 0; it < math.max(1, iterations); it++) {
      for (final pair in pairs) {
        final a = pair.a, b = pair.b;
        if ((a.isStatic || a.sleeping) && (b.isStatic || b.sleeping)) continue;
        if (!a.aabb().intersects(b.aabb())) continue;
        _separate(a, b, _contactsBetween(a, b, 0));
      }
      if (enableGroundPlane) {
        for (final b in bodies) {
          if (b.isStatic || b.sleeping) continue;
          _separate(_ground, b, _groundContacts(b, terrain, 0));
        }
      }
    }

    // Events: one per touching pair.
    if (_onCollide != null) {
      for (int i = 0; i < contacts.length; i++) {
        final c = contacts[i];
        if (identical(c.a.body, _ground)) continue;
        var deepest = c.points.first;
        for (final p in c.points) {
          if (p.depth > deepest.depth) deepest = p;
        }
        if (deepest.depth < 0) continue; // only near, not touching
        _onCollide!(ContactEvent(
          _entityOf[c.a.body] ?? -1,
          _entityOf[c.b.body] ?? -1,
          deepest.n.clone(),
          deepest.depth,
          c.restitution,
          c.impactSpeed,
        ));
      }
    }

    // 7) Joints.
    _resolveJoints(world, dt);

    // 8) Sleep, by island: bodies that touch or are jointed (through other
    //    moving bodies) sleep and wake together, so a stack never half
    //    sleeps.
    final root = <RigidBody, RigidBody>{for (final b in bodies) if (!b.isStatic) b: b};
    RigidBody find(RigidBody b) {
      var r = b;
      while (!identical(root[r], r)) {
        r = root[r]!;
      }
      // Path compression.
      var c = b;
      while (!identical(root[c], r)) {
        final next = root[c]!;
        root[c] = r;
        c = next;
      }
      return r;
    }

    void join(RigidBody a, RigidBody b) {
      if (a.isStatic || b.isStatic) return;
      final ra = find(a), rb = find(b);
      if (!identical(ra, rb)) root[ra] = rb;
    }

    for (final (pair, pts) in found) {
      if (pts.any((p) => p.depth >= -contactMargin)) join(pair.a, pair.b);
    }
    for (final (a, b) in _jointBodies) {
      join(a, b);
    }
    final islands = <RigidBody, List<RigidBody>>{};
    for (final b in root.keys) {
      islands.putIfAbsent(find(b), () => <RigidBody>[]).add(b);
    }
    for (final island in islands.values) {
      // A running motor keeps its island moving.
      if (_drivenBodies.isNotEmpty && island.any(_drivenBodies.contains)) {
        for (final b in island) {
          b.sleeping = false;
          _sleepFrames[b] = 0;
        }
        continue;
      }
      // A sleeper with nothing under it falls again, and wakes its island.
      var wake = gravity.length > 0 && island.any((b) => b.sleeping && !_touching.contains(b));
      // Asleep and awake in one island: someone ran into it.
      if (!wake && island.any((b) => b.sleeping) && island.any((b) => !b.sleeping)) {
        wake = island.any((b) => !b.sleeping && !_slow(b));
      }
      if (wake) {
        for (final b in island) {
          b.sleeping = false;
          _sleepFrames[b] = 0;
        }
        continue;
      }
      if (island.every((b) => b.sleeping)) continue;
      if (island.every((b) => b.sleeping || _slow(b))) {
        var ready = true;
        for (final b in island) {
          final n = (_sleepFrames[b] ?? 0) + 1;
          _sleepFrames[b] = n;
          if (n < sleepFrames) ready = false;
        }
        if (ready) {
          for (final b in island) {
            b.sleeping = true;
            b.velocity.setZero();
            b.angularVelocity.setZero();
          }
        }
      } else {
        for (final b in island) {
          _sleepFrames[b] = 0;
          b.sleeping = false;
        }
      }
    }
  }

  bool _slow(RigidBody b) => b.velocity.length < sleepSpeed && b.angularVelocity.length < sleepSpeed;

  /// Push [a] and [b] apart along the deepest contact (by inverse mass).
  void _separate(RigidBody a, RigidBody b, List<_ContactPoint> pts) {
    if (pts.isEmpty) return;
    var deepest = pts.first;
    for (final p in pts) {
      if (p.depth > deepest.depth) deepest = p;
    }
    if (deepest.depth <= deepOverlap) return;
    final ia = a.isStatic || a.sleeping ? 0.0 : a.inverseMass;
    final ib = b.isStatic || b.sleeping ? 0.0 : b.inverseMass;
    final sum = ia + ib;
    if (sum == 0) return;
    final push = deepest.normal * deepest.depth;
    if (ia > 0) a.position.addScaled(push, -ia / sum);
    if (ib > 0) b.position.addScaled(push, ib / sum);
  }

  /// Contact points between two bodies, normal from [a] to [b].
  List<_ContactPoint> _contactsBetween(RigidBody a, RigidBody b, double margin) {
    final sa = a.shape, sb = b.shape;
    if (sa == BodyShape.mesh && sb == BodyShape.mesh) return const [];
    if (sa == BodyShape.mesh) return _meshContacts(a, b, margin);
    if (sb == BodyShape.mesh) return _flip(_meshContacts(b, a, margin));

    if (sb == BodyShape.convex && sa != BodyShape.convex) return _flip(_contactsBetween(b, a, margin));
    if (sa == BodyShape.convex) {
      final pa = _hullPoly(a);
      switch (sb) {
        case BodyShape.convex:
          return _polyVsPoly(pa, _hullPoly(b), margin);
        case BodyShape.box:
          return _polyVsPoly(pa, _boxPoly(b), margin);
        case BodyShape.sphere:
          final c = _sphereVsPoly(b.position, b.radius!, pa, margin);
          return c == null ? const [] : [c];
        case BodyShape.capsule:
          final (p, q) = _capsuleSegment(b);
          final r = b.radius!;
          return _segmentContacts(p, q, r, margin, (c) => _sphereVsPoly(c, r, pa, margin), (c) => _distanceToPoly(c, pa));
        case BodyShape.mesh:
          return const [];
      }
    }

    if (sa == BodyShape.box && sb == BodyShape.box) return _boxVsBox(a, b, margin);

    if (sa == BodyShape.sphere && sb == BodyShape.sphere) {
      final c = _spherePoints(a.position, a.radius!, b.position, b.radius!, margin);
      return c == null ? const [] : [c];
    }
    if (sa == BodyShape.box) return _flip(_contactsBetween(b, a, margin));
    // From here a is a sphere or a capsule.
    if (sa == BodyShape.sphere && sb == BodyShape.capsule) {
      return _flip(_contactsBetween(b, a, margin));
    }
    if (sa == BodyShape.sphere) {
      // sphere vs box
      final c = _sphereVsBox(a.position, a.radius!, b, margin);
      return c == null ? const [] : _flip([c]);
    }
    // a is a capsule.
    final (p, q) = _capsuleSegment(a);
    final r = a.radius!;
    switch (sb) {
      case BodyShape.sphere:
        final (closest, _) = _closestOnSegment(b.position, p, q);
        final c = _spherePoints(closest, r, b.position, b.radius!, margin);
        return c == null ? const [] : [c];
      case BodyShape.capsule:
        final (p2, q2) = _capsuleSegment(b);
        final r2 = b.radius!;
        final cands = <(Vector3, Vector3)>[
          _closestSegmentSegment(p, q, p2, q2),
          for (final end in [p, q]) (end, _closestOnSegment(end, p2, q2).$1),
          for (final end in [p2, q2]) (_closestOnSegment(end, p, q).$1, end),
        ];
        final out = <_ContactPoint>[];
        for (final (x, y) in cands) {
          final c = _spherePoints(x, r, y, r2, margin);
          if (c == null) continue;
          if (out.any((o) => (o.point - c.point).length2 < r * r * 0.04)) continue;
          out.add(c);
        }
        return _reduce(out);
      case BodyShape.box:
        return _flip(_segmentContacts(
          p, q, r, margin,
          (c) => _sphereVsBox(c, r, b, margin),
          (c) => _distanceToBox(c, b),
        ));
      case BodyShape.mesh:
      case BodyShape.convex:
        return const [];
    }
  }

  List<_ContactPoint> _flip(List<_ContactPoint> pts) => [
        for (final p in pts) _ContactPoint(p.point, -p.normal, p.depth),
      ];

  List<RigidBody> _bodies(World world) {
    final out = <RigidBody>[];
    for (final e in world.query<RigidBody>()) {
      final b = world.componentOf<RigidBody>(e);
      if (b != null) out.add(b);
    }
    return out;
  }

  /// Broad phase: unique body pairs that may collide, in a fixed order (so
  /// the spatial hash and the all-pairs fallback give identical results).
  List<_Pair> _broadPhase(List<RigidBody> bodies, Map<RigidBody, int> order) {
    final pairs = <_Pair>[];
    final m = contactMargin;
    if (cellSize <= 0 || bodies.length <= 1) {
      for (int i = 0; i < bodies.length; i++) {
        final ai = bodies[i].aabb();
        for (int j = i + 1; j < bodies.length; j++) {
          final a = bodies[i], b = bodies[j];
          if (!_canCollide(a, b)) continue;
          if (!_near(ai, b.aabb(), m)) continue;
          pairs.add((a: a, b: b));
        }
      }
      return pairs;
    }
    final boxes = [for (final b in bodies) b.aabb()];
    final cells = <int, List<int>>{};
    for (int i = 0; i < bodies.length; i++) {
      final aa = boxes[i];
      final minX = ((aa.min.x - m) / cellSize).floor();
      final maxX = ((aa.max.x + m) / cellSize).floor();
      final minY = ((aa.min.y - m) / cellSize).floor();
      final maxY = ((aa.max.y + m) / cellSize).floor();
      final minZ = ((aa.min.z - m) / cellSize).floor();
      final maxZ = ((aa.max.z + m) / cellSize).floor();
      // Huge bodies (a level mesh) would fill millions of cells: test them
      // against everything instead.
      if ((maxX - minX + 1) * (maxY - minY + 1) * (maxZ - minZ + 1) > 4096) {
        cells.putIfAbsent(-1, () => []).add(i);
        continue;
      }
      for (int x = minX; x <= maxX; x++) {
        for (int y = minY; y <= maxY; y++) {
          for (int z = minZ; z <= maxZ; z++) {
            cells.putIfAbsent(_hash3(x, y, z), () => []).add(i);
          }
        }
      }
    }
    final seen = <int>{};
    final out = <(int, int)>[];
    void consider(int i, int j) {
      if (i == j) return;
      final lo = math.min(i, j), hi = math.max(i, j);
      if (!seen.add(lo * bodies.length + hi)) return;
      if (!_canCollide(bodies[lo], bodies[hi])) return;
      if (!_near(boxes[lo], boxes[hi], m)) return;
      out.add((lo, hi));
    }

    final huge = cells.remove(-1) ?? const <int>[];
    for (final i in huge) {
      for (int j = 0; j < bodies.length; j++) {
        consider(i, j);
      }
    }
    for (final bucket in cells.values) {
      for (int i = 0; i < bucket.length; i++) {
        for (int j = i + 1; j < bucket.length; j++) {
          consider(bucket[i], bucket[j]);
        }
      }
    }
    out.sort((x, y) => x.$1 != y.$1 ? x.$1 - y.$1 : x.$2 - y.$2);
    return [for (final (i, j) in out) (a: bodies[i], b: bodies[j])];
  }

  bool _near(Aabb a, Aabb b, double m) =>
      a.min.x <= b.max.x + m && a.max.x + m >= b.min.x &&
      a.min.y <= b.max.y + m && a.max.y + m >= b.min.y &&
      a.min.z <= b.max.z + m && a.max.z + m >= b.min.z;

  int _hash3(int x, int y, int z) {
    var h = x * 0x1F1F1F1F ^ y * 0x5D9E5D9E ^ z * 0x8C3F8C3F;
    h &= 0x7FFFFFFF;
    return h;
  }

  /// Bodies that moved further than half their own size this tick are
  /// checked along their whole path.
  void _sweepFastBodies(List<RigidBody> bodies, double dt) {
    for (final a in bodies) {
      if (a.isStatic || a.sleeping) continue;
      final moved = a.velocity.length * dt;
      final bb = a.aabb();
      final ext = bb.max - bb.min;
      if (moved <= 0.5 * math.min(ext.x, math.min(ext.y, ext.z))) continue;
      for (final b in bodies) {
        if (identical(a, b) || !_canCollide(a, b)) continue;
        final target = b.aabb();
        if (bb.intersects(target)) continue;
        if (_sweptAabb(a).intersects(target)) _resolveSwept(a, b);
      }
    }
  }

  /// The AABB swept from the previous to the current position.
  Aabb _sweptAabb(RigidBody a) {
    final p = a.previousPosition;
    final c = a.position;
    final bb = a.aabb();
    final h = (bb.max - bb.min) * 0.5;
    return Aabb(
      Vector3(math.min(p.x, c.x) - h.x, math.min(p.y, c.y) - h.y, math.min(p.z, c.z) - h.z),
      Vector3(math.max(p.x, c.x) + h.x, math.max(p.y, c.y) + h.y, math.max(p.z, c.z) + h.z),
    );
  }

  /// Rewind a fast mover to where its bounds first touch [target]'s along
  /// this tick's motion (a slab test against the target grown by the
  /// mover's half extents), cancelling the velocity along that axis.
  void _resolveSwept(RigidBody mover, RigidBody target) {
    if (mover.shape == BodyShape.sphere && target.shape == BodyShape.sphere) {
      _resolveSweptSphere(mover, target);
      return;
    }

    final start = mover.previousPosition;
    final d = mover.position - start;
    final mb = mover.aabb();
    final hM = (mb.max - mb.min) * 0.5;
    final tb = target.aabb();
    var tEntry = -double.infinity, tExit = double.infinity;
    var axis = -1;
    for (int i = 0; i < 3; i++) {
      final lo = tb.min[i] - hM[i], hi = tb.max[i] + hM[i];
      if (d[i].abs() < 1e-12) {
        if (start[i] <= lo || start[i] >= hi) return; // never overlaps on this axis
        continue;
      }
      var t0 = (lo - start[i]) / d[i], t1 = (hi - start[i]) / d[i];
      if (t0 > t1) (t0, t1) = (t1, t0);
      if (t0 > tEntry) {
        tEntry = t0;
        axis = i;
      }
      tExit = math.min(tExit, t1);
    }
    // No hit this tick, or it already overlapped at the start (the contact
    // solver handles that case).
    if (axis < 0 || tEntry < 0 || tEntry > 1 || tEntry >= tExit) return;
    mover.position = start + d * tEntry;
    final v = mover.velocity.clone();
    v[axis] = 0;
    mover.velocity = v;
  }

  /// Exact swept collision time between two spheres: [mover] sweeps along its
  /// displacement against [target], solving |rel0 + d*t| = rA + rB.
  void _resolveSweptSphere(RigidBody mover, RigidBody target) {
    final start = mover.previousPosition;
    final d = mover.position - start;
    final rel0 = start - target.position;
    final r = mover.radius! + target.radius!;

    final a = d.length2;
    if (a == 0) return;
    final b = 2 * rel0.dot(d);
    final c = rel0.length2 - r * r;

    final disc = b * b - 4 * a * c;
    double tHit = double.infinity;
    if (disc >= 0) {
      final sq = math.sqrt(disc);
      final t1 = (-b - sq) / (2 * a);
      final t2 = (-b + sq) / (2 * a);
      if (t1 >= 0 && t1 <= 1) {
        tHit = t1;
      } else if (t2 >= 0 && t2 <= 1) {
        tHit = t2;
      }
    }

    if (tHit < 1.0) {
      mover.position = start + d * tHit;
      final normal = mover.position - target.position;
      if (normal.length > 1e-8) {
        final n = normal.normalized();
        final closing = (mover.velocity - target.velocity).dot(n);
        if (closing < 0 && !mover.isStatic) mover.velocity -= n * closing;
      }
    }
  }

  bool _canCollide(RigidBody a, RigidBody b) {
    if (identical(a, b)) return false;
    if ((a.collisionLayer & b.collisionMask) == 0) return false;
    if ((b.collisionLayer & a.collisionMask) == 0) return false;
    if (_jointedPairs.isNotEmpty && _jointedPairs.contains(_pairKey(a, b))) return false;
    return true;
  }

  /// Record every body pair joined by an active [PhysicsJoint] so the
  /// collision solver skips them.
  void _collectJointedPairs(World world) {
    _jointedPairs.clear();
    _jointBodies.clear();
    _drivenBodies.clear();
    for (final e in world.entities) {
      for (final j in <PhysicsJoint?>[
        world.componentOf<PointJoint>(e),
        world.componentOf<DistanceJoint>(e),
        world.componentOf<HingeJoint>(e),
      ]) {
        if (j == null || !j.active) continue;
        final a = world.componentOf<RigidBody>(j.a);
        final b = world.componentOf<RigidBody>(j.b);
        if (a != null && b != null) {
          _jointedPairs.add(_pairKey(a, b));
          _jointBodies.add((a, b));
          if (j is HingeJoint && j.motorOn && j.motorSpeed != 0) _drivenBodies..add(a)..add(b);
        }
      }
    }
  }

  /// Enforce every active joint in [world].
  void _resolveJoints(World world, double dt) {
    for (final e in world.entities) {
      final p = world.componentOf<PointJoint>(e);
      if (p != null && p.active) {
        final a = world.componentOf<RigidBody>(p.a);
        final b = world.componentOf<RigidBody>(p.b);
        if (a != null && b != null && !(a.isStatic && b.isStatic)) {
          _resolvePoint(p, a, b, dt);
        }
      }
      final d = world.componentOf<DistanceJoint>(e);
      if (d != null && d.active) {
        final a = world.componentOf<RigidBody>(d.a);
        final b = world.componentOf<RigidBody>(d.b);
        if (a != null && b != null && !(a.isStatic && b.isStatic)) {
          _resolveDistance(d, a, b, dt);
        }
      }
      final h = world.componentOf<HingeJoint>(e);
      if (h != null && h.active) {
        final a = world.componentOf<RigidBody>(h.a);
        final b = world.componentOf<RigidBody>(h.b);
        if (a != null && b != null && !(a.isStatic && b.isStatic)) {
          _resolveHinge(h, a, b, dt);
        }
      }
    }
  }

  /// Enforce a [PointJoint]: the two world anchors must coincide.
  void _resolvePoint(PointJoint j, RigidBody a, RigidBody b, double dt) {
    final ra = _toWorld(a, j.anchorA), rb = _toWorld(b, j.anchorB);
    final delta = (b.position + rb) - (a.position + ra);
    final dist = delta.length;
    if (dist < 1e-8) return;

    final invA = a.inverseMass;
    final invB = b.inverseMass;
    final norm = invA + invB;
    if (norm < 1e-8) return;

    final corr = delta / dist;
    if (invA > 0) a.position += corr * (dist * invA / norm);
    if (invB > 0) b.position -= corr * (dist * invB / norm);

    final va = a.velocity + a.angularVelocity.cross(ra);
    final vb = b.velocity + b.angularVelocity.cross(rb);
    final rel = (vb - va).dot(corr);
    var jImpulse = -rel / norm;
    if (j.maxForce > 0) {
      final cap = j.maxForce * dt;
      jImpulse = jImpulse.clamp(-cap, cap);
    }
    if (invA > 0) a.velocity -= corr * (jImpulse * invA);
    if (invB > 0) b.velocity += corr * (jImpulse * invB);
  }

  /// Enforce a [DistanceJoint] along the centre-to-centre line.
  void _resolveDistance(DistanceJoint j, RigidBody a, RigidBody b, double dt) {
    final delta = b.position - a.position;
    final dist = delta.length;
    if (dist < 1e-8) return;
    final dir = delta / dist;
    final err = dist - j.length;

    final invA = a.inverseMass;
    final invB = b.inverseMass;
    final norm = invA + invB;
    if (norm < 1e-8) return;

    final corr = err * j.stiffness;
    if (invA > 0) a.position += dir * (corr * invA / norm);
    if (invB > 0) b.position -= dir * (corr * invB / norm);

    final rel = (b.velocity - a.velocity).dot(dir);
    var jImpulse = -rel / norm;
    if (j.stiffness < 1.0) jImpulse *= j.stiffness;
    if (invA > 0) a.velocity -= dir * (jImpulse * invA);
    if (invB > 0) b.velocity += dir * (jImpulse * invB);
  }

  /// Enforce a [HingeJoint]: pin the anchors and align the two axes.
  void _resolveHinge(HingeJoint j, RigidBody a, RigidBody b, double dt) {
    final wa = a.position + _toWorld(a, j.anchorA);
    final wb = b.position + _toWorld(b, j.anchorB);
    final delta = wb - wa;
    final dist = delta.length;
    if (dist > 1e-8) {
      final invA = a.inverseMass;
      final invB = b.inverseMass;
      final norm = invA + invB;
      if (norm > 1e-8) {
        final corr = delta / dist;
        if (invA > 0) a.position += corr * (dist * invA / norm);
        if (invB > 0) b.position -= corr * (dist * invB / norm);
      }
    }

    // Line the axes up by turning each body the least it can: spin about
    // the hinge axis is left alone. A static side doesn't turn, so the
    // other turns all the way to it.
    final axisWA = _toWorld(a, j.axisA).normalized();
    final axisWB = _toWorld(b, j.axisB).normalized();
    if (axisWA.dot(axisWB) > 0.999999) return; // already aligned
    final Vector3 target;
    if (a.invInertia == 0) {
      target = axisWA;
    } else if (b.invInertia == 0) {
      target = axisWB;
    } else {
      final sum = axisWA + axisWB;
      target = sum.length < 1e-9 ? axisWA : sum.normalized();
    }
    if (a.invInertia > 0) a.rotation = (_rotBetween(axisWA, target) * a.rotation)..normalize();
    if (b.invInertia > 0) b.rotation = (_rotBetween(axisWB, target) * b.rotation)..normalize();
    _limitHinge(j, a, b);
  }

  /// The hinge's angle now (and its rest pose, on the first call).
  double _hingeAngle(HingeJoint j, RigidBody a, RigidBody b) {
    final rel = a.rotation.conjugated() * b.rotation;
    final rest = j._rest ??= rel.clone();
    final q = rel * rest.conjugated();
    final axis = j.axisA.normalized();
    var angle = 2 * math.atan2(q.x * axis.x + q.y * axis.y + q.z * axis.z, q.w);
    if (angle > math.pi) angle -= 2 * math.pi;
    if (angle < -math.pi) angle += 2 * math.pi;
    return j._angle = angle;
  }

  /// Turn the bodies back inside the hinge's limits when they have drifted
  /// past (the velocity solve keeps them from swinging through).
  void _limitHinge(HingeJoint j, RigidBody a, RigidBody b) {
    if (j.lowerAngle == null && j.upperAngle == null) {
      _hingeAngle(j, a, b);
      return;
    }
    final angle = _hingeAngle(j, a, b);
    var excess = 0.0;
    if (j.lowerAngle != null && angle < j.lowerAngle! - 0.01) excess = angle - j.lowerAngle!;
    if (j.upperAngle != null && angle > j.upperAngle! + 0.01) excess = angle - j.upperAngle!;
    if (excess == 0) return;
    final ia = a.invInertia, ib = b.invInertia;
    if (ia + ib == 0) return;
    final axis = _toWorld(a, j.axisA).normalized();
    // Share the turn back by how easily each body turns (b by +, a by -).
    final back = -excess * 0.5;
    if (ib > 0) b.rotation = (Quaternion.axisAngle(axis, back * ib / (ia + ib)) * b.rotation)..normalize();
    if (ia > 0) a.rotation = (Quaternion.axisAngle(axis, -back * ia / (ia + ib)) * a.rotation)..normalize();
    _hingeAngle(j, a, b);
  }

  String _pairKey(RigidBody a, RigidBody b) {
    final lo = a.hashCode < b.hashCode ? a : b;
    final hi = identical(lo, a) ? b : a;
    return '${lo.hashCode}:${hi.hashCode}';
  }

  double _restitution(RigidBody a, RigidBody b) {
    final ra = a.restitution;
    final rb = b.restitution;
    if (ra != null && rb != null) return (ra + rb) * 0.5;
    if (ra != null) return ra;
    if (rb != null) return rb;
    return restitution;
  }

  /// Cast a ray from [origin] along [direction], returning the nearest hit.
  RaycastHit? raycast(World world, Vector3 origin, Vector3 direction,
      {double maxDistance = double.infinity}) {
    if (direction.length2 == 0) return null;
    final dir = direction.normalized();
    RaycastHit? best;
    var bestT = maxDistance;
    for (final b in _bodies(world)) {
      if ((rayMask & b.collisionLayer) == 0) continue;
      final hit = switch (b.shape) {
        BodyShape.sphere => _raySphere(b, b.position, b.radius!, origin, dir, bestT),
        BodyShape.capsule => _rayCapsule(b, origin, dir, bestT),
        BodyShape.box => _rayBox(b, origin, dir, bestT),
        BodyShape.mesh => _rayMesh(b, origin, dir, bestT),
        BodyShape.convex => _rayConvex(b, origin, dir, bestT),
      };
      if (hit != null && hit.t < bestT) {
        bestT = hit.t;
        best = hit;
      }
    }
    return best;
  }

  RaycastHit? _raySphere(RigidBody s, Vector3 center, double r, Vector3 origin, Vector3 dir, double maxT) {
    final oc = origin - center;
    final b = oc.dot(dir);
    final c = oc.length2 - r * r;
    final disc = b * b - c;
    if (disc < 0) return null;
    final t = -b - math.sqrt(disc);
    if (t < 0 || t > maxT) return null;
    final hitPoint = origin + dir * t;
    return RaycastHit(s, hitPoint, (hitPoint - center).normalized(), t);
  }

  RaycastHit? _rayCapsule(RigidBody b, Vector3 origin, Vector3 dir, double maxT) {
    final (p, q) = _capsuleSegment(b);
    final r = b.radius!;
    RaycastHit? best;
    for (final end in [p, q]) {
      final h = _raySphere(b, end, r, origin, dir, best?.t ?? maxT);
      if (h != null) best = h;
    }
    // The cylinder between the caps.
    final axis = q - p;
    final len = axis.length;
    if (len > 0) {
      final u = axis / len;
      final oc = origin - p;
      final dPerp = dir - u * dir.dot(u);
      final oPerp = oc - u * oc.dot(u);
      final a = dPerp.length2;
      if (a > 1e-12) {
        final bb = dPerp.dot(oPerp);
        final c = oPerp.length2 - r * r;
        final disc = bb * bb - a * c;
        if (disc >= 0) {
          final t = (-bb - math.sqrt(disc)) / a;
          final s = (oc + dir * t).dot(u);
          if (t >= 0 && t <= (best?.t ?? maxT) && s >= 0 && s <= len) {
            final hp = origin + dir * t;
            best = RaycastHit(b, hp, (hp - (p + u * s)).normalized(), t);
          }
        }
      }
    }
    return best;
  }

  RaycastHit? _rayBox(RigidBody b, Vector3 origin, Vector3 dir, double maxT) {
    final rot = _rotationOf(b);
    final inv = rot.transposed();
    final o = inv.transformed(origin - b.position);
    final d = inv.transformed(dir.clone());
    final h = b.size * 0.5;
    var tmin = 0.0, tmax = maxT;
    var axis = -1;
    var sign = 0.0;
    for (int i = 0; i < 3; i++) {
      if (d[i].abs() < 1e-12) {
        if (o[i] < -h[i] || o[i] > h[i]) return null;
        continue;
      }
      final t1 = (-h[i] - o[i]) / d[i];
      final t2 = (h[i] - o[i]) / d[i];
      final tn = math.min(t1, t2), tx = math.max(t1, t2);
      if (tn > tmin) {
        tmin = tn;
        axis = i;
        sign = d[i] > 0 ? -1.0 : 1.0;
      }
      tmax = math.min(tmax, tx);
      if (tmax < tmin) return null;
    }
    final nLocal = Vector3.zero();
    if (axis >= 0) nLocal[axis] = sign;
    return RaycastHit(b, origin + dir * tmin, rot.transformed(nLocal), tmin);
  }

  /// A ray against a convex hull: the part of the ray inside every face's
  /// half-space.
  RaycastHit? _rayConvex(RigidBody b, Vector3 origin, Vector3 dir, double maxT) {
    final p = _hullPoly(b);
    var tIn = 0.0, tOut = maxT;
    Vector3? normal;
    for (final f in p.faces) {
      final d0 = f.normal.dot(origin - p.verts[f.corners.first]);
      final dd = f.normal.dot(dir);
      if (dd.abs() < 1e-12) {
        if (d0 > 0) return null; // parallel and outside
        continue;
      }
      final t = -d0 / dd;
      if (dd < 0) {
        if (t > tIn) {
          tIn = t;
          normal = f.normal;
        }
      } else {
        tOut = math.min(tOut, t);
      }
      if (tIn > tOut) return null;
    }
    if (normal == null) return null; // starts inside
    return RaycastHit(b, origin + dir * tIn, normal.clone(), tIn);
  }

  RaycastHit? _rayMesh(RigidBody b, Vector3 origin, Vector3 dir, double maxT) {
    final m = b.meshShape!;
    final rot = _rotationOf(b);
    RaycastHit? best;
    var bestT = maxT;
    for (int t = 0; t < m.triangleCount; t++) {
      final v0 = b.position + rot.transformed(m.vertices[m.indices[t * 3]]);
      final v1 = b.position + rot.transformed(m.vertices[m.indices[t * 3 + 1]]);
      final v2 = b.position + rot.transformed(m.vertices[m.indices[t * 3 + 2]]);
      // Moller-Trumbore.
      final e1 = v1 - v0, e2 = v2 - v0;
      final pv = dir.cross(e2);
      final det = e1.dot(pv);
      if (det.abs() < 1e-12) continue;
      final inv = 1 / det;
      final tv = origin - v0;
      final u = tv.dot(pv) * inv;
      if (u < 0 || u > 1) continue;
      final qv = tv.cross(e1);
      final v = dir.dot(qv) * inv;
      if (v < 0 || u + v > 1) continue;
      final dist = e2.dot(qv) * inv;
      if (dist < 0 || dist >= bestT) continue;
      bestT = dist;
      var n = e1.cross(e2).normalized();
      if (n.dot(dir) > 0) n = -n;
      best = RaycastHit(b, origin + dir * dist, n, dist);
    }
    return best;
  }
}

/// A collision event reported to `onCollide`.
class ContactEvent {
  ContactEvent(this.a, this.b, this.normal, this.depth, this.restitution, this.impactSpeed);

  final int a;
  final int b;

  /// Contact normal, pointing from body [a] toward body [b].
  final Vector3 normal;
  final double depth;
  final double restitution;

  /// How fast the bodies were closing along the normal.
  final double impactSpeed;
}

/// A raycast hit.
class RaycastHit {
  RaycastHit(this.body, this.point, this.normal, this.t);

  final RigidBody body;
  final Vector3 point;
  final Vector3 normal;
  final double t;

  double get distance => t;
}
