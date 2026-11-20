/// M7 save/load determinism test.
///
/// Verifies that rts_game's persistence path ([encodeRtsState] /
/// [decodeRtsState]) is deterministic: a saved mid-game world, once restored
/// into a fresh simulation, replays the remaining ticks identically to the
/// original — same tick, same command queue, same full world state.
///
/// This is the property that lets a game resume exactly after a save/load or a
/// host migration (the engine's save/load + rts_game's full-state codec).
library;

import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/net.dart';
import 'package:flutter_test/flutter_test.dart';

/// The number of ticks to step forward after restore (past the AI's first
/// decision window at tick 10, so AI_DECIDE replay is exercised).
const int kStepAfterLoad = 30;

void main() {
  test('saved world restores and replays deterministically to the original', () {
    // Two identical seeded AI skirmish worlds.
    final original = buildSimulation(RtsMode.ai);
    final restored = buildSimulation(RtsMode.ai);

    // Step the original to a mid-game tick (past AI_DECIDE windows).
    for (int i = 0; i < 10; i++) {
      original.step();
    }
    expect(original.currentTick, 10);

    // Save the original and restore into the fresh sim.
    final saved = encodeRtsState(original);
    decodeRtsState(restored, saved);

    // After restore, both sims are on the same tick with the same world.
    expect(restored.currentTick, original.currentTick);
    expect(encodeRtsState(restored), encodeRtsState(original),
        reason: 'restored world matches the original after load');

    // Step both forward in lockstep; AI_DECIDE + any scheduled commands fire.
    for (int i = 0; i < kStepAfterLoad; i++) {
      original.step();
      restored.step();
    }

    // The restored sim must have produced the identical deterministic state.
    expect(restored.currentTick, original.currentTick);
    expect(encodeRtsState(restored), encodeRtsState(original),
        reason: 'restored sim replays the remaining ticks identically');
  });
}
