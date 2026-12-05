/// M7 unit tests for rts_game save/load — deterministic persistence.
///
/// RTS Game custom components (RtsPlayer, RtsTile, RtsBuilding, RtsUnit,
/// RtsResearch) round-trip exactly through the rts_game-owned state serializer
/// (`encodeRtsState` / `decodeRtsState` in `net.dart`), unlike the engine's
/// pose-only `saveSimulation`. These tests prove:
///   * a saved world restores component-for-component (state equality), and
///   * stepping the restored sim forward reproduces the original sim exactly
///     (deterministic replay) — the same command queue + tick + systems yield
///     identical observable state.
library;

import 'dart:convert';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Build a bare sim with a human player 0 (no AI seats).
RtsSimulation _sim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  final e = sim.world.spawn();
  sim.world.addComponent(e, RtsPlayer(id: 0, color: 0xFF4466AA));
  return sim;
}

/// Seed a realistic mid-game world: tiles, two players, a completed barracks,
/// a hoplite, a pending house build, and an in-progress research.
RtsSimulation _midGameSim() {
  final sim = _sim();
  final w = sim.world;

  // Tile grid.
  for (int x = 0; x < 4; x++) {
    for (int z = 0; z < 4; z++) {
      final e = w.spawn();
      w.addComponent(e, RtsTile(x: x, z: z, terrain: TerrainType.grass));
    }
  }
  // A second player.
  rtsAddPlayer(w, 1, 0xFFAA4433);

  // Completed barracks at (2,2) for player 0.
  final bar = w.spawn();
  w.addComponent(bar, RtsBuilding(
    owner: 0,
    kind: BuildingKind.barracks,
    hp: 350,
    maxHp: 350,
    defense: 6,
    buildTicksLeft: 0,
    x: 2,
    z: 2,
  ));
  w.addComponent(bar, RtsTile(x: 2, z: 2, terrain: TerrainType.grass));

  // A hoplite owned by player 0 at (2,2), mid-move toward (3,3).
  final unit = w.spawn();
  w.addComponent(unit, RtsUnit(
    owner: 0,
    kind: UnitKind.hoplite,
    hp: 120,
    attack: 12,
    speed: 2,
    attackCooldown: 0,
    tileX: 2,
    tileZ: 2,
  )..destX = 3
    ..destZ = 3);

  // In-progress research tier 1 (ticksLeft 20) for player 0.
  final r = w.spawn();
  w.addComponent(r, RtsResearch(owner: 0, tier: 1, ticksLeft: 20));

  // A pending scheduled command queue so replay covers the tick-scheduled path.
  final p = _player(w, 0);
  p.food = 200;
  p.wood = 200;
  p.stone = 200;
  p.gold = 200;
  sim.addCommandForTick(sim.currentTick + 5, f3d.ScheduledCommand(
    tick: sim.currentTick + 5,
    playerId: 0,
    data: <String, dynamic>{
      'type': Cmd.placeBuilding,
      'kind': BuildingKind.house,
      'x': 0,
      'z': 0,
    },
  ));

  return sim;
}

/// A JSON snapshot of a sim's deterministic observable state, for equality.
String _stateString(RtsSimulation sim) {
  final w = sim.world;
  final out = <String, dynamic>{};
  final players = <Map<String, dynamic>>[];
  final buildings = <Map<String, dynamic>>[];
  final units = <Map<String, dynamic>>[];
  final research = <Map<String, dynamic>>[];
  for (final e in w.entities) {
    final p = w.componentOf<RtsPlayer>(e);
    if (p != null) {
      players.add(<String, dynamic>{
        'id': p.id, 'food': p.food, 'wood': p.wood, 'stone': p.stone,
        'marble': p.marble, 'gold': p.gold, 'population': p.population,
        'populationCap': p.populationCap, 'researchTier': p.researchTier,
        'kills': p.kills, 'alive': p.alive,
      });
    }
    final b = w.componentOf<RtsBuilding>(e);
    if (b != null) {
      buildings.add(<String, dynamic>{
        'owner': b.owner, 'kind': b.kind, 'hp': b.hp, 'buildTicksLeft': b.buildTicksLeft,
        'x': b.x, 'z': b.z,
      });
    }
    final u = w.componentOf<RtsUnit>(e);
    if (u != null) {
      units.add(<String, dynamic>{
        'owner': u.owner, 'kind': u.kind, 'hp': u.hp,
        'tileX': u.tileX, 'tileZ': u.tileZ, 'destX': u.destX, 'destZ': u.destZ,
      });
    }
    final r = w.componentOf<RtsResearch>(e);
    if (r != null) {
      research.add(<String, dynamic>{
        'owner': r.owner, 'tier': r.tier, 'ticksLeft': r.ticksLeft,
      });
    }
  }
  out['tick'] = sim.currentTick;
  out['players'] = players;
  out['buildings'] = buildings;
  out['units'] = units;
  out['research'] = research;
  out['commands'] = sim.scheduledCommands.keys.toList();
  return jsonEncode(out);
}

RtsPlayer _player(f3d.World world, int id) {
  for (final e in world.entities) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  fail('player $id not found');
}

void main() {
  test('save/load round-trips every rts_game component + tick + queue', () {
    final original = _midGameSim();

    // Serialize the full deterministic state.
    final saved = jsonEncode(encodeRtsState(original));

    // Restore into a fresh sim (systems registered fresh by its constructor).
    final restored = _sim();
    decodeRtsState(restored, jsonDecode(saved) as Map<String, dynamic>);

    // State equality: identical JSON snapshot of the observable world.
    expect(_stateString(restored), _stateString(original),
        reason: 'restored sim must equal the original component-for-component');
  });

  test('restored sim replays identically (deterministic save/load)', () {
    final original = _midGameSim();
    final saved = jsonEncode(encodeRtsState(original));
    final restored = _sim();
    decodeRtsState(restored, jsonDecode(saved) as Map<String, dynamic>);

    // Step BOTH forward from the same tick through the scheduled command
    // (house build at tick+5) and the construction/research/unit systems.
    for (int i = 0; i < 20; i++) {
      original.step();
      restored.step();
    }

    // The restored sim must reach the identical observable state.
    expect(restored.currentTick, original.currentTick);
    expect(_stateString(restored), _stateString(original),
        reason: 'restored sim must replay the original exactly after stepping');

    // Spot-check: the scheduled PLACE_BUILDING executed and the house finished
    // construction (10 build ticks) in BOTH sims identically.
    RtsBuilding? house;
    for (final e in restored.world.entities) {
      final b = restored.world.componentOf<RtsBuilding>(e);
      if (b != null && b.x == 0 && b.z == 0) house = b;
    }
    expect(house, isNotNull, reason: 'house command executed on the restored sim');
    expect(house!.isComplete, isTrue,
        reason: 'construction finished identically after replay');
  });
}
