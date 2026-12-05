/// Garrison feature tests: tower garrison, arrow fire, ungarrison, and codec.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';
import 'package:rts_game/src/net.dart';
import 'package:flutter_test/flutter_test.dart';

RtsPlayer _player(f3d.World world, int id) {
  for (final e in world.entities) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  fail('no player $id');
}

void _runGarrison(f3d.World world) {
  RtsGarrisonSystem().update(world, 1.0 / 20.0);
}

/// A friendly hoplite entity owned by [owner] at (x,z).
int _hoplite(f3d.World world, int owner, int x, int z) {
  final e = world.spawn();
  world.addComponent(e, RtsUnit(
    owner: owner,
    kind: UnitKind.hoplite,
    hp: 60,
    attack: 12,
    speed: 2,
    attackCooldown: 0,
    tileX: x,
    tileZ: z,
  ));
  return e;
}

/// A friendly archer entity owned by [owner] at (x,z).
int _archer(f3d.World world, int owner, int x, int z) {
  final e = world.spawn();
  world.addComponent(e, RtsUnit(
    owner: owner,
    kind: UnitKind.archer,
    hp: 80,
    attack: 9,
    speed: 3,
    attackCooldown: 0,
    tileX: x,
    tileZ: z,
  ));
  return e;
}

/// Place a completed tower for [playerId] at (x,z) and return its entity id.
/// rtsPlaceBuilding leaves the tower under construction (buildTicks 30), so
/// we finish it so it can garrison immediately.
int _completedTower(f3d.World world, int playerId, int x, int z) {
  final tower = rtsPlaceBuilding(world, playerId, BuildingKind.tower, x, z)!;
  final b = world.componentOf<RtsBuilding>(tower)!;
  b.buildTicksLeft = 0;
  return tower;
}

void main() {
  test('garrison: a unit enters a completed garrison-capable tower', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = _completedTower(world, 0, 2, 2);

    final u = _hoplite(world, 0, 4, 4);
    final b = world.componentOf<RtsBuilding>(tower);
    expect(b!.isComplete, isTrue);
    expect(b.garrison, isEmpty);
    expect(rtsGarrisonUnit(world, 0, u, 2, 2), tower);
    expect(b.garrison.contains(u), isTrue);

    // A second unit cannot enter when the tower is full (garrison cap 3).
    final u2 = _hoplite(world, 0, 5, 4);
    final u3 = _hoplite(world, 0, 6, 4);
    expect(rtsGarrisonUnit(world, 0, u2, 2, 2), tower);
    expect(rtsGarrisonUnit(world, 0, u3, 2, 2), tower);
    expect(b.garrison.length, 3);
    expect(rtsGarrisonUnit(world, 0, u2, 2, 2), isNull,
        reason: 'a full tower rejects more garrisoned units');
  });

  test('garrison: refuses another player\'s unit and an incomplete building', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = rtsPlaceBuilding(world, 0, BuildingKind.tower, 2, 2)!;
    expect(tower, isNotNull);
    final b = world.componentOf<RtsBuilding>(tower)!;
    expect(b.isComplete, isFalse, reason: 'fresh tower is under construction');

    final enemy = _hoplite(world, 1, 4, 4);
    expect(rtsGarrisonUnit(world, 0, enemy, 2, 2), isNull,
        reason: 'an incomplete tower cannot garrison');
    expect(b.garrison, isEmpty);

    // A completed tower owned by player 0 cannot garrison player 1's unit.
    b.buildTicksLeft = 0;
    expect(rtsGarrisonUnit(world, 0, enemy, 2, 2), isNull,
        reason: 'cannot garrison a unit you do not own');
  });

  test('ungarrison releases the unit back onto the field', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = _completedTower(world, 0, 2, 2);

    final u = _hoplite(world, 0, 4, 4);
    expect(rtsGarrisonUnit(world, 0, u, 2, 2), tower);
    final b = world.componentOf<RtsBuilding>(tower)!;
    expect(b.garrison.contains(u), isTrue);

    expect(rtsUngarrisonUnit(world, 0, u, 2, 2), u);
    expect(b.garrison.contains(u), isFalse);
    final gu = world.componentOf<RtsUnit>(u)!;
    expect(gu.tileX, 2);
    expect(gu.tileZ, 2);
    expect(rtsUngarrisonUnit(world, 0, u, 2, 2), isNull,
        reason: 'a unit not garrisoned cannot be released');
  });

  test('garrison arrow fire: a tower damages a nearby enemy unit', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = _completedTower(world, 0, 2, 2);

    final archer = _hoplite(world, 0, 2, 2);
    expect(rtsGarrisonUnit(world, 0, archer, 2, 2), tower);

    // An enemy field unit within arrow range.
    final enemy = _hoplite(world, 1, 3, 2);
    final startHp = world.componentOf<RtsUnit>(enemy)!.hp;

    _runGarrison(world);
    final eu = world.componentOf<RtsUnit>(enemy)!;
    expect(eu.hp, lessThan(startHp),
        reason: 'the tower arrow damaged the nearby enemy');
    // Each garrisoned unit (attack 12) adds tower base damage (6).
    expect(eu.hp, startHp - (12 + RtsGarrisonSystem.kTowerArrowDamage));
  });

  test('garrison arrow fire: an archer gets a bonus over a generic unit', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = _completedTower(world, 0, 2, 2);

    final archer = _archer(world, 0, 2, 2);
    expect(rtsGarrisonUnit(world, 0, archer, 2, 2), tower);

    // An enemy field unit within arrow range.
    final enemy = _hoplite(world, 1, 3, 2);
    final startHp = world.componentOf<RtsUnit>(enemy)!.hp;

    _runGarrison(world);
    final eu = world.componentOf<RtsUnit>(enemy)!;
    // Archer (attack 9) + tower base (6) + archer garrison bonus (4).
    expect(eu.hp, startHp -
            (9 + RtsGarrisonSystem.kTowerArrowDamage +
                RtsGarrisonSystem.kArcherGarrisonBonus),
        reason: 'a garrisoned archer deals its attack + tower damage + bonus');
  });

  test('garrison arrow fire: out-of-range enemies are untouched', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = _completedTower(world, 0, 2, 2);

    final archer = _hoplite(world, 0, 2, 2);
    expect(rtsGarrisonUnit(world, 0, archer, 2, 2), tower);

    // An enemy far away (beyond kRange=3).
    final far = _hoplite(world, 1, 8, 8);

    _runGarrison(world);
    expect(world.componentOf<RtsUnit>(far)!.hp, 60,
        reason: 'an enemy beyond range takes no arrow damage');
  });

  test('garrison: garrisoned units persist through the save/load codec', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final world = sim.world;
    rtsAddPlayer(world, 0, 0xFFD9A066);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final tower = _completedTower(world, 0, 2, 2);

    final archer = _hoplite(world, 0, 2, 2);
    expect(rtsGarrisonUnit(world, 0, archer, 2, 2), tower);

    final root = encodeRtsState(sim);
    final restored = RtsSimulation(ticksPerSecond: 20);
    decodeRtsState(restored, root);
    final b = restored.world.componentOf<RtsBuilding>(tower)!;
    expect(b.garrison.contains(archer), isTrue,
        reason: 'garrison round-trips through save/load');
  });
}
