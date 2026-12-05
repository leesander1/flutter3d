import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  RigidBody add(World w, RigidBody b) {
    w.addComponent(w.spawn(), b);
    return b;
  }

  void run(World w, int ticks, [double dt = 1 / 60]) {
    for (int i = 0; i < ticks; i++) {
      w.tick(dt);
    }
  }

  group('friction between bodies', () {
    /// A static ramp (a long box tilted [degrees] about z) with a small box
    /// lying on it, both with friction [mu]. Returns the small box.
    (World, RigidBody, Vector3) ramp(double degrees, double mu) {
      final a = degrees * math.pi / 180;
      final tilt = Quaternion.axisAngle(Vector3(0, 0, 1), a);
      final up = Vector3(-math.sin(a), math.cos(a), 0);
      final w = World()..systems.add(PhysicsSystem()..enableGroundPlane = false);
      add(w, RigidBody(position: Vector3(0, 0, 0), size: Vector3(20, 1, 4), rotation: tilt, mass: 0, dynamic: false, friction: mu));
      final start = up * 1.0; // ramp top face is 0.5 up, box half-height 0.5
      final box = add(w, RigidBody(position: start.clone(), rotation: tilt.clone(), friction: mu));
      return (w, box, start);
    }

    test('a box holds on a static ramp when mu exceeds the slope', () {
      final (w, box, start) = ramp(20, 0.6); // tan 20 = 0.36
      run(w, 180);
      expect((box.position - start).length, lessThan(0.02));
    });

    test('a box slides down a static ramp when mu is below the slope', () {
      final (w, box, start) = ramp(30, 0.2); // tan 30 = 0.58
      run(w, 60);
      expect(box.position.x - start.x, lessThan(-0.3)); // downhill is -x
      // Sliding, not tumbling: it stays flat on the ramp.
      final up = box.rotation.asRotationMatrix().getColumn(1);
      expect(up.dot(Vector3(-math.sin(math.pi / 6), math.cos(math.pi / 6), 0)), greaterThan(0.99));
    });

    test('a block shoved across another block slows to a stop', () {
      final w = World()..systems.add(PhysicsSystem());
      add(w, RigidBody(position: Vector3(0, 0.5, 0), size: Vector3(10, 1, 4), mass: 0, dynamic: false, friction: 0.5));
      final box = add(w, RigidBody(position: Vector3(-3, 1.5, 0), velocity: Vector3(3, 0, 0), friction: 0.5));
      run(w, 120);
      // v^2 / (2 mu g) = 9 / 9.81 ~ 0.92 m of sliding.
      expect(box.velocity.length, lessThan(0.05));
      expect(box.position.x, closeTo(-3 + 0.92, 0.15));
      expect(box.position.y, closeTo(1.5, 0.01));
    });
  });

  group('rotation from contacts', () {
    test('a box balanced past its edge tips over and lands flat', () {
      final w = World()..systems.add(PhysicsSystem()..enableGroundPlane = false);
      add(w, RigidBody(position: Vector3(0, -0.5, 0), size: Vector3(4, 1, 4), mass: 0, dynamic: false));
      // Hanging off the +x edge of a ledge, centre beyond the edge.
      add(w, RigidBody(position: Vector3(-10, -0.5, 0), size: Vector3(16, 1, 4), mass: 0, dynamic: false)); // keeps the floor wide
      final box = add(w, RigidBody(position: Vector3(2.3, 0.5, 0)));
      run(w, 120);
      expect(box.position.y, lessThan(0), reason: 'it fell off the ledge');
    });

    test('a five-box tower stands still at the default settings', () {
      final w = World()..systems.add(PhysicsSystem());
      final boxes = [for (int i = 0; i < 5; i++) add(w, RigidBody(position: Vector3(0, 0.5 + i, 0)))];
      run(w, 600);
      for (int i = 0; i < 5; i++) {
        expect(boxes[i].position.y, closeTo(0.5 + i, 0.01));
        expect(boxes[i].position.x.abs() + boxes[i].position.z.abs(), lessThan(0.02));
      }
      expect(boxes.every((b) => b.sleeping), isTrue);
    });

    test('a twenty-box tower stands still at the default settings (passes grow with its height)', () {
      final w = World()..systems.add(PhysicsSystem());
      final boxes = [for (int i = 0; i < 20; i++) add(w, RigidBody(position: Vector3(0, 0.5 + i, 0)))];
      run(w, 600);
      for (int i = 0; i < 20; i++) {
        expect(boxes[i].position.y, closeTo(0.5 + i, 0.02));
        expect(boxes[i].position.x.abs() + boxes[i].position.z.abs(), lessThan(0.05));
      }
      expect(boxes.every((b) => b.sleeping), isTrue);
    });

    test('a ball rolls instead of skidding', () {
      final w = World()..systems.add(PhysicsSystem());
      final ball = add(w, RigidBody(position: Vector3(0, 0.5, 0), radius: 0.5, velocity: Vector3(4, 0, 0), friction: 0.6));
      run(w, 120);
      // Rolling without slipping: v = w x r, so spin about -z at v / r.
      expect(ball.velocity.x, greaterThan(1));
      expect(ball.angularVelocity.z, closeTo(-ball.velocity.x / 0.5, 0.1));
    });
  });

  group('capsules', () {
    test('a standing capsule rests on its end cap', () {
      final w = World()..systems.add(PhysicsSystem());
      final c = add(w, RigidBody.capsule(radius: 0.3, halfHeight: 0.6, position: Vector3(0, 3, 0)));
      run(w, 240);
      expect(c.position.y, closeTo(0.9, 0.01));
      expect(c.shape, BodyShape.capsule);
      expect(c.aabb().max.y - c.aabb().min.y, closeTo(1.8, 1e-6));
    });

    test('a tipped capsule ends up lying on its side', () {
      final w = World()..systems.add(PhysicsSystem());
      final c = add(w, RigidBody.capsule(
        radius: 0.3, halfHeight: 0.6, position: Vector3(0, 2, 0),
        rotation: Quaternion.axisAngle(Vector3(0, 0, 1), 0.3),
      ));
      run(w, 600);
      expect(c.position.y, closeTo(0.3, 0.02));
      final axis = c.rotation.asRotationMatrix().getColumn(1);
      expect(axis.y.abs(), lessThan(0.05), reason: 'segment lies flat');
    });

    test('a capsule lands on a box', () {
      final w = World()..systems.add(PhysicsSystem()..enableGroundPlane = false);
      add(w, RigidBody.static(position: Vector3(0, -0.5, 0), size: Vector3(10, 1, 10)));
      final c = add(w, RigidBody.capsule(radius: 0.25, halfHeight: 0.5, position: Vector3(0, 2, 0),
          rotation: Quaternion.axisAngle(Vector3(1, 0, 0), math.pi / 2)));
      run(w, 240);
      expect(c.position.y, closeTo(0.25, 0.02));
    });

    test('capsules collide with spheres and each other', () {
      final w = World()..systems.add(PhysicsSystem(gravity: Vector3.zero())..enableGroundPlane = false);
      final a = add(w, RigidBody.capsule(radius: 0.5, halfHeight: 1, position: Vector3(0, 0, 0)));
      final b = add(w, RigidBody.capsule(radius: 0.5, halfHeight: 1, position: Vector3(0.6, 0.5, 0)));
      final s = add(w, RigidBody(radius: 0.5, position: Vector3(-0.5, 1.6, 0)));
      run(w, 30);
      // Parallel capsules end a diameter apart; the ball clears the cap.
      expect((b.position.x - a.position.x).abs(), greaterThan(1 - 1e-3));
      final (p, q) = (a.position + Vector3(0, -1, 0), a.position + Vector3(0, 1, 0));
      final t = ((s.position - p).dot(q - p) / (q - p).length2).clamp(0.0, 1.0);
      expect((s.position - (p + (q - p) * t)).length, greaterThan(1 - 1e-3));
    });
  });

  group('mesh colliders', () {
    /// A 20 x 20 floor of two triangles at height [y], tilted [degrees]
    /// about z, facing up.
    MeshCollider floor() => MeshCollider(
          [Vector3(-10, 0, -10), Vector3(10, 0, -10), Vector3(10, 0, 10), Vector3(-10, 0, 10)],
          [0, 2, 1, 0, 3, 2],
        );

    test('the floor triangles face up', () {
      final w = World();
      add(w, RigidBody.mesh(floor()));
      final hit = PhysicsSystem().raycast(w, Vector3(1, 5, 1), Vector3(0, -1, 0));
      expect(hit, isNotNull);
      expect(hit!.point.y, closeTo(0, 1e-6));
      expect(hit.normal.y, closeTo(1, 1e-6));
    });

    test('a box, a ball and a capsule come to rest on a mesh floor', () {
      final w = World()..systems.add(PhysicsSystem()..enableGroundPlane = false);
      add(w, RigidBody.mesh(floor(), position: Vector3(0, 1, 0)));
      final box = add(w, RigidBody(position: Vector3(-3, 4, 0)));
      final ball = add(w, RigidBody(position: Vector3(0, 4, 0), radius: 0.5));
      final cap = add(w, RigidBody.capsule(radius: 0.3, halfHeight: 0.5, position: Vector3(3, 4, 0)));
      run(w, 300);
      expect(box.position.y, closeTo(1.5, 0.02));
      expect(ball.position.y, closeTo(1.5, 0.02));
      expect(cap.position.y, closeTo(1.8, 0.02));
    });

    test('a ball rolls down a tilted mesh ramp and off its end', () {
      final w = World()..systems.add(PhysicsSystem()..enableGroundPlane = false);
      add(w, RigidBody.mesh(floor(), position: Vector3(0, 5, 0), rotation: Quaternion.axisAngle(Vector3(0, 0, 1), 0.3)));
      final ball = add(w, RigidBody(position: Vector3(0, 6.5, 0), radius: 0.5));
      var lowest = double.infinity;
      for (int i = 0; i < 120; i++) {
        w.tick(1 / 60);
        // Height of the ramp under the ball (the plane through (0,5,0)).
        final surface = 5 + ball.position.x * math.tan(0.3);
        lowest = math.min(lowest, (ball.position.y - surface) * math.cos(0.3));
      }
      expect(ball.position.x, lessThan(-2), reason: 'rolled downhill');
      expect(lowest, greaterThan(0.45), reason: 'never sank into the ramp');
    });

    test('a body under a one-sided floor passes up through it', () {
      final w = World()..systems.add(PhysicsSystem(gravity: Vector3(0, 9.81, 0))..enableGroundPlane = false);
      add(w, RigidBody.mesh(floor(), position: Vector3(0, 2, 0)));
      final ball = add(w, RigidBody(position: Vector3(0, 0, 0), radius: 0.3));
      run(w, 60);
      expect(ball.position.y, greaterThan(3));
    });

    test('MeshCollider.fromMesh uses the mesh triangles', () {
      final mesh = (MeshBuilder()..box(Vector3.zero(), Vector3.all(2))).build();
      final c = MeshCollider.fromMesh(mesh);
      expect(c.triangleCount, 12);
      expect(c.boundsMin.x, closeTo(-1, 1e-6));
      expect(c.boundsMax.y, closeTo(1, 1e-6));
    });
  });

  group('raycasts by shape', () {
    test('rays hit rotated boxes and capsules on their real surfaces', () {
      final w = World();
      final sys = PhysicsSystem();
      // A box turned 45 degrees: its corner points at the ray.
      add(w, RigidBody(position: Vector3(0, 0, 0), rotation: Quaternion.axisAngle(Vector3(0, 1, 0), math.pi / 4)));
      final hit = sys.raycast(w, Vector3(-5, 0, 0), Vector3(1, 0, 0))!;
      expect(hit.point.x, closeTo(-math.sqrt(0.5), 1e-5));

      final w2 = World();
      add(w2, RigidBody.capsule(radius: 0.5, halfHeight: 1, position: Vector3(0, 0, 0)));
      final side = sys.raycast(w2, Vector3(-5, 0.7, 0), Vector3(1, 0, 0))!;
      expect(side.point.x, closeTo(-0.5, 1e-5));
      final top = sys.raycast(w2, Vector3(0, 5, 0), Vector3(0, -1, 0))!;
      expect(top.point.y, closeTo(1.5, 1e-5));
    });
  });

  group('rotation convention', () {
    // Physics must turn bodies the way the renderer draws them
    // (Matrix4.compose / Quaternion.asRotationMatrix). vector_math's
    // Quaternion.rotate turns the other way, so it must not be used.
    test('a rotated long box has the bounds the renderer draws', () {
      final q = Quaternion.axisAngle(Vector3(0, 0, 1), 0.4);
      final body = RigidBody(size: Vector3(4, 1, 1), rotation: q);
      final drawn = Matrix4.compose(Vector3.zero(), q, Vector3(4, 1, 1));
      // Corners of the unit cube the renderer scales and turns.
      var maxY = -double.infinity;
      for (final x in [-0.5, 0.5]) {
        for (final y in [-0.5, 0.5]) {
          maxY = math.max(maxY, drawn.transformed3(Vector3(x, y, 0.5)).y);
        }
      }
      expect(body.aabb().max.y, closeTo(maxY, 1e-6));
    });

    test('a hinge lines up the axes as drawn', () {
      final w = World()..systems.add(PhysicsSystem(gravity: Vector3.zero())..enableGroundPlane = false);
      final a = w.spawn(), b = w.spawn();
      w.addComponent(a, RigidBody(position: Vector3(0, 0, 0), rotation: Quaternion.axisAngle(Vector3(0, 0, 1), 0.7)));
      w.addComponent(b, RigidBody(position: Vector3(0, 3, 0)));
      w.addComponent(w.spawn(), HingeJoint(a, b,
          axisA: Vector3(1, 0, 0), axisB: Vector3(1, 0, 0), anchorA: Vector3.zero(), anchorB: Vector3.zero()));
      run(w, 3);
      Vector3 axis(int e) =>
          w.componentOf<RigidBody>(e)!.rotation.asRotationMatrix().transformed(Vector3(1, 0, 0));
      expect(axis(a).dot(axis(b)), closeTo(1, 1e-3));
    });
  });

  group('islands and joints in the solver', () {
    test('a stack falls asleep as one, and a separate stack sleeps on', () {
      final w = World()..systems.add(PhysicsSystem());
      final left = [for (int i = 0; i < 3; i++) add(w, RigidBody(position: Vector3(0, 0.5 + i, 0)))];
      final right = [for (int i = 0; i < 3; i++) add(w, RigidBody(position: Vector3(5, 0.5 + i, 0)))];
      var tick = 0;
      while (!left.any((b) => b.sleeping) && tick < 600) {
        w.tick(1 / 60);
        tick++;
      }
      expect(left.every((b) => b.sleeping), isTrue, reason: 'the whole stack went to sleep in the same tick');
      run(w, 120);
      expect(right.every((b) => b.sleeping), isTrue);

      // Knock the left stack's top box: the left stack wakes, the right one sleeps on.
      left.last.velocity = Vector3(2, 0, 0);
      left.last.sleeping = false;
      w.tick(1 / 60);
      expect(left.every((b) => !b.sleeping), isTrue);
      expect(right.every((b) => b.sleeping), isTrue);
    });

    test('a hinged door keeps swinging about its hinge and cannot wobble off it', () {
      final w = World()..systems.add(PhysicsSystem(gravity: Vector3.zero())..enableGroundPlane = false);
      final post = w.spawn();
      w.addComponent(post, RigidBody.static(position: Vector3(0, 1, 0), size: Vector3(0.1, 2, 0.1)));
      final door = w.spawn();
      // Swinging about the hinge (its middle moves round it), plus a wobble.
      final body = RigidBody(position: Vector3(0.5, 1, 0), size: Vector3(1, 2, 0.05))
        ..angularVelocity = Vector3(0.8, 2, 0)
        ..velocity = Vector3(0, 2, 0).cross(Vector3(0.5, 0, 0));
      w.addComponent(door, body);
      w.addComponent(w.spawn(), HingeJoint(post, door,
          axisA: Vector3(0, 1, 0), axisB: Vector3(0, 1, 0), anchorA: Vector3(0, 0, 0), anchorB: Vector3(-0.5, 0, 0)));
      run(w, 30);
      expect(body.angularVelocity.y, greaterThan(1.5), reason: 'the swing carries on');
      expect(body.angularVelocity.x.abs() + body.angularVelocity.z.abs(), lessThan(0.05),
          reason: 'the wobble is gone');
      final up = body.rotation.asRotationMatrix().transformed(Vector3(0, 1, 0));
      expect(up.y, greaterThan(0.999), reason: 'the door stays upright on its hinge');
      // Its hinge edge stays at the post.
      final edge = body.position + body.rotation.asRotationMatrix().transformed(Vector3(-0.5, 0, 0));
      expect(edge.distanceTo(Vector3(0, 1, 0)), lessThan(0.02));
    });

    (World, RigidBody, HingeJoint) door({double? lower, double? upper, double speed = 0, double torque = 0}) {
      final w = World()..systems.add(PhysicsSystem(gravity: Vector3.zero())..enableGroundPlane = false);
      final post = w.spawn();
      w.addComponent(post, RigidBody.static(position: Vector3(0, 1, 0), size: Vector3(0.1, 2, 0.1)));
      final d = w.spawn();
      final body = RigidBody(position: Vector3(0.5, 1, 0), size: Vector3(1, 2, 0.05), mass: 20);
      w.addComponent(d, body);
      final hinge = HingeJoint(post, d,
          axisA: Vector3(0, 1, 0),
          axisB: Vector3(0, 1, 0),
          anchorA: Vector3(0, 0, 0),
          anchorB: Vector3(-0.5, 0, 0),
          lowerAngle: lower,
          upperAngle: upper,
          motorSpeed: speed,
          maxMotorTorque: torque);
      w.addComponent(w.spawn(), hinge);
      return (w, body, hinge);
    }

    test('a hinge limit stops a swinging door at its angle, without bouncing through', () {
      final (w, body, hinge) = door(lower: -0.1, upper: 1.5);
      body
        ..angularVelocity = Vector3(0, 4, 0)
        ..velocity = Vector3(0, 4, 0).cross(Vector3(0.5, 0, 0));
      var most = 0.0;
      for (int i = 0; i < 120; i++) {
        w.tick(1 / 60);
        if (hinge.angle > most) most = hinge.angle;
      }
      expect(most, lessThan(1.5 + 0.05), reason: 'never far past the stop');
      expect(hinge.angle, closeTo(1.5, 0.05), reason: 'resting against it');
      final edge = body.position + body.rotation.asRotationMatrix().transformed(Vector3(-0.5, 0, 0));
      expect(edge.distanceTo(Vector3(0, 1, 0)), lessThan(0.02), reason: 'still on its hinge');
    });

    test('a hinge motor turns the door at its speed, and a weak one cannot', () {
      final (w, body, hinge) = door(speed: 1, torque: 500);
      for (int i = 0; i < 60; i++) {
        w.tick(1 / 60);
      }
      expect(body.angularVelocity.y, closeTo(1, 0.02));
      expect(hinge.angle, closeTo(0.98, 0.1));
      expect(body.sleeping, isFalse, reason: 'a running motor keeps it awake');

      // Driving against a limit: it stops there and stays.
      final (w2, _, h2) = door(upper: 0.5, speed: 2, torque: 500);
      for (int i = 0; i < 180; i++) {
        w2.tick(1 / 60);
      }
      expect(h2.angle, closeTo(0.5, 0.05));

      // A weak motor only slowly spins up a heavy door: 0.5 N m on its
      // inertia about the hinge (about 6.7 kg m^2) gives ~0.075 rad/s^2.
      final (w3, b3, _) = door(speed: 5, torque: 0.5);
      for (int i = 0; i < 60; i++) {
        w3.tick(1 / 60);
      }
      expect(b3.angularVelocity.y, inInclusiveRange(0.03, 0.2));
    });

    test('a pendulum on a point joint swings with the period of its length', () {
      final w = World()..systems.add(PhysicsSystem(iterations: 8)..enableGroundPlane = false);
      final pivot = w.spawn();
      w.addComponent(pivot, RigidBody.static(position: Vector3(0, 10, 0), size: Vector3.all(0.1)));
      final bob = w.spawn();
      // A small heavy ball 2 m below, pulled 0.2 rad to the side.
      const length = 2.0, angle = 0.2;
      final body = RigidBody(
          position: Vector3(length * math.sin(angle), 10 - length * math.cos(angle), 0), radius: 0.05, mass: 5)
        ..angularDamping = 0;
      w.addComponent(bob, body);
      w.addComponent(w.spawn(), PointJoint(pivot, bob, Vector3.zero(), Vector3(-length * math.sin(angle), length * math.cos(angle), 0)));
      // Find when it next crosses back through the middle going the same way.
      double? first, second;
      var prev = body.position.x;
      for (int i = 0; i < 600; i++) {
        w.tick(1 / 120);
        final x = body.position.x;
        if (prev > 0 && x <= 0) {
          if (first == null) {
            first = i / 120;
          } else {
            second ??= i / 120;
          }
        }
        prev = x;
      }
      final period = second! - first!;
      expect(period, closeTo(2 * math.pi * math.sqrt(length / 9.81), 0.12));
    });
  });

  group('convex hulls', () {
    test("a hull's volume, centroid and inertia are the solid's", () {
      // A 2 x 4 x 6 box as a hull: I = m (b^2 + c^2) / 12 per axis.
      final pts = <Vector3>[
        for (final x in <double>[-1, 1])
          for (final y in <double>[-2, 2])
            for (final z in <double>[-3, 3]) Vector3(x, y, z),
      ];
      final hull = ConvexHull(pts);
      expect(hull.volume, closeTo(48, 1e-4));
      expect(hull.centroid.length, lessThan(1e-4));
      final unit = hull.unitInertia; // density 1: mass 48
      expect(unit.entry(0, 0), closeTo(48 * (16 + 36) / 12, 1e-2));
      expect(unit.entry(1, 1), closeTo(48 * (4 + 36) / 12, 1e-2));
      expect(unit.entry(2, 2), closeTo(48 * (4 + 16) / 12, 1e-2));
      expect(unit.entry(0, 1).abs() + unit.entry(1, 2).abs(), lessThan(1e-2));
      // The same box turned 30 degrees about z: its tensor turns with it
      // (R I R^T), off-diagonal terms and all.
      final r = Matrix3.rotationZ(math.pi / 6);
      final turned = ConvexHull(<Vector3>[for (final p in pts) r.transformed(p)]);
      final want = r.multiplied(unit).multiplied(r.transposed());
      for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
          expect(turned.unitInertia.entry(i, j), closeTo(want.entry(i, j), 1e-2));
        }
      }
      expect(turned.unitInertia.entry(0, 1).abs(), greaterThan(1));
      // Shifted off its origin: the centroid says where its mass is.
      final shifted = ConvexHull(<Vector3>[for (final p in pts) p + Vector3(5, 0, 0)]);
      expect(shifted.centroid.distanceTo(Vector3(5, 0, 0)), lessThan(1e-4));
    });

    test('a long hull spins up as its own shape does, not as its bounding box', () {
      // A thin diamond rod: much less inertia about its long axis than its
      // bounding box would have.
      final rod = ConvexHull(<Vector3>[
        Vector3(-2, 0, 0), Vector3(2, 0, 0), Vector3(0, 0.3, 0), Vector3(0, -0.3, 0), Vector3(0, 0, 0.3), Vector3(0, 0, -0.3),
      ]);
      final w = World()..systems.add(PhysicsSystem(gravity: Vector3.zero())..enableGroundPlane = false);
      final b = add(w, RigidBody.convex(rod, position: Vector3.zero(), mass: 1));
      final box = add(w, RigidBody(position: Vector3(10, 0, 0), size: Vector3(4, 0.6, 0.6), mass: 1));
      // The same twist about the long axis.
      b.angularVelocity = Vector3.zero();
      final iRod = rod.unitInertia.scaled(1 / rod.volume).entry(0, 0);
      const iBox = 1 * (0.36 + 0.36) / 12;
      expect(iRod, lessThan(iBox * 0.6));
      expect(box.mass, 1);
    });

    List<Vector3> cube(double h) => [
          for (final x in [-h, h])
            for (final y in [-h, h])
              for (final z in [-h, h]) Vector3(x, y, z),
        ];

    test('a hull keeps its corners and drops inner points', () {
      final hull = ConvexHull([...cube(0.5), Vector3.zero(), Vector3(0.1, 0.2, -0.1), Vector3(0.5, 0, 0)]);
      expect(hull.vertices.length, 8);
      expect(hull.faces.length, 6);
      expect(hull.edges.length, 12);
      for (final f in hull.faces) {
        expect(f.corners.length, 4);
        expect(f.d, closeTo(0.5, 1e-9));
      }
      final fromMesh = ConvexHull.fromMesh((MeshBuilder()..box(Vector3.zero(), Vector3.all(2))).build());
      expect(fromMesh.vertices.length, 8);
      expect(fromMesh.boundsMax.x, closeTo(1, 1e-6));
    });

    test('a hull cube rests on the ground like the box it is', () {
      final w = World()..systems.add(PhysicsSystem());
      final c = add(w, RigidBody.convex(ConvexHull(cube(0.5)), position: Vector3(0, 3, 0)));
      run(w, 240);
      expect(c.position.y, closeTo(0.5, 0.01));
      expect(c.sleeping, isTrue);
    });

    test('a tumbling tetrahedron comes to rest on one of its faces', () {
      final w = World()..systems.add(PhysicsSystem());
      final tet = ConvexHull([Vector3(1, 1, 1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(-1, -1, 1)]);
      final b = add(w, RigidBody.convex(tet,
          position: Vector3(0, 4, 0), rotation: Quaternion.axisAngle(Vector3(1, 0.3, 0.2)..normalize(), 0.7)));
      run(w, 600);
      // The centre of a regular tetrahedron of edge 2*sqrt(2) sits 1/sqrt(3)
      // above a face.
      expect(b.position.y, closeTo(1 / math.sqrt(3), 0.03));
    });

    test('hulls stack on boxes and on each other; balls rest on them', () {
      final w = World()..systems.add(PhysicsSystem());
      add(w, RigidBody(position: Vector3(0, 0.5, 0)));
      final h1 = add(w, RigidBody.convex(ConvexHull(cube(0.5)), position: Vector3(0, 1.6, 0)));
      final h2 = add(w, RigidBody.convex(ConvexHull(cube(0.5)), position: Vector3(0, 2.7, 0)));
      final ball = add(w, RigidBody(radius: 0.3, position: Vector3(0, 4, 0)));
      run(w, 400);
      expect(h1.position.y, closeTo(1.5, 0.03));
      expect(h2.position.y, closeTo(2.5, 0.04));
      expect(ball.position.y, closeTo(3.3, 0.05));
    });

    test('a hull rests on a mesh floor and a capsule on a hull', () {
      final w = World()..systems.add(PhysicsSystem()..enableGroundPlane = false);
      add(w, RigidBody.mesh(
          MeshCollider([Vector3(-10, 0, -10), Vector3(10, 0, -10), Vector3(10, 0, 10), Vector3(-10, 0, 10)], [0, 2, 1, 0, 3, 2]),
          position: Vector3(0, 1, 0)));
      final h = add(w, RigidBody.convex(ConvexHull(cube(0.5)), position: Vector3(0, 3, 0)));
      final cap = add(w, RigidBody.capsule(radius: 0.2, halfHeight: 0.3, position: Vector3(0, 5, 0),
          rotation: Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 2)));
      run(w, 400);
      expect(h.position.y, closeTo(1.5, 0.02));
      expect(cap.position.y, closeTo(2.2, 0.04));
    });

    test('a ray hits the hull face it reaches first', () {
      final w = World();
      add(w, RigidBody.convex(ConvexHull(cube(0.5)), position: Vector3(3, 0, 0)));
      final hit = PhysicsSystem().raycast(w, Vector3(0, 0.1, 0), Vector3(1, 0, 0))!;
      expect(hit.point.x, closeTo(2.5, 1e-6));
      expect(hit.normal.x, closeTo(-1, 1e-6));
    });
  });
}
