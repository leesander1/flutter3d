/// M43 + M44 unit tests for naval content — Dock building, Trireme unit, and
/// naval combat.
///
/// M43 covers the Dock's trainer role and the Trireme's `waterOnly` terrain
/// gating. M44 covers naval combat: ships ram ships, land melee cannot strike
/// ships at sea (ships are unreachable from shore), ships siege coastal
/// buildings, and ranged garrison arrows are the coastal defense that can
/// still hit ships.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:flutter_test/flutter_test.dart';

void _run(f3d.World world) {
  RtsConstructionSystem().update(world, 1.0 / 20.0);
  RtsEconomySystem().update(world, 1.0 / 20.0);
  RtsPopulationSystem().update(world, 1.0 / 20.0);
  RtsUnitSystem().update(world, 1.0 / 20.0);
  RtsCombatSystem().update(world, 1.0 / 20.0);
}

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

/// Place a tile with terrain [t] at (x,z), returning its entity id.
int _addTile(f3d.World world, int x, int z, TerrainType t) {
  final e = world.spawn();
  world.addComponent(e, RtsTile(x: x, z: z, terrain: t));
  return e;
}

/// A Trireme (waterOnly ship) owned by [owner] parked on the coast tile at
/// (x,z) with [hp] hit points.
int _triremeHp(f3d.World world, int owner, int x, int z, int hp) {
  final e = world.spawn();
  world.addComponent(e, RtsUnit(
    owner: owner,
    kind: UnitKind.trireme,
    hp: hp,
    attack: 10,
    speed: 2,
    attackCooldown: 0,
    tileX: x,
    tileZ: z,
  ));
  return e;
}

/// A Trireme (waterOnly ship) owned by [owner] parked on the coast tile at
/// (x,z) at full health.
int _trireme(f3d.World world, int owner, int x, int z) {
  return _triremeHp(world, owner, x, z, 90);
}

/// A land hoplite owned by [owner] on the shore tile at (x,z) with [hp]
/// hit points.
int _hopliteHp(f3d.World world, int owner, int x, int z, int hp) {
  final e = world.spawn();
  world.addComponent(e, RtsUnit(
    owner: owner,
    kind: UnitKind.hoplite,
    hp: hp,
    attack: 12,
    speed: 2,
    attackCooldown: 0,
    tileX: x,
    tileZ: z,
  ));
  return e;
}

/// A land hoplite owned by [owner] on the shore tile at (x,z) at full
/// health.
int _hoplite(f3d.World world, int owner, int x, int z) {
  return _hopliteHp(world, owner, x, z, 120);
}

/// A completed tower owned by [owner] at (x,z) garrisoned with a friendly
/// archer, so its garrison arrows can reach enemy ships offshore.
int _coastalTower(f3d.World world, int owner, int x, int z) {
  final e = world.spawn();
  world.addComponent(e, RtsBuilding(
    owner: owner,
    kind: BuildingKind.tower,
    hp: 500,
    maxHp: 500,
    defense: 0,
    buildTicksLeft: 0,
    x: x,
    z: z,
  ));
  final archer = world.spawn();
  world.addComponent(archer, RtsUnit(
    owner: owner,
    kind: UnitKind.archer,
    hp: 80,
    attack: 9,
    speed: 3,
    attackCooldown: 0,
    tileX: x,
    tileZ: z,
  ));
  final b = world.componentOf<RtsBuilding>(e)!;
  b.garrison.add(archer);
  return e;
}

/// Run a single combat tick (unit ram/melee + garrison arrows).
void _combat(f3d.World world) {
  RtsCombatSystem().update(world, 1.0 / 20.0);
  RtsGarrisonSystem().update(world, 1.0 / 20.0);
}


void main() {
  test('M43 dock: a completed owned Dock trains a Trireme', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    // Coastal dock at (3,3): coast tile adjacent at (3,2) (M47 dock needs
    // water to launch).
    _addTile(world, 3, 3, TerrainType.grass);
    _addTile(world, 3, 2, TerrainType.coast);

    final dock = rtsPlaceBuilding(world, 0, BuildingKind.dock, 3, 3);
    expect(dock, isNotNull);
    final def = GameContent.building(BuildingKind.dock);
    expect(def!.cost[RtsResource.wood], 30);

    // Under-construction dock cannot train yet.
    expect(rtsTrainUnit(world, 0, UnitKind.trireme, 3, 3), isNull,
        reason: 'an incomplete Dock cannot train');

    _tick(world, def.buildTicks);
    expect(world.componentOf<RtsBuilding>(dock!), isNotNull);

    final t = rtsTrainUnit(world, 0, UnitKind.trireme, 3, 3);
    expect(t, isNotNull, reason: 'a completed Dock trains a Trireme');
    final u = world.componentOf<RtsUnit>(t!);
    expect(u!.kind, UnitKind.trireme);
    expect(u.waterOnlyDef, isTrue, reason: 'trireme is a waterOnly unit');
  });

  test('M43 dock: rejects training without a Dock and wrong owners', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    final p0 = _player(world, 0);
    final p1 = _player(world, 1);
    p0.food = 100;
    p0.wood = 100;
    p0.stone = 100;
    p0.gold = 100;
    p1.food = 100;
    p1.wood = 100;
    p1.stone = 100;
    p1.gold = 100;
    _addTile(world, 3, 3, TerrainType.grass);
    _addTile(world, 4, 3, TerrainType.grass);
    // Coastal dock at (3,3): coast tile adjacent at (3,2) (M47 dock needs
    // water to launch).
    _addTile(world, 3, 2, TerrainType.coast);

    // Player 1 builds a Dock; player 0 has none -> cannot train a Trireme.
    rtsPlaceBuilding(world, 1, BuildingKind.dock, 3, 3);
    _tick(world, GameContent.building(BuildingKind.dock)!.buildTicks);
    expect(rtsTrainUnit(world, 0, UnitKind.trireme, 3, 3), isNull,
        reason: 'player 0 owns no completed Dock');
    // Player 1 can train from its own Dock.
    expect(rtsTrainUnit(world, 1, UnitKind.trireme, 3, 3), isNotNull);
  });

  test('M43 naval: a Trireme steps onto coast but not onto land', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    _addTile(world, 3, 3, TerrainType.grass);
    _addTile(world, 3, 2, TerrainType.coast);

    rtsPlaceBuilding(world, 0, BuildingKind.dock, 3, 3);
    _tick(world, GameContent.building(BuildingKind.dock)!.buildTicks);
    final tri = rtsTrainUnit(world, 0, UnitKind.trireme, 3, 3);
    expect(tri, isNotNull);

    // Order it onto a coast tile: it should step there.
    rtsMoveUnit(world, 0, tri!, 3, 2);
    _tick(world, 1);
    final u = world.componentOf<RtsUnit>(tri)!;
    expect(u.tileX, 3);
    expect(u.tileZ, 2, reason: 'Trireme sails onto the coast tile');
  });

  test('M43 naval: a land unit cannot step onto water', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    _addTile(world, 3, 3, TerrainType.grass);
    _addTile(world, 3, 2, TerrainType.coast);

    // Build + complete a barracks, then train a hoplite (land unit) parked
    // at (3,3) and order it onto the coast.
    rtsPlaceBuilding(world, 0, BuildingKind.barracks, 3, 3);
    _tick(world, GameContent.building(BuildingKind.barracks)!.buildTicks);
    final hop = rtsTrainUnit(world, 0, UnitKind.hoplite, 3, 3);
    expect(hop, isNotNull);
    rtsMoveUnit(world, 0, hop!, 3, 2);
    _tick(world, 1);
    final u = world.componentOf<RtsUnit>(hop)!;
    // It must stop at the tile before the water (3,3) and clear its dest.
    expect(u.tileX, 3);
    expect(u.tileZ, 3, reason: 'land unit stops before the coast');
    expect(u.destX, isNull, reason: 'destination cleared on blocked terrain');
  });

  test('M43 naval: Dock has no garrison and no upkeep (pure data)', () {
    final def = GameContent.building(BuildingKind.dock)!;
    expect(def.garrison, 0, reason: 'a Dock does not garrison units');
    expect(def.upkeep, 0, reason: 'a Dock has no gold upkeep');
    expect(def.name, 'Dock');
  });

  test('M44 naval combat: two adjacent ships ram each other on water', () {
    final world = f3d.World();
    _addTile(world, 0, 0, TerrainType.coast);
    _addTile(world, 1, 0, TerrainType.coast);
    final a = _trireme(world, 0, 0, 0);
    final b = _trireme(world, 1, 1, 0);
    _combat(world);
    final ta = world.componentOf<RtsUnit>(a)!;
    final tb = world.componentOf<RtsUnit>(b)!;
    expect(ta.hp, lessThan(90), reason: 'ship A is rammed by ship B');
    expect(tb.hp, lessThan(90), reason: 'ship B is rammed by ship A');
  });

  test('M44 naval combat: a shore hoplite cannot strike a ship at sea', () {
    final world = f3d.World();
    // Shore unit at (0,0), ship at (0,1): Chebyshev-adjacent but terrain-gated.
    _addTile(world, 0, 0, TerrainType.grass);
    _addTile(world, 0, 1, TerrainType.coast);
    final hop = _hoplite(world, 0, 0, 0);
    final ship = _trireme(world, 1, 0, 1);
    _combat(world);
    final th = world.componentOf<RtsUnit>(hop)!;
    final ts = world.componentOf<RtsUnit>(ship)!;
    expect(th.hp, 120, reason: 'the hoplite cannot reach the ship (no beach melee)');
    expect(ts.hp, 90, reason: 'the ship is safe from shore melee');
  });

  test('M44 naval combat: a ship sieges an adjacent coastal building', () {
    final world = f3d.World();
    _addTile(world, 0, 0, TerrainType.coast);
    _addTile(world, 0, 1, TerrainType.grass);
    final ship = _trireme(world, 0, 0, 0);
    final dock = world.spawn();
    world.addComponent(dock, RtsBuilding(
      owner: 1,
      kind: BuildingKind.dock,
      hp: 400,
      maxHp: 400,
      defense: 5,
      buildTicksLeft: 0,
      x: 0,
      z: 1,
    ));
    _combat(world);
    final ts = world.componentOf<RtsUnit>(ship)!;
    final bd = world.componentOf<RtsBuilding>(dock)!;
    expect(bd.hp, lessThan(400), reason: 'the ship bombards the coastal Dock');
    expect(ts.hp, 90, reason: 'a building does not melee the ship back');
  });

  test("M44 naval combat: a coastal tower's garrison arrow hits an adjacent ship", () {
    final world = f3d.World();
    _addTile(world, 0, 0, TerrainType.grass);
    _addTile(world, 0, 1, TerrainType.coast);
    final tower = _coastalTower(world, 0, 0, 0);
    final ship = _trireme(world, 1, 0, 1);
    _combat(world);
    final ts = world.componentOf<RtsUnit>(ship)!;
    expect(ts.hp, lessThan(90),
        reason: 'ranged garrison arrows are the coastal defense that hits ships');
    // The ship also sieges the adjacent shore tower (M44: ships siege coastal
    // buildings), so the tower loses HP too — but its arrow still defends.
    final bt = world.componentOf<RtsBuilding>(tower)!;
    expect(bt.hp, lessThan(500), reason: 'the ship bombards the shore tower');
  });

  test('M45 sea trade: a completed owned coastal Dock converts at par (1:1)',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    // Player starts with wood 30 / stone 30 / gold 20: enough for the Dock.
    // Coastal Dock at (3,3): coast (water) tile adjacent at (3,2).
    _addTile(world, 3, 2, TerrainType.coast);
    rtsPlaceBuilding(world, 0, BuildingKind.dock, 3, 3);
    _tick(world, GameContent.building(BuildingKind.dock)!.buildTicks);
    final p = _player(world, 0);
    p.food = 100;
    p.gold = 0;

    expect(rtsSeaTrade(world, 0, RtsResource.food, RtsResource.gold, 10),
        isTrue, reason: 'a completed owned coastal Dock enables sea trade');
    // Sea trade is 1:1 (kSeaTradeRate = 1): 10 food -> 10 gold, no loss.
    expect(p.gold, 10, reason: 'sea trade converts food to gold at par');
    expect(p.food, 90, reason: 'sea trade debits food 1:1');
  });

  test('M45 sea trade: rejected without a completed owned Dock', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.gold = 0;
    expect(rtsSeaTrade(world, 0, RtsResource.food, RtsResource.gold, 5),
        isFalse, reason: 'no Dock, so sea trade is rejected');
    expect(p.gold, 0, reason: 'nothing converted');
    expect(p.food, 100, reason: 'food untouched');
  });

  test('M45 sea trade: rejected when the Dock is not coastal', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    // Inland Dock at (8,8): no coast tile nearby.
    rtsPlaceBuilding(world, 0, BuildingKind.dock, 8, 8);
    _tick(world, GameContent.building(BuildingKind.dock)!.buildTicks);
    final p = _player(world, 0);
    p.food = 100;
    p.gold = 0;

    expect(rtsSeaTrade(world, 0, RtsResource.food, RtsResource.gold, 5),
        isFalse, reason: 'an inland Dock cannot reach the sea');
    expect(p.gold, 0, reason: 'no conversion from an inland Dock');
    expect(p.food, 100, reason: 'food untouched');
  });

  test('M45 sea trade: rejected when the Dock belongs to another player', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    rtsAddPlayer(world, 1, 0xFF4466AA);
    // Player 1 owns a coastal Dock; player 0 cannot sea-trade on it.
    _addTile(world, 3, 2, TerrainType.coast);
    rtsPlaceBuilding(world, 1, BuildingKind.dock, 3, 3);
    _tick(world, GameContent.building(BuildingKind.dock)!.buildTicks);
    final p0 = _player(world, 0);
    p0.food = 100;
    p0.gold = 0;

    expect(rtsSeaTrade(world, 0, RtsResource.food, RtsResource.gold, 5),
        isFalse, reason: 'player 0 owns no Dock');
    expect(p0.gold, 0, reason: 'nothing converted');
  });

  test('M46 boarding: a crippled weaker ship is captured (ownership flips)', () {
    final world = f3d.World();
    // Attacker at full health, target crippled at 30hp (< 45 threshold).
    final attacker = _trireme(world, 0, 0, 0);
    final target = _triremeHp(world, 1, 1, 0, 30);
    _combat(world);
    final t = world.componentOf<RtsUnit>(target)!;
    expect(t.owner, 0, reason: 'the crippled ship is captured by player 0');
    expect(t.hp, RtsCombatSystem.kCaptureHpRatio,
        reason: 'the prize sails on with a replaced crew');
    // Attacker spent its turn boarding, so it took no ram damage.
    expect(world.componentOf<RtsUnit>(attacker)!.hp, 90,
        reason: 'the boarder skips the ram');
  });

  test('M46 boarding: a healthy ship is still rammed, not captured', () {
    final world = f3d.World();
    final a = _trireme(world, 0, 0, 0);
    final b = _trireme(world, 1, 1, 0);
    _combat(world);
    final ta = world.componentOf<RtsUnit>(a)!;
    final tb = world.componentOf<RtsUnit>(b)!;
    // Both full-hp: the crippled threshold is not met, so they ram each other.
    expect(ta.hp, 80, reason: 'full-hp ships ram each other (M44)');
    expect(tb.hp, 80, reason: 'full-hp ships ram each other (M44)');
    expect(tb.owner, 1, reason: 'no capture of a healthy ship');
    expect(ta.owner, 0, reason: 'no capture of a healthy ship');
  });

  test('M46 boarding: a crippled but not-weaker ship is rammed, not captured', () {
    final world = f3d.World();
    // Target crippled (40hp) but has MORE hp than the attacker (30hp), so it
    // is not 'weaker' and cannot be captured.
    _triremeHp(world, 0, 0, 0, 30);
    final b = _triremeHp(world, 1, 1, 0, 40);
    _combat(world);
    final tb = world.componentOf<RtsUnit>(b)!;
    expect(tb.owner, 1, reason: 'a stronger crippled ship is not captured');
    expect(tb.hp, 30, reason: 'it is rammed instead (40 - 10 attack)');
  });

  test('M46 boarding: a land unit is never boarded (melee only)', () {
    final world = f3d.World();
    _addTile(world, 0, 0, TerrainType.grass);
    _addTile(world, 1, 0, TerrainType.grass);
    // Crippled + weaker hoplite: boarding requires both waterOnly, so it is
    // still melee-struck and survives, never captured/boarded.
    _hoplite(world, 0, 0, 0);
    final b = _hopliteHp(world, 1, 1, 0, 20);
    _combat(world);
    final tb = world.componentOf<RtsUnit>(b)!;
    expect(tb.owner, 1, reason: 'a land unit is never boarded/captured');
    // Hoplite attack 12: crippled b (20hp) takes the melee strike -> 8hp.
    expect(tb.hp, 8, reason: 'the crippled land unit is melee-struck');
    expect(world.entities.contains(b), isTrue,
        reason: 'land units are melee-struck, never boarded');
  });

  test('M47 naval production: an inland Dock cannot be placed', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    _addTile(world, 8, 8, TerrainType.grass);
    // No coast tile near (8,8): an inland shipyard can't launch ships.
    expect(rtsPlaceBuilding(world, 0, BuildingKind.dock, 8, 8), isNull,
        reason: 'a dock must sit on/next to water to be placed');
    expect(p.wood, 100, reason: 'nothing spent when placement is rejected');
  });

  test('M47 naval production: a Trireme trains only at a coastal Dock', () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    _addTile(world, 5, 5, TerrainType.grass);
    // An inland Dock built directly (bypassing placement) is complete but
    // not coastal, so it cannot launch a Trireme.
    final dock = world.spawn();
    world.addComponent(dock, RtsBuilding(
      owner: 0,
      kind: BuildingKind.dock,
      hp: 400,
      maxHp: 400,
      defense: 5,
      buildTicksLeft: 0,
      x: 5,
      z: 5,
    ));
    _addTile(world, 5, 5, TerrainType.grass);
    expect(rtsTrainUnit(world, 0, UnitKind.trireme, 5, 5), isNull,
        reason: 'an inland Dock cannot launch a Trireme');
    expect(p.wood, 100, reason: 'no trireme cost spent');
  });

  test('M47 naval production: a coastal Dock trains a Trireme and debits cost',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0);
    p.food = 100;
    p.wood = 100;
    p.stone = 100;
    p.gold = 100;
    _addTile(world, 3, 3, TerrainType.grass);
    _addTile(world, 3, 2, TerrainType.coast);
    final dock = rtsPlaceBuilding(world, 0, BuildingKind.dock, 3, 3);
    expect(dock, isNotNull);
    _tick(world, GameContent.building(BuildingKind.dock)!.buildTicks);
    final tri = rtsTrainUnit(world, 0, UnitKind.trireme, 3, 3);
    expect(tri, isNotNull, reason: 'a coastal Dock launches a Trireme');
    // Dock cost (wood 30, stone 20, gold 20) then trireme cost (wood 40,
    // stone 20, gold 20) are debited from the player.
    expect(p.wood, 30, reason: 'dock + trireme wood cost debited');
    expect(p.stone, 60, reason: 'dock + trireme stone cost debited');
    expect(p.gold, 60, reason: 'dock + trireme gold cost debited');
  });

  test('a dock must touch land: open water is refused, the shoreline is fine',
      () {
    final world = f3d.World();
    rtsAddPlayer(world, 0, 0xFFD9A066);
    final p = _player(world, 0)
      ..wood = 500
      ..stone = 500
      ..gold = 500;
    // A strip of land at z = 0, then three rows of sea.
    for (int x = 0; x < 3; x++) {
      _addTile(world, x, 0, TerrainType.grass);
      for (int z = 1; z <= 3; z++) {
        _addTile(world, x, z, TerrainType.coast);
      }
    }
    expect(rtsPlaceBuilding(world, 0, BuildingKind.dock, 1, 2), isNull,
        reason: 'surrounded by water');
    expect(rtsPlaceBuilding(world, 0, BuildingKind.dock, 1, 3), isNull,
        reason: 'the map edge is not a shore');
    expect(p.wood, 500, reason: 'a refused dock costs nothing');
    expect(rtsPlaceBuilding(world, 0, BuildingKind.dock, 1, 1), isNotNull,
        reason: 'water tile beside the beach');
  });
}
