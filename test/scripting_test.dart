import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// Builds an [AssetLibrary] with a cube mesh and a gold material.
AssetLibrary sampleAssets() {
  final library = buildAssetLibrary(
    '{"assets": {"cube": {"type": "mesh", "builder": "cuboid"}, '
    '"gold": {"type": "material", "color": [1.0, 0.85, 0.2, 1.0]}}}')!;
  return library;
}

void main() {
  group('scripting', () {
    test('WaitAction parks the script until ticks elapse', () {
      final world = World();
      final script = ScriptComponent(<ScriptAction>[
        const WaitAction(ticks: 30),
        const MintAction(amount: 5),
      ]);
      final e = world.spawn();
      world.addComponent(e, script);

      final sys = ScriptSystem(sampleAssets());
      world.systems.add(sys);

      // 29 ticks: still waiting.
      for (int i = 0; i < 29; i++) {
        world.tick(1.0 / 20.0);
      }
      expect(script.pc, 0);
      expect(world.componentOf<EconomyComponent>(e), isNull);

      // Tick 30: wait elapses, Mint runs immediately (same tick).
      world.tick(1.0 / 20.0);
      expect(script.pc, 2); // wait advanced past + mint ran
      final economy = world.componentOf<EconomyComponent>(e);
      expect(economy!.accumulatedGold, 5);
    });

    test('SpawnAction spawns a new entity with a MeshRender', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, ScriptComponent(<ScriptAction>[
        SpawnAction(meshAsset: 'cube', position: Vector3(0, 3, 0)),
      ]));

      final sys = ScriptSystem(sampleAssets());
      world.systems.add(sys);

      final before = world.entities.toList().length;
      world.tick(1.0 / 20.0);

      expect(world.entities.toList().length, before + 1);
      final spawned = world.entities.last;
      expect(world.componentOf<RigidBody>(spawned), isNotNull);
      expect(world.componentOf<RigidBody>(spawned)!.position, Vector3(0, 3, 0));
      expect(world.componentOf<MeshRender>(spawned), isNotNull);
    });

    test('Impulse, Translate, and SetTint actions mutate the entity', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform());
      world.addComponent(e, RigidBody(position: Vector3.zero()));
      world.addComponent(e, MeshRender(cuboidMesh())); // tintable

      world.addComponent(e, ScriptComponent(<ScriptAction>[
        ImpulseAction(velocity: Vector3(1, 0, 0)),
        TranslateAction(delta: Vector3(0, 0, 2)),
        const SetTintAction(materialAsset: 'gold'),
      ]));

      final sys = ScriptSystem(sampleAssets());
      world.systems.add(sys);

      world.tick(1.0 / 20.0);

      expect(world.componentOf<RigidBody>(e)!.velocity, Vector3(1, 0, 0));
      expect(world.componentOf<Transform>(e)!.position, Vector3(0, 0, 2));
      expect(world.componentOf<MeshRender>(e)!.tint, isNotNull);
      expect(world.componentOf<MeshRender>(e)!.tint!.x, 1.0);
    });

    test('scripted spawn integrates with physics (body falls)', () {
      final world = World()
        ..systems.add(PhysicsSystem())
        ..systems.add(ScriptSystem(sampleAssets()));

      final e = world.spawn();
      world.addComponent(e, ScriptComponent(<ScriptAction>[
        SpawnAction(meshAsset: 'cube', position: Vector3(0, 5, 0)),
      ]));

      world.tick(1.0 / 20.0); // spawn runs
      final spawned = world.entities.last;
      final body = world.componentOf<RigidBody>(spawned)!;
      final y0 = body.position.y;

      world.tick(1.0 / 20.0); // physics applies gravity
      expect(body.position.y, lessThan(y0));
    });

    test('full spawner script runs deterministically across ticks', () {
      final world = World()
        ..systems.add(PhysicsSystem())
        ..systems.add(ScriptSystem(sampleAssets()));

      // Mirrors the example app's scripted spawner: wait, then spawn a cube,
      // wait again, then mint gold. ImpulseAction is intentionally absent: it
      // targets the script's own entity, so it would be a no-op on a spawner.
      final e = world.spawn();
      world.addComponent(e, ScriptComponent(<ScriptAction>[
        const WaitAction(ticks: 30),
        SpawnAction(
          meshAsset: 'cube',
          position: Vector3(0, 6, 0),
          size: Vector3.all(0.6),
        ),
        const WaitAction(ticks: 30),
        const MintAction(amount: 5),
      ]));

      // 29 ticks: still waiting, no spawn yet.
      for (int i = 0; i < 29; i++) {
        world.tick(1.0 / 20.0);
      }
      expect(scriptOf(world, e).pc, 0);
      expect(world.entities.length, 1); // only the spawner entity

      // Tick 30: wait elapses, cube spawns, then parks on the second wait.
      world.tick(1.0 / 20.0);
      expect(scriptOf(world, e).pc, 2); // wait done + spawn ran
      final spawned = world.entities.last;
      expect(world.componentOf<RigidBody>(spawned), isNotNull);
      expect(world.componentOf<RigidBody>(spawned)!.position, Vector3(0, 6, 0));

      // Tick 60: second wait elapses, mint adds gold.
      for (int i = 0; i < 30; i++) {
        world.tick(1.0 / 20.0);
      }
      expect(scriptOf(world, e).pc, 4); // all actions consumed
      final economy = world.componentOf<EconomyComponent>(e);
      expect(economy, isNotNull);
      expect(economy!.accumulatedGold, 5);
    });
  });
}

/// Helper: the [ScriptComponent] on [e] (the test world has exactly one).
ScriptComponent scriptOf(World world, int e) =>
    world.componentOf<ScriptComponent>(e)!;
