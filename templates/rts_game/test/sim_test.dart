/// M2 unit tests for the RTS Game simulation core.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:flutter_test/flutter_test.dart';

/// Run all simulation systems once.
void _run(f3d.World world) {
  RtsConstructionSystem().update(world, 1.0 / 20.0);
  RtsEconomySystem().update(world, 1.0 / 20.0);
  RtsPopulationSystem().update(world, 1.0 / 20.0);
  RtsResearchSystem().update(world, 1.0 / 20.0);
  RtsUnitSystem().update(world, 1.0 / 20.0);
  RtsCombatSystem().update(world, 1.0 / 20.0);
}

/// Advance the world [ticks] simulation steps.
void _tick(f3d.World world, int ticks) {
  for (int i = 0; i < ticks; i++) {
    _run(world);
  }
}

RtsPlayer _player(f3d.World world, int id) {
  for (final e in world.entities) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  fail('player $id not found');
}

/// Find the building occupying tile (x,z).
int? _buildingAt(f3d.World world, int x, int z) {
  for (final e in world.entities) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b != null && b.x == x && b.z == z) return e;
  }
  return null;
}

void main() {
  test('place building deducts cost and occupies the tile', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final woodBefore = p.wood;

    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.house, 2, 2);
    expect(bEnt, isNotNull);

    final def = GameContent.building(BuildingKind.house);
    expect(p.wood, woodBefore - def!.cost[RtsResource.wood]!);
    expect(_buildingAt(world, 2, 2), bEnt);
    final b = world.componentOf<RtsBuilding>(bEnt!);
    expect(b!.x, 2);
  });

  test('destroy removes an owned building and frees its tile', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 100;
    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.house, 2, 2);
    expect(bEnt, isNotNull);

    final destroyed = rtsDestroyBuilding(world, 0, 2, 2);
    expect(destroyed, bEnt);
    expect(_buildingAt(world, 2, 2), isNull);
    // The tile occupant is cleared so it can host another building.
    expect(rtsPlaceBuilding(world, 0, BuildingKind.house, 2, 2), isNotNull);
  });

  test("destroy refuses another player's building and absent tiles", () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p1 = _player(world, 1);
    p1.wood = 100;
    final bEnt = rtsPlaceBuilding(world, 1, BuildingKind.house, 3, 3);
    expect(bEnt, isNotNull);

    // Player 0 cannot demolish player 1's building.
    expect(rtsDestroyBuilding(world, 0, 3, 3), isNull);
    expect(_buildingAt(world, 3, 3), bEnt);
    // No building at an empty tile -> null.
    expect(rtsDestroyBuilding(world, 1, 8, 8), isNull);
  });

  test('cannot build without resources', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 0;

    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.house, 2, 2);
    expect(bEnt, isNull);
  });

  test('construction completes after buildTicks', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.house, 2, 2);
    expect(bEnt, isNotNull);

    final def = GameContent.building(BuildingKind.house);
    _tick(world, def!.buildTicks);
    final b = world.componentOf<RtsBuilding>(bEnt!);
    expect(b!.isComplete, isTrue);
  });

  test('train unit requires barracks and headroom', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;

    // No barracks yet -> cannot train hoplite.
    expect(rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 2), isNull);

    final bar = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 2);
    expect(bar, isNotNull);
    _tick(world, 30);
    final u = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 2);
    expect(u, isNotNull);
    final comp = world.componentOf<RtsUnit>(u!);
    expect(comp!.owner, 0);
    expect(_player(world, 0).population, 1);
  });

  test('research completes and raises the player research tier', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);

    expect(rtsResearch(world, 0, 1), isNotNull);
    _tick(world, 40);
    expect(p.researchTier, 1);
  });

  test('research tier 5 (Marble Wonders) is a valid late-game tier', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.marble = 60;
    p.gold = 100;
    p.wood = 40;
    p.researchTier = 4;

    final def = GameContent.researchDef(5)!;
    expect(def.name, 'Marble Wonders');
    expect(rtsResearch(world, 0, 5), isNotNull,
        reason: 'tier 5 is researchable at tier 4');
    _tick(world, def.ticks);
    expect(p.researchTier, 5);
  });

  test('research gate: stable requires tier 1 before it can be placed', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 200;
    p.gold = 200;
    p.stone = 200;

    final stableDef = GameContent.building(BuildingKind.stable)!;
    expect(stableDef.requiresResearch, 1,
        reason: 'stable is the tier-1 gated building');

    // At tier 0 the stable cannot be placed even with full resources.
    expect(rtsPlaceBuilding(world, 0, BuildingKind.stable, 2, 2), isNull,
        reason: 'stable locked before tier 1 research');
    // An un-gated building still places fine at tier 0.
    expect(rtsPlaceBuilding(world, 0, BuildingKind.house, 3, 2), isNotNull);

    // After researching tier 1 the stable unlocks.
    expect(rtsResearch(world, 0, 1), isNotNull);
    _tick(world, 40);
    expect(p.researchTier, 1);
    expect(rtsPlaceBuilding(world, 0, BuildingKind.stable, 2, 2), isNotNull);
  });

  test('research gate: cavalry requires tier 2 and trains from a stable', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 200;
    p.gold = 200;
    p.stone = 200;
    p.food = 200;

    final cavalryDef = GameContent.unit(UnitKind.cavalry)!;
    expect(cavalryDef.requiresResearch, 2,
        reason: 'cavalry is the tier-2 gated unit');
    expect(cavalryDef.trainedAt, BuildingKind.stable,
        reason: 'cavalry trains from the stable');

    // At tier 0 cavalry cannot be trained even from a completed stable.
    expect(rtsResearch(world, 0, 1), isNotNull);
    _tick(world, 40); // tier 1 done -> stable unlocks
    final stableEnt = rtsPlaceBuilding(world, 0, BuildingKind.stable, 2, 2);
    expect(stableEnt, isNotNull);
    _tick(world, 25); // stable completes
    expect(rtsTrainUnit(world, 0, UnitKind.cavalry, 2, 2), isNull,
        reason: 'cavalry still locked at tier 1');

    // Research tier 2, then cavalry trains from the stable.
    expect(rtsResearch(world, 0, 2), isNotNull);
    _tick(world, 50);
    expect(p.researchTier, 2);
    final u = rtsTrainUnit(world, 0, UnitKind.cavalry, 2, 2);
    expect(u, isNotNull);
    final comp = world.componentOf<RtsUnit>(u!);
    expect(comp!.kind, UnitKind.cavalry);
    expect(comp.owner, 0);
    expect(_player(world, 0).population, 1);
  });

  test('research gate: a barracks trains hoplites, not cavalry', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 200;
    p.gold = 200;
    p.stone = 200;
    p.food = 200;

    // Hopolites train from a barracks (no research required).
    final bar = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 2);
    expect(bar, isNotNull);
    _tick(world, 25);
    final h = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 2);
    expect(h, isNotNull, reason: 'hoplite trains from barracks at tier 0');
    // Cavalry cannot train from a barracks (its trainedAt is the stable).
    expect(rtsTrainUnit(world, 0, UnitKind.cavalry, 2, 2), isNull,
        reason: 'cavalry needs a stable, not a barracks');
  });

  test('combat: units damage adjacent enemies and grant kills', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    p0.food = 100;
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    final bar0 = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 2);
    expect(bar0, isNotNull);
    _tick(world, 30);
    final u0 = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 2);
    expect(u0, isNotNull);

    final bar1 = rtsPlaceBuilding(world, 1, BuildingKind.barracks, 3, 3);
    expect(bar1, isNotNull);
    _tick(world, 30);
    final u1 = rtsTrainUnit(world, 1, UnitKind.hoplite, 3, 3);
    expect(u1, isNotNull);

    final u1comp = world.componentOf<RtsUnit>(u1!);
    final startHp = u1comp!.hp;
    _tick(world, 30);
    expect(u1comp.hp, lessThan(startHp));
  });

  test('attack order: the unit stops beside its target and fights it', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    for (final id in <int>[0, 1]) {
      final p = _player(world, id);
      p.food = 200;
      p.wood = 200;
      p.stone = 200;
      p.gold = 200;
    }
    rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 2);
    final houseEnt = rtsPlaceBuilding(world, 1, BuildingKind.house, 9, 2);
    _tick(world, 30);
    final hop = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 2)!;
    final house = world.componentOf<RtsBuilding>(houseEnt!)!;
    final startHp = house.hp;

    // Your own buildings and units are not targets.
    expect(rtsAttack(world, 1, hop, houseEnt), isNull);
    expect(rtsAttack(world, 0, hop, houseEnt), hop);
    final u = world.componentOf<RtsUnit>(hop)!;
    // Headed for a tile beside the house, never onto it.
    expect((u.destX! - 9).abs() <= 1 && (u.destZ! - 2).abs() <= 1, isTrue);
    expect(u.destX == 9 && u.destZ == 2, isFalse);

    _tick(world, 400);
    expect(house.hp < startHp || world.componentOf<RtsBuilding>(houseEnt) == null,
        isTrue,
        reason: 'the ordered attack reaches and damages the house');
  });

  test('combat: units siege adjacent enemy buildings (defense reduces damage)',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    p0.food = 100;
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 places a house (defense 0) at (3,3); player 0 a barracks at
    // (2,3) so a hoplite can train adjacent to that house.
    final houseEnt = rtsPlaceBuilding(world, 1, BuildingKind.house, 3, 3);
    expect(houseEnt, isNotNull);
    final barEnt = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 3);
    expect(barEnt, isNotNull);
    _tick(world, 30);
    final house = world.componentOf<RtsBuilding>(houseEnt!)!;
    final startHp = house.hp;

    final u0 = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 3);
    expect(u0, isNotNull);
    _tick(world, 30);
    // The hoplite strikes the adjacent enemy house each cooldown interval.
    expect(world.componentOf<RtsBuilding>(houseEnt)!.hp, lessThan(startHp));
  });

  test('building defense: a wall (defense 20) resists siege better than a house',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    p0.food = 100;
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // Player 1 places a Wall (defense 20) at (3,3); player 0 a barracks at
    // (2,3) so a hoplite (attack 12) trains adjacent to that wall.
    final wallEnt = rtsPlaceBuilding(world, 1, BuildingKind.wall, 3, 3);
    expect(wallEnt, isNotNull);
    final barEnt = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 3);
    expect(barEnt, isNotNull);
    _tick(world, 30);
    final wall = world.componentOf<RtsBuilding>(wallEnt!)!;
    final startHp = wall.hp;

    final u0 = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 3);
    expect(u0, isNotNull);
    _tick(world, 30);
    // Defense 20 > hoplite attack 12: each strike deals only 1 damage, so
    // the wall loses far less HP than a house would in the same window.
    final hpLoss = startHp - world.componentOf<RtsBuilding>(wallEnt)!.hp;
    expect(hpLoss, lessThan(30),
        reason: 'the wall\'s high defense heavily reduces siege damage');
  });

  test('combat: a razed building frees its tile and is despawned', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    p0.food = 100;
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;
    final p1 = _player(world, 1);
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;

    // A low-hp house adjacent to a hoplite: enough ticks raze it.
    final houseEnt = rtsPlaceBuilding(world, 1, BuildingKind.house, 3, 3);
    expect(houseEnt, isNotNull);
    final barEnt = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 3);
    expect(barEnt, isNotNull);
    _tick(world, 30);
    final house = world.componentOf<RtsBuilding>(houseEnt!)!;
    house.hp = 1;

    final u0 = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 3);
    expect(u0, isNotNull);
    _tick(world, 30);
    expect(world.componentOf<RtsBuilding>(houseEnt), isNull,
        reason: 'the razed house is despawned');
    expect(_buildingAt(world, 3, 3), isNull,
        reason: 'the tile occupant is cleared');
  });

  test('unit steps toward its destination', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    final bar = rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 2);
    expect(bar, isNotNull);
    _tick(world, 30);
    final u = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 2);
    expect(u, isNotNull);

    final comp = world.componentOf<RtsUnit>(u!);
    comp!.destX = 5;
    comp.destZ = 2;
    _tick(world, 4);
    expect(comp.tileX, 5);
    expect(comp.tileZ, 2);
    expect(comp.destX, isNull);
  });

  test('victory: kill-goal declares winner', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    p0.kills = kVictoryKills;
    expect(rtsCheckVictory(world, 2), 0);
  });

  test('victory: elimination declares the last alive player', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    p0.alive = false;
    expect(rtsCheckVictory(world, 2), 1);
  });

  test('no victory while multiple players alive and under kill goal', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    expect(rtsCheckVictory(world, 2), isNull);
  });

  test('elimination: a player with no buildings/units is marked dead', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    // Give player 0 a building so only player 1 is asset-less.
    final e0 = world.spawn();
    world.addComponent(e0, RtsBuilding(
      owner: 0,
      kind: BuildingKind.townCenter,
      hp: 600,
      maxHp: 600,
      defense: 10,
      buildTicksLeft: 0,
      x: 4,
      z: 4,
    ));
    final p1 = _player(world, 1);
    expect(p1.alive, isTrue);

    RtsEliminationSystem().update(world, 1.0 / 20.0);
    expect(p1.alive, isFalse, reason: 'player 1 owns nothing -> eliminated');
    expect(_player(world, 0).alive, isTrue, reason: 'player 0 still alive');
  });

  test('elimination: owning a building keeps a player alive', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final e = world.spawn();
    world.addComponent(e, RtsBuilding(
      owner: 1,
      kind: BuildingKind.house,
      hp: 100,
      maxHp: 100,
      defense: 2,
      buildTicksLeft: 10,
      x: 3,
      z: 3,
    ));

    RtsEliminationSystem().update(world, 1.0 / 20.0);
    expect(_player(world, 1).alive, isTrue,
        reason: 'owns a building -> not eliminated');
  });

  test('elimination: after losing all assets, victory declares the survivor',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final e0 = world.spawn();
    world.addComponent(e0, RtsBuilding(
      owner: 0,
      kind: BuildingKind.townCenter,
      hp: 600,
      maxHp: 600,
      defense: 10,
      buildTicksLeft: 0,
      x: 4,
      z: 4,
    ));

    RtsEliminationSystem().update(world, 1.0 / 20.0);
    expect(_player(world, 0).alive, isTrue);
    expect(_player(world, 1).alive, isFalse);
    expect(rtsCheckVictory(world, 2), 0,
        reason: 'only player 0 remains -> they win');
  });

  test('production: a completed farm yields food on the interval', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.farm)!;
    final bEnt = world.spawn();
    world.addComponent(bEnt, RtsBuilding(
      owner: 0,
      kind: BuildingKind.farm,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 2,
      z: 2,
    ));
    final foodBefore = p.food;
    // After one interval the farm yields rate food.
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.food, foodBefore + def.rate);
    expect(p.income, def.rate);
  });

  test('production: lumber camp yields wood to its owner only', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    final p1 = _player(world, 1);
    final def = GameContent.building(BuildingKind.lumberCamp)!;
    final bEnt = world.spawn();
    world.addComponent(bEnt, RtsBuilding(
      owner: 0,
      kind: BuildingKind.lumberCamp,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 3,
      z: 3,
    ));

    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p0.wood, 30 + def.rate);
    expect(p1.wood, 30, reason: 'other player gets no income');
    expect(p0.income, def.rate);
    expect(p1.income, 0);
  });

  test('production: under-construction buildings do not produce', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.mine)!;
    final bEnt = world.spawn();
    world.addComponent(bEnt, RtsBuilding(
      owner: 0,
      kind: BuildingKind.mine,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      // Keep it unfinished through the whole window so it never produces.
      buildTicksLeft: def.buildTicks + RtsEconomySystem.kProductionInterval,
      x: 2,
      z: 2,
    ));

    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.gold, 20, reason: 'unfinished mine produces nothing');
    expect(p.income, 0);
  });

  test('production: stops after the producer is destroyed', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.farm)!;
    final bEnt = world.spawn();
    world.addComponent(bEnt, RtsBuilding(
      owner: 0,
      kind: BuildingKind.farm,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 2,
      z: 2,
    ));
    _tick(world, RtsEconomySystem.kProductionInterval);
    final foodAfterOne = p.food;

    world.despawn(bEnt);
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.food, foodAfterOne, reason: 'no income after destroy');
    expect(p.income, 0);
  });

  test('production: marble quarry yields marble, income reflects rate', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.marbleQuarry)!;
    final bEnt = world.spawn();
    world.addComponent(bEnt, RtsBuilding(
      owner: 0,
      kind: BuildingKind.marbleQuarry,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 4,
      z: 4,
    ));
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.marble, def.rate);
    expect(p.income, def.rate);
  });

  test('population: completed houses raise the population cap', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.house)!;

    // No houses yet -> cap is the base cap.
    _tick(world, 1);
    expect(p.populationCap, RtsPopulationSystem.kBaseCap);

    final h1 = world.spawn();
    world.addComponent(h1, RtsBuilding(
      owner: 0,
      kind: BuildingKind.house,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 2,
      z: 2,
    ));
    final h2 = world.spawn();
    world.addComponent(h2, RtsBuilding(
      owner: 0,
      kind: BuildingKind.house,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 3,
      z: 2,
    ));

    _tick(world, 1);
    expect(p.populationCap, RtsPopulationSystem.kBaseCap + def.housing * 2,
        reason: 'two completed houses add to the base cap');
  });

  test('population: a completed temple raises the cap like housing (M38)', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.temple)!;

    _tick(world, 1);
    expect(p.populationCap, RtsPopulationSystem.kBaseCap);
    expect(def.housing, greaterThan(0),
        reason: 'temple should contribute housing to the population cap');

    final t = world.spawn();
    world.addComponent(t, RtsBuilding(
      owner: 0,
      kind: BuildingKind.temple,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 2,
      z: 2,
    ));

    _tick(world, 1);
    expect(p.populationCap, RtsPopulationSystem.kBaseCap + def.housing,
        reason: 'a completed temple adds its housing to the base cap');
  });

  test('population: under-construction houses do not raise the cap', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.house)!;
    final h = world.spawn();
    world.addComponent(h, RtsBuilding(
      owner: 0,
      kind: BuildingKind.house,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: def.buildTicks,
      x: 2,
      z: 2,
    ));
    _tick(world, 1);
    expect(p.populationCap, RtsPopulationSystem.kBaseCap,
        reason: 'unfinished house contributes no cap');
  });

  test('population: citizens consume food each interval', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 50;
    p.population = 4;
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.food, 50 - 4 * RtsPopulationSystem.kFoodPerCitizen,
        reason: '4 citizens eat 4 food per interval');
    expect(p.population, 4, reason: 'well-fed population is unchanged');
  });

  test('population: starving citizens lose population, food floors at 0', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 2;
    p.population = 4;
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.food, 0, reason: 'no food left after starvation');
    expect(p.population, 4 - RtsPopulationSystem.kStarveLoss,
        reason: 'starving population drops by the starvation loss');
  });

  test('research gate: armory requires tier 2, swordsman requires tier 3', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 200;
    p.stone = 200;
    p.gold = 200;
    p.food = 200;

    final armoryDef = GameContent.building(BuildingKind.armory)!;
    final swordsmanDef = GameContent.unit(UnitKind.swordsman)!;
    expect(armoryDef.requiresResearch, 2,
        reason: 'armory is the tier-2 gated building');
    expect(swordsmanDef.requiresResearch, 3,
        reason: 'swordsman is the tier-3 gated unit');

    // At tier 0 neither the armory nor the swordsman can be placed/trained.
    expect(rtsPlaceBuilding(world, 0, BuildingKind.armory, 2, 2), isNull,
        reason: 'armory locked before tier 2');
    expect(rtsTrainUnit(world, 0, UnitKind.swordsman, 3, 3), isNull,
        reason: 'swordsman locked before tier 3');

    // Research tier 1, then tier 2: armory unlocks, swordsman still locked.
    expect(rtsResearch(world, 0, 1), isNotNull);
    _tick(world, 40);
    expect(rtsResearch(world, 0, 2), isNotNull);
    _tick(world, 50);
    expect(p.researchTier, 2);
    expect(rtsPlaceBuilding(world, 0, BuildingKind.armory, 2, 2), isNotNull,
        reason: 'armory places at tier 2');
    _tick(world, 30); // armory completes
    expect(rtsTrainUnit(world, 0, UnitKind.swordsman, 2, 2), isNull,
        reason: 'swordsman still locked at tier 2');

    // Research tier 3: swordsman trains from the armory.
    expect(rtsResearch(world, 0, 3), isNotNull);
    _tick(world, 60);
    expect(p.researchTier, 3);
    final u = rtsTrainUnit(world, 0, UnitKind.swordsman, 2, 2);
    expect(u, isNotNull, reason: 'swordsman trains at tier 3 from armory');
    final comp = world.componentOf<RtsUnit>(u!);
    expect(comp!.kind, UnitKind.swordsman);
    expect(_player(world, 0).population, 1);
  });

  test('research gate: siege workshop requires tier 3, catapult requires tier 4',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.wood = 300;
    p.stone = 300;
    p.gold = 300;
    p.food = 300;

    final siegeDef = GameContent.building(BuildingKind.siegeWorkshop)!;
    final catapultDef = GameContent.unit(UnitKind.catapult)!;
    expect(siegeDef.requiresResearch, 3,
        reason: 'siege workshop is the tier-3 gated building');
    expect(catapultDef.requiresResearch, 4,
        reason: 'catapult is the tier-4 gated unit');
    expect(catapultDef.trainedAt, BuildingKind.siegeWorkshop,
        reason: 'catapult trains from the siege workshop');

    // At tier 0 neither the workshop nor the catapult can be placed/trained.
    expect(
        rtsPlaceBuilding(world, 0, BuildingKind.siegeWorkshop, 2, 2), isNull,
        reason: 'siege workshop locked before tier 3');
    expect(rtsTrainUnit(world, 0, UnitKind.catapult, 3, 3), isNull,
        reason: 'catapult locked before tier 4');

    // Research tier 3: workshop unlocks, catapult still locked.
    expect(rtsResearch(world, 0, 1), isNotNull);
    _tick(world, 40);
    expect(rtsResearch(world, 0, 2), isNotNull);
    _tick(world, 50);
    expect(rtsResearch(world, 0, 3), isNotNull);
    _tick(world, 60);
    expect(p.researchTier, 3);
    expect(rtsPlaceBuilding(world, 0, BuildingKind.siegeWorkshop, 2, 2),
        isNotNull, reason: 'siege workshop places at tier 3');
    _tick(world, 35); // workshop completes
    expect(rtsTrainUnit(world, 0, UnitKind.catapult, 2, 2), isNull,
        reason: 'catapult still locked at tier 3');

    // Research tier 4: catapult trains from the siege workshop.
    expect(rtsResearch(world, 0, 4), isNotNull);
    _tick(world, 70);
    expect(p.researchTier, 4);
    final u = rtsTrainUnit(world, 0, UnitKind.catapult, 2, 2);
    expect(u, isNotNull, reason: 'catapult trains at tier 4 from workshop');
    final comp = world.componentOf<RtsUnit>(u!);
    expect(comp!.kind, UnitKind.catapult);
    expect(_player(world, 0).population, 1);
  });

  test('trade: a completed market converts food into gold at kTradeRate', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    // Place a market and complete its construction.
    final def = GameContent.building(BuildingKind.market)!;
    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.market, 2, 2);
    expect(bEnt, isNotNull, reason: 'market places on an empty tile');
    _tick(world, def.buildTicks);
    final b = world.componentOf<RtsBuilding>(bEnt!);
    expect(b!.isComplete, isTrue, reason: 'market completes after build ticks');

    final foodBefore = p.food;
    final goldBefore = p.gold;
    expect(rtsTrade(world, 0, RtsResource.food, RtsResource.gold, 10),
        isTrue, reason: 'trade succeeds at a completed owned market');
    // Costs 10*kTradeRate food, yields 10 gold.
    expect(p.food, foodBefore - 10 * kTradeRate);
    expect(p.gold, goldBefore + 10);
  });

  test('trade: rejected without a completed owned market', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final foodBefore = p.food;
    expect(rtsTrade(world, 0, RtsResource.wood, RtsResource.gold, 5),
        isFalse, reason: 'no market yet, so trade is rejected');
    expect(p.food, foodBefore, reason: 'nothing debited');
    expect(p.gold, 20, reason: 'gold unchanged without a market');
  });

  test('trade: rejected when the player cannot afford the conversion', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final def = GameContent.building(BuildingKind.market)!;
    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.market, 3, 3);
    expect(bEnt, isNotNull, reason: 'market places on an empty tile');
    _tick(world, def.buildTicks);
    final p = _player(world, 0);
    final goldBefore = p.gold;
    // 10 gold would cost 10*kTradeRate wood; player starts with 30 wood.
    expect(rtsTrade(world, 0, RtsResource.wood, RtsResource.gold, 20),
        isFalse, reason: 'not enough wood to cover 20*kTradeRate');
    expect(p.gold, goldBefore, reason: 'gold unchanged on failed trade');
  });

  test('trade: rejected when converting a resource into itself', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final def = GameContent.building(BuildingKind.market)!;
    final bEnt = rtsPlaceBuilding(world, 0, BuildingKind.market, 4, 4);
    expect(bEnt, isNotNull, reason: 'market places on an empty tile');
    _tick(world, def.buildTicks);
    final p = _player(world, 0);
    final woodBefore = p.wood;
    expect(rtsTrade(world, 0, RtsResource.wood, RtsResource.wood, 5),
        isFalse, reason: 'same-resource trade is invalid');
    expect(p.wood, woodBefore, reason: 'wood unchanged on invalid trade');
  });

  test('M40 academy: research without an academy uses the full ticks', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    // No academy placed.
    final rEnt = rtsResearch(world, 0, 1);
    expect(rEnt, isNotNull, reason: 'research starts without an academy');
    final r = world.componentOf<RtsResearch>(rEnt!);
    expect(r!.ticksLeft, GameContent.researchDef(1)!.ticks,
        reason: 'no academy bonus applied');
  });

  test('M40 academy: a completed academy speeds up research', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    // Fund the academy (stone 25 + gold 15) AND the tier-1 research
    // (stone 30 + gold 20) so research can start.
    p.stone = 100;
    p.gold = 100;
    // Place and complete an Academy.
    final aDef = GameContent.building(BuildingKind.academy)!;
    final aEnt = rtsPlaceBuilding(world, 0, BuildingKind.academy, 3, 3);
    expect(aEnt, isNotNull, reason: 'academy places on an empty tile');
    _tick(world, aDef.buildTicks);
    final a = world.componentOf<RtsBuilding>(aEnt!);
    expect(a!.isComplete, isTrue, reason: 'academy completes after build ticks');

    final rEnt = rtsResearch(world, 0, 1);
    expect(rEnt, isNotNull, reason: 'research starts at a completed academy');
    final r = world.componentOf<RtsResearch>(rEnt!);
    final base = GameContent.researchDef(1)!.ticks;
    expect(r!.ticksLeft, base - kAcademyResearchBonus,
        reason: 'academy bonus reduces research ticks');
  });

  test('M40 academy: an uncompleted academy grants no bonus', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    // Fund the academy + tier-1 research as above.
    p.stone = 100;
    p.gold = 100;
    // Place an academy but do NOT complete it.
    final aEnt = rtsPlaceBuilding(world, 0, BuildingKind.academy, 3, 3);
    expect(aEnt, isNotNull, reason: 'academy places');

    final rEnt = rtsResearch(world, 0, 1);
    expect(rEnt, isNotNull, reason: 'research starts');
    final r = world.componentOf<RtsResearch>(rEnt!);
    expect(r!.ticksLeft, GameContent.researchDef(1)!.ticks,
        reason: 'under-construction academy grants no bonus');
  });

  test('M42 specialize: requires a completed academy and gold, sets the spec',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.stone = 100;
    p.gold = 100;

    // No academy yet: rejected even with gold.
    expect(rtsSpecialize(world, 0, Specialization.economy), isFalse,
        reason: 'cannot specialize without a completed academy');
    expect(p.specialization, Specialization.none);

    // Place + complete an Academy, then specialize.
    final aEnt = rtsPlaceBuilding(world, 0, BuildingKind.academy, 3, 3);
    expect(aEnt, isNotNull, reason: 'academy places');
    _tick(world, GameContent.building(BuildingKind.academy)!.buildTicks);
    expect(world.componentOf<RtsBuilding>(aEnt!)!.isComplete, isTrue);

    final goldBefore = p.gold;
    expect(rtsSpecialize(world, 0, Specialization.economy), isTrue);
    expect(p.specialization, Specialization.economy);
    expect(p.gold, goldBefore - kSpecializeCost,
        reason: 'specialization costs gold');
  });

  test('M42 specialize: rejects bad specs, under-construction academies, and\n'
      '      re-specialization', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.stone = 100;
    p.gold = 100;

    // Invalid spec id.
    expect(rtsSpecialize(world, 0, 99), isFalse,
        reason: 'unknown spec id is rejected');

    // Place an academy but keep it under construction.
    final aEnt = rtsPlaceBuilding(world, 0, BuildingKind.academy, 3, 3);
    expect(aEnt, isNotNull);
    expect(rtsSpecialize(world, 0, Specialization.military), isFalse,
        reason: 'under-construction academy cannot specialize');

    // Complete it and specialize, then a second pick is refused.
    _tick(world, GameContent.building(BuildingKind.academy)!.buildTicks);
    expect(rtsSpecialize(world, 0, Specialization.military), isTrue);
    expect(rtsSpecialize(world, 0, Specialization.economy), isFalse,
        reason: 'specialization is one-time');
    expect(p.specialization, Specialization.military);
  });

  test('M42 specialize: rejected without enough gold', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.stone = 100;
    p.gold = kSpecializeCost - 1;
    rtsPlaceBuilding(world, 0, BuildingKind.academy, 3, 3);
    _tick(world, GameContent.building(BuildingKind.academy)!.buildTicks);

    expect(rtsSpecialize(world, 0, Specialization.economy), isFalse,
        reason: 'specialization needs kSpecializeCost gold');
    expect(p.specialization, Specialization.none);
  });

  test('M42 economy spec: a completed producer yields +1 extra per interval',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    final def = GameContent.building(BuildingKind.farm)!;
    final bEnt = world.spawn();
    world.addComponent(bEnt, RtsBuilding(
      owner: 0,
      kind: BuildingKind.farm,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: 0,
      x: 2,
      z: 2,
    ));
    final foodBefore = p.food;
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.food, foodBefore + def.rate,
        reason: 'without a spec the farm yields its base rate');
    expect(p.income, def.rate);

    // Build + complete an academy so the player can specialize in Economy.
    rtsPlaceBuilding(world, 0, BuildingKind.academy, 3, 3);
    _tick(world, GameContent.building(BuildingKind.academy)!.buildTicks);
    p.gold = 100;
    expect(rtsSpecialize(world, 0, Specialization.economy), isTrue);
    final afterSpec = p.food;
    _tick(world, RtsEconomySystem.kProductionInterval);
    expect(p.food, afterSpec + def.rate + 1,
        reason: 'economy spec adds +1 production per interval');
    expect(p.income, def.rate + 1,
        reason: 'economy spec is reflected in the income readout');
  });

  test('M42 military spec: friendly units deal +1 attack', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    final p1 = _player(world, 1);
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;
    p1.wood = 100;
    p1.stone = 100;

    // Player 0 barracks + hoplite adjacent to an enemy house (defense 0).
    final houseEnt = rtsPlaceBuilding(world, 1, BuildingKind.house, 3, 3);
    rtsPlaceBuilding(world, 0, BuildingKind.barracks, 2, 3);
    _tick(world, 30);
    final u0 = rtsTrainUnit(world, 0, UnitKind.hoplite, 2, 3);
    expect(u0, isNotNull);
    final house = world.componentOf<RtsBuilding>(houseEnt!)!;
    final startHp = house.hp;

    // Baseline (no spec): hoplite attack 12 vs house defense 0 -> 12 per hit.
    _tick(world, RtsCombatSystem.kAttackCooldown);
    final noSpecLoss = startHp - world.componentOf<RtsBuilding>(houseEnt)!.hp;
    expect(noSpecLoss, greaterThan(0));

    // Build + complete an academy so player 0 can specialize in Military.
    rtsPlaceBuilding(world, 0, BuildingKind.academy, 4, 3);
    _tick(world, GameContent.building(BuildingKind.academy)!.buildTicks);
    p0.gold = 100;
    expect(rtsSpecialize(world, 0, Specialization.military), isTrue);
    final afterSpec = world.componentOf<RtsBuilding>(houseEnt)!.hp;
    _tick(world, RtsCombatSystem.kAttackCooldown);
    final specLoss = afterSpec - world.componentOf<RtsBuilding>(houseEnt)!.hp;
    expect(specLoss, greaterThan(noSpecLoss),
        reason: 'military spec adds +1 attack to friendly siege strikes');
  });

  test('research is charged once: repeats while studying or known are refused',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFF4466AA);
    RtsPlayer? p;
    for (final e in world.entities) {
      p ??= world.componentOf<RtsPlayer>(e);
    }
    p!
      ..stone = 500
      ..gold = 500
      ..wood = 500;
    final cost = GameContent.researchDef(1)!.cost[RtsResource.gold] ?? 0;
    expect(rtsResearch(world, 0, 1), isNotNull);
    expect(p.gold, 500 - cost);
    // Asking again while the study is under way costs nothing.
    expect(rtsResearch(world, 0, 1), isNull);
    expect(p.gold, 500 - cost);
    for (int i = 0; i < 400; i++) {
      RtsResearchSystem().update(world, 1 / 20);
    }
    expect(p.researchTier, 1);
    // ...and so does asking for a tier already known.
    expect(rtsResearch(world, 0, 1), isNull);
    expect(p.gold, 500 - cost);
  });
}
