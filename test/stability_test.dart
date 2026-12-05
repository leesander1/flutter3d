import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('Contact persistence & warm starting', () {
    test('a resting box keeps a stable height over many ticks (no sinking)', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 8));

      final box = world.spawn();
      world.addComponent(box, RigidBody(position: Vector3(0, 3, 0)));

      // Drop it and settle; then keep ticking to watch for drift/sinking.
      for (int i = 0; i < 120; i++) {
        world.tick(1.0 / 20.0);
      }
      final settledY = world.componentOf<RigidBody>(box)!.position.y;
      expect(settledY, closeTo(0.5, 0.15), reason: 'box should rest on floor');

      // A long warm-started resting contact must not sink into the floor.
      for (int i = 0; i < 200; i++) {
        world.tick(1.0 / 20.0);
      }
      final afterY = world.componentOf<RigidBody>(box)!.position.y;
      expect((afterY - settledY).abs(), lessThan(0.05),
          reason: 'resting contact should stay stable (warm starting)');
    });

    test('a stack stays stacked: each box keeps its layer height', () {
      final world = World();
      world.systems.add(PhysicsSystem(iterations: 8));

      final ids = <int>[];
      for (int i = 0; i < 4; i++) {
        final id = world.spawn();
        world.addComponent(id, RigidBody(position: Vector3(0, 0.5 + i * 1.0, 0)));
        ids.add(id);
      }

      for (int i = 0; i < 300; i++) {
        world.tick(1.0 / 20.0);
      }

      final ys = <double>[
        for (final id in ids) world.componentOf<RigidBody>(id)!.position.y,
      ];
      // Consecutive centers differ by ~1.0 (no overlap, no sinking).
      for (int k = 1; k < ys.length; k++) {
        expect(ys[k] - ys[k - 1], closeTo(1.0, 0.12),
            reason: 'stack layers must stay distinct');
      }
      // The bottom box rests on the floor.
      expect(ys[0], closeTo(0.5, 0.12));
    });

    test('contact persistence: a resting contact keeps a stable axis', () {
      // Two boxes resting on each other. The normal should stay vertical (Y);
      // a flip-flopping normal would cause sideways drift.
      final world = World();
      world.systems.add(PhysicsSystem(gravity: Vector3(0, -9.81, 0),
          iterations: 10));

      final bottom = world.spawn();
      world.addComponent(bottom, RigidBody.static(position: Vector3(0, 0, 0)));
      final top = world.spawn();
      world.addComponent(top, RigidBody(position: Vector3(0, 0.5, 0)));

      for (int i = 0; i < 200; i++) {
        world.tick(1.0 / 20.0);
      }

      final topBody = world.componentOf<RigidBody>(top)!;
      // No horizontal drift: x/z should stay ~0.
      expect(topBody.position.x.abs(), lessThan(0.02),
          reason: 'no sideways drift from normal flip-flop');
      expect(topBody.position.z.abs(), lessThan(0.02));
      // Static box spans -0.5..0.5 in Y; the resting top box bottom sits at
      // 0.5, so its center rests at 1.0.
      expect(topBody.position.y, closeTo(1.0, 0.1));
    });
  });

  group('Pair wake propagation', () {
    test('disturbing one body wakes the whole connected sleeping stack', () {
      final world = World();
      final sys = PhysicsSystem(iterations: 8);
      world.systems.add(sys);

      // A small resting stack: each box sits on the one below.
      final ids = <int>[];
      for (int i = 0; i < 3; i++) {
        final id = world.spawn();
        world.addComponent(id, RigidBody(position: Vector3(0, 0.5 + i * 1.0, 0)));
        ids.add(id);
      }

      // Let everything settle and fall asleep.
      for (int i = 0; i < 200; i++) {
        world.tick(1.0 / 20.0);
      }
      for (final id in ids) {
        expect(world.componentOf<RigidBody>(id)!.sleeping, isTrue,
            reason: 'settled bodies should sleep');
      }

      // Disturb the top box: wake it with an impulse; the wake must propagate
      // through the contact graph to the whole stack.
      world.componentOf<RigidBody>(ids[2])!.velocity = Vector3(0, -1, 0);
      world.tick(1.0 / 20.0);

      for (final id in ids) {
        expect(world.componentOf<RigidBody>(id)!.sleeping, isFalse,
            reason: 'disturbing one body wakes the connected stack');
      }
    });
  });
}
