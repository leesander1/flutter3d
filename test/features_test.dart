import 'dart:math' as math;
import 'package:material_ui/material_ui.dart' hide Transform;
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('loadObj', () {
    test('parses positions and triangulates faces into colored mesh', () {
      const obj = '''
v -1 -1 0
v  1 -1 0
v  1  1 0
v -1  1 0
f 1 2 3
f 1 3 4
''';
      final model = loadObj(obj);
      expect(model.faceCount, 2);
      expect(model.mesh.positions.length, 6); // 2 tris * 3 verts
      expect(model.mesh.colors.length, 6);
    });

    test('handles faces with texcoord/normal indices', () {
      const obj = '''
v 0 0 0
v 1 0 0
v 0 1 0
vn 0 0 1
vt 0 0
f 1/1/1 2/1/1 3/1/1
''';
      final model = loadObj(obj);
      expect(model.faceCount, 1);
      expect(model.mesh.positions.length, 3);
    });

    test('normalizes into a roughly unit cube', () {
      const obj = '''
v 0 0 0
v 10 0 0
v 10 10 0
v 0 10 0
f 1 2 3
f 1 3 4
''';
      final model = loadObj(obj);
      final pts = model.mesh.positions;
      var minX = pts.first.x, maxX = pts.first.x;
      var minY = pts.first.y, maxY = pts.first.y;
      for (final p in pts) {
        if (p.x < minX) minX = p.x;
        if (p.x > maxX) maxX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.y > maxY) maxY = p.y;
      }
      // Width/height should be ~1 after normalization.
      expect(maxX - minX, closeTo(1.0, 0.15));
      expect(maxY - minY, closeTo(1.0, 0.15));
    });

    test('imported model is renderable: interleaved buffer + ECS component', () {
      // Load a Blender-style OBJ cube (the same source the sandbox uses).
      const obj = '''
v -1 -1  1
v  1 -1  1
v  1  1  1
v -1  1  1
v -1 -1 -1
v  1 -1 -1
v  1  1 -1
v -1  1 -1
f 1 2 3 4
f 5 8 7 6
f 1 5 6 2
f 4 3 7 8
f 2 6 7 3
f 1 4 8 5
''';
      final model = loadObj(obj);

      // 6 quads -> 12 triangles -> 36 vertices, all with colors.
      expect(model.faceCount, 12);
      final mesh = model.mesh;
      expect(mesh.vertexCount, 36);
      expect(mesh.colors.length, mesh.vertexCount);

      // The interleaved buffer is exactly what RenderDevice.upload expects:
      // 7 floats per vertex, no NaN / out-of-range colors, positions in unit cube.
      final interleaved = mesh.interleaved();
      expect(interleaved.length, mesh.vertexCount * 7);
      for (final v in interleaved) {
        expect(v.isFinite, isTrue);
      }

      // Attach the mesh to an ECS entity via MeshRender and tick physics on it.
      final world = World();
      world.systems.add(PhysicsSystem());
      final box = world.spawn();
      world.addComponent(box, MeshRender(mesh));
      world.addComponent(box, RigidBody(position: Vector3(0, 3, 0)));

      for (int i = 0; i < 60; i++) {
        world.tick(1.0 / 20.0);
      }

      // The render component survived simulation and the body settled on ground.
      expect(world.componentOf<MeshRender>(box), isNotNull);
      expect(world.componentOf<RigidBody>(box)!.position.y, closeTo(0.5, 1e-6));
    });
  });

  group('RigidBody + PhysicsSystem', () {
    test('gravity pulls a body down and the ground stops it', () {
      final world = World();
      world.systems.add(PhysicsSystem());

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(0, 5, 0)));

      // Tick until settled (deterministic).
      for (int i = 0; i < 120; i++) {
        world.tick(1.0 / 20.0);
      }

      final body = world.componentOf<RigidBody>(box)!;
      // Should rest at ground (size 1 => center y = 0.5).
      expect(body.position.y, closeTo(0.5, 1e-6));
      // Vertical velocity should be ~0 once resting.
      expect(body.velocity.y.abs(), lessThan(0.5));
    });

    test('two overlapping bodies resolve (AABB collision)', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3.zero()));

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0.1, 0, 0)));

      world.tick(1.0 / 20.0);

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      // After resolution, boxes should no longer overlap along X.
      expect((bodyA.position.x - bodyB.position.x).abs(), greaterThanOrEqualTo(1.0 - 1e-6));
    });

    test('static bodies (mass 0) never move', () {
      final world = World();
      world.systems.add(PhysicsSystem());

      final staticBody = world.spawn();
      world.addComponent(staticBody, RigidBody(position: Vector3(0, 0, 0), mass: 0, dynamic: false));

      for (int i = 0; i < 60; i++) {
        world.tick(1.0 / 20.0);
      }
      final body = world.componentOf<RigidBody>(staticBody)!;
      expect(body.position.y, closeTo(0.0, 1e-9));
    });

    test('Aabb.intersects works', () {
      final a = Aabb(Vector3(0, 0, 0), Vector3(1, 1, 1));
      final b = Aabb(Vector3(0.5, 0.5, 0.5), Vector3(2, 2, 2));
      final c = Aabb(Vector3(3, 3, 3), Vector3(4, 4, 4));
      expect(a.intersects(b), isTrue);
      expect(a.intersects(c), isFalse);
    });

    test('a resting body falls asleep and stops moving', () {
      final world = World();
      world.systems.add(PhysicsSystem());

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(0, 5, 0)));

      // Drop it and keep ticking; once settled it should sleep.
      for (int i = 0; i < 300; i++) {
        world.tick(1.0 / 20.0);
      }

      final body = world.componentOf<RigidBody>(box)!;
      expect(body.sleeping, isTrue, reason: 'settled body should fall asleep');
      expect(body.position.y, closeTo(0.5, 1e-6));
      expect(body.velocity.length, lessThan(1e-3));
    });

    test('a collision wakes a sleeping body', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3.zero()));

      // One resting body (already asleep), one moving toward it.
      final a = world.spawn();
      final bodyA = RigidBody(position: Vector3(0, 0, 0));
      bodyA.sleeping = true;
      world.addComponent(a, bodyA);

      final b = world.spawn();
      world.addComponent(b, RigidBody(
          position: Vector3(5, 0, 0), velocity: Vector3(-5, 0, 0)));

      // Run until they collide.
      for (int i = 0; i < 40; i++) {
        world.tick(1.0 / 20.0);
      }

      expect(world.componentOf<RigidBody>(a)!.sleeping, isFalse,
          reason: 'hit body should wake');
    });

    test('a collision wakes the whole resting stack through the contact graph',
        () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3.zero()));

      // A vertical stack of 3 unit boxes resting exactly on each other, with a
      // static ground below. All three fall asleep as a resting unit.
      final ids = <int>[];
      for (int i = 0; i < 3; i++) {
        final id = world.spawn();
        final rb = RigidBody(position: Vector3(0, 0.5 + i * 1.0, 0));
        world.addComponent(id, rb);
        rb.sleeping = true;
        ids.add(id);
      }

      // A moving body approaches and collides with the middle box, which wakes
      // and should propagate wake through the contact graph to the top and
      // bottom boxes of the stack.
      final mover = world.spawn();
      world.addComponent(mover, RigidBody(
          position: Vector3(4, 1.5, 0), velocity: Vector3(-3, 0, 0)));

      for (int i = 0; i < 30; i++) {
        world.tick(1.0 / 20.0);
      }

      // The whole connected stack wakes as a unit, not just the hit box.
      for (final id in ids) {
        expect(world.componentOf<RigidBody>(id)!.sleeping, isFalse,
            reason: 'resting stack should wake as a unit');
      }
    });

    test('gravity wakes an unsupported sleeping body so it falls', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3(0, -9.81, 0)));

      // A body floating mid-air (no ground, no contact) marked asleep. Under
      // gravity it has no support, so wake-on-gravity must wake it and let it
      // fall instead of floating forever.
      final id = world.spawn();
      final rb = RigidBody(position: Vector3(0, 10, 0));
      rb.sleeping = true;
      world.addComponent(id, rb);

      for (int i = 0; i < 3; i++) {
        world.tick(1.0 / 20.0);
      }

      final body = world.componentOf<RigidBody>(id)!;
      expect(body.sleeping, isFalse, reason: 'unsupported sleeping body should wake');
      expect(body.position.y, lessThan(10.0),
          reason: 'woken body should start falling');
    });

    test('gravity does not wake a body resting on the ground', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3(0, -9.81, 0)));

      // A body resting on the implicit ground plane, marked asleep. It is
      // supported, so wake-on-gravity must NOT wake it (it stays asleep).
      final id = world.spawn();
      final rb = RigidBody(position: Vector3(0, 0.5, 0));
      rb.sleeping = true;
      world.addComponent(id, rb);

      for (int i = 0; i < 3; i++) {
        world.tick(1.0 / 20.0);
      }

      final body = world.componentOf<RigidBody>(id)!;
      expect(body.sleeping, isTrue,
          reason: 'supported resting body should stay asleep');
      expect(body.position.y, closeTo(0.5, 1e-6));
    });

    test('friction bleeds horizontal velocity while resting on the ground', () {
      // Coulomb friction: the ground's grip comes from the body's weight
      // pressing on it (no gravity, no grip).
      final world = World();
      world.systems.add(PhysicsSystem());

      final box = world.spawn();
      // Start already resting on the floor but sliding sideways, high friction.
      world.addComponent(box, RigidBody(
          position: Vector3(0, 0.5, 0),
          velocity: Vector3(3, 0, 0),
          friction: 1.0));

      for (int i = 0; i < 120; i++) {
        world.tick(1.0 / 20.0);
      }

      final body = world.componentOf<RigidBody>(box)!;
      // Sliding should stop: friction drags x-velocity toward 0.
      expect(body.velocity.x.abs(), lessThan(0.05));
    });

    test('spatial hash: bodies in different cells never collide', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3.zero(), cellSize: 2.0));

      // Two boxes far apart (well outside a 2-unit cell) — no contact.
      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(100, 0, 0)));

      for (int i = 0; i < 60; i++) {
        world.tick(1.0 / 20.0);
      }

      // Neither moved (no gravity, no overlap).
      expect(world.componentOf<RigidBody>(a)!.position.x, closeTo(0, 1e-9));
      expect(world.componentOf<RigidBody>(b)!.position.x, closeTo(100, 1e-9));
    });

    test('spatial hash: overlapping bodies in a shared cell still resolve', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3.zero(), cellSize: 2.0));

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0.1, 0, 0)));

      world.tick(1.0 / 20.0);

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      // Same behavior as the O(n²) path: boxes pushed apart along X.
      expect((bodyA.position.x - bodyB.position.x).abs(),
          greaterThanOrEqualTo(1.0 - 1e-6));
    });

    test('spatial hash matches the O(n²) fallback for scattered bodies', () {
      // Reference: cellSize 0 -> full pairwise pass.
      final ref = World();
      ref.systems.add(PhysicsSystem(gravity: Vector3.zero(), cellSize: 0));
      // Hashed: default 2-unit cells.
      final hashed = World();
      hashed.systems.add(PhysicsSystem(gravity: Vector3.zero()));

      final positions = <Vector3>[
        Vector3(0, 0, 0),
        Vector3(0.2, 0, 0),
        Vector3(2.2, 0, 0), // next cell over
        Vector3(3.0, 0, 0),
        Vector3(9, 9, 9), // far away
      ];

      for (final p in positions) {
        final a = ref.spawn();
        ref.addComponent(a, RigidBody(position: p.clone()));
        final b = hashed.spawn();
        hashed.addComponent(b, RigidBody(position: p.clone()));
      }

      // Step both identically.
      for (int i = 0; i < 20; i++) {
        ref.tick(1.0 / 20.0);
        hashed.tick(1.0 / 20.0);
      }

      // End-state positions must match exactly (determinism across broad phase).
      final refBodies = ref.entities.toList();
      final hashBodies = hashed.entities.toList();
      for (int i = 0; i < refBodies.length; i++) {
        final rp = ref.componentOf<RigidBody>(refBodies[i])!.position;
        final hp = hashed.componentOf<RigidBody>(hashBodies[i])!.position;
        expect(hp.x, closeTo(rp.x, 1e-9));
        expect(hp.y, closeTo(rp.y, 1e-9));
        expect(hp.z, closeTo(rp.z, 1e-9));
      }
    });

    test('a vertical stack settles without sinking (positional iteration)', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 6));

      // Stack 6 unit boxes vertically, each resting on the one below.
      final ids = <int>[];
      for (int i = 0; i < 6; i++) {
        final id = world.spawn();
        world.addComponent(id, RigidBody(position: Vector3(0, 0.5 + i * 1.0, 0)));
        ids.add(id);
      }

      // Tick until the stack settles.
      for (int i = 0; i < 400; i++) {
        world.tick(1.0 / 20.0);
      }

      final ys = <double>[
        for (final id in ids)
            world.componentOf<RigidBody>(id)!.position.y,
      ];
      // Each box's center should sit at ~0.5 + k (unit boxes stacked exactly).
      for (int k = 0; k < ys.length; k++) {
        expect(ys[k], closeTo(0.5 + k, 0.15));
      }
      // No overlap: consecutive centers differ by ~1.0.
      for (int k = 1; k < ys.length; k++) {
        expect(ys[k] - ys[k - 1], closeTo(1.0, 0.15));
      }
    });

    test('more iterations settle a stack tighter', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 10));

      final ids = <int>[];
      for (int i = 0; i < 4; i++) {
        final id = world.spawn();
        world.addComponent(id, RigidBody(position: Vector3(0, 0.5 + i * 1.0, 0)));
        ids.add(id);
      }

      for (int i = 0; i < 400; i++) {
        world.tick(1.0 / 20.0);
      }

      final ys = <double>[
        for (final id in ids)
            world.componentOf<RigidBody>(id)!.position.y,
      ];
      // Tight spacing: consecutive centers differ by ~1.0 (a tiny settle
      // compression from gravity at a coarse timestep is expected).
      for (int k = 1; k < ys.length; k++) {
        expect(ys[k] - ys[k - 1], closeTo(1.0, 0.05));
      }
    });

    test('a fast body does not tunnel through a static target (swept CCD)', () {
      final world = World();
      // Use the O(n^2) broadphase (cellSize: 0) so every pair is checked and
      // the swept (CCD) resolution catches fast movers regardless of cells.
      world.systems.add(PhysicsSystem(gravity: Vector3.zero(), cellSize: 0)..enableGroundPlane = false);

      // Static target box centered at x=5, 1 unit wide.
      final target = world.spawn();
      world.addComponent(target, RigidBody(
          position: Vector3(5, 0, 0),
          mass: 0, dynamic: false));

      // Fast moving body: starts at x=0, moves 12 units in one tick (well
      // beyond the target at x=5), which would tunnel past it without CCD.
      final fast = world.spawn();
      final moving = RigidBody(
          position: Vector3(0, 0, 0),
          velocity: Vector3(12.0 / (1.0 / 20.0), 0, 0));
      world.addComponent(fast, moving);

      world.tick(1.0 / 20.0);

      final body = world.componentOf<RigidBody>(fast)!;
      // Must be stopped at the swept contact boundary, NOT past the target.
      expect(body.position.x, lessThanOrEqualTo(4.5));
      expect(body.velocity.length, lessThan(0.5),
          reason: 'tunnelling body must be stopped');
    });

    test('a fast sphere does not tunnel through a static box (swept sphere CCD)', () {
      final world = World();
      // O(n^2) broadphase (cellSize: 0) so every pair is checked regardless of
      // cells; the swept sphere pass catches the fast mover.
      world.systems.add(PhysicsSystem(gravity: Vector3.zero(), cellSize: 0)..enableGroundPlane = false);

      // Static target box centered at x=5, 1 unit wide.
      final target = world.spawn();
      world.addComponent(target, RigidBody(
          position: Vector3(5, 0, 0),
          size: Vector3.all(1.0),
          mass: 0, dynamic: false));

      // Fast sphere: starts at x=0 (radius 0.5), moves 12 units in one tick
      // (well beyond the target at x=5). Without the swept sphere narrow phase
      // it would tunnel straight through the box.
      final fast = world.spawn();
      final sphere = RigidBody(
          position: Vector3(0, 0, 0),
          radius: 0.5,
          velocity: Vector3(12.0 / (1.0 / 20.0), 0, 0));
      world.addComponent(fast, sphere);

      world.tick(1.0 / 20.0);

      final body = world.componentOf<RigidBody>(fast)!;
      // Must be stopped at the swept contact boundary: sphere center at most
      // the box's near face (x=4.5) minus the radius, i.e. x <= 4.0, NOT past.
      expect(body.position.x, lessThanOrEqualTo(4.0),
          reason: 'tunnelling sphere must be stopped at the box face');
      expect(body.position.x, greaterThan(3.0));
      expect(body.velocity.length, lessThan(0.5),
          reason: 'tunnelling sphere must be stopped');
    });

    test('a fast sphere does not tunnel through a static sphere (exact swept TOI)', () {
      final world = World();
      // O(n^2) broadphase (cellSize: 0) so every pair is checked regardless of
      // cells; the exact sphere-sphere swept TOI catches the fast mover.
      world.systems.add(PhysicsSystem(gravity: Vector3.zero(), cellSize: 0)..enableGroundPlane = false);

      // Static target sphere centered at x=5, radius 1.
      final target = world.spawn();
      world.addComponent(target, RigidBody(
          position: Vector3(5, 0, 0),
          radius: 1.0,
          mass: 0, dynamic: false));

      // Fast sphere: starts at x=0 (radius 0.5), moves 12 units in one tick
      // (well beyond the target at x=5). Without an exact swept sphere-sphere
      // test it would tunnel straight through.
      final fast = world.spawn();
      final sphere = RigidBody(
          position: Vector3(0, 0, 0),
          radius: 0.5,
          velocity: Vector3(12.0 / (1.0 / 20.0), 0, 0));
      world.addComponent(fast, sphere);

      world.tick(1.0 / 20.0);

      final body = world.componentOf<RigidBody>(fast)!;
      // Exact TOI: sphere centers collide when their separation equals the sum
      // of radii (1.5), so the moving center stops at x = 5 - 1.5 = 3.5.
      expect(body.position.x, lessThanOrEqualTo(3.5),
          reason: 'tunnelling sphere must stop at exact TOI contact');
      expect(body.position.x, greaterThan(3.0));
      expect(body.velocity.length, lessThan(0.5),
          reason: 'tunnelling sphere must be stopped');
    });

    test('bodies on non-overlapping layers pass through each other', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 4));

      // Two overlapping boxes on different layers whose masks exclude the
      // other's layer: they should NOT collide and should keep overlapping.
      final a = world.spawn();
      world.addComponent(a, RigidBody(
          position: Vector3(0, 0.5, 0),
          collisionLayer: 1, collisionMask: 1));
      final b = world.spawn();
      world.addComponent(b, RigidBody(
          position: Vector3(0.5, 0.5, 0),
          collisionLayer: 2, collisionMask: 2));

      world.tick(1.0 / 20.0);

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      // They remain overlapping (no separation), so x stays ~0.5 apart.
      expect((bodyB.position.x - bodyA.position.x).abs(),
          closeTo(0.5, 0.01));
    });

    test('bodies on the same layer collide and separate', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 4));

      // Same layer 1, default masks (-1 collides with everything): they
      // overlap by 0.5 on X and should be pushed apart to full separation.
      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0.5, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0.5, 0.5, 0)));

      world.tick(1.0 / 20.0);

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      // Full separation: centers at least 1.0 apart on X.
      expect((bodyB.position.x - bodyA.position.x).abs(),
          greaterThanOrEqualTo(1.0 - 1e-6));
    });

    test('a mask that excludes a layer skips that pair', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 4));

      // Body A is on layer 1. Body B is on layer 2, but A's mask only
      // includes layer 1, so A ignores B (and vice versa by symmetry).
      final a = world.spawn();
      world.addComponent(a, RigidBody(
          position: Vector3(0, 0.5, 0),
          collisionLayer: 1, collisionMask: 1));
      final b = world.spawn();
      world.addComponent(b, RigidBody(
          position: Vector3(0.5, 0.5, 0),
          collisionLayer: 2, collisionMask: 1));

      world.tick(1.0 / 20.0);

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      // No collision: the overlap persists (~0.5 on X).
      expect((bodyB.position.x - bodyA.position.x).abs(),
          closeTo(0.5, 0.01));
    });

    test('a fast impact bounces apart with restitution (body-body)', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero(), restitution: 0.5);
      world.systems.add(sys);

      // Static target at origin; a fast box closes toward it so the impact
      // exceeds restSpeed and bounces rather than settling.
      final a = world.spawn();
      final b = world.spawn();
      world.addComponent(a, RigidBody(
          position: Vector3(0, 0, 0), mass: 0, dynamic: false));
      final rb = RigidBody(position: Vector3(0.4, 0, 0));
      world.addComponent(b, rb);
      rb.velocity = Vector3(-6, 0, 0); // fast closing along X

      sys.update(world, 1.0 / 20.0);

      // The fast closing velocity is reflected (reduced by restitution), so
      // b reverses direction instead of settling.
      expect(rb.velocity.x, greaterThan(0), reason: 'fast impact should bounce');
    });

    test('a slow closing contact settles (resting stack does not bounce)', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3(0, -9.81, 0), restitution: 0.9);
      world.systems.add(sys);

      // Two boxes stacked vertically, top box resting on the bottom one.
      final bottom = world.spawn();
      final top = world.spawn();
      world.addComponent(bottom, RigidBody(
          position: Vector3(0, 0.5, 0), dynamic: false));
      final rb = RigidBody(
          position: Vector3(0, 0.5, 0), dynamic: true);
      world.addComponent(top, rb);
      rb.velocity = Vector3(0, -0.2, 0); // slow closing, below restSpeed

      for (int i = 0; i < 20; i++) {
        sys.update(world, 1.0 / 20.0);
      }

      // Resting contact zeroes the closing velocity: the top body settles.
      expect(rb.velocity.y.abs(), lessThan(0.5),
          reason: 'slow contact should settle, not bounce');
    });

    test('contact persistence + warm starting make a stack deterministic', () {
      // Two fresh worlds with identical setups must reproduce identical
      // trajectories. The persisted contact manifold (accumulated impulse and
      // preferred separation axis) is keyed by body pair, so determinism holds
      // as long as broad-phase iteration order is deterministic.
      RigidBody run() {
        final world = World();
        world.systems.add(PhysicsSystem(
            gravity: Vector3(0, -9.81, 0), iterations: 4));
        final ids = <int>[];
        for (int i = 0; i < 5; i++) {
          final id = world.spawn();
          world.addComponent(id,
              RigidBody(position: Vector3(0, 0.5 + i * 1.0, 0)));
          ids.add(id);
        }
        for (int i = 0; i < 60; i++) {
          world.tick(1.0 / 20.0);
        }
        return world.componentOf<RigidBody>(ids.first)!;
      }

      final a = run();
      final b = run();
      expect(a.position.y, closeTo(b.position.y, 1e-9));
      expect(a.velocity.length, closeTo(b.velocity.length, 1e-9));
    });

    test('warm starting keeps a resting contact from sinking over many ticks',
        () {
      final world = World();
      final sys = PhysicsSystem(
          gravity: Vector3(0, -9.81, 0), iterations: 2, restSpeed: 0.5);
      world.systems.add(sys);

      // One unit box resting on the implicit ground at y=0.
      final id = world.spawn();
      final rb = RigidBody(position: Vector3(0, 0.5, 0));
      world.addComponent(id, rb);

      // Tick long enough that a non-warm-started solver would re-accelerate
      // and sink the box; the cached resting impulse keeps it stable.
      for (int i = 0; i < 240; i++) {
        sys.update(world, 1.0 / 20.0);
      }

      expect(rb.position.y, closeTo(0.5, 0.02),
          reason: 'resting contact should not sink');
      expect(rb.velocity.length, lessThan(1e-3),
          reason: 'resting body should be at rest');
    });

    test('a body dropped on the ground bounces with restitution', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero(), restitution: 0.4);
      world.systems.add(sys);

      final box = world.spawn();
      final rb = RigidBody(position: Vector3(0, 0.5, 0));
      world.addComponent(box, rb);
      rb.velocity = Vector3(0, -8, 0); // fast impact on the ground

      sys.update(world, 1.0 / 20.0);

      expect(rb.velocity.y, greaterThan(0),
          reason: 'fast ground impact should bounce up');
    });

    test('applyImpulse changes velocity inversely with mass', () {
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3.zero()));

      final light = world.spawn();
      final heavy = world.spawn();
      final lb = RigidBody(position: Vector3(0, 0, 0), mass: 1.0);
      final hb = RigidBody(position: Vector3(3, 0, 0), mass: 4.0);
      world.addComponent(light, lb);
      world.addComponent(heavy, hb);

      lb.applyImpulse(Vector3(8, 0, 0));
      hb.applyImpulse(Vector3(8, 0, 0));

      expect(lb.velocity.x, closeTo(8.0, 1e-9));
      expect(hb.velocity.x, closeTo(2.0, 1e-9));
    });

    test('applyImpulseAtPoint also spins the body (angular impulse)', () {
      final body = RigidBody(position: Vector3(0, 0, 0), mass: 1.0);
      body.applyImpulseAtPoint(Vector3(0, 0, 4), Vector3(0, 2, 0));

      // r = point - position = (0,2,0); r x impulse = (0,2,0) x (0,0,4)
      // = (2*4 - 0, 0 - 0, 0) = (8, 0, 0) angular velocity on X.
      expect(body.angularVelocity.x, closeTo(8.0, 1e-9));
      expect(body.velocity.z, closeTo(4.0, 1e-9));
    });

    test('applyForce accumulates acceleration over dt', () {
      final body = RigidBody(position: Vector3(0, 0, 0), mass: 2.0);
      body.applyForce(Vector3(10, 0, 0), 1.0);
      // force/mass * dt = 10/2 * 1 = 5 m/s.
      expect(body.velocity.x, closeTo(5.0, 1e-9));
    });

    test('static bodies (mass 0) ignore impulses', () {
      final body = RigidBody(position: Vector3(0, 0, 0), mass: 0, dynamic: false);
      body.applyImpulse(Vector3(100, 0, 0));
      expect(body.velocity.length, closeTo(0, 1e-9));
    });

    test('per-body restitution overrides the system default on a ground bounce', () {
      // A bouncy box (restitution 0.8) should rebound higher than the system
      // default 0.3 after a fast ground impact.
      final world = World();
      final sys = PhysicsSystem(
          gravity: Vector3.zero(), restitution: 0.3, restSpeed: 0.1);
      world.systems.add(sys);

      final bouncy = world.spawn();
      final bouncyRb = RigidBody(
          position: Vector3(0, 0, 0),
          restitution: 0.8,
          dynamic: true,
          mass: 1.0);
      world.addComponent(bouncy, bouncyRb);
      bouncyRb.velocity = Vector3(0, -6, 0); // fast downward impact

      sys.update(world, 1.0 / 20.0);

      expect(bouncyRb.velocity.y, closeTo(6 * 0.8, 1e-2),
          reason: 'per-body restitution should rebound by 0.8');
    });

    test('angular restitution reverses spin about the normal on a hard bounce', () {
      final world = World();
      final sys = PhysicsSystem(
          gravity: Vector3.zero(), restitution: 0.5, restSpeed: 0.1);
      world.systems.add(sys);

      final box = world.spawn();
      final rb = RigidBody(
          position: Vector3(0, 0.5, 0), friction: 0, angularRestitution: 1.0);
      world.addComponent(box, rb);
      rb.velocity = Vector3(0, -5, 0);
      rb.angularVelocity = Vector3(0, 2, 0); // spinning about the up axis

      sys.update(world, 1.0 / 20.0);

      expect(rb.velocity.y, greaterThan(0), reason: 'it bounced');
      expect(rb.angularVelocity.y, closeTo(-2, 0.01),
          reason: 'angularRestitution 1 reverses the spin');
    });

    test('angular restitution 0 stops spin about the normal; 0.5 halves it', () {
      double spinAfter(double ar) {
        final world = World();
        final sys = PhysicsSystem(
            gravity: Vector3.zero(), restitution: 0.5, restSpeed: 0.1);
        world.systems.add(sys);
        final rb = RigidBody(
            position: Vector3(0, 0.5, 0), friction: 0, angularRestitution: ar);
        world.addComponent(world.spawn(), rb);
        rb.velocity = Vector3(0, -5, 0);
        rb.angularVelocity = Vector3(0, 2, 0);
        sys.update(world, 1.0 / 20.0);
        return rb.angularVelocity.y;
      }

      expect(spinAfter(0), closeTo(0, 1e-3));
      expect(spinAfter(0.5), closeTo(-1, 0.01));
    });

    test('an off-centre hit sets a box spinning', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero())..enableGroundPlane = false;
      world.systems.add(sys);
      final target = RigidBody(position: Vector3(0, 0, 0));
      world.addComponent(world.spawn(), target);
      // A ball striking the box's +x face high up, travelling -x.
      final ball = RigidBody(
          position: Vector3(0.95, 0.4, 0), radius: 0.5, velocity: Vector3(-6, 0, 0));
      world.addComponent(world.spawn(), ball);

      sys.update(world, 1.0 / 60.0);

      expect(target.velocity.x, lessThan(0), reason: 'pushed along the hit');
      // A push above the centre toward -x turns the box about +z.
      expect(target.angularVelocity.z, greaterThan(0.1));
    });

    test('onCollide fires once per contacting pair with event data', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final events = <ContactEvent>[];
      sys.onCollide = (e) => events.add(e);

      final a = world.spawn();
      final aRb = RigidBody(position: Vector3(0, 0, 0), velocity: Vector3(3, 0, 0));
      world.addComponent(a, aRb);
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0.1, 0, 0)));

      sys.update(world, 1.0 / 20.0);

      expect(events.length, 1, reason: 'one contact event per pair');
      final ev = events.first;
      expect({ev.a, ev.b}, {a, b});
      expect(ev.restitution, closeTo(0.3, 1e-9)); // system default
      expect(ev.impactSpeed, greaterThan(0));
    });

    test('materialRestitution derives bounciness from friction', () {
      // Slick surface (low friction) bounces; rough surface (high friction)
      // grips and absorbs energy.
      expect(RigidBody.materialRestitution(0.0), closeTo(1.0, 1e-9));
      expect(RigidBody.materialRestitution(0.35), closeTo(0.65, 1e-9));
      expect(RigidBody.materialRestitution(1.0), closeTo(0.0, 1e-9));
      // Clamped to [0, 1].
      expect(RigidBody.materialRestitution(2.0), closeTo(0.0, 1e-9));
      expect(RigidBody.materialRestitution(-1.0), closeTo(1.0, 1e-9));
    });

    test('deriveRestitutionFromFriction auto-wires restitution on a body', () {
      final slick = RigidBody(
          position: Vector3.zero(),
          friction: 0.2,
          deriveRestitutionFromFriction: true);
      expect(slick.restitution, closeTo(0.8, 1e-9));

      // An explicit restitution override wins over the derived value.
      final explicit = RigidBody(
          position: Vector3.zero(),
          friction: 0.2,
          restitution: 0.5,
          deriveRestitutionFromFriction: true);
      expect(explicit.restitution, closeTo(0.5, 1e-9));

      // Without the flag, restitution stays null (system default applies).
      final plain = RigidBody(position: Vector3.zero(), friction: 0.2);
      expect(plain.restitution, isNull);
    });

    test('onCollide fires once even when a pair spans several cells', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero(), cellSize: 0.5);
      world.systems.add(sys);

      final events = <ContactEvent>[];
      sys.onCollide = (e) => events.add(e);

      // A wide box spanning multiple cells overlapping a small one.
      final a = world.spawn();
      world.addComponent(a, RigidBody(
          position: Vector3(0, 0, 0),
          size: Vector3(4, 1, 1)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(2.5, 0, 0)));

      sys.update(world, 1.0 / 20.0);

      expect(events.length, 1, reason: 'multi-cell pair should dedupe to one event');
    });

    test('sphere-sphere collision bounces the closing velocity by restitution', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero(), restitution: 0.6);
      world.systems.add(sys);

      final a = world.spawn();
      final b = world.spawn();
      final aRb = RigidBody(position: Vector3(0, 0, 0), radius: 1.0);
      final bRb = RigidBody(position: Vector3(1.5, 0, 0), radius: 1.0);
      world.addComponent(a, aRb);
      world.addComponent(b, bRb);
      // Sphere a moves right toward sphere b; b is stationary.
      aRb.velocity = Vector3(3, 0, 0);

      sys.update(world, 1.0 / 20.0);

      // The closing velocity (b - a) must reverse to a separating (positive)
      // relative speed, scaled by restitution 0.6 (with linear damping ~1e-3).
      final relAfter = bRb.velocity.x - aRb.velocity.x;
      expect(relAfter, greaterThan(0), reason: 'spheres should separate');
      expect(relAfter, closeTo(0.6 * 3, 0.05),
          reason: 'sphere bounce should separate at ~e * closing speed');
      // The moving sphere slows down and the stationary one is pushed away.
      expect(aRb.velocity.x, lessThan(3.0));
      expect(bRb.velocity.x, greaterThan(0));
    });

    test('spatial hash broad phase matches the O(n^2) fallback', () {
      final hashed = World();
      final ref = World();
      hashed.systems.add(PhysicsSystem(gravity: Vector3(0, -9.81, 0), cellSize: 2.0));
      ref.systems.add(PhysicsSystem(gravity: Vector3(0, -9.81, 0), cellSize: 0));

      // Scatter boxes across several cells, some overlapping.
      final positions = <Vector3>[
        Vector3(0, 0.5, 0),
        Vector3(0.2, 0.5, 0),
        Vector3(2.2, 0.5, 0),
        Vector3(9, 9, 9),
      ];
      for (final p in positions) {
        final idH = hashed.spawn();
        final idR = ref.spawn();
        hashed.addComponent(idH, RigidBody(position: p.clone()));
        ref.addComponent(idR, RigidBody(position: p.clone()));
      }

      for (int i = 0; i < 20; i++) {
        hashed.tick(1.0 / 20.0);
        ref.tick(1.0 / 20.0);
      }

      // Both broad phases must resolve to the same positions (determinism).
      final hBodies = hashed.entities.toList();
      final rBodies = ref.entities.toList();
      for (int i = 0; i < hBodies.length; i++) {
        final hp = hashed.componentOf<RigidBody>(hBodies[i])!.position;
        final rp = ref.componentOf<RigidBody>(rBodies[i])!.position;
        expect(hp.x, closeTo(rp.x, 1e-6));
        expect(hp.y, closeTo(rp.y, 1e-6));
        expect(hp.z, closeTo(rp.z, 1e-6));
      }
    });
  });

  group('raycasting / picking', () {
    test('a ray hits the nearest body along its path', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final near = world.spawn();
      world.addComponent(near, RigidBody(position: Vector3(3, 0, 0)));
      final far = world.spawn();
      world.addComponent(far, RigidBody(position: Vector3(8, 0, 0)));

      final hit = sys.raycast(world, Vector3.zero(), Vector3(1, 0, 0));
      expect(hit, isNotNull);
      expect(hit!.body, world.componentOf<RigidBody>(near));
      // Entry face at x=2.5 (body spans 2.5..3.5).
      expect(hit.distance, closeTo(2.5, 1e-6));
      expect(hit.point.x, closeTo(2.5, 1e-6));
      expect(hit.normal.x, closeTo(-1, 1e-9));
    });

    test('a ray pointing away hits nothing', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(3, 0, 0)));

      final hit = sys.raycast(world, Vector3.zero(), Vector3(-1, 0, 0));
      expect(hit, isNull);
    });

    test('maxDistance clips a hit that is too far', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(10, 0, 0)));

      final hit = sys.raycast(world, Vector3.zero(), Vector3(1, 0, 0),
          maxDistance: 5.0);
      expect(hit, isNull);
    });

    test('a zero-length direction hits nothing', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(3, 0, 0)));

      expect(sys.raycast(world, Vector3.zero(), Vector3.zero()), isNull);
    });

    test('an unnormalized direction is normalized before hitting', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(3, 0, 0)));

      // Direction (10,0,0) is 10x the unit vector; must behave identically.
      final hit = sys.raycast(world, Vector3.zero(), Vector3(10, 0, 0));
      expect(hit, isNotNull);
      expect(hit!.distance, closeTo(2.5, 1e-6));
    });

    test('picks the closest body when several intersect the ray', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final near = world.spawn();
      world.addComponent(near, RigidBody(position: Vector3(2, 0, 0)));
      final far = world.spawn();
      world.addComponent(far, RigidBody(position: Vector3(4, 0, 0)));

      final hit = sys.raycast(world, Vector3.zero(), Vector3(1, 0, 0));
      expect(hit!.body, world.componentOf<RigidBody>(near));
    });

    test('a ray mask restricts which layers can be hit', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      // Layer 2 body on the ray path.
      final hidden = world.spawn();
      world.addComponent(hidden, RigidBody(position: Vector3(3, 0, 0), collisionLayer: 2));
      // Layer 1 body further out.
      final visible = world.spawn();
      world.addComponent(visible, RigidBody(position: Vector3(8, 0, 0), collisionLayer: 1));

      // Ray only hits layer 1, so it skips the nearer layer-2 body and picks
      // the farther layer-1 body.
      sys.rayMask = 1 << 0; // layer 1 only
      final hit = sys.raycast(world, Vector3.zero(), Vector3(1, 0, 0));
      expect(hit, isNotNull);
      expect(hit!.body, world.componentOf<RigidBody>(visible));
    });
  });

  group('angular motion & rotation', () {
    test('angular velocity rotates the body quaternion over time', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      final body = RigidBody(position: Vector3(0, 1, 0), angularVelocity: Vector3(0, 0, 1));
      world.addComponent(box, body);

      // Identity rotation initially (axis-aligned).
      expect(body.rotation.w, closeTo(1, 1e-9));

      // Spin for a while; rotation must diverge from identity.
      for (int i = 0; i < 60; i++) {
        world.tick(1.0 / 20.0);
      }

      expect(body.rotation.w, isNot(closeTo(1, 1e-3)), reason: 'should have rotated');
      expect(body.rotation.length2, closeTo(1, 1e-3), reason: 'must stay unit length');
    });

    test('angular damping slows the spin over time', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      final body = RigidBody(position: Vector3(0, 1, 0), angularVelocity: Vector3(0, 0, 2));
      world.addComponent(box, body);

      final start = body.angularVelocity.length;
      for (int i = 0; i < 60; i++) {
        world.tick(1.0 / 20.0);
      }

      expect(body.angularVelocity.length, lessThan(start),
          reason: 'damping should reduce angular velocity');
    });

    test('applyTorque adds angular velocity', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      final body = RigidBody(position: Vector3(0, 1, 0));
      world.addComponent(box, body);

      body.applyTorque(Vector3(0, 0, 3));
      expect(body.angularVelocity.z, closeTo(3, 1e-9));

      world.tick(1.0 / 20.0);
      expect(body.angularVelocity.z, closeTo(3, 0.05), reason: 'torque persists');
    });

    test('a rotating body reports a larger conservative AABB', () {
      final world = World();
      final box = world.spawn();
      final body = RigidBody(position: Vector3(0, 0, 0), size: Vector3(1, 1, 1));
      world.addComponent(box, body);

      final axis = body.aabb();
      // Axis-aligned unit box: half-extent 0.5 on all axes.
      expect(axis.max.x, closeTo(0.5, 1e-9));
      expect(axis.max.y, closeTo(0.5, 1e-9));
      expect(axis.max.z, closeTo(0.5, 1e-9));

      // Rotate 45 degrees around Z: half-extent grows to ~0.707 on X/Y.
      body.rotation = Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 4);
      final rotated = body.aabb();
      final expected = math.sqrt(2) / 2;
      expect(rotated.max.x, closeTo(expected, 1e-6));
      expect(rotated.max.y, closeTo(expected, 1e-6));
    });
  });

  group('oriented box (SAT) collision', () {
    test('a rotated box resting on a static ground resolves along the rotated Y axis', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero())
        ..enableGroundPlane = false;
      world.systems.add(sys);

      final ground = world.spawn();
      world.addComponent(ground, RigidBody.static(
          position: Vector3(0, -0.5, 0), size: Vector3(100, 1, 100)));
      final box = world.spawn();
      final rb = RigidBody(
          position: Vector3(0, 0.4, 0),
          velocity: Vector3(0, -4, 0),
          restitution: 0.0);
      world.addComponent(box, rb);
      // Rotate 45° around Z so the box's local Y is no longer world-up. SAT
      // must still separate it from the ground along the world vertical.
      rb.rotation = Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 4);

      for (int i = 0; i < 60; i++) {
        sys.update(world, 1.0 / 20.0);
      }

      // The box settles on the ground: its center should be just above the
      // ground's top face (y=0) at roughly its vertical half-extent (~0.71).
      final y = rb.position.y;
      expect(y, closeTo(0.71, 0.1), reason: 'rotated box rests above ground');
      expect(y, greaterThan(0.0));
    });

    test('two overlapping rotated boxes emit a SAT contact normal', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero())
        ..enableGroundPlane = false;
      world.systems.add(sys);

      final events = <ContactEvent>[];
      sys.onCollide = (e) => events.add(e);

      final a = world.spawn();
      final aRb = RigidBody(position: Vector3(-0.6, 0, 0), restitution: 0.0);
      world.addComponent(a, aRb);
      final b = world.spawn();
      final bRb = RigidBody(position: Vector3(0.6, 0, 0), restitution: 0.0);
      world.addComponent(b, bRb);
      // Rotate each 45° around Z so they overlap along a rotated diagonal.
      aRb.rotation = Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 4);
      bRb.rotation = Quaternion.axisAngle(Vector3(0, 0, 1), -math.pi / 4);

      sys.update(world, 1.0 / 20.0);

      expect(events.length, 1, reason: 'one contact per overlapping pair');
      final ev = events.first;
      // The SAT separating axis is roughly world X (they overlap along X).
      expect(ev.normal.x.abs(), greaterThan(0.5), reason: 'SAT normal along X');
      // The dynamic boxes were pushed apart: they no longer overlap.
      final gap = (bRb.position.x - aRb.position.x).abs();
      expect(gap, greaterThan(0.8), reason: 'boxes pushed apart along X');
    });
  });

  group('sphere / radius collision', () {
    test('two overlapping spheres are pushed apart along the contact line', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0), radius: 1.0));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(1.5, 0, 0), radius: 1.0));
      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      expect((bodyB.position - bodyA.position).length, closeTo(1.5, 1e-9));

      for (int i = 0; i < 5; i++) {
        world.tick(1.0 / 20.0);
      }

      final dist = (bodyB.position - bodyA.position).length;
      expect(dist, closeTo(2.0, 0.01)); // exactly touching (r1 + r2)
    });

    test('a sphere resting on the ground plane settles at radius height', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3(0, -9.81, 0));
      world.systems.add(sys);

      final ball = world.spawn();
      world.addComponent(ball, RigidBody(position: Vector3(0, 5, 0), radius: 0.5));

      for (int i = 0; i < 120; i++) {
        world.tick(1.0 / 20.0);
      }

      // Sphere should rest on y=0 with its center at radius height (0.5).
      expect(world.componentOf<RigidBody>(ball)!.position.y, closeTo(0.5, 0.05));
    });

    test('RigidBody.static builds a non-dynamic body that never moves', () {
      final ground = RigidBody.static(
          position: Vector3(0, -0.5, 0), size: Vector3(100, 1, 100));
      expect(ground.dynamic, isFalse);
      expect(ground.mass, 0);
      ground.applyImpulse(Vector3(0, 50, 0));
      expect(ground.velocity.length, closeTo(0, 1e-9),
          reason: 'static bodies ignore impulses');
    });

    test('an explicit static ground body supports a falling body', () {
      // With the implicit plane disabled, a dropped box is caught by a real
      // static ground box placed at y=-0.5 (size 1 => top face at y=0).
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3(0, -9.81, 0))
        ..enableGroundPlane = false;
      world.systems.add(sys);

      final ground = world.spawn();
      world.addComponent(ground, RigidBody.static(
          position: Vector3(0, -0.5, 0), size: Vector3(100, 1, 100)));

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(0, 5, 0)));

      for (int i = 0; i < 120; i++) {
        world.tick(1.0 / 20.0);
      }

      // Box rests with its bottom on the static ground's top face (y=0):
      // center y = 0.5. The implicit plane would have given the same rest
      // height, so this confirms the explicit body fully replaces it.
      expect(world.componentOf<RigidBody>(box)!.position.y, closeTo(0.5, 0.05));
      // The static ground itself never sank.
      expect(world.componentOf<RigidBody>(ground)!.position.y, closeTo(-0.5, 1e-9));
    });

    test('an explicit static ground body emits onCollide like any body', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero())
        ..enableGroundPlane = false;
      world.systems.add(sys);

      final events = <ContactEvent>[];
      sys.onCollide = (e) => events.add(e);

      final ground = world.spawn();
      world.addComponent(ground, RigidBody.static(
          position: Vector3(0, -0.5, 0), size: Vector3(100, 1, 100)));
      final box = world.spawn();
      world.addComponent(box, RigidBody(
          position: Vector3(0, 0.4, 0), velocity: Vector3(0, -4, 0)));

      sys.update(world, 1.0 / 20.0);

      expect(events.length, 1, reason: 'ground contact fires one event');
      final ev = events.first;
      expect({ev.a, ev.b}, {ground, box});
      expect(ev.normal.y.abs(), greaterThan(0.99),
          reason: 'ground contact normal is vertical');
      expect(ev.impactSpeed, greaterThan(0));
    });

    test('a sphere is pushed out of a box it overlaps', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(0, 0, 0), size: Vector3(2, 2, 2)));
      final sphere = world.spawn();
      world.addComponent(sphere, RigidBody(position: Vector3(0.3, 0, 0), radius: 0.5));

      for (int i = 0; i < 5; i++) {
        world.tick(1.0 / 20.0);
      }

      // Both bodies move (equal mass) until the sphere sits outside the box:
      // centres at least half the box (1) plus the radius (0.5) apart.
      final pos = world.componentOf<RigidBody>(sphere)!.position;
      final boxPos = world.componentOf<RigidBody>(box)!.position;
      expect((pos.x - boxPos.x).abs(), greaterThan(1.5 - 1e-3));
    });

    test('sphere aabb reports center +/- radius', () {
      final body = RigidBody(position: Vector3(2, 3, 4), radius: 1.0);
      final aa = body.aabb();
      expect(aa.min.x, closeTo(1, 1e-9));
      expect(aa.min.y, closeTo(2, 1e-9));
      expect(aa.min.z, closeTo(3, 1e-9));
      expect(aa.max.x, closeTo(3, 1e-9));
      expect(aa.max.y, closeTo(4, 1e-9));
      expect(aa.max.z, closeTo(5, 1e-9));
    });
  });

  group('joints / constraints', () {
    test('a PointJoint pins two overlapping bodies together', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0.5, 0, 0)));

      final joint = world.spawn();
      world.addComponent(joint, PointJoint(a, b,
          Vector3.zero(), Vector3.zero()));

      for (int i = 0; i < 5; i++) {
        world.tick(1.0 / 20.0);
      }

      // The two anchors (centers) should coincide.
      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      expect((bodyB.position - bodyA.position).length, lessThan(1e-3));
    });

    test('a DistanceJoint holds two bodies at a fixed rod length', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0, 3, 0)));

      final joint = world.spawn();
      world.addComponent(joint, DistanceJoint(a, b, 2.0));

      for (int i = 0; i < 5; i++) {
        world.tick(1.0 / 20.0);
      }

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      final dist = (bodyB.position - bodyA.position).length;
      expect(dist, closeTo(2.0, 0.02));
    });

    test('a DistanceJoint resists a pull apart', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(
          position: Vector3(0, 5, 0), velocity: Vector3(0, 2, 0)));

      final joint = world.spawn();
      world.addComponent(joint, DistanceJoint(a, b, 1.0));

      for (int i = 0; i < 10; i++) {
        world.tick(1.0 / 20.0);
      }

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      final dist = (bodyB.position - bodyA.position).length;
      // The rod should keep them close despite the upward velocity.
      expect(dist, closeTo(1.0, 0.5));
    });

    test('a HingeJoint aligns two bodies to share an axis', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero())
        ..enableGroundPlane = false;
      world.systems.add(sys);

      // Place bodies apart so collision resolution does not interfere.
      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0),
          rotation: Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 2)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(position: Vector3(0, 3, 0)));

      final joint = world.spawn();
      world.addComponent(joint, HingeJoint(a, b,
          axisA: Vector3(0, 1, 0),
          axisB: Vector3(0, 1, 0),
          anchorA: Vector3.zero(),
          anchorB: Vector3.zero()));

      for (int i = 0; i < 5; i++) {
        world.tick(1.0 / 20.0);
      }

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      final axisWA = bodyA.rotation.rotate(Vector3(0, 1, 0)).normalized();
      final axisWB = bodyB.rotation.rotate(Vector3(0, 1, 0)).normalized();
      // The two axes should now be aligned.
      expect(axisWA.dot(axisWB).abs(), closeTo(1.0, 0.05));
    });

    test('deactivating a joint breaks it (bodies drift apart)', () {
      final world = World();
      final sys = PhysicsSystem(gravity: Vector3.zero());
      world.systems.add(sys);

      final a = world.spawn();
      world.addComponent(a, RigidBody(position: Vector3(0, 0, 0)));
      final b = world.spawn();
      world.addComponent(b, RigidBody(
          position: Vector3(0, 5, 0), velocity: Vector3(0, 3, 0)));

      final joint = world.spawn();
      final d = DistanceJoint(a, b, 1.0)..active = false;
      world.addComponent(joint, d);

      for (int i = 0; i < 20; i++) {
        world.tick(1.0 / 20.0);
      }

      final bodyA = world.componentOf<RigidBody>(a)!;
      final bodyB = world.componentOf<RigidBody>(b)!;
      final dist = (bodyB.position - bodyA.position).length;
      // No joint: the bodies fly apart freely.
      expect(dist, greaterThan(4.0));
    });
  });

  group('RenderSystem', () {
    test('collects every MeshRender entity into a draw list', () {
      final world = World();
      final device = _FakeDrawTarget();
      final sys = RenderSystem(device: device);
      world.systems.add(sys);

      final e = world.spawn();
      world.addComponent(e, MeshRender(cuboidMesh()));

      sys.update(world, 1.0 / 20.0);

      expect(sys.drawCount, 1);
      expect(sys.culledCount, 0);
      expect(device.lastDrawCount, 1);
    });

    test('frustum culling skips entities outside the view', () {
      final world = World();
      final device = _FakeDrawTarget();
      final sys = RenderSystem(device: device);
      world.systems.add(sys);

      final inView = world.spawn();
      world.addComponent(inView, MeshRender(cuboidMesh()));
      world.addComponent(inView, BoundingVolume(center: Vector3(0, 0, 5), radius: 1));

      final outView = world.spawn();
      world.addComponent(outView, MeshRender(cuboidMesh()));
      // Behind the camera (z > camera.z=5) -> beyond the near plane.
      world.addComponent(outView, BoundingVolume(center: Vector3(0, 0, 10), radius: 1));

      final camera = Camera(position: Vector3(0, 0, 5), lookAt: Vector3(0, 0, 0));
      sys.frustum = Frustum.fromMatrix(camera.viewProjection(1.0));
      sys.update(world, 1.0 / 20.0);

      expect(sys.drawCount, 1);
      expect(sys.culledCount, 1);
    });

    test('no camera position -> draws carry no GPU lighting uniforms', () {
      final world = World();
      final device = _FakeDrawTarget();
      final sys = RenderSystem(device: device);
      world.systems.add(sys);

      final e = world.spawn();
      world.addComponent(e, MeshRender(cuboidMesh()));
      world.addComponent(e, LightingComponent(<Light>[
        Light.directional(direction: Vector3(0, 0, 1)),
      ]));

      sys.update(world, 1.0 / 20.0);

      expect(device.lastCommands.length, 1);
      expect(device.lastCommands.single.lighting, isNull,
          reason: 'without cameraPosition the draw stays unlit');
    });

    test('camera position -> each draw carries a LightingUniforms blob', () {
      final world = World();
      final device = _FakeDrawTarget();
      final sys = RenderSystem(device: device);
      world.systems.add(sys);

      final e = world.spawn();
      world.addComponent(e, MeshRender(cuboidMesh()));
      world.addComponent(e, LightingComponent(<Light>[
        Light.directional(direction: Vector3(0, 0, 1)),
      ]));

      sys.cameraPosition = Vector3(0, 0, 10);
      sys.update(world, 1.0 / 20.0);

      final cmd = device.lastCommands.single;
      expect(cmd.lighting, isNotNull);
      expect(cmd.lighting!.cameraPosition, Vector3(0, 0, 10));
      expect(cmd.lighting!.lights.length, 1);
    });

    test('camera position with no lights -> draw stays unlit', () {
      final world = World();
      final device = _FakeDrawTarget();
      final sys = RenderSystem(device: device);
      world.systems.add(sys);

      final e = world.spawn();
      world.addComponent(e, MeshRender(cuboidMesh()));

      sys.cameraPosition = Vector3(0, 0, 10);
      sys.update(world, 1.0 / 20.0);

      expect(device.lastCommands.single.lighting, isNull,
          reason: 'no lights in the world -> no GPU lighting blob');
    });

    test('an IsoGridPosition + Transform(0,0,0) mesh renders at its tile, not the origin',
        () {
      final world = World();
      final device = _FakeDrawTarget();
      final sys = RenderSystem(device: device);
      world.systems.add(sys);

      // A placed building: grid tile (2, 3) with a zero local transform.
      final building = world.spawn();
      world.addComponent(building, MeshRender(cuboidMesh()));
      world.addComponent(building, IsoGridPosition(x: 2, z: 3));
      world.addComponent(building, Transform());

      sys.update(world, 1.0 / 20.0);

      final cmd = device.lastCommands.single;
      final translation = cmd.model.getTranslation();
      // The mesh must draw at the tile's world position, not the origin.
      expect(translation.x, 2.0);
      expect(translation.y, 0.0);
      expect(translation.z, 3.0);
    });
  });

  group('UiLayer', () {
    testWidgets('renders UiButton as a real tappable widget', (tester) async {
      var tapped = false;
      final ui = UiLayer(
        root: UiPanel(children: [
          UiText('hello'),
          UiButton('Go', onPressed: () => tapped = true),
        ]),
      );

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: ui)));
      expect(find.text('hello'), findsOneWidget);
      expect(find.text('Go'), findsOneWidget);

      await tester.tap(find.text('Go'));
      expect(tapped, isTrue);
    });

    testWidgets('renders nested panels and text', (tester) async {
      final ui = UiLayer(
        root: UiPanel(
          color: const Color(0xFF112233),
          padding: const EdgeInsets.all(8),
          children: [
            UiPanel(
              padding: const EdgeInsets.all(4),
              children: [UiText('nested')],
            ),
          ],
        ),
      );

      await tester.pumpWidget(MaterialApp(home: ui));
      expect(find.text('nested'), findsOneWidget);
    });
  });
}

/// A headless [DrawTarget] that just records the draw-command count.
class _FakeDrawTarget implements DrawTarget {
  @override
  int lastDrawCount = 0;

  /// The last command list accepted, for inspecting per-draw lighting.
  List<DrawCommand> lastCommands = const <DrawCommand>[];

  @override
  void drawCommands(List<DrawCommand> commands) {
    lastDrawCount = commands.length;
    lastCommands = commands;
  }
}
