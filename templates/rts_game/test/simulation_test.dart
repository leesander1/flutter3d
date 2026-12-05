/// M3 unit tests for the RTS Game lockstep simulation wiring (`simulation.dart`).
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/ai.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Build a simulation with one AI seat for [playerId] and register that
/// player in its world.
RtsSimulation _simWithAI(int playerId, int seed, {int ticks = 20}) {
  final sim = RtsSimulation(aiSeats: <RtsAI>[RtsAI(
    playerId: playerId,
    seed: seed,
  )], ticksPerSecond: ticks);
  rtsAddPlayer(sim.world, playerId, 0xFF4466AA);
  return sim;
}

bool _hasBuilding(f3d.World world, int playerId) {
  for (final e in world.entities) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b != null && b.owner == playerId) return true;
  }
  return false;
}

void main() {
  test('AI seat schedules a building placement through the command queue', () {
    final sim = _simWithAI(1, 7);

    // Run through the first decision window (tick 10) and past it.
    for (int i = 0; i < 40; i++) {
      sim.step();
    }

    // The AI should have placed a building owned by player 1.
    expect(_hasBuilding(sim.world, 1), isTrue);
  });

  test('same seed reproduces identical world state', () {
    final simA = _simWithAI(1, 99);
    final simB = _simWithAI(1, 99);
    for (int i = 0; i < 60; i++) {
      simA.step();
      simB.step();
    }

    // Compare the set of player-owned building positions.
    List<(int, int)> buildingsOf(f3d.World w) {
      final out = <(int, int)>[];
      for (final e in w.entities) {
        final b = w.componentOf<RtsBuilding>(e);
        if (b != null && b.owner == 1) out.add((b.x, b.z));
      }
      return out;
    }

    expect(buildingsOf(simA.world), buildingsOf(simB.world));
  });
}
