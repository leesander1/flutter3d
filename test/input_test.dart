import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('IsoInputSystem click-to-tile', () {
    test('resolves an on-grid tap into a TileSelection', () {
      final world = World();
      final matrix = isoProjection(tileWidth: 2.0);
      final system = IsoInputSystem(matrix: matrix);

      final entity = world.spawn();
      world.addComponent(entity, ScreenTap(x: 3.0, y: 4.0));

      system.update(world, 1.0 / 20.0);

      final sel = world.componentOf<TileSelection>(entity);
      expect(sel, isNotNull);
      expect(sel!.x, isNotNull);
      expect(sel.z, isNotNull);

      // The tap is consumed (one-shot).
      expect(world.componentOf<ScreenTap>(entity), isNull);
    });

    test('off-grid tap yields a TileSelection with null coords', () {
      final world = World();
      final matrix = isoProjection(tileWidth: 2.0);
      final system = IsoInputSystem(matrix: matrix);

      final entity = world.spawn();
      // A strongly negative screen point is off-grid.
      world.addComponent(entity, ScreenTap(x: -100.0, y: -100.0));

      system.update(world, 1.0 / 20.0);

      final sel = world.componentOf<TileSelection>(entity);
      expect(sel, isNotNull);
      expect(sel!.x, isNull);
      expect(sel.z, isNull);
    });

    test('screenToTile round-trips the projection', () {
      final matrix = isoProjection(tileWidth: 2.0);
      final p = matrix.projectTile(3, 4);
      final t = matrix.screenToTile(p.x, p.y);
      expect(t, isNotNull);
      expect(t!.x, 3);
      expect(t.z, 4);
    });
  });

  group('dispatchPlaceBuilding', () {
    test('schedules a PLACE_BUILDING command on a future tick', () {
      final sim = LockstepSimulation();
      final net = LockstepNetworkSynchronizer(
        localPlayerId: 1,
        simulation: sim,
      );

      final tick = dispatchPlaceBuilding(
        network: net,
        tileX: 2,
        tileZ: 3,
        buildingType: 1,
      );

      expect(tick, isNotNull);
      expect(tick, sim.currentTick + net.networkLatencyBufferTicks);
    });

    test('returns null for off-grid tiles', () {
      final sim = LockstepSimulation();
      final net = LockstepNetworkSynchronizer(
        localPlayerId: 1,
        simulation: sim,
      );

      expect(
        dispatchPlaceBuilding(
          network: net,
          tileX: -1,
          tileZ: 0,
          buildingType: 1,
        ),
        isNull,
      );
    });
  });
}
