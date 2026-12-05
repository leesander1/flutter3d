/// M33 Gate feature tests: passability (walls block, gates open), gate
/// garrison/arrow defense, and catalog stats.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:flutter_test/flutter_test.dart';

RtsPlayer _player(f3d.World world, int id) {
  for (final e in world.entities) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  fail('no player $id');
}

/// Place a building of [kind] owned by [playerId] at (x,z) via the sim action.
int _place(f3d.World world, int playerId, int kind, int x, int z) {
  final bEnt = rtsPlaceBuilding(world, playerId, kind, x, z)!;
  return bEnt;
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

/// Run the construction system once (so placed buildings progress toward
/// completion) plus the unit and garrison systems.
void _step(f3d.World world) {
  RtsConstructionSystem().update(world, 1.0 / 20.0);
  RtsUnitSystem().update(world, 1.0 / 20.0);
  RtsGarrisonSystem().update(world, 1.0 / 20.0);
}

/// Advance the world enough ticks for a freshly-placed building to complete.
void _completeBuilding(f3d.World world) {
  // Gate buildTicks is 25; run construction generously to finish any building.
  for (var i = 0; i < 40; i++) {
    RtsConstructionSystem().update(world, 1.0 / 20.0);
  }
}

void main() {
  test('catalog: gate is a passable, garrisonable weak-point building', () {
    final def = GameContent.building(BuildingKind.gate)!;
    expect(def.name, 'Gate');
    expect(def.defense, 10);
    expect(def.hp, 500);
    expect(def.passable, isTrue, reason: 'a gate opens the wall perimeter');
    expect(def.garrison, greaterThan(0), reason: 'a gate can hold archers');
  });

  test('catalog: wall is non-passable so walls block movement', () {
    final def = GameContent.building(BuildingKind.wall)!;
    expect(def.passable, isFalse, reason: 'walls are a movement barrier');
  });

  test('movement: a unit stops before a non-passable wall', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final wall = _place(world, 0, BuildingKind.wall, 3, 3);
    expect(wall, isNotNull);

    // A hoplite at (2,3) orders a move onto the wall tile (3,3): the wall is
    // non-passable, so it must stop at (2,3) instead of stepping onto (3,3).
    final u = _hoplite(world, 0, 2, 3);
    world.componentOf<RtsUnit>(u)!.destX = 3;
    world.componentOf<RtsUnit>(u)!.destZ = 3;
    _step(world);

    final comp = world.componentOf<RtsUnit>(u)!;
    expect(comp.tileX, 2, reason: 'unit cannot walk onto a wall tile');
    expect(comp.tileZ, 3);
    expect(comp.destX, isNull, reason: 'destination cleared at the wall');
  });

  test('movement: a unit walks through a gate onto its tile', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final gate = _place(world, 0, BuildingKind.gate, 3, 3);
    expect(gate, isNotNull);

    final u = _hoplite(world, 0, 2, 3);
    world.componentOf<RtsUnit>(u)!.destX = 3;
    world.componentOf<RtsUnit>(u)!.destZ = 3;
    _step(world);

    final comp = world.componentOf<RtsUnit>(u)!;
    expect(comp.tileX, 3, reason: 'unit passes through the passable gate');
    expect(comp.tileZ, 3);
  });

  test('gate garrison: a gate holds an archer and fires arrows', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    _player(world, 0).wood = 100;
    _player(world, 0).stone = 100;
    final gate = _place(world, 0, BuildingKind.gate, 3, 3);
    expect(gate, isNotNull);
    // A freshly-placed gate is still under construction; garrisoning needs it
    // complete, so tick the construction system to finish it.
    _completeBuilding(world);

    // Garrison a friendly archer into the gate (gate garrison cap is 2).
    final archer = _hoplite(world, 0, 3, 3);
    expect(rtsGarrisonUnit(world, 0, archer, 3, 3), gate);

    // An enemy field unit near the gate takes arrow damage.
    final enemy = _hoplite(world, 1, 4, 3);
    final startHp = world.componentOf<RtsUnit>(enemy)!.hp;
    _step(world);
    final eu = world.componentOf<RtsUnit>(enemy)!;
    expect(eu.hp, lessThan(startHp), reason: 'gate arrow damaged the enemy');
  });
}
