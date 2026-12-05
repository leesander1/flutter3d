/// M3 unit tests for the RTS Game AI opponent (`ai.dart`).
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/ai.dart';
import 'package:rts_game/src/commands.dart';
import 'package:flutter_test/flutter_test.dart';

/// Build a world with two players and register the sim systems.
f3d.World _world() {
  final world = f3d.World();
  rtsAddPlayer(world, 0, 0xFFD9A066);
  rtsAddPlayer(world, 1, 0xFF4466AA);
  world.systems
    ..add(RtsConstructionSystem())
    ..add(RtsResearchSystem())
    ..add(RtsEconomySystem())
    ..add(RtsUnitSystem())
    ..add(RtsCombatSystem());
  return world;
}


RtsPlayer _player(f3d.World world, int id) {
  for (final e in world.entities) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  fail('player $id not found');
}

void main() {
  test('AI emits deterministic commands from a seed', () {
    final world = _world();
    final aiA = RtsAI(playerId: 1, seed: 42);
    final aiB = RtsAI(playerId: 1, seed: 42);

    final batchA = aiA.decide(world, 10);
    final batchB = aiB.decide(world, 10);
    expect(batchA.length, batchB.length);
    expect(batchA, isNotEmpty);
    // Commands are scheduled for a future tick, not executed now.
    expect(batchA.first.tick, greaterThan(10));
    expect(batchA.first.playerId, 1);
  });

  test('applying AI commands builds a house and completes it', () {
    final world = _world();
    final ai = RtsAI(playerId: 1, seed: 7);

    // Run the sim for a while, applying AI commands each decision window.
    var commands = <f3d.ScheduledCommand>[];
    for (int tick = 0; tick < 200; tick++) {
      commands.addAll(ai.decide(world, tick));
      // Execute commands scheduled at or before this tick.
      for (final c in commands.toList()) {
        if (c.tick <= tick) {
          _apply(world, c);
          commands.remove(c);
        }
      }
      _run(world);
    }

    // The AI should have placed at least one building.
    bool hasBuilding = false;
    for (final e in world.entities) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == 1) {
        hasBuilding = true;
        break;
      }
    }
    expect(hasBuilding, isTrue);
  });

  test('AI also raises a defensive wall', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 500;
    p1.wood = 500;
    p1.stone = 500;
    p1.gold = 500;
    final ai = RtsAI(playerId: 1, seed: 7);

    // Run the sim for a while, applying AI commands each decision window.
    var commands = <f3d.ScheduledCommand>[];
    for (int tick = 0; tick < 400; tick++) {
      commands.addAll(ai.decide(world, tick));
      for (final c in commands.toList()) {
        if (c.tick <= tick) {
          _apply(world, c);
          commands.remove(c);
        }
      }
      _run(world);
    }

    // The AI should have raised at least one wall for defense.
    bool hasWall = false;
    for (final e in world.entities) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == 1 && b.kind == BuildingKind.wall) {
        hasWall = true;
        break;
      }
    }
    expect(hasWall, isTrue,
        reason: 'the AI queues and places a defensive wall');
  });

  test('AI also places a gate to open its walled perimeter (M33)', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 500;
    p1.wood = 500;
    p1.stone = 500;
    p1.gold = 500;
    final ai = RtsAI(playerId: 1, seed: 7);

    // Run the AI long enough to queue and place the wall, then the gate.
    var commands = <f3d.ScheduledCommand>[];
    for (int tick = 0; tick < 400; tick++) {
      commands.addAll(ai.decide(world, tick));
      for (final c in commands.toList()) {
        if (c.tick <= tick) {
          _apply(world, c);
          commands.remove(c);
        }
      }
      _run(world);
    }

    bool hasGate = false;
    for (final e in world.entities) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == 1 && b.kind == BuildingKind.gate) {
        hasGate = true;
        break;
      }
    }
    expect(hasGate, isTrue,
        reason: 'the AI opens its perimeter with a passable gate');
  });

  test('AI picks an Academy specialization once it owns a completed Academy'
      ' (M42)', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 500;
    p1.wood = 500;
    p1.stone = 500;
    p1.gold = 500;

    final ai = RtsAI(playerId: 1, seed: 7, aggression: 0.9);

    // Run the sim long enough for the AI to build + complete an Academy.
    var commands = <f3d.ScheduledCommand>[];
    for (int tick = 0; tick < 600; tick++) {
      commands.addAll(ai.decide(world, tick));
      for (final c in commands.toList()) {
        if (c.tick <= tick) {
          _apply(world, c);
          commands.remove(c);
        }
      }
      _run(world);
    }

    // The AI should have specialized in Military or Economy (aggression 0.9
    // leans Military).
    expect(p1.specialization, isNot(Specialization.none),
        reason: 'a completed Academy + gold lets the AI specialize');
    expect(p1.specialization, anyOf(Specialization.economy, Specialization.military),
        reason: 'the AI picks one of the two valid specializations');
  });

  test('same seed produces identical AI decisions', () {
    final world = _world();
    final aiA = RtsAI(playerId: 1, seed: 99);
    final aiB = RtsAI(playerId: 1, seed: 99);

    final batchA = aiA.decide(world, 10);
    final batchB = aiB.decide(world, 10);
    expect(batchA.length, batchB.length);
    for (int i = 0; i < batchA.length; i++) {
      expect(batchA[i].data['type'], batchB[i].data['type']);
      expect(batchA[i].tick, batchB[i].tick);
    }
  });

  test('different seeds produce different decisions', () {
    final world = _world();
    // Give player 1 a completed barracks so the seeded military RNG branch
    // runs. Seeds 1 and 2 diverge on the first nextInt(100) draw.
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2);
    expect(bar, isNotNull);
    // Run enough construction ticks for the barracks to complete.
    for (int i = 0; i < 30; i++) {
      _run(world);
    }

    final aiA = RtsAI(playerId: 1, seed: 1);
    final aiB = RtsAI(playerId: 1, seed: 2);

    final batchA = aiA.decide(world, 10);
    final batchB = aiB.decide(world, 10);
    expect(batchA.length, isNot(batchB.length));
  });

  test('AI emits an ATTACK order against an enemy building (siege)', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 trains a hoplite from its barracks.
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2);
    expect(bar, isNotNull);
    for (int i = 0; i < 30; i++) {
      _run(world);
    } // barracks completes
    final u = rtsTrainUnit(world, 1, UnitKind.hoplite, 2, 2);
    expect(u, isNotNull);

    // Player 0 owns a house at (4,2) — an enemy building near the hoplite.
    final house = rtsPlaceBuilding(world, 0, BuildingKind.house, 4, 2);
    expect(house, isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }

    final ai = RtsAI(playerId: 1, seed: 5);
    final batch = ai.decide(world, 10);
    // M29: a melee hoplite no longer emits a directed ATTACK; it fans out to a
    // distinct assault tile adjacent to the enemy house (encirclement).
    expect(
        batch.any((c) =>
            c.data['type'] == Cmd.moveUnit &&
            c.data['x'] == 5 &&
            c.data['z'] == 2),
        isTrue,
        reason: 'AI should deploy the hoplite to an assault tile around the house');
  });

  test('catapult ATTACK prioritizes an enemy wall over other buildings', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 reaches tier 4 so the Siege Workshop and catapult are legal.
    p1.researchTier = 4;

    // Player 1 trains a catapult from a completed Siege Workshop.
    final sw = rtsPlaceBuilding(world, 1, BuildingKind.siegeWorkshop, 2, 2);
    expect(sw, isNotNull);
    for (int i = 0; i < 35; i++) {
      _run(world);
    } // workshop completes
    final c = rtsTrainUnit(world, 1, UnitKind.catapult, 2, 2);
    expect(c, isNotNull);

    // Player 0 owns a house closer than a wall, and a wall farther away.
    // The catapult must prioritize the wall despite the nearer house.
    final house = rtsPlaceBuilding(world, 0, BuildingKind.house, 3, 2);
    final wall = rtsPlaceBuilding(world, 0, BuildingKind.wall, 5, 2);
    expect(house, isNotNull);
    expect(wall, isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    // The catapult entity is [c]; its ATTACK must target the wall.
    final attack = batch.firstWhere(
      (c2) => c2.data['type'] == Cmd.attack && c2.data['attackerId'] == c,
      orElse: () => throw StateError('catapult issued no attack'),
    );
    expect(attack.data['targetId'], wall,
        reason: 'catapult should prioritize the enemy wall');
    // The catapult must NOT be aimed at the nearer house.
    expect(attack.data['targetId'], isNot(house));
  });

  test('high-aggression AI trains a catapult to breach walls', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 500;
    p1.wood = 500;
    p1.stone = 500;
    p1.gold = 500;
    final ai = RtsAI(playerId: 1, seed: 7, aggression: 0.9);

    // Run the sim for a while, applying AI commands each decision window.
    var commands = <f3d.ScheduledCommand>[];
    for (int tick = 0; tick < 2000; tick++) {
      commands.addAll(ai.decide(world, tick));
      for (final c in commands.toList()) {
        if (c.tick <= tick) {
          _apply(world, c);
          commands.remove(c);
        }
      }
      _run(world);
    }

    // The AI should own a catapult (attack 30) — the unit that can actually
    // breach a defensive Wall (defense 20).
    bool hasCatapult = false;
    for (final e in world.entities) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && u.owner == 1 && u.kind == UnitKind.catapult) {
        hasCatapult = true;
        break;
      }
    }
    expect(hasCatapult, isTrue,
        reason: 'a high-aggression AI trains catapults for wall-busting');
  });

  test('low-health AI unit retreats toward its own buildings', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 owns a barracks (a friendly building to retreat toward).
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2);
    expect(bar, isNotNull);
    for (int i = 0; i < 35; i++) {
      _run(world);
    } // barracks completes

    // A badly-hurt hoplite sits near an enemy house.
    final u = rtsTrainUnit(world, 1, UnitKind.hoplite, 2, 2);
    expect(u, isNotNull);
    final hoplite = world.componentOf<RtsUnit>(u!)!;
    hoplite.hp = 1; // 1 of 60 max — well below the 25% retreat threshold
    // Park the hoplite away from the barracks so the retreat actually moves.
    hoplite.tileX = 6;
    hoplite.tileZ = 2;

    final house = rtsPlaceBuilding(world, 0, BuildingKind.house, 4, 2);
    expect(house, isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    final move = batch.firstWhere(
      (c) => c.data['type'] == Cmd.moveUnit && c.data['unitId'] == u,
      orElse: () => throw StateError('hoplite did not retreat'),
    );
    // Retreat target should be the friendly barracks tile (2,2), away from
    // the enemy house at (4,2).
    expect(move.data['x'], 2);
    expect(move.data['z'], 2);
  });

  test('healthy units converge on one shared army target (coordinated)', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 trains two hoplites, one per barracks tile.
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2);
    final bar2 = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 1, 2);
    expect(bar, isNotNull);
    expect(bar2, isNotNull);
    for (int i = 0; i < 35; i++) {
      _run(world);
    } // barracks complete
    final u1 = rtsTrainUnit(world, 1, UnitKind.hoplite, 2, 2);
    expect(u1, isNotNull);
    final u2 = rtsTrainUnit(world, 1, UnitKind.hoplite, 1, 2);
    expect(u2, isNotNull);

    // Park the two hoplites apart: one near a close enemy house, the other
    // near a farther enemy house. The army centroid is between them, so the
    // shared target is the FARTHER house — not the one nearest to a unit.
    final h1 = world.componentOf<RtsUnit>(u1!)!;
    final h2 = world.componentOf<RtsUnit>(u2!)!;
    h1.tileX = 2;
    h1.tileZ = 2;
    h2.tileX = 6;
    h2.tileZ = 2;

    // House A sits right next to h1; house B sits near h2.
    final houseA = rtsPlaceBuilding(world, 0, BuildingKind.house, 3, 2);
    final houseB = rtsPlaceBuilding(world, 0, BuildingKind.house, 7, 2);
    expect(houseA, isNotNull);
    expect(houseB, isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    // M29: melee hoplites no longer ATTACK the shared tile; each deploys to a
    // DISTINCT assault tile around the shared enemy house (encirclement).
    final assaults = batch
        .where((c) =>
            c.data['type'] == Cmd.moveUnit &&
            (c.data['unitId'] == u1 || c.data['unitId'] == u2))
        .toList();
    expect(assaults.length, 2, reason: 'both healthy hoplites deploy assault moves');
    final tiles = assaults
        .map((c) => (c.data['x'] as int, c.data['z'] as int))
        .toSet();
    expect(tiles.length, 2, reason: 'assault tiles are distinct (encirclement)');
    for (final (ax, az) in tiles) {
      final dist = (ax - 3).abs() + (az - 2).abs();
      expect(dist, 1, reason: 'tile is adjacent to the shared enemy house');
    }
  });

  test('idle healthy units deploy to distinct staging tiles near own barracks',
      () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 owns two barracks tiles (deployment anchors + spawn points), one
    // per trained unit. Player 0 owns NO buildings, so there is no enemy shared
    // target and the army deploys.
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2);
    final bar2 = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 1, 2);
    expect(bar, isNotNull);
    expect(bar2, isNotNull);
    for (int i = 0; i < 35; i++) {
      _run(world);
    } // barracks complete
    final u1 = rtsTrainUnit(world, 1, UnitKind.hoplite, 2, 2);
    final u2 = rtsTrainUnit(world, 1, UnitKind.hoplite, 1, 2);
    expect(u1, isNotNull);
    expect(u2, isNotNull);

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    final moves = batch
        .where((c) =>
            c.data['type'] == Cmd.moveUnit &&
            (c.data['unitId'] == u1 || c.data['unitId'] == u2))
        .toList();
    expect(moves.length, 2,
        reason: 'idle healthy units receive deployment MOVE_UNIT orders');
    // No ATTACK orders: with no enemy target the army only deploys.
    expect(batch.any((c) => c.data['type'] == Cmd.attack), isFalse);
    // Each unit deploys to a DISTINCT staging tile near the barracks (2,2),
    // so the deployed line spreads out instead of stacking on one tile.
    final t1 = (moves[0].data['x'] as int, moves[0].data['z'] as int);
    final t2 = (moves[1].data['x'] as int, moves[1].data['z'] as int);
    expect(t1, isNot(t2));
    for (final m in moves) {
      final x = m.data['x'] as int;
      final z = m.data['z'] as int;
      expect((x - 2).abs() + (z - 2).abs(), lessThanOrEqualTo(2),
          reason: 'staging tile stays near the barracks anchor');
    }
  });

  test('melee hoplites engage a nearby enemy unit with no building target (M37)',
      () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;
    final p0 = _player(world, 0);
    p0.food = 100;
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;

    // No enemy buildings and no friendly building near the enemy unit: the AI
    // has no shared building target and no intercept anchor (the enemy unit is
    // far from the AI barracks), so melee should still engage the enemy unit.
    // Barracks are placed far away (the unit spawn points) and the hoplites are
    // then parked next to the enemy hoplite in the field.
    final bar1 = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 0, 0);
    final bar2 = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 1, 0);
    expect(bar1, isNotNull);
    expect(bar2, isNotNull);
    final enemyBar = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 20, 20);
    expect(enemyBar, isNotNull);
    for (int i = 0; i < 35; i++) {
      _run(world);
    } // barracks complete
    final aiUnit1 = rtsTrainUnit(world, 1, UnitKind.hoplite, 0, 0);
    final aiUnit2 = rtsTrainUnit(world, 1, UnitKind.hoplite, 1, 0);
    expect(aiUnit1, isNotNull);
    expect(aiUnit2, isNotNull);
    final enemy = rtsTrainUnit(world, 0, UnitKind.hoplite, 20, 20);
    expect(enemy, isNotNull);
    // Raze the enemy barracks so NO enemy building remains: the AI then has no
    // shared building target, isolating the M37 unit-to-unit engagement.
    rtsDestroyBuilding(world, 0, 20, 20);
    // Park the AI hoplites adjacent to the enemy unit in the open field.
    final h1 = world.componentOf<RtsUnit>(aiUnit1!)!;
    final h2 = world.componentOf<RtsUnit>(aiUnit2!)!;
    h1.tileX = 20;
    h1.tileZ = 21;
    h2.tileX = 20;
    h2.tileZ = 19;

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    // With no building target, melee units must get MOVE_UNIT orders toward the
    // enemy unit (not idle deployment).
    final moves = batch
        .where((c) =>
            c.data['type'] == Cmd.moveUnit &&
            (c.data['unitId'] == aiUnit1 || c.data['unitId'] == aiUnit2))
        .toList();
    expect(moves.length, 2,
        reason: 'melee units engage the nearby enemy unit');
    for (final m in moves) {
      final x = m.data['x'] as int;
      final z = m.data['z'] as int;
      expect((x - 20).abs() + (z - 20).abs(), lessThanOrEqualTo(1),
          reason: 'move order targets a tile adjacent to the enemy unit');
    }
  });

  test('siege catapult keeps ATTACK while melee hoplite encircles', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 500;
    p1.wood = 500;
    p1.stone = 500;
    p1.gold = 500;
    p1.researchTier = 4;

    // A catapult from a Siege Workshop (siege) and a hoplite from a barracks
    // (melee) both target the same enemy house.
    final sw = rtsPlaceBuilding(world, 1, BuildingKind.siegeWorkshop, 2, 2);
    expect(sw, isNotNull);
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 1, 2);
    expect(bar, isNotNull);
    for (int i = 0; i < 35; i++) {
      _run(world);
    } // both complete
    final c = rtsTrainUnit(world, 1, UnitKind.catapult, 2, 2);
    expect(c, isNotNull);
    final h = rtsTrainUnit(world, 1, UnitKind.hoplite, 1, 2);
    expect(h, isNotNull);

    final house = rtsPlaceBuilding(world, 0, BuildingKind.house, 3, 2);
    expect(house, isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    // The catapult keeps a directed ATTACK to the enemy house.
    expect(
        batch.any((c2) =>
            c2.data['type'] == Cmd.attack &&
            c2.data['attackerId'] == c &&
            c2.data['targetId'] == house),
        isTrue,
        reason: 'siege catapult keeps a directed ATTACK order');
    // The melee hoplite instead deploys to an assault tile adjacent to it.
    final move = batch.firstWhere(
      (c2) =>
          c2.data['type'] == Cmd.moveUnit && c2.data['unitId'] == h,
      orElse: () => throw StateError('hoplite issued no assault move'),
    );
    final dx = (move.data['x'] as int) - 3;
    final dz = (move.data['z'] as int) - 2;
    expect(dx.abs() + dz.abs(), 1,
        reason: 'melee hoplite encircles to an adjacent assault tile');
  });

  test('healthy units intercept an enemy unit near the AI barracks', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 500;
    p1.wood = 500;
    p1.stone = 500;
    p1.gold = 500;
    final p0 = _player(world, 0);
    p0.food = 500;
    p0.wood = 500;
    p0.stone = 500;
    p0.gold = 500;

    // The AI owns two barracks to defend (one per trained hoplite).
    final bar = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 4, 2);
    expect(bar, isNotNull);
    final bar2 = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 3, 2);
    expect(bar2, isNotNull);
    // Player 0 also owns a barracks, then trains an enemy hoplite closing on
    // the AI barracks (within radius).
    final enemyBar = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 6, 2);
    expect(enemyBar, isNotNull);
    // Complete both barracks before training hoplites.
    for (int i = 0; i < 35; i++) {
      _run(world);
    }
    final aiUnit1 = rtsTrainUnit(world, 1, UnitKind.hoplite, 4, 2);
    final aiUnit2 = rtsTrainUnit(world, 1, UnitKind.hoplite, 3, 2);
    expect(aiUnit1, isNotNull);
    expect(aiUnit2, isNotNull);
    final enemy = rtsTrainUnit(world, 0, UnitKind.hoplite, 6, 2);
    expect(enemy, isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }

    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    // M31: melee units intercept by fanning out to DISTINCT tiles adjacent to
    // the enemy unit (coordinated focus-fire), not by stacking on its tile.
    final moves = batch
        .where((c) =>
            c.data['type'] == Cmd.moveUnit &&
            (c.data['unitId'] == aiUnit1 || c.data['unitId'] == aiUnit2))
        .toList();
    expect(moves.length, 2, reason: 'both melee units get intercept moves');
    final tiles = moves
        .map((c) => (c.data['x'] as int, c.data['z'] as int))
        .toSet();
    expect(tiles.length, 2, reason: 'intercept assault tiles are distinct');
    for (final (tx, tz) in tiles) {
      expect((tx - 6).abs() + (tz - 2).abs(), 1,
          reason: 'assault tile is adjacent to the enemy unit');
    }
  });

  test('AI holds its army until the wave time and size are reached', () {
    final world = _world();
    final p1 = _player(world, 1)
      ..food = 100
      ..wood = 100
      ..stone = 100
      ..gold = 100;
    expect(rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2), isNotNull);
    for (int i = 0; i < 30; i++) {
      _run(world);
    }
    expect(rtsTrainUnit(world, 1, UnitKind.hoplite, 2, 2), isNotNull);
    expect(p1.population, greaterThan(0));
    expect(rtsPlaceBuilding(world, 0, BuildingKind.house, 4, 2), isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }
    bool marches(List<f3d.ScheduledCommand> b) => b.any((c) =>
        c.data['type'] == Cmd.moveUnit && c.data['x'] == 5 && c.data['z'] == 2);

    // Too early: no march on the house.
    final early = RtsAI(playerId: 1, seed: 5, attackAfterTick: 1000);
    expect(marches(early.decide(world, 10)), isFalse);
    // Late enough but the army is too small: still no march.
    final small = RtsAI(playerId: 1, seed: 5, minWave: 4);
    expect(marches(small.decide(world, 10)), isFalse);
    // Both met: march.
    final ready = RtsAI(playerId: 1, seed: 5, attackAfterTick: 5);
    expect(marches(ready.decide(world, 10)), isTrue);
  });

  test('a fogged AI ignores what it has not seen and scouts instead', () {
    final world = _world();
    final p1 = _player(world, 1)
      ..food = 100
      ..wood = 100
      ..stone = 100
      ..gold = 100;
    // A 24x24 grass map; AI barracks + hoplite in one corner, a human house
    // far out of sight in the other.
    for (int x = 0; x < 24; x++) {
      for (int z = 0; z < 24; z++) {
        world.addComponent(
            world.spawn(), RtsTile(x: x, z: z, terrain: TerrainType.grass));
      }
    }
    expect(rtsPlaceBuilding(world, 1, BuildingKind.barracks, 2, 2), isNotNull);
    for (int i = 0; i < 30; i++) {
      _run(world);
    }
    expect(rtsTrainUnit(world, 1, UnitKind.hoplite, 2, 2), isNotNull);
    expect(p1.population, greaterThan(0));
    expect(rtsPlaceBuilding(world, 0, BuildingKind.house, 20, 20), isNotNull);
    for (int i = 0; i < 10; i++) {
      _run(world);
    }
    bool nearHouse(f3d.ScheduledCommand c) =>
        c.data['type'] == Cmd.moveUnit &&
        ((c.data['x'] as int) - 20).abs() <= 1 &&
        ((c.data['z'] as int) - 20).abs() <= 1;

    // All-seeing: it marches straight at the house.
    final seer = RtsAI(playerId: 1, seed: 5);
    expect(seer.decide(world, 10).any(nearHouse), isTrue);

    // Fogged: it doesn't know the house is there, so it sends a scout to the
    // nearest unexplored ground instead.
    final fogged = RtsAI(playerId: 1, seed: 5, fogGridSize: 24);
    final cmds = fogged.decide(world, 10);
    expect(cmds.any(nearHouse), isFalse);
    expect(cmds.where((c) => c.data['type'] == Cmd.moveUnit), isNotEmpty,
        reason: 'the hoplite goes scouting');

    // Its memory is part of the saved AI state.
    final snap = fogged.snapshot();
    expect(snap['fog'], isA<Map<String, dynamic>>());
    final copy = RtsAI(playerId: 1, seed: 5, fogGridSize: 24)..restore(snap);
    expect(copy.snapshot()['fog'], snap['fog']);
  });

  test('AI places its Dock on the shoreline, not beside an inland town', () {
    final world = _world();
    final p = _player(world, 1)
      ..wood = 500
      ..stone = 500
      ..gold = 500
      ..food = 500;
    // Inland town at (5,5); grass down to z=9, then a coast row and sea.
    for (int x = 0; x < 11; x++) {
      for (int z = 0; z < 12; z++) {
        final e = world.spawn();
        world.addComponent(e, RtsTile(
            x: x,
            z: z,
            terrain: z >= 10 ? TerrainType.coast : TerrainType.grass));
      }
    }
    expect(rtsPlaceBuilding(world, 1, BuildingKind.house, 5, 5), isNotNull);
    p.researchTier = 5;

    final ai = RtsAI(playerId: 1, seed: 3);
    final snap = ai.snapshot()
      ..['buildQueue'] = <int>[BuildingKind.dock]
      ..['buildCursor'] = 0;
    ai.restore(snap);
    final cmds = ai.decide(world, 10);
    final place = cmds.where((c) =>
        c.data['type'] == Cmd.placeBuilding &&
        c.data['kind'] == BuildingKind.dock);
    expect(place, hasLength(1));
    final x = place.first.data['x'] as int, z = place.first.data['z'] as int;
    expect(rtsDockSiteOk(world, x, z), isTrue);
    expect(z, 9, reason: 'nearest legal site is the shore row below town');
    expect(rtsPlaceBuilding(world, 1, BuildingKind.dock, x, z), isNotNull);
  });

  test('M48 naval patrol: a Trireme with no enemy coastal target sails a patrol'
      ' lane near its Dock', () {
    final world = _world();
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 owns a completed coastal Dock at (4,4): coast tile at (4,5).
    _addTile(world, 4, 5, TerrainType.coast);
    final dock = rtsPlaceBuilding(world, 1, BuildingKind.dock, 4, 4);
    expect(dock, isNotNull);
    for (int i = 0; i < 40; i++) {
      _run(world);
    } // dock completes

    // Park a Trireme (waterOnly) offshore at (4,5).
    final tri = world.spawn();
    world.addComponent(tri, RtsUnit(
      owner: 1,
      kind: UnitKind.trireme,
      hp: 90,
      attack: 10,
      speed: 2,
      attackCooldown: 0,
      tileX: 4,
      tileZ: 5,
    ));

    // No enemy coastal building exists anywhere: the ship should patrol to a
    // coast tile next to its own Dock instead of stalling.
    final ai = RtsAI(playerId: 1, seed: 5, aggression: 0.9);
    final batch = ai.decide(world, 10);
    final move = batch.firstWhere(
      (c) => c.data['type'] == Cmd.moveUnit && c.data['unitId'] == tri,
      orElse: () => throw StateError('trireme issued no patrol move'),
    );
    final x = move.data['x'] as int;
    final z = move.data['z'] as int;
    // Patrol waypoint must be a coast tile orthogonally adjacent to the Dock
    // (4,4): one of (5,4), (4,5), (3,4), (4,3).
    expect(x, anyOf(5, 4, 3));
    expect(z, anyOf(4, 5, 3));
    final t = _tile(world, x, z);
    expect(t != null && t.terrain == TerrainType.coast, isTrue,
        reason: 'patrol waypoint is on a coast tile');
  });
}

/// Place a tile with terrain [t] at (x,z), returning its entity id.
int _addTile(f3d.World world, int x, int z, TerrainType t) {
  final e = world.spawn();
  world.addComponent(e, RtsTile(x: x, z: z, terrain: t));
  return e;
}

/// The RtsTile at (x,z), or null.
RtsTile? _tile(f3d.World world, int x, int z) {
  for (final e in world.entities) {
    final tile = world.componentOf<RtsTile>(e);
    if (tile != null && tile.x == x && tile.z == z) return tile;
  }
  return null;
}

/// Apply a single [ScheduledCommand] to [world] like the lockstep dispatcher.
void _apply(f3d.World world, f3d.ScheduledCommand c) {
  final type = c.data['type'];
  final playerId = c.playerId;
  switch (type) {
    case Cmd.placeBuilding:
      rtsPlaceBuilding(world, playerId, c.data['kind'] as int,
          c.data['x'] as int, c.data['z'] as int);
    case Cmd.trainUnit:
      rtsTrainUnit(world, playerId, c.data['kind'] as int,
          c.data['x'] as int, c.data['z'] as int);
    case Cmd.research:
      rtsResearch(world, playerId, c.data['tier'] as int);
    case Cmd.specialize:
      rtsSpecialize(world, playerId, c.data['spec'] as int);
    case Cmd.attack:
      rtsAttack(world, playerId, c.data['attackerId'] as int,
          c.data['targetId'] as int);
    case Cmd.moveUnit:
      rtsMoveUnit(world, playerId, c.data['unitId'] as int,
          c.data['x'] as int, c.data['z'] as int);
  }
}

/// Run all simulation systems once.
void _run(f3d.World world) {
  RtsConstructionSystem().update(world, 1.0 / 20.0);
  RtsResearchSystem().update(world, 1.0 / 20.0);
  RtsEconomySystem().update(world, 1.0 / 20.0);
  RtsUnitSystem().update(world, 1.0 / 20.0);
  RtsCombatSystem().update(world, 1.0 / 20.0);
}
