/// Upkeep tests: completed defensive buildings drain gold per interval
/// (gate upkeep), and repair only happens while the owner can afford it.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:flutter_test/flutter_test.dart';

/// Wall upkeep is 2 gold per interval (see BuildingDef.upkeep).
const int kWallUpkeep = 2;

void _runUpkeep(f3d.World world, int ticks) {
  for (int i = 0; i < ticks; i++) {
    RtsUpkeepSystem().update(world, 1.0 / 20.0);
  }
}

void _runRepair(f3d.World world, int ticks) {
  for (int i = 0; i < ticks; i++) {
    RtsRepairSystem().update(world, 1.0 / 20.0);
  }
}

void _addPlayer(f3d.World world) {
  rtsAddPlayer(world, 0, 0xFFD9A066);
}

RtsPlayer _player(f3d.World world, int id) {
  for (final e in world.entities) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  fail('player $id not found');
}

void main() {
  test('upkeep: a completed wall drains gold from its owner per interval', () {
    final world = f3d.World();
    _addPlayer(world);
    final p = _player(world, 0);
    p.gold = 100;

    final wallEnt = rtsPlaceBuilding(world, 0, BuildingKind.wall, 3, 3)!;
    final b = world.componentOf<RtsBuilding>(wallEnt)!;
    b.buildTicksLeft = 0; // complete it

    final goldBefore = p.gold;
    _runUpkeep(world, RtsUpkeepSystem.kUpkeepInterval);
    expect(p.gold, goldBefore - kWallUpkeep,
        reason: 'one upkeep payment per interval drains upkeep gold');
  });

  test('upkeep: no gold is drained for a building with no upkeep', () {
    final world = f3d.World();
    _addPlayer(world);
    final p = _player(world, 0);
    p.gold = 50;

    // A farm has no upkeep defined.
    final farmEnt = rtsPlaceBuilding(world, 0, BuildingKind.farm, 2, 2)!;
    final b = world.componentOf<RtsBuilding>(farmEnt)!;
    b.buildTicksLeft = 0;

    _runUpkeep(world, RtsUpkeepSystem.kUpkeepInterval * 2);
    expect(p.gold, 50,
        reason: 'a building with no upkeep costs no gold');
  });

  test('upkeep: gold floors at 0 when it cannot cover upkeep', () {
    final world = f3d.World();
    _addPlayer(world);
    final p = _player(world, 0);
    p.gold = 1; // less than wall upkeep (2)

    final wallEnt = rtsPlaceBuilding(world, 0, BuildingKind.wall, 3, 3)!;
    final b = world.componentOf<RtsBuilding>(wallEnt)!;
    b.buildTicksLeft = 0;

    _runUpkeep(world, RtsUpkeepSystem.kUpkeepInterval);
    expect(p.gold, 0,
        reason: 'gold never goes negative; it floors at 0');
  });

  test('repair: a wall does not repair when its owner cannot afford upkeep', () {
    final world = f3d.World();
    _addPlayer(world);
    final p = _player(world, 0);
    p.gold = 1; // cannot afford wall upkeep (2)

    final wallEnt = rtsPlaceBuilding(world, 0, BuildingKind.wall, 3, 3)!;
    final b = world.componentOf<RtsBuilding>(wallEnt)!;
    b.buildTicksLeft = 0;
    b.hp = b.maxHp - 20; // damaged

    _runRepair(world, 10);
    expect(b.hp, b.maxHp - 20,
        reason: 'repair is gated on upkeep affordability');
  });

  test('repair: a wall repairs when its owner can afford upkeep', () {
    final world = f3d.World();
    _addPlayer(world);
    final p = _player(world, 0);
    p.gold = 100;

    final wallEnt = rtsPlaceBuilding(world, 0, BuildingKind.wall, 3, 3)!;
    final b = world.componentOf<RtsBuilding>(wallEnt)!;
    b.buildTicksLeft = 0;
    final maxHp = b.maxHp;
    b.hp = maxHp - 20; // damaged

    _runRepair(world, 10);
    expect(b.hp, greaterThan(maxHp - 20),
        reason: 'repair proceeds while the owner can afford upkeep');
  });
}
