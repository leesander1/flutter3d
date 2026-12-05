import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// Builds a minimal authored asset library with a cube mesh so buildings
/// render deterministically.
AssetLibrary sampleAssets() {
  final library = AssetLibrary();
  library.addMesh('cube', cuboidMesh());
  library.addMesh('building_0', cuboidMesh());
  library.addMesh('building_1', cuboidMesh());
  return library;
}

void main() {
  group('buildingCost', () {
    test('is deterministic and tile-position scaled', () {
      expect(buildingCost(buildingType: 1, x: 0, z: 0), 10);
      expect(buildingCost(buildingType: 1, x: 2, z: 3), 15);
      expect(buildingCost(buildingType: 2, x: 2, z: 3), 20);
      // Same inputs always give the same price.
      expect(buildingCost(buildingType: 2, x: 2, z: 3),
          buildingCost(buildingType: 2, x: 2, z: 3));
    });
  });

  group('EconomySystem.placeBuilding', () {
    test('deducts cost and spawns a building entity on a free tile', () {
      final world = World();
      final economy = EconomySystem();
      economy.playerInventory.totalGold = 100;

      final placed = economy.placeBuilding(
        world,
        x: 1,
        z: 1,
        buildingType: 1,
        building: BuildingComponent(type: 1, productionRateTicks: 10, cost: 15),
        assets: sampleAssets(),
      );

      expect(placed, isTrue);
      expect(economy.playerInventory.totalGold, 85);
      expect(world.entities.length, 1);
      final building = world.componentOf<BuildingComponent>(world.entities.first);
      expect(building, isNotNull);
      expect(building!.type, 1);
      expect(world.componentOf<IsoGridPosition>(world.entities.first)!.x, 1);
      expect(world.componentOf<IsoGridPosition>(world.entities.first)!.z, 1);
    });

    test('rejects when the player cannot afford the building', () {
      final world = World();
      final economy = EconomySystem();
      economy.playerInventory.totalGold = 5;

      final placed = economy.placeBuilding(
        world,
        x: 0,
        z: 0,
        buildingType: 1,
        building: BuildingComponent(type: 1, productionRateTicks: 10, cost: 10),
        assets: sampleAssets(),
      );

      expect(placed, isFalse);
      expect(world.entities.length, 0); // world untouched.
      expect(economy.playerInventory.totalGold, 5);
    });

    test('rejects when the tile is already occupied', () {
      final world = World();
      final economy = EconomySystem();
      economy.playerInventory.totalGold = 100;

      final first = economy.placeBuilding(
        world,
        x: 2,
        z: 2,
        buildingType: 0,
        building: BuildingComponent(type: 0, productionRateTicks: 10, cost: 10),
        assets: sampleAssets(),
      );
      final second = economy.placeBuilding(
        world,
        x: 2,
        z: 2,
        buildingType: 1,
        building: BuildingComponent(type: 1, productionRateTicks: 10, cost: 15),
        assets: sampleAssets(),
      );

      expect(first, isTrue);
      expect(second, isFalse); // same tile blocked.
      expect(world.entities.length, 1);
    });
  });

  group('production windows', () {
    test('a placed building mints gold each window', () {
      final world = World();
      final economy = EconomySystem();
      economy.playerInventory.totalGold = 100;

      economy.placeBuilding(
        world,
        x: 0,
        z: 0,
        buildingType: 1,
        building: BuildingComponent(type: 1, productionRateTicks: 10, cost: 10),
        assets: sampleAssets(),
      );

      // 9 ticks: no production yet.
      for (int i = 0; i < 9; i++) {
        economy.update(world, 1 / 20);
      }
      expect(economy.playerInventory.totalGold, 90);

      // Tick 10: the building mints gold.
      economy.update(world, 1 / 20);
      expect(economy.playerInventory.totalGold, 95);
    });
  });

  group('handlePlaceBuildingCommand', () {
    test('routes a PLACE_BUILDING payload deterministically', () {
      final world = World();
      final economy = EconomySystem();
      economy.playerInventory.totalGold = 100;

      final placed = handlePlaceBuildingCommand(
        economy: economy,
        world: world,
        data: <String, dynamic>{'x': 3, 'z': 3, 'buildingType': 1},
        assets: sampleAssets(),
      );

      expect(placed, isTrue);
      // cost = (3 + 3) * 1 + 10 = 16
      expect(economy.playerInventory.totalGold, 84);
      expect(world.entities.length, 1);
    });
  });

  group('GameSimulation', () {
    test('replays identical PLACE_BUILDING commands deterministically', () {
      final sim = GameSimulation(assets: sampleAssets());
      sim.economy.playerInventory.totalGold = 100;

      sim.placeBuilding(playerId: 0, tileX: 1, tileZ: 1, buildingType: 1);

      // Advance until the scheduled tick executes.
      sim.step();
      sim.step();
      sim.step();
      sim.step();

      expect(sim.world.entities.length, 1);
      final building =
          sim.world.componentOf<BuildingComponent>(sim.world.entities.first);
      expect(building, isNotNull);
      // cost = (1+1)*1 + 10 = 12
      expect(sim.economy.playerInventory.totalGold, 88);
    });

    test('ignores non-building commands', () {
      final sim = GameSimulation(assets: sampleAssets());
      sim.economy.playerInventory.totalGold = 100;

      sim.addCommandForTick(
        sim.currentTick + 1,
        ScheduledCommand(
          tick: sim.currentTick + 1,
          playerId: 0,
          data: <String, dynamic>{'type': 'OTHER', 'x': 0, 'z': 0},
        ),
      );

      sim.step();
      expect(sim.world.entities.length, 0);
    });
  });
}
