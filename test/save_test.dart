import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// Builds a small deterministic simulation with a transform, a rigid body, an
/// iso grid position, an economy component, a mesh render, and a few scheduled
/// commands, then saves it.
String buildSampleSave() {
  final sim = LockstepSimulation();
  final world = sim.world;

  final a = world.spawn();
  world.addComponent(a, Transform(position: Vector3(1, 2, 3)));
  world.addComponent(a, RigidBody(
    position: Vector3(1, 2, 3),
    velocity: Vector3(0, 0, -9.8),
  ));
  world.addComponent(a, IsoGridPosition(x: 3, z: 5));
  world.addComponent(a, EconomyComponent(productionRateTicks: 10)
    ..tickTimer = 4
    ..accumulatedGold = 25
    ..foodProducedCount = 2);

  final b = world.spawn();
  world.addComponent(b, MeshRender(
    Mesh(
      positions: [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)],
      colors: [Vector4(1, 0, 0, 1), Vector4(0, 1, 0, 1), Vector4(0, 0, 1, 1)],
      indices: [0, 1, 2],
    ),
    tint: Vector4(0.5, 0.5, 0.5, 1),
  ));

  // Schedule a couple of commands for future ticks.
  sim.addCommandForTick(21, ScheduledCommand(
    tick: 21, playerId: 0, data: {'type': 'PLACE_BUILDING', 'x': 1, 'z': 2}));
  sim.addCommandForTick(22, ScheduledCommand(
    tick: 22, playerId: 1, data: {'type': 'MOVE', 'dx': 5}));

  // Advance a few ticks so currentTick != 0.
  sim.step();
  sim.step();

  return saveSimulation(sim);
}

void main() {
  group('save/load', () {
    test('save then load reproduces entities, tick, and commands', () {
      final json = buildSampleSave();

      final sim = LockstepSimulation();
      loadSimulation(sim, json);

      final world = sim.world;

      // Entity count matches (two saved entities).
      expect(world.entities.toList(), hasLength(2));

      final ids = world.entities.toList()..sort();
      expect(ids[0], 0);
      expect(ids[1], 1);

      // Transform restored.
      final t = world.componentOf<Transform>(ids[0]);
      expect(t, isNotNull);
      expect(t!.position, Vector3(1, 2, 3));

      // Rigid body restored.
      final rb = world.componentOf<RigidBody>(ids[0]);
      expect(rb, isNotNull);
      expect(rb!.position, Vector3(1, 2, 3));
      expect(rb.velocity, Vector3(0, 0, -9.8));

      // Iso + economy restored.
      final iso = world.componentOf<IsoGridPosition>(ids[0]);
      expect(iso!.x, 3);
      expect(iso.z, 5);
      final econ = world.componentOf<EconomyComponent>(ids[0]);
      expect(econ!.accumulatedGold, 25);
      expect(econ.tickTimer, 4);
      expect(econ.productionRateTicks, 10);

      // Mesh render restored.
      final mr = world.componentOf<MeshRender>(ids[1]);
      expect(mr, isNotNull);
      expect(mr!.mesh.positions, hasLength(3));
      expect(mr.mesh.indices, [0, 1, 2]);
      expect(mr.tint, Vector4(0.5, 0.5, 0.5, 1));

      // Tick + queue restored.
      expect(sim.currentTick, 2);
      final cmds = sim.scheduledCommands;
      expect(cmds[21], hasLength(1));
      expect(cmds[21]![0].playerId, 0);
      expect(cmds[21]![0].data['type'], 'PLACE_BUILDING');
      expect(cmds[22], hasLength(1));

      // Future spawns resume deterministically after the saved counter.
      final c = world.spawn();
      expect(c, 2);
    });

    test('load clears existing world and restores queue', () {
      final json = buildSampleSave();

      final sim = LockstepSimulation();
      sim.world.spawn(); // pre-existing entity
      sim.addCommandForTick(99, ScheduledCommand(
        tick: 99, playerId: 9, data: {'type': 'OLD'}));

      loadSimulation(sim, json);

      // Old entity and command replaced.
      expect(sim.world.entities.toList(), hasLength(2));
      expect(sim.scheduledCommands.containsKey(99), isFalse);
      expect(sim.currentTick, 2);
    });

    test('save/load round-trips sleeping rigid bodies', () {
      final sim = LockstepSimulation();
      final e = sim.world.spawn();
      final rb = RigidBody(position: Vector3(0, 1, 0))
        ..sleeping = true;
      sim.world.addComponent(e, rb);

      final json = saveSimulation(sim);
      final sim2 = LockstepSimulation();
      loadSimulation(sim2, json);

      final rb2 = sim2.world.componentOf<RigidBody>(0);
      expect(rb2!.sleeping, isTrue);
      expect(rb2.position, Vector3(0, 1, 0));
    });

    test('save/load round-trips a placed building (type, rate, cost)', () {
      final sim = LockstepSimulation();
      final e = sim.world.spawn();
      sim.world.addComponent(e, IsoGridPosition(x: 2, z: 3));
      sim.world.addComponent(e, BuildingComponent(
        type: 1,
        productionRateTicks: 10,
        cost: 16,
      ));

      final json = saveSimulation(sim);
      final sim2 = LockstepSimulation();
      loadSimulation(sim2, json);

      final b = sim2.world.componentOf<BuildingComponent>(0);
      expect(b, isNotNull);
      expect(b!.type, 1);
      expect(b.productionRateTicks, 10);
      expect(b.cost, 16);
      // The iso tile it occupies also survives so occupancy checks stay correct.
      final iso = sim2.world.componentOf<IsoGridPosition>(0);
      expect(iso!.x, 2);
      expect(iso.z, 3);
    });

    test('save/load round-trips a scripted spawner (pc, ticks, actions)', () {
      final sim = LockstepSimulation();
      final e = sim.world.spawn();
      final script = ScriptComponent(<ScriptAction>[
        const WaitAction(ticks: 30),
        SpawnAction(
          meshAsset: 'cube',
          position: Vector3(0, 6, 0),
          size: Vector3.all(0.6),
        ),
        const WaitAction(ticks: 30),
        const MintAction(amount: 5),
        ImpulseAction(velocity: Vector3(0.5, 0, 0.3)),
        TranslateAction(delta: Vector3(0, 0, 2)),
        const SetTintAction(materialAsset: 'gold'),
      ], scriptParameters: <String, dynamic>{
        'amount': 5,
        'productionRateTicks': 10,
      }, isRunning: false)
        ..pc = 3
        ..ticksAtPc = 42;
      sim.world.addComponent(e, script);

      final json = saveSimulation(sim);
      final sim2 = LockstepSimulation();
      loadSimulation(sim2, json);

      final s2 = sim2.world.componentOf<ScriptComponent>(0);
      expect(s2, isNotNull);
      expect(s2!.pc, 3);
      expect(s2.ticksAtPc, 42);
      expect(s2.actions, hasLength(7));

      // Verify each action type + params survived the round-trip.
      expect(s2.actions[0], isA<WaitAction>());
      expect((s2.actions[0] as WaitAction).ticks, 30);
      expect(s2.actions[1], isA<SpawnAction>());
      final spawn = s2.actions[1] as SpawnAction;
      expect(spawn.meshAsset, 'cube');
      expect(spawn.position, Vector3(0, 6, 0));
      expect(spawn.size, Vector3.all(0.6));
      expect(s2.actions[2], isA<WaitAction>());
      expect((s2.actions[2] as WaitAction).ticks, 30);
      expect(s2.actions[3], isA<MintAction>());
      expect((s2.actions[3] as MintAction).amount, 5);
      expect(s2.actions[4], isA<ImpulseAction>());
      expect((s2.actions[4] as ImpulseAction).velocity, Vector3(0.5, 0, 0.3));
      expect(s2.actions[5], isA<TranslateAction>());
      expect((s2.actions[5] as TranslateAction).delta, Vector3(0, 0, 2));
      expect(s2.actions[6], isA<SetTintAction>());
      expect((s2.actions[6] as SetTintAction).materialAsset, 'gold');
      // Data-driven spawn parameters + run state survived the round-trip.
      expect(s2.scriptParameters['amount'], 5);
      expect(s2.scriptParameters['productionRateTicks'], 10);
      expect(s2.isRunning, isFalse);
    });
  });
}
