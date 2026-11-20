part of 'physics.dart';

// Sequential-impulse contact solver (the Box2D / Bullet family): every
// contact point gets a normal impulse that stops the bodies closing (and
// bounces them when they hit hard enough) plus two friction impulses capped
// by the Coulomb cone, |friction| <= mu * normal. Impulses are accumulated
// over the iterations and carried to the next tick (warm starting), which
// is what lets stacks and resting contacts settle.

/// Local-space inverse inertia (a diagonal tensor) for a body.
Vector3 _invInertiaLocal(RigidBody b) {
  if (b.isStatic) return Vector3.zero();
  final m = b.mass;
  switch (b.shape) {
    case BodyShape.sphere:
      final i = 0.4 * m * b.radius! * b.radius!;
      return Vector3.all(1 / i);
    case BodyShape.capsule:
      final r = b.radius!, h = b.capsuleHalfHeight;
      final len = 2 * h + 2 * r;
      final side = m * (3 * r * r + len * len) / 12;
      final axial = 0.5 * m * r * r;
      return Vector3(1 / side, 1 / axial, 1 / side);
    case BodyShape.box:
      final s = b.size;
      double inv(double a, double c) {
        final i = m * (a * a + c * c) / 12;
        return i > 0 ? 1 / i : 0;
      }
      return Vector3(inv(s.y, s.z), inv(s.x, s.z), inv(s.x, s.y));
    case BodyShape.convex:
      // The full tensor is in [_invInertiaHull]; this diagonal is unused.
      return Vector3.zero();
    case BodyShape.mesh:
      return Vector3.zero();
  }
}

/// A convex hull's local inverse inertia: the solid hull's own tensor (it
/// need not be diagonal) about the body's origin.
Matrix3? _invInertiaHull(RigidBody b) {
  if (b.isStatic || b.shape != BodyShape.convex) return null;
  final unit = b.convexShape!.unitInertia; // for density 1
  final volume = b.convexShape!.volume;
  if (volume <= 0) return null;
  final i = unit.scaled(b.mass / volume);
  if (i.determinant().abs() < 1e-18) return null;
  return i..invert();
}

/// Per-body solver state for one tick.
class _SolverBody {
  _SolverBody(this.body, bool frozen)
      : invMass = frozen ? 0.0 : body.inverseMass,
        rot = _rotationOf(body) {
    invInertia = frozen ? Vector3.zero() : _invInertiaLocal(body);
    invInertiaFull = frozen ? null : _invInertiaHull(body);
  }

  final RigidBody body;
  final double invMass;
  final Matrix3 rot;
  late final Vector3 invInertia;

  /// A local inverse inertia that is not diagonal (convex hulls), used
  /// instead of [invInertia] when set.
  late final Matrix3? invInertiaFull;

  /// World inverse inertia applied to [v]: R * invI * R^T * v.
  Vector3 applyInvInertia(Vector3 v) {
    final local = rot.transposed().transformed(v);
    final full = invInertiaFull;
    if (full != null) {
      full.transform(local);
    } else {
      local.multiply(invInertia);
    }
    return rot.transformed(local);
  }

  /// Split-impulse velocities: they move the body out of overlap during
  /// this tick's integration and are then thrown away, so removing an
  /// overlap never adds bounce.
  final Vector3 pushV = Vector3.zero();
  final Vector3 pushW = Vector3.zero();

  void applyPush(Vector3 impulse, Vector3 r) {
    if (invMass == 0) return;
    pushV.addScaled(impulse, invMass);
    pushW.add(applyInvInertia(r.cross(impulse)));
  }

  void applyAngularImpulse(Vector3 impulse) {
    if (invMass == 0) return;
    body.angularVelocity.add(applyInvInertia(impulse));
  }

  void applyImpulse(Vector3 impulse, Vector3 r) {
    if (invMass == 0) return;
    body.velocity.addScaled(impulse, invMass);
    body.angularVelocity.add(applyInvInertia(r.cross(impulse)));
  }

  Vector3 velocityAt(Vector3 r) => body.velocity + body.angularVelocity.cross(r);
}

/// One solved contact point.
class _SolverPoint {
  _SolverPoint(this.rA, this.rB, this.n, this.t1, this.t2, this.depth);

  final Vector3 rA, rB, n, t1, t2;
  final double depth;
  double normalMass = 0, t1Mass = 0, t2Mass = 0;
  double bias = 0;
  double jn = 0, jt1 = 0, jt2 = 0;

  /// Accumulated split impulse (overlap removal).
  double push = 0;

  /// Contact position on body a, in a's local space (to match next tick).
  late Vector3 localA;
}

/// A contacting pair and its points.
class _SolverContact {
  _SolverContact(this.a, this.b, this.points, this.friction, this.restitution);

  final _SolverBody a, b;
  final List<_SolverPoint> points;
  final double friction;
  final double restitution;

  /// Highest closing speed along a normal before solving (for events).
  double impactSpeed = 0;

  /// Patch friction: when every point shares one normal (a face resting on
  /// a face), friction is solved once at the patch centre (sliding, capped
  /// by mu x the total normal impulse) plus a twist about the normal,
  /// instead of separately at each corner. It converges far faster, which
  /// is what keeps tall stacks from creeping.
  bool patch = false;
  late Vector3 cA, cB, pt1, pt2, pn;
  double pt1Mass = 0, pt2Mass = 0, twistMass = 0, twistRadius = 0;
  double pjt1 = 0, pjt2 = 0, pjTwist = 0;
}

/// Patch friction impulses remembered from last tick.
class _CachedPatch {
  _CachedPatch(this.jt, this.twist);
  final Vector3 jt;
  final double twist;
}

/// Impulses remembered from last tick, by contact position on body a.
class _CachedPoint {
  _CachedPoint(this.localA, this.jn, this.jt);
  final Vector3 localA;
  final double jn;
  final Vector3 jt;
}

/// Two unit tangents perpendicular to [n] (deterministic).
(Vector3, Vector3) _tangents(Vector3 n) {
  final t1 = n.x.abs() < 0.57735 ? Vector3(1, 0, 0).cross(n) : Vector3(0, 1, 0).cross(n);
  t1.normalize();
  final t2 = n.cross(t1)..normalize();
  return (t1, t2);
}

double _effectiveMass(_SolverBody a, _SolverBody b, Vector3 rA, Vector3 rB, Vector3 dir) {
  var k = a.invMass + b.invMass;
  k += a.applyInvInertia(rA.cross(dir)).cross(rA).dot(dir);
  k += b.applyInvInertia(rB.cross(dir)).cross(rB).dot(dir);
  return k > 1e-12 ? 1 / k : 0;
}

extension on PhysicsSystem {
  /// Build solver contacts from narrow-phase points, picking up last tick's
  /// impulses (see [_warmStart]).
  _SolverContact _prepare(_SolverBody a, _SolverBody b, List<_ContactPoint> pts,
      double friction, double restitution, double dt, List<_CachedPoint>? cache,
      [_CachedPatch? patchCache]) {
    final points = <_SolverPoint>[];
    var impact = 0.0;
    for (final cp in pts) {
      final rA = cp.point - a.body.position;
      final rB = cp.point - b.body.position;
      final (t1, t2) = _tangents(cp.normal);
      final p = _SolverPoint(rA, rB, cp.normal, t1, t2, cp.depth)
        ..normalMass = _effectiveMass(a, b, rA, rB, cp.normal)
        ..t1Mass = _effectiveMass(a, b, rA, rB, t1)
        ..t2Mass = _effectiveMass(a, b, rA, rB, t2)
        ..localA = a.rot.transposed().transformed(rA);
      final vn = (b.velocityAt(rB) - a.velocityAt(rA)).dot(cp.normal);
      if (cp.depth < 0) {
        // Not touching yet: let them close the gap this tick, no further.
        p.bias = cp.depth / dt;
      } else if (-vn > restSpeed) {
        p.bias = -restitution * vn;
      }
      if (cp.depth >= 0) impact = math.max(impact, -vn);
      // Warm start from the nearest remembered point.
      if (cache != null) {
        _CachedPoint? best;
        var bestD = 0.01; // within 10 cm
        for (final c in cache) {
          final d = (c.localA - p.localA).length2;
          if (d < bestD) {
            bestD = d;
            best = c;
          }
        }
        if (best != null) {
          p.jn = best.jn;
          p.jt1 = best.jt.dot(t1);
          p.jt2 = best.jt.dot(t2);
        }
      }
      points.add(p);
    }
    final c = _SolverContact(a, b, points, friction, restitution)..impactSpeed = impact;
    final n0 = points.first.n;
    if (points.length >= 2 && points.every((p) => p.n.dot(n0) > 0.9999)) {
      final center = Vector3.zero();
      for (final p in points) {
        center.add(a.body.position + p.rA);
      }
      center.scale(1 / points.length);
      var radius = 0.0;
      for (final p in points) {
        radius += (a.body.position + p.rA - center).length;
      }
      final (t1, t2) = _tangents(n0);
      final rA = center - a.body.position, rB = center - b.body.position;
      final k = a.applyInvInertia(n0).dot(n0) + b.applyInvInertia(n0).dot(n0);
      c
        ..patch = true
        ..cA = rA
        ..cB = rB
        ..pn = n0
        ..pt1 = t1
        ..pt2 = t2
        ..pt1Mass = _effectiveMass(a, b, rA, rB, t1)
        ..pt2Mass = _effectiveMass(a, b, rA, rB, t2)
        ..twistMass = k > 1e-12 ? 1 / k : 0
        ..twistRadius = radius / points.length;
      if (patchCache != null) {
        c.pjt1 = patchCache.jt.dot(t1);
        c.pjt2 = patchCache.jt.dot(t2);
        c.pjTwist = patchCache.twist;
      }
      for (final p in points) {
        p.jt1 = 0;
        p.jt2 = 0;
      }
    }
    return c;
  }

  /// Re-apply last tick's impulses. Runs after every contact is prepared,
  /// so the bounce test above sees the real closing speeds.
  void _warmStart(List<_SolverContact> contacts) {
    for (final c in contacts) {
      if (c.patch) {
        final impulse = c.pt1 * c.pjt1 + c.pt2 * c.pjt2;
        c.a.applyImpulse(-impulse, c.cA);
        c.b.applyImpulse(impulse, c.cB);
        c.a.applyAngularImpulse(c.pn * -c.pjTwist);
        c.b.applyAngularImpulse(c.pn * c.pjTwist);
      }
      for (final p in c.points) {
        final impulse = p.n * p.jn + p.t1 * p.jt1 + p.t2 * p.jt2;
        c.a.applyImpulse(-impulse, p.rA);
        c.b.applyImpulse(impulse, p.rB);
      }
    }
  }

  /// One pass of the split-impulse overlap solve: push velocities that
  /// remove [beta] of each point's overlap this tick, rotating as well as
  /// moving the bodies so a tilted box levels out instead of being lifted.
  void _solvePush(List<_SolverContact> contacts, double dt, double beta) {
    for (final c in contacts) {
      final a = c.a, b = c.b;
      for (final p in c.points) {
        if (p.depth <= 0) continue;
        final dv = (b.pushV + b.pushW.cross(p.rB)) - (a.pushV + a.pushW.cross(p.rA));
        var lambda = (beta * p.depth / dt - dv.dot(p.n)) * p.normalMass;
        final next = math.max(p.push + lambda, 0.0);
        lambda = next - p.push;
        p.push = next;
        final impulse = p.n * lambda;
        a.applyPush(-impulse, p.rA);
        b.applyPush(impulse, p.rB);
      }
    }
  }

  /// Patch friction: sliding at the centre (a circular Coulomb cap) and
  /// twisting about the normal.
  void _solvePatch(_SolverContact c) {
    final a = c.a, b = c.b;
    var total = 0.0;
    for (final p in c.points) {
      total += p.jn;
    }
    final cap = c.friction * total;
    final dv = b.velocityAt(c.cB) - a.velocityAt(c.cA);
    var n1 = c.pjt1 - dv.dot(c.pt1) * c.pt1Mass;
    var n2 = c.pjt2 - dv.dot(c.pt2) * c.pt2Mass;
    final len = math.sqrt(n1 * n1 + n2 * n2);
    if (len > cap && len > 0) {
      n1 *= cap / len;
      n2 *= cap / len;
    }
    final impulse = c.pt1 * (n1 - c.pjt1) + c.pt2 * (n2 - c.pjt2);
    c.pjt1 = n1;
    c.pjt2 = n2;
    a.applyImpulse(-impulse, c.cA);
    b.applyImpulse(impulse, c.cB);

    final twistCap = cap * c.twistRadius;
    final spin = (b.body.angularVelocity - a.body.angularVelocity).dot(c.pn);
    final next = (c.pjTwist - spin * c.twistMass).clamp(-twistCap, twistCap);
    final dTwist = c.pn * (next - c.pjTwist);
    c.pjTwist = next;
    a.applyAngularImpulse(-dTwist);
    b.applyAngularImpulse(dTwist);
  }

  /// One Gauss-Seidel pass over every contact; [reverse] walks each
  /// contact's points backwards (alternating passes cancels the bias a
  /// fixed order leaves in symmetric contacts).
  void _solveVelocities(List<_SolverContact> contacts, {bool reverse = false}) {
    for (final c in contacts) {
      final a = c.a, b = c.b;
      if (c.patch) _solvePatch(c);
      for (final p in reverse ? c.points.reversed : c.points) {
        if (c.patch) {
          _solveNormal(c, p);
          continue;
        }
        // Friction first, capped by the normal impulse from last pass.
        final cap = c.friction * p.jn;
        var dv = b.velocityAt(p.rB) - a.velocityAt(p.rA);
        var lambda = -dv.dot(p.t1) * p.t1Mass;
        var next = (p.jt1 + lambda).clamp(-cap, cap);
        lambda = next - p.jt1;
        p.jt1 = next;
        var impulse = p.t1 * lambda;
        a.applyImpulse(-impulse, p.rA);
        b.applyImpulse(impulse, p.rB);

        dv = b.velocityAt(p.rB) - a.velocityAt(p.rA);
        lambda = -dv.dot(p.t2) * p.t2Mass;
        next = (p.jt2 + lambda).clamp(-cap, cap);
        lambda = next - p.jt2;
        p.jt2 = next;
        impulse = p.t2 * lambda;
        a.applyImpulse(-impulse, p.rA);
        b.applyImpulse(impulse, p.rB);

        _solveNormal(c, p);
      }
    }
  }

  /// Normal impulse at one point: no pulling, only pushing apart.
  void _solveNormal(_SolverContact c, _SolverPoint p) {
    final a = c.a, b = c.b;
    final dv = b.velocityAt(p.rB) - a.velocityAt(p.rA);
    var lambda = (p.bias - dv.dot(p.n)) * p.normalMass;
    final next = math.max(p.jn + lambda, 0.0);
    lambda = next - p.jn;
    p.jn = next;
    final impulse = p.n * lambda;
    a.applyImpulse(-impulse, p.rA);
    b.applyImpulse(impulse, p.rB);
  }
}

/// A joint's velocity constraint, solved with the contacts.
class _JointConstraint {
  _JointConstraint(this.a, this.b, this.joint);
  final _SolverBody a, b;
  final PhysicsJoint joint;

  // Point (ball) part: anchor offsets and the inverse of the 3x3 effective
  // mass; the impulse so far (for maxForce).
  Vector3 rA = Vector3.zero(), rB = Vector3.zero();
  Matrix3? pointMass;
  final Vector3 pointImpulse = Vector3.zero();
  double pointCap = 0;

  // Distance part: the rod direction and its effective mass.
  Vector3 rod = Vector3.zero();
  double rodMass = 0, rodStiffness = 1;

  // Hinge part: the two directions the bodies may not turn about relative
  // to each other, and their effective masses.
  final List<Vector3> lockAxes = <Vector3>[];
  final List<double> lockMasses = <double>[];

  // Hinge limits and motor: the axis, its effective mass, the target speed
  // and its impulse cap, the limits' speed bounds and impulses so far.
  Vector3 hingeAxis = Vector3.zero();
  double axialMass = 0;
  double motorSpeed = 0, motorCap = 0, motorImpulse = 0;
  double? minSpin, maxSpin; // relative spin may not go below / above
  double lowerImpulse = 0, upperImpulse = 0;
}

extension on PhysicsSystem {
  /// The point constraint's 3x3 effective-mass inverse for offsets [rA], [rB].
  Matrix3? _pointMass(_SolverBody a, _SolverBody b, Vector3 rA, Vector3 rB) {
    final k = Matrix3.zero();
    for (int i = 0; i < 3; i++) {
      final e = Vector3.zero()..[i] = 1;
      final col = e * (a.invMass + b.invMass)
        ..add(a.applyInvInertia(rA.cross(e)).cross(rA))
        ..add(b.applyInvInertia(rB.cross(e)).cross(rB));
      k.setColumn(i, col);
    }
    if (k.determinant().abs() < 1e-12) return null;
    return k..invert();
  }

  _JointConstraint? _prepareJoint(_SolverBody a, _SolverBody b, PhysicsJoint j, double dt) {
    if (a.invMass == 0 && b.invMass == 0) return null;
    final c = _JointConstraint(a, b, j);
    switch (j) {
      case PointJoint():
        c
          ..rA = a.rot.transformed(j.anchorA)
          ..rB = b.rot.transformed(j.anchorB)
          ..pointCap = j.maxForce > 0 ? j.maxForce * dt : double.infinity;
        c.pointMass = _pointMass(a, b, c.rA, c.rB);
      case DistanceJoint():
        final d = b.body.position - a.body.position;
        if (d.length2 < 1e-16) return null;
        c
          ..rod = d.normalized()
          ..rodMass = 1 / (a.invMass + b.invMass)
          ..rodStiffness = j.stiffness.clamp(0.0, 1.0);
      case HingeJoint():
        c
          ..rA = a.rot.transformed(j.anchorA)
          ..rB = b.rot.transformed(j.anchorB)
          ..pointCap = double.infinity;
        c.pointMass = _pointMass(a, b, c.rA, c.rB);
        final axis = a.invMass > 0 ? a.rot.transformed(j.axisA) : b.rot.transformed(j.axisB);
        axis.normalize();
        final (t1, t2) = _tangents(axis);
        for (final t in <Vector3>[t1, t2]) {
          final k = a.applyInvInertia(t).dot(t) + b.applyInvInertia(t).dot(t);
          if (k < 1e-12) continue;
          c.lockAxes.add(t);
          c.lockMasses.add(1 / k);
        }
        final k = a.applyInvInertia(axis).dot(axis) + b.applyInvInertia(axis).dot(axis);
        if (k > 1e-12 && (j.motorOn || j.lowerAngle != null || j.upperAngle != null)) {
          c
            ..hingeAxis = axis
            ..axialMass = 1 / k;
          if (j.motorOn) {
            c
              ..motorSpeed = j.motorSpeed
              ..motorCap = j.maxMotorTorque * dt;
          }
          // How far it may still turn this tick before a limit (speculative,
          // so it stops at the limit instead of bouncing off it); past one,
          // a fifth of the overshoot is pushed back per tick.
          final angle = _hingeAngle(j, a.body, b.body);
          double room(double r) => r >= 0 ? r / dt : r * 0.2 / dt;
          if (j.lowerAngle != null) c.minSpin = -room(angle - j.lowerAngle!);
          if (j.upperAngle != null) c.maxSpin = room(j.upperAngle! - angle);
        }
      default:
        return null;
    }
    return c;
  }

  /// One pass over the joints' velocity constraints.
  void _solveJoints(List<_JointConstraint> joints) {
    for (final c in joints) {
      final a = c.a, b = c.b;
      if (c.axialMass > 0) {
        final w = c.hingeAxis;
        double spin() => (b.body.angularVelocity - a.body.angularVelocity).dot(w);
        void turn(double lambda) {
          a.applyAngularImpulse(w * -lambda);
          b.applyAngularImpulse(w * lambda);
        }

        if (c.motorCap > 0) {
          // Drive towards the motor speed with a capped total impulse.
          var lambda = (c.motorSpeed - spin()) * c.axialMass;
          final total = (c.motorImpulse + lambda).clamp(-c.motorCap, c.motorCap);
          lambda = total - c.motorImpulse;
          c.motorImpulse = total;
          turn(lambda);
        }
        final lo = c.minSpin, hi = c.maxSpin;
        if (lo != null) {
          // One-sided: only ever pushes the spin up to its bound.
          final lambda = (lo - spin()) * c.axialMass;
          final total = math.max(0.0, c.lowerImpulse + lambda);
          turn(total - c.lowerImpulse);
          c.lowerImpulse = total;
        }
        if (hi != null) {
          final lambda = (hi - spin()) * c.axialMass;
          final total = math.min(0.0, c.upperImpulse + lambda);
          turn(total - c.upperImpulse);
          c.upperImpulse = total;
        }
      }
      final pm = c.pointMass;
      if (pm != null) {
        // Anchors move together.
        final dv = b.velocityAt(c.rB) - a.velocityAt(c.rA);
        var lambda = pm.transformed(-dv);
        if (c.pointCap.isFinite) {
          final total = c.pointImpulse + lambda;
          final len = total.length;
          if (len > c.pointCap) {
            total.scale(c.pointCap / len);
            lambda = total - c.pointImpulse;
          }
        }
        c.pointImpulse.add(lambda);
        a.applyImpulse(-lambda, c.rA);
        b.applyImpulse(lambda, c.rB);
      }
      if (c.rodMass > 0) {
        // The rod's length doesn't change.
        final rel = (b.body.velocity - a.body.velocity).dot(c.rod);
        final impulse = c.rod * (-rel * c.rodMass * c.rodStiffness);
        a.applyImpulse(-impulse, Vector3.zero());
        b.applyImpulse(impulse, Vector3.zero());
      }
      for (int i = 0; i < c.lockAxes.length; i++) {
        // No turning off the hinge axis, relative to each other.
        final t = c.lockAxes[i];
        final spin = (b.body.angularVelocity - a.body.angularVelocity).dot(t);
        final impulse = t * (-spin * c.lockMasses[i]);
        a.applyAngularImpulse(-impulse);
        b.applyAngularImpulse(impulse);
      }
    }
  }
}
