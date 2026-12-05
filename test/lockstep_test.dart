import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('LockstepSimulation determinism', () {
    test('two worlds fed identical commands end in identical state', () {
      // Build two independent simulations, each with its own world.
      final a = LockstepSimulation(ticksPerSecond: 20);
      final b = LockstepSimulation(ticksPerSecond: 20);

      // Attach the same economy system + entity to both worlds.
      final econA = DeterministicEconomySystem();
      final econB = DeterministicEconomySystem();
      a.world.systems.add(econA);
      b.world.systems.add(econB);

      final ea = a.world.spawn();
      final eb = b.world.spawn();
      expect(ea, eb, reason: 'fresh worlds must assign identical ids');

      econA.attach(a.world, ea, EconomyComponent(productionRateTicks: 2));
      econB.attach(b.world, eb, EconomyComponent(productionRateTicks: 2));

      // Queue the exact same command stream into both.
      for (int tick = 1; tick <= 10; tick++) {
        final cmd = placeBuildingCommand(
            playerId: 0, tileX: tick, tileZ: tick, buildingType: 1, tick: tick);
        a.addCommandForTick(tick, cmd);
        b.addCommandForTick(tick, cmd);
      }

      // Advance both to the same tick count.
      for (int i = 0; i < 10; i++) {
        a.step();
        b.step();
      }

      expect(a.currentTick, b.currentTick);
      expect(a.currentTick, 10);

      // Public observable state must agree exactly.
      expect(econA.playerInventory.totalGold, econB.playerInventory.totalGold);
      expect(econA.playerInventory.totalGold, greaterThan(200));

      // Per-entity economy component state via the public World accessor.
      final compA = a.world.componentOf<EconomyComponent>(ea);
      final compB = b.world.componentOf<EconomyComponent>(eb);
      expect(compA, isNotNull);
      expect(compB, isNotNull);
      expect(compA!.accumulatedGold, compB!.accumulatedGold);
      expect(compA.accumulatedGold, greaterThan(0),
          reason: 'economy should have minted gold over 10 ticks');
      expect(compA.tickTimer, compB.tickTimer);
    });

    test('same command stream on one world is reproducible', () {
      final sim = LockstepSimulation(ticksPerSecond: 20);
      final econ = DeterministicEconomySystem();
      sim.world.systems.add(econ);
      final e = sim.world.spawn();
      econ.attach(sim.world, e, EconomyComponent(productionRateTicks: 3));

      for (int tick = 1; tick <= 6; tick++) {
        sim.addCommandForTick(tick, placeBuildingCommand(
            playerId: 0, tileX: tick, tileZ: tick, buildingType: 1, tick: tick));
      }
      for (int i = 0; i < 6; i++) {
        sim.step();
      }

      final firstGold = econ.playerInventory.totalGold;
      final firstAcc = sim.world.componentOf<EconomyComponent>(e)!.accumulatedGold;
      expect(firstGold, greaterThan(200));

      // Re-run identically from a fresh sim: must match exactly.
      final sim2 = LockstepSimulation(ticksPerSecond: 20);
      final econ2 = DeterministicEconomySystem();
      sim2.world.systems.add(econ2);
      final e2 = sim2.world.spawn();
      econ2.attach(sim2.world, e2, EconomyComponent(productionRateTicks: 3));

      for (int tick = 1; tick <= 6; tick++) {
        sim2.addCommandForTick(tick, placeBuildingCommand(
            playerId: 0, tileX: tick, tileZ: tick, buildingType: 1, tick: tick));
      }
      for (int i = 0; i < 6; i++) {
        sim2.step();
      }

      expect(econ2.playerInventory.totalGold, firstGold);
      expect(sim2.world.componentOf<EconomyComponent>(e2)!.accumulatedGold, firstAcc);
      expect(sim2.currentTick, 6);
    });
  });
}
