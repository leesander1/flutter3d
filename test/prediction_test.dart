import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// A [LockstepSimulation] that applies a PLACE_BUILDING command by moving a
/// tracked entity +1 along X, so predicted vs. authoritative effects are
/// observable deterministically.
class MovingSimulation extends LockstepSimulation {
  MovingSimulation({super.ticksPerSecond}) {
    _entity = world.spawn();
    world.addComponent(_entity, Transform(position: Vector3(0, 0, 0)));
  }

  late final int _entity;
  int movedBy = 0;
  final List<Map<String, dynamic>> executed = <Map<String, dynamic>>[];

  /// The entity id this simulation owns.
  int get entity => _entity;

  /// Current world-space position of the tracked entity.
  Vector3 get position => world.componentOf<Transform>(_entity)!.position;

  @override
  void onCommand(ScheduledCommand command) {
    executed.add(command.data);
    if (command.data['type'] == 'PLACE_BUILDING') {
      movedBy++;
      final t = world.componentOf<Transform>(_entity)!;
      t.position = t.position + Vector3(1, 0, 0);
    }
  }
}

void main() {
  group('AuthoritySnapshot capture/restore', () {
    test('captureSnapshot copies pose values, not live references', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform(position: Vector3(1, 2, 3)));
      world.addComponent(
          e, RigidBody(position: Vector3(1, 2, 3), velocity: Vector3(4, 5, 6)));

      final snap = captureSnapshot(world, 10);
      expect(snap.tick, 10);
      expect(snap.entity(e), isNotNull);
      expect(snap.entity(e)!.position, Vector3(1, 2, 3));

      // Mutating the live world must not touch the snapshot.
      world.componentOf<Transform>(e)!.position = Vector3(9, 9, 9);
      expect(snap.entity(e)!.position, Vector3(1, 2, 3),
          reason: 'snapshot is a value copy');
    });

    test('restoreSnapshot writes captured poses back into the world', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform(position: Vector3(1, 2, 3)));
      world.addComponent(
          e, RigidBody(position: Vector3(1, 2, 3), velocity: Vector3(0, 0, 0)));

      final snap = captureSnapshot(world, 10);

      // Advance the world away from the snapshot.
      world.componentOf<Transform>(e)!.position = Vector3(9, 9, 9);
      world.componentOf<RigidBody>(e)!.velocity = Vector3(7, 7, 7);

      restoreSnapshot(world, snap);
      expect(world.componentOf<Transform>(e)!.position, Vector3(1, 2, 3));
      expect(world.componentOf<RigidBody>(e)!.velocity, Vector3(0, 0, 0));
    });
  });

  group('SnapshotInterpolator', () {
    test('interpolates position linearly between two snapshots', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform(position: Vector3(0, 0, 0)));

      final interp = SnapshotInterpolator();
      interp.push(captureSnapshot(world, 1));
      world.componentOf<Transform>(e)!.position = Vector3(10, 0, 0);
      interp.push(captureSnapshot(world, 2));

      expect(interp.interpolate(e, 0.5)!.position, Vector3(5, 0, 0));
      expect(interp.position(e, 0.0)!.x, closeTo(0.0, 1e-6));
      expect(interp.position(e, 1.0)!.x, closeTo(10.0, 1e-6));
    });

    test('falls back to the only snapshot when history is short', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform(position: Vector3(0, 0, 0)));

      final interp = SnapshotInterpolator();
      expect(interp.interpolate(e, 0.5), isNull, reason: 'no snapshots yet');
      interp.push(captureSnapshot(world, 1));
      // Only one snapshot: fall back to it rather than interpolating.
      expect(interp.interpolate(e, 0.5)!.position, Vector3(0, 0, 0));
    });

    test('slerps rotation between two snapshots', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(
          e, Transform(rotation: Quaternion.identity(), position: Vector3(0, 0, 0)));

      final interp = SnapshotInterpolator();
      interp.push(captureSnapshot(world, 1));
      world.componentOf<Transform>(e)!.rotation =
          Quaternion.axisAngle(Vector3(0, 1, 0), math.pi / 2);
      interp.push(captureSnapshot(world, 2));

      // Midway should be ~45° around Y (w = cos(22.5°) ≈ 0.924).
      final mid = interp.interpolate(e, 0.5)!.rotation!;
      final theta = 2 * math.acos(mid.w.clamp(-1.0, 1.0));
      expect(theta, closeTo(math.pi / 4, 0.1));
    });
  });

  group('PredictionClient', () {
    test('predictLocalAction applies the command immediately and tracks it', () {
      final sim = MovingSimulation();
      final client = PredictionClient(simulation: sim, localPlayerId: 0);

      expect(sim.movedBy, 0);
      client.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'x': 1, 'z': 1},
      );

      expect(sim.movedBy, 1, reason: 'predicted immediately, no latency buffer');
      expect(client.pending, hasLength(1));
      expect(client.pending.first.generatedTick, sim.currentTick);
      expect(client.pending.first.command.playerId, 0);
      expect(client.pending.first.command.data['type'], 'PLACE_BUILDING');
    });

    test('clearPending drops tracked local inputs', () {
      final sim = MovingSimulation();
      final client = PredictionClient(simulation: sim, localPlayerId: 0);

      client.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{});
      expect(client.pending, hasLength(1));
      client.clearPending();
      expect(client.pending, isEmpty);
    });

    test('rollbackTo restores authority then re-applies pending local inputs', () {
      final sim = MovingSimulation();
      final client = PredictionClient(simulation: sim, localPlayerId: 0);

      // Local prediction: two PLACE_BUILDINGs, so the predicted view moved +2.
      client.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{});
      client.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{});
      expect(sim.position, Vector3(2, 0, 0));

      // Authority accepted only one input: authoritative world at +1.
      final authoritative = AuthoritySnapshot(0, <int, EntitySnapshot>{
        sim.entity: EntitySnapshot(entity: sim.entity, position: Vector3(1, 0, 0)),
      });

      client.rollbackTo(authoritative, 0);
      // The predicted view re-derives BOTH pending inputs on top of authority:
      // (1,0,0) then +1 +1 => (3,0,0).
      expect(sim.position, Vector3(3, 0, 0),
          reason: 'authority + replayed predictions');
      expect(sim.movedBy, 4, reason: '2 predicted + 2 re-applied applications');
    });

    test('rollbackTo drops pending inputs generated before the rollback tick', () {
      final sim = MovingSimulation();
      final client = PredictionClient(simulation: sim, localPlayerId: 0);

      client.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{});
      expect(sim.position, Vector3(1, 0, 0));

      // A remote authoritative snapshot at tick 1 says the entity never moved.
      final authoritative = AuthoritySnapshot(1, <int, EntitySnapshot>{
        sim.entity: EntitySnapshot(entity: sim.entity, position: Vector3(0, 0, 0)),
      });
      client.rollbackTo(authoritative, 1);
      // The pending input was generated at tick 0 < 1, so it is dropped.
      expect(sim.position, Vector3(0, 0, 0),
          reason: 'stale predicted input discarded; authority restored');
    });
  });
}
