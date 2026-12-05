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
  group('spawner', () {
    test('scriptComponentFromParameters builds a script from a data bag', () {
      final component = scriptComponentFromParameters(<String, dynamic>{
        'amount': 5,
        'productionRateTicks': 10,
      });

      expect(component.actions, hasLength(1));
      expect(component.actions.single, isA<MintAction>());
      expect((component.actions.single as MintAction).amount, 5);
      expect((component.actions.single as MintAction).productionRateTicks, 10);
      expect(component.scriptParameters['amount'], 5);
      expect(component.isRunning, isTrue);
    });

    test('scriptComponentFromParameters maps spawn/tint keys', () {
      final component = scriptComponentFromParameters(<String, dynamic>{
        'meshAsset': 'cube',
        'position': [0, 3, 0],
        'size': [1, 1, 1],
        'velocity': [1, 0, 0],
        'delta': [0, 0, 2],
        'materialAsset': 'gold',
      });

      expect(component.actions, hasLength(4));
      expect(component.actions[0], isA<SpawnAction>());
      expect((component.actions[0] as SpawnAction).meshAsset, 'cube');
      expect(component.actions[1], isA<ImpulseAction>());
      expect(component.actions[2], isA<TranslateAction>());
      expect(component.actions[3], isA<SetTintAction>());
    });

    test('SpawnerEntity wraps an entity and exposes the spawn lifecycle', () {
      final world = World();
      final e = world.spawn();
      final component = ScriptComponent(<ScriptAction>[
        const MintAction(amount: 5),
      ], scriptParameters: <String, dynamic>{'amount': 5});

      final spawner = SpawnerEntity(entity: e, scriptComponent: component);

      expect(spawner.entity, e);
      expect(spawner.isRunning, isTrue);
      expect(spawner.scriptParameters['amount'], 5);

      spawner.runScript();
      expect(spawner.isRunning, isTrue); // re-activate keeps it running.
    });

    test('SpawnerSystem spawns a new entity with a ScriptComponent when running',
        () {
      final world = World();
      final spawnerEntityId = world.spawn();

      final spawnerComponent = ScriptComponent(
        const <ScriptAction>[],
        scriptParameters: <String, dynamic>{
          'amount': 5,
          'productionRateTicks': 10,
        },
      );
      final spawnerEntity =
          SpawnerEntity(entity: spawnerEntityId, scriptComponent: spawnerComponent);

      final system = SpawnerSystem(
        spawnerEntity: spawnerEntity,
        scriptParameters: spawnerEntity.scriptParameters,
        assets: sampleAssets(),
      );
      world.systems.add(system);

      expect(world.entities.length, 1); // only the spawner entity so far.

      world.tick(1.0 / 20.0);

      expect(world.entities.length, 2); // spawner + one spawned entity.
      final spawned = world.entities.last;
      expect(world.componentOf<ScriptComponent>(spawned), isNotNull);
      expect(world.componentOf<ScriptComponent>(spawned)!.actions.single,
          isA<MintAction>());
      // Fired exactly once: the spawner is marked inactive after spawning.
      expect(spawnerEntity.isRunning, isFalse);
    });

    test('SpawnerSystem fires once per activation', () {
      final world = World();
      final spawnerEntityId = world.spawn();
      final spawnerComponent = ScriptComponent(
        const <ScriptAction>[],
        scriptParameters: <String, dynamic>{'amount': 5},
      );
      final spawnerEntity =
          SpawnerEntity(entity: spawnerEntityId, scriptComponent: spawnerComponent);
      final system = SpawnerSystem(
        spawnerEntity: spawnerEntity,
        scriptParameters: spawnerEntity.scriptParameters,
        assets: sampleAssets(),
      );
      world.systems.add(system);

      world.tick(1.0 / 20.0);
      world.tick(1.0 / 20.0); // no re-fire while inactive.
      expect(world.entities.length, 2);

      spawnerEntity.runScript(); // re-activate.
      world.tick(1.0 / 20.0);
      expect(world.entities.length, 3); // a second spawn.
      expect(spawnerEntity.isRunning, isFalse);
    });

    test('spawned entity runs its script (mints gold) on a later tick', () {
      final world = World();
      final spawnerEntityId = world.spawn();
      final spawnerComponent = ScriptComponent(
        const <ScriptAction>[],
        scriptParameters: <String, dynamic>{'amount': 5},
      );
      final spawnerEntity =
          SpawnerEntity(entity: spawnerEntityId, scriptComponent: spawnerComponent);
      final system = SpawnerSystem(
        spawnerEntity: spawnerEntity,
        scriptParameters: spawnerEntity.scriptParameters,
        assets: sampleAssets(),
      );
      world.systems.add(system);

      world.tick(1.0 / 20.0); // spawn fires.
      final spawned = world.entities.last;
      expect(world.componentOf<EconomyComponent>(spawned), isNull);

      world.tick(1.0 / 20.0); // the spawned script runs: MintAction executes.
      final economy = world.componentOf<EconomyComponent>(spawned);
      expect(economy, isNotNull);
      expect(economy!.accumulatedGold, 5);
    });

    test('spawned entity with a mesh asset spawns a physics body', () {
      final world = World();
      final spawnerEntityId = world.spawn();
      final spawnerComponent = ScriptComponent(
        const <ScriptAction>[],
        scriptParameters: <String, dynamic>{
          'meshAsset': 'cube',
          'position': [0, 6, 0],
          'size': [0.6, 0.6, 0.6],
        },
      );
      world.systems
        ..add(PhysicsSystem())
        ..add(SpawnerSystem(
          spawnerEntity: SpawnerEntity(
            entity: spawnerEntityId,
            scriptComponent: spawnerComponent,
          ),
          scriptParameters: spawnerComponent.scriptParameters,
          assets: sampleAssets(),
        ));

      // Tick 1: spawner fires, spawning a script-carrying entity A.
      world.tick(1.0 / 20.0);
      final a = world.entities.last;
      expect(world.componentOf<ScriptComponent>(a), isNotNull);
      expect(world.componentOf<RigidBody>(a), isNull); // no body yet.

      // Tick 2: entity A's script runs (SpawnAction), spawning a cube body
      // high above the grid with a MeshRender.
      world.tick(1.0 / 20.0);
      expect(world.entities.length, 3); // spawner + A + spawned body.
      final body = world.entities.last;
      expect(world.componentOf<RigidBody>(body), isNotNull);
      expect(world.componentOf<RigidBody>(body)!.position, Vector3(0, 6, 0));
      expect(world.componentOf<MeshRender>(body), isNotNull);
    });
  });
}
