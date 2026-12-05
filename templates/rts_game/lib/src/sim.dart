/// RTS Game simulation core — deterministic Greek city-builder state + systems.
///
/// Pure data + fixed ticks, no IO, no closures. Engine types come from the
/// `flutter3d` package via `f3d.`; game data lives in `content.dart`.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';

/// Per-player persistent resource + civ state (an entity in the world).
class RtsPlayer implements f3d.Component {
  RtsPlayer({required this.id, required this.color});

  final int id;
  final int color; // rgb packed, for the renderer

  int food = 50;
  int wood = 30;
  int stone = 30;
  int marble = 0;
  int gold = 20;

  int population = 0;
  int populationCap = 10;

  /// Tick counter for the population/food consumption cadence.
  int populationTick = 0;
  int researchTier = 0;

  /// Academy specialization (M42). 0 = none; 1 = Economy (+1 production rate);
  /// 2 = Military (+1 attack for friendly units). Chosen once at a completed
  /// Academy via [rtsSpecialize]; serialized in the codec.
  int specialization = 0;

  int kills = 0;
  bool alive = true;

  /// Sum of [BuildingDef.rate] across this player's completed producers (for
  /// the HUD income readout; maintained by [RtsEconomySystem]).
  int income = 0;

  bool canAfford(Map<RtsResource, int> cost) {
    for (final e in cost.entries) {
      if (resource(e.key) < e.value) return false;
    }
    return true;
  }

  void pay(Map<RtsResource, int> cost) {
    for (final e in cost.entries) {
      credit(e.key, -e.value);
    }
  }

  int resource(RtsResource r) {
    switch (r) {
      case RtsResource.food:
        return food;
      case RtsResource.wood:
        return wood;
      case RtsResource.stone:
        return stone;
      case RtsResource.marble:
        return marble;
      case RtsResource.gold:
        return gold;
    }
  }

  void credit(RtsResource r, int amount) {
    switch (r) {
      case RtsResource.food:
        food += amount;
      case RtsResource.wood:
        wood += amount;
      case RtsResource.stone:
        stone += amount;
      case RtsResource.marble:
        marble += amount;
      case RtsResource.gold:
        gold += amount;
    }
  }
}

/// A map tile. Its terrain is set at map setup; a resource tile (trees,
/// rock, ore, marble) holds a [stock] that workers draw down, and turns to
/// grass when it is used up (see [rtsDeplete]).
class RtsTile implements f3d.Component {
  RtsTile({required this.x, required this.z, required this.terrain, int? stock})
      : stock = stock ?? GameContent.stockOf(terrain);

  final int x;
  final int z;
  TerrainType terrain;

  /// Resource left on this tile (0 for plain ground).
  int stock;
  int? occupant; // entity id occupying this tile
}

/// The stocked [src] tile within [GameContent.gatherReach] of [b] that is
/// best for a worker at (fromX, fromZ): fewest other workers on it (from
/// [claims], keyed by tile), then nearest; ties go to the lowest (x, z) so
/// every peer picks the same one. Tiles under a building don't count. Null
/// when nothing is left in reach.
RtsTile? _nearestSource(
    f3d.World world, RtsBuilding b, TerrainType src, int fromX, int fromZ,
    {Map<int, int>? claims}) {
  const r = GameContent.gatherReach;
  RtsTile? best;
  var bestScore = 1 << 30;
  for (int x = b.x - r; x <= b.x + r; x++) {
    for (int z = b.z - r; z <= b.z + r; z++) {
      final t = rtsTileAt(world, x, z);
      if (t == null || t.terrain != src || t.stock <= 0 || t.occupant != null) {
        continue;
      }
      final score = (claims?[_tileKey(x, z)] ?? 0) * 1000 +
          math.max<int>((x - fromX).abs(), (z - fromZ).abs());
      if (score < bestScore) {
        bestScore = score;
        best = t;
      }
    }
  }
  return best;
}

/// Whether a [kind] producer at (x, z) would have anything to harvest: true
/// for buildings that don't harvest (see [GameContent.sourceOf]).
bool rtsHasSourceNear(f3d.World world, int kind, int x, int z) {
  final src = GameContent.sourceOf(kind);
  if (src == null) return true;
  final probe = RtsBuilding(
      owner: -1, kind: kind, hp: 1, maxHp: 1, defense: 0,
      buildTicksLeft: 0, x: x, z: z);
  return _nearestSource(world, probe, src, x, z) != null;
}

/// Bumped whenever a tile's terrain changes, so caches built from terrain
/// (the renderer's ground, the minimap) know to refresh. Not game state.
int rtsTerrainEpoch(f3d.World world) => _terrainEpochs[world] ?? 0;
final Expando<int> _terrainEpochs = Expando<int>('rtsTerrainEpoch');

/// Take up to [amount] from tile [t]'s stock; returns what was taken. A tile
/// emptied this way turns to grass: the trees are felled, the rock dug out.
int rtsDeplete(f3d.World world, RtsTile t, int amount) {
  final take = math.min<int>(amount, t.stock);
  t.stock -= take;
  if (t.stock <= 0 && t.terrain != TerrainType.grass) {
    t
      ..stock = 0
      ..terrain = TerrainType.grass;
    _terrainEpochs[world] = rtsTerrainEpoch(world) + 1;
  }
  return take;
}

/// A placed building (mutable gameplay state).
class RtsBuilding implements f3d.Component {
  RtsBuilding({
    required this.owner,
    required this.kind,
    required this.hp,
    required this.maxHp,
    required this.defense,
    required this.buildTicksLeft,
    required this.x,
    required this.z,
  });

  final int owner;
  final int kind; // BuildingKind
  int hp;
  final int maxHp;
  final int defense;
  int buildTicksLeft;
  final int x;
  final int z;

  /// Ticks until this building next yields its [BuildingDef.rate]. Drives
  /// [RtsEconomySystem] deterministically (0 = ready to produce this tick).
  int productionCooldown = 0;

  /// Ticks until this building's gold upkeep is next drained (see
  /// [RtsUpkeepSystem]). 0 = ready to pay upkeep this tick.
  int upkeepCooldown = 0;

  /// Garrisoned unit entity ids (owner-checked by [RtsGarrisonSystem]).
  /// Units here are hidden from the field and fire arrows at nearby enemies.
  final Set<int> garrison = <int>{};

  /// Villagers at work on this building this tick (builders on a site,
  /// workers on a producer). Derived each tick by [RtsWorkSystem], so it is
  /// never saved.
  int crew = 0;

  /// The resource tiles its on-site workers are harvesting this tick (one
  /// entry per worker; see [GameContent.sourceOf]). Derived like [crew].
  final List<RtsTile> harvest = <RtsTile>[];

  /// True when a producer that harvests has nothing left within reach
  /// ([GameContent.gatherReach]). Derived each tick, never saved.
  bool exhausted = false;

  /// [rtsTerrainEpoch] at which [exhausted] was last worked out.
  int exhaustedEpoch = -1;

  bool get isComplete => buildTicksLeft <= 0;
}

/// A unit (mutable gameplay state).
class RtsUnit implements f3d.Component {
  RtsUnit({
    required this.owner,
    required this.kind,
    required this.hp,
    required this.attack,
    required this.speed,
    required this.attackCooldown,
    this.tileX = 0,
    this.tileZ = 0,
  });

  /// Owner player id. Mutable so boarding (M46) can capture an enemy ship
  /// and flip its crew to the captor's side.
  int owner;
  final int kind; // UnitKind
  int hp;
  final int attack;
  final int speed; // tiles per tick
  int attackCooldown;

  int? tileX;
  int? tileZ;
  int? destX;
  int? destZ;

  /// Ticks left before this unit may take its next tile step (see
  /// [GameContent.ticksPerStep]).
  int stepWait = 0;

  /// Enemy unit this soldier is chasing on its own (see
  /// [GameContent.aggroRange]); null when idle or following orders.
  int? chase;

  /// Building entity this villager is building or working (see
  /// [RtsWorkSystem]); null when idle.
  int? job;

  /// The resource tile this villager is harvesting for its [job] (trees for
  /// a lumber camp, rock for a quarry, ...); null when its job has none.
  int? srcX;
  int? srcZ;

  /// True once the player has moved this villager by hand: it then stays put
  /// instead of taking work on its own, until it is given a job again.
  bool manual = false;

  /// Whether this unit's kind is water-only (a naval unit that sails on
  /// coast tiles and refuses land). True for the Trireme (M43).
  bool get waterOnlyDef =>
      GameContent.unit(kind)?.waterOnly ?? false;
}

/// An in-progress research at the academy.
class RtsResearch implements f3d.Component {
  RtsResearch({
    required this.owner,
    required this.tier,
    required this.ticksLeft,
  });

  final int owner;
  final int tier;
  int ticksLeft;
}

/// Add a player ([id], [color]) to the world and return its entity id.
int rtsAddPlayer(f3d.World world, int id, int color) {
  final e = world.spawn();
  world.addComponent(e, RtsPlayer(id: id, color: color));
  return e;
}

/// Garrison friendly unit [unitId] into the building at tile (x,z) for
/// [playerId]. Requires a completed garrison-capable building owned by the
/// player, an available garrison slot, and the unit to be the player's own.
/// Returns the building entity id, or null when not garrisonable.
int? rtsGarrisonUnit(
    f3d.World world, int playerId, int unitId, int x, int z) {
  final u = world.componentOf<RtsUnit>(unitId);
  if (u == null || u.owner != playerId) return null;
  final tile = _tile(world, x, z);
  if (tile == null || tile.occupant == null) return null;
  final b = world.componentOf<RtsBuilding>(tile.occupant!);
  if (b == null || b.owner != playerId || !b.isComplete) return null;
  final def = GameContent.building(b.kind);
  if (def == null || def.garrison <= 0) return null;
  if (b.garrison.length >= def.garrison) return null;
  // A unit already garrisoned elsewhere cannot re-enter; clear its field
  // destination so it stops stepping once hidden.
  if (_isGarrisoned(world, unitId)) return null;
  b.garrison.add(unitId);
  u.destX = null;
  u.destZ = null;
  return tile.occupant;
}

/// Ungarrison friendly unit [unitId] from the building at tile (x,z) for
/// [playerId], releasing it back onto the field at the building's tile.
/// Returns the unit entity id, or null when not ungarrisonable.
int? rtsUngarrisonUnit(
    f3d.World world, int playerId, int unitId, int x, int z) {
  final u = world.componentOf<RtsUnit>(unitId);
  if (u == null || u.owner != playerId) return null;
  final tile = _tile(world, x, z);
  if (tile == null || tile.occupant == null) return null;
  final b = world.componentOf<RtsBuilding>(tile.occupant!);
  if (b == null || b.owner != playerId || !b.isComplete) return null;
  if (!b.garrison.remove(unitId)) return null;
  // Release the unit onto the tile next to the building.
  u.tileX = b.x;
  u.tileZ = b.z;
  return unitId;
}

/// True when [unitId] is currently garrisoned inside any building.
bool _isGarrisoned(f3d.World world, int unitId) {
  for (final e in world.query<RtsBuilding>()) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b != null && b.garrison.contains(unitId)) return true;
  }
  return false;
}

/// Place building [kind] for [playerId] at tile (x,z).
/// Returns the entity id, or null when not buildable.
int? rtsPlaceBuilding(f3d.World world, int playerId, int kind, int x, int z) {
  final p = _player(world, playerId);
  if (p == null) return null;
  final def = GameContent.building(kind);
  if (def == null) return null;
  if (!p.canAfford(def.cost)) return null;
  // Research gate: buildings that require a research tier (e.g. the Stable
  // at tier 1) cannot be placed until that tier is completed.
  if (p.researchTier < def.requiresResearch) return null;

  // M47 naval production: a dock (shipyard) must sit on or next to water —
  // an inland dock can't launch ships.
  if (kind == BuildingKind.dock && !_coastal(world, x, z)) return null;
  // ...and it must touch land too: a dock is where shore meets sea, not a
  // platform out in open water that nothing on foot can reach.
  if (kind == BuildingKind.dock && !_touchesLand(world, x, z)) return null;

  final tile = _tileOrCreate(world, x, z);
  if (tile.occupant != null) return null;

  p.pay(def.cost);
  final e = world.spawn();
  world.addComponent(e, RtsBuilding(
    owner: playerId,
    kind: kind,
    hp: def.hp,
    maxHp: def.hp,
    defense: def.defense,
    buildTicksLeft: GameContent.buildTicksFor(def),
    x: x,
    z: z,
  ));
  tile.occupant = e;
  return e;
}

/// Demolish the building the issuing player owns at tile (x,z).
/// Returns the destroyed entity id, or null when no own building is there.
int? rtsDestroyBuilding(f3d.World world, int playerId, int x, int z) {
  final tile = _tile(world, x, z);
  if (tile == null || tile.occupant == null) return null;
  final b = world.componentOf<RtsBuilding>(tile.occupant!);
  if (b == null || b.owner != playerId) return null;
  final e = tile.occupant!;
  tile.occupant = null;
  world.despawn(e);
  return e;
}

/// Train unit [kind] for [playerId] at tile (x,z).
/// Requires a completed barracks on that tile and population headroom.
/// Returns the entity id, or null when not trainable.
int? rtsTrainUnit(f3d.World world, int playerId, int kind, int x, int z) {
  final p = _player(world, playerId);
  if (p == null) return null;
  final def = GameContent.unit(kind);
  if (def == null) return null;
  if (p.population >= p.populationCap) return null;
  if (!p.canAfford(def.cost)) return null;
  // Research gate: a unit that requires a research tier (e.g. Cavalry at
  // tier 2) cannot be trained until that tier is completed.
  if (p.researchTier < def.requiresResearch) return null;

  final tile = _tileOrCreate(world, x, z);
  final bEnt = tile.occupant;
  if (bEnt == null) return null;
  final b = world.componentOf<RtsBuilding>(bEnt);
  // The unit trains from the building [def.trainedAt] names (town center,
  // barracks, stable, armory, siege workshop, or dock), not a hardcoded
  // barracks. The building must be the player's own — a player cannot
  // train from an enemy Dock.
    if (b == null || !b.isComplete || b.owner != playerId || b.kind != def.trainedAt) return null;

  // M47 naval production: a trireme is launched from a dock that touches
  // water — an inland dockyard can't put ships to sea.
  if (kind == UnitKind.trireme && !_coastal(world, x, z)) return null;

  p.pay(def.cost);
  p.population += 1;
  final e = world.spawn();
  world.addComponent(e, RtsUnit(
    owner: playerId,
    kind: kind,
    hp: def.hp,
    attack: def.attack,
    speed: def.speed,
    attackCooldown: 0,
    tileX: x,
    tileZ: z,
  ));
  // The tile stays occupied by the training building: a unit must not take
  // it over, or the building could never train again or be demolished.
  return e;
}

/// Move unit [unitId] for [playerId] toward tile (x, z).
/// The unit steps deterministically via [RtsUnitSystem].
/// Returns the unit entity id, or null when not movable.
int? rtsMoveUnit(f3d.World world, int playerId, int unitId, int x, int z) {
  final u = world.componentOf<RtsUnit>(unitId);
  if (u == null || u.owner != playerId) return null;
  u.destX = x;
  u.destZ = z;
  u.chase = null;
  if (u.kind == UnitKind.villager) {
    u.job = null;
    u.manual = true;
  }
  return unitId;
}

/// Send villager [unitId] (owned by [playerId]) to build or work the
/// player's building at tile (x, z). The building must still be going up,
/// or be a producer with a free work slot. Returns the unit id, or null.
int? rtsAssignWork(f3d.World world, int playerId, int unitId, int x, int z) {
  final u = world.componentOf<RtsUnit>(unitId);
  if (u == null || u.owner != playerId || u.kind != UnitKind.villager) {
    return null;
  }
  final e = _buildingAt(world, x, z);
  if (e == null) return null;
  final b = world.componentOf<RtsBuilding>(e)!;
  if (b.owner != playerId) return null;
  // Nothing left to harvest: there is no work there.
  if (b.isComplete && GameContent.villagerWork &&
      !rtsHasSourceNear(world, b.kind, b.x, b.z)) {
    return null;
  }
  final cap = _workSlots(b);
  if (cap == 0) return null;
  var taken = 0;
  for (final o in world.query<RtsUnit>()) {
    if (o == unitId) continue;
    final v = world.componentOf<RtsUnit>(o);
    if (v != null && v.job == e) taken++;
  }
  if (taken >= cap) return null;
  u
    ..job = e
    ..manual = false
    ..chase = null
    ..destX = null
    ..destZ = null;
  return unitId;
}

/// How many villagers can be at work on [b]: builders while it is going up,
/// workers once a producer is complete, else 0.
int _workSlots(RtsBuilding b) {
  if (!b.isComplete) return GameContent.maxBuilders;
  return GameContent.building(b.kind)?.workers ?? 0;
}

/// Order unit [attackerId] (owned by [playerId]) to engage [targetId].
/// The target may be an enemy unit or an enemy building (siege). Moves the
/// attacker toward the target so [RtsCombatSystem] engages it.
/// Returns the attacker entity id, or null when the order is invalid.
int? rtsAttack(f3d.World world, int playerId, int attackerId, int targetId) {
  final a = world.componentOf<RtsUnit>(attackerId);
  if (a == null || a.owner != playerId) return null;
  final int tx, tz;
  final t = world.componentOf<RtsUnit>(targetId);
  if (t != null) {
    if (t.owner == playerId) return null;
    tx = t.tileX ?? 0;
    tz = t.tileZ ?? 0;
  } else {
    // Building target (siege).
    final b = world.componentOf<RtsBuilding>(targetId);
    if (b == null || b.owner == playerId) return null;
    tx = b.x;
    tz = b.z;
  }
  // Head for the free tile beside the target nearest the attacker: units
  // only strike from a neighbouring tile, never from the target's own tile.
  final spot = _besideSpot(world, a, tx, tz);
  a
    ..destX = spot.$1
    ..destZ = spot.$2
    ..chase = null;
  if (a.kind == UnitKind.villager) {
    a
      ..job = null
      ..manual = true;
  }
  return attackerId;
}

/// The passable, building-free tile next to (x, z) nearest unit [u], or
/// (x, z) itself when every neighbour is blocked.
(int, int) _besideSpot(f3d.World world, RtsUnit u, int x, int z) {
  final ux = u.tileX ?? 0, uz = u.tileZ ?? 0;
  if (math.max((ux - x).abs(), (uz - z).abs()) == 1) return (ux, uz);
  (int, int)? spot;
  var best = 1 << 30;
  for (int ox = -1; ox <= 1; ox++) {
    for (int oz = -1; oz <= 1; oz++) {
      if (ox == 0 && oz == 0) continue;
      final nx = x + ox, nz = z + oz;
      if (nx < 0 || nz < 0) continue;
      if (!_passableTerrain(world, nx, nz, u)) continue;
      if (_buildingAt(world, nx, nz) != null) continue;
      final d = (nx - ux).abs() + (nz - uz).abs();
      if (d < best) {
        best = d;
        spot = (nx, nz);
      }
    }
  }
  return spot ?? (x, z);
}

/// Research ticks saved per research when the player owns a completed
/// Academy (M40). The Academy's gameplay effect: scholars speed up research,
/// so each research started at a completed Academy takes `kAcademyResearchBonus`
/// fewer ticks. The bonus is applied once at creation time, so the saved
/// ticks are baked into [RtsResearch.ticksLeft] and serialize exactly.
const int kAcademyResearchBonus = 10;

/// Begin research of [tier] for [playerId]; returns the entity id or null.
int? rtsResearch(f3d.World world, int playerId, int tier) {
  final p = _player(world, playerId);
  if (p == null) return null;
  final def = GameContent.researchDef(tier);
  if (def == null) return null;
  // Already known, or already being studied: don't charge for it again.
  if (tier <= p.researchTier) return null;
  for (final e in world.query<RtsResearch>()) {
    final r = world.componentOf<RtsResearch>(e);
    if (r != null && r.owner == playerId && r.tier == tier) return null;
  }
  if (!p.canAfford(def.cost)) return null;

  // M40 Academy bonus: a completed, player-owned Academy speeds research by
  // a fixed number of ticks. The reduction is applied up front so the
  // remaining [RtsResearch.ticksLeft] is deterministic and serialized.
  var ticksLeft = def.ticks;
  if (_hasCompletedBuilding(world, playerId, BuildingKind.academy)) {
    ticksLeft -= kAcademyResearchBonus;
    if (ticksLeft < 0) ticksLeft = 0;
  }

  p.pay(def.cost);
  final e = world.spawn();
  world.addComponent(e, RtsResearch(
    owner: playerId,
    tier: tier,
    ticksLeft: ticksLeft,
  ));
  return e;
}

/// Gold cost to pick an Academy specialization (M42).
const int kSpecializeCost = 40;

/// Academy specialization ids (match [RtsPlayer.specialization]).
class Specialization {
  static const int none = 0;
  static const int economy = 1;
  static const int military = 2;
}

/// Pick Academy specialization [spec] for [playerId]; returns true when set.
/// Requires a completed, player-owned Academy, an unused specialization, and
/// enough gold. The chosen spec is a single int on [RtsPlayer], so it
/// serializes exactly (deterministic, no new state elsewhere).
bool rtsSpecialize(f3d.World world, int playerId, int spec) {
  final p = _player(world, playerId);
  if (p == null) return false;
  if (p.specialization != Specialization.none) return false;
  if (spec != Specialization.economy && spec != Specialization.military) {
    return false;
  }
  if (p.gold < kSpecializeCost) return false;
  if (!_hasCompletedBuilding(world, playerId, BuildingKind.academy)) {
    return false;
  }
  p.gold -= kSpecializeCost;
  p.specialization = spec;
  return true;
}

/// Every entity that is not a map tile (players, buildings, units,
/// research), in entity order. Systems walk this instead of the whole world:
/// the 4096 tiles are most of the entities and none of the action. Cached
/// until the world changes; a returned list is never modified afterwards, so
/// it is safe to iterate while despawning.
List<int> rtsActors(f3d.World world) {
  final idx = _actorIndex[world] ??= _ActorIndex();
  if (idx.version != world.version) {
    idx.list = <int>[
      for (final e in world.entities)
        if (world.componentOf<RtsTile>(e) == null) e,
    ];
    idx.version = world.version;
  }
  return idx.list;
}

class _ActorIndex {
  int version = -1;
  List<int> list = const <int>[];
}

final Expando<_ActorIndex> _actorIndex = Expando<_ActorIndex>('rtsActors');

/// Victory check — returns the winning player id, or null when none.
int? rtsCheckVictory(f3d.World world, int playerCount) {
  final players = _players(world);
  // Elimination: if only one player remains alive, they win.
  final alive = players.where((p) => p.alive).toList();
  if (alive.length == 1 && players.length > 1) return alive.first.id;
  // Kill-goal victory.
  for (final p in players) {
    if (p.kills >= kVictoryKills) return p.id;
  }
  return null;
}

/// Victory kill threshold (M2 objective).
const int kVictoryKills = 20;

/// Trade conversion rate at a completed Market (M39). Converting `amount`
/// units of a resource costs `amount * kTradeRate` of the source and yields
/// `amount` of the target — a lossy exchange that lets a player turn surplus
/// (e.g. food/wood) into scarcer resources (e.g. gold/marble). The rate is a
/// compile-time constant so every client + the authoritative server resolve
/// the same trade identically.
const int kTradeRate = 2;

/// Sea trade conversion rate at a completed coastal Dock (M45). Sea trade
/// carries bulk at **par** (1:1) — no loss — so a coastal Dock is a strictly
/// better resource exchange than a land Market (which converts at
/// [kTradeRate] = 2:1). The 1:1 rate is a compile-time constant so every
/// client + the authoritative server resolve the same sea trade identically.
const int kSeaTradeRate = 1;

/// True when tile (x,z) is coast (water) or orthogonally adjacent to a coast
/// tile, so a building there can reach the sea. Shared by [rtsSeaTrade].
bool _coastal(f3d.World world, int x, int z) {
  final t = _tile(world, x, z);
  if (t != null && t.terrain == TerrainType.coast) return true;
  const offsets = <(int, int)>[(1, 0), (0, 1), (-1, 0), (0, -1)];
  for (final (ox, oz) in offsets) {
    final n = _tile(world, x + ox, z + oz);
    if (n != null && n.terrain == TerrainType.coast) return true;
  }
  return false;
}

/// True when tile (x,z) is land or has a land tile orthogonally beside it.
/// Neighbors must be real tiles: beyond the edge of the map there is no shore.
/// True when (x, z) is a legal Dock site by terrain: on or beside water and
/// touching land. Occupancy and cost are not checked.
bool rtsDockSiteOk(f3d.World world, int x, int z) =>
    _coastal(world, x, z) && _touchesLand(world, x, z);

bool _touchesLand(f3d.World world, int x, int z) {
  // The site itself: an unmapped tile is created as grass when built on.
  final own = _tile(world, x, z);
  if (own == null || own.terrain != TerrainType.coast) return true;
  const offsets = <(int, int)>[(1, 0), (0, 1), (-1, 0), (0, -1)];
  for (final (ox, oz) in offsets) {
    final n = _tile(world, x + ox, z + oz);
    if (n != null && n.terrain != TerrainType.coast) return true;
  }
  return false;
}

/// Sea-trade [amount] units of resource [from] into resource [to] for
/// [playerId] at a completed, owned Dock that sits on or orthogonally adjacent
/// to a coast (water) tile.
///
/// Requires the player to own a completed Dock that is coastal, distinct
/// resources, a positive amount, and enough [from] on hand to cover
/// `amount * [kSeaTradeRate]`. On success debits the source and credits the
/// target. Returns true when the sea trade happened, false otherwise.
bool rtsSeaTrade(f3d.World world, int playerId, RtsResource from,
    RtsResource to, int amount) {
  if (from == to || amount <= 0) return false;
  final p = _player(world, playerId);
  if (p == null) return false;
  // A completed, owned Dock that is coastal is required to sea-trade.
  var hasCoastalDock = false;
  for (final e in world.query<RtsBuilding>()) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b == null || b.owner != playerId || !b.isComplete) continue;
    if (b.kind != BuildingKind.dock) continue;
    if (_coastal(world, b.x, b.z)) {
      hasCoastalDock = true;
      break;
    }
  }
  if (!hasCoastalDock) return false;

  final cost = amount * kSeaTradeRate;
  if (p.resource(from) < cost) return false;
  p.credit(from, -cost);
  p.credit(to, amount);
  return true;
}

/// Trade [amount] units of resource [from] into resource [to] for [playerId]
/// at a completed Market the player owns.
///
/// Requires a completed, player-owned Market on the map, distinct resources,
/// a positive amount, and enough [from] on hand to cover `amount *
/// [kTradeRate]`. On success debits the source and credits the target.
/// Returns true when the trade happened, false otherwise.
bool rtsTrade(f3d.World world, int playerId, RtsResource from,
    RtsResource to, int amount) {
  if (from == to || amount <= 0) return false;
  final p = _player(world, playerId);
  if (p == null) return false;
  // A completed Market owned by the player is required to trade.
  var hasMarket = false;
  for (final e in world.query<RtsBuilding>()) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b == null || b.owner != playerId || !b.isComplete) continue;
    if (b.kind == BuildingKind.market) {
      hasMarket = true;
      break;
    }
  }
  if (!hasMarket) return false;

  final cost = amount * kTradeRate;
  if (p.resource(from) < cost) return false;
  p.credit(from, -cost);
  p.credit(to, amount);
  return true;
}

// --- systems --------------------------------------------------------------

/// Work system (when [GameContent.villagerWork] is on) — villagers build
/// and work the economy.
///
/// Each tick:
///   * jobs that no longer make sense are dropped (building gone or captured,
///     a finished non-producer, more hands than slots),
///   * a construction site with nobody on it pulls the nearest villager off
///     a producer, so placing a building always gets it started,
///   * idle villagers (not ones the player parked by hand) take the nearest
///     site with room, else a producer of whatever resource their owner has
///     least of,
///   * villagers walk to a spot beside their job, and those standing there
///     are counted into [RtsBuilding.crew] for the construction and economy
///     systems.
class RtsWorkSystem extends f3d.System {
  RtsWorkSystem();

  /// Farmers a town of [population] needs to stay fed, with one to spare.
  static int farmersNeeded(int population) {
    final farm = GameContent.building(BuildingKind.farm)!;
    final perFarmer = farm.rate * RtsPopulationSystem.mealIntervals;
    return (population + perFarmer - 1) ~/ perFarmer + 1;
  }

  @override
  void update(f3d.World world, double dt) {
    if (!GameContent.villagerWork) return;
    final blds = <int, RtsBuilding>{};
    final garrisoned = <int>{};
    final epoch = rtsTerrainEpoch(world);
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null) continue;
      b.crew = 0;
      b.harvest.clear();
      if (b.exhaustedEpoch != epoch) {
        final src = GameContent.sourceOf(b.kind);
        b
          ..exhausted = src != null && _nearestSource(world, b, src, b.x, b.z) == null
          ..exhaustedEpoch = epoch;
      }
      blds[e] = b;
      garrisoned.addAll(b.garrison);
    }
    final vills = <(int, RtsUnit)>[];
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u == null || u.kind != UnitKind.villager) continue;
      if (garrisoned.contains(e)) continue;
      vills.add((e, u));
    }
    if (vills.isEmpty) return;

    // Drop stale jobs and count claims per building.
    final claims = <int, int>{};
    for (final (_, u) in vills) {
      final j = u.job;
      if (j == null) continue;
      final b = blds[j];
      // A producer with nothing left to harvest lets its workers go.
      if (b == null || b.owner != u.owner || (b.isComplete && b.exhausted)) {
        u
          ..job = null
          ..srcX = null
          ..srcZ = null;
        continue;
      }
      final n = claims[j] ?? 0;
      if (n >= _workSlots(b)) {
        u.job = null;
        continue;
      }
      claims[j] = n + 1;
    }

    int dist(RtsUnit u, RtsBuilding b) => math.max(
        ((u.tileX ?? 0) - b.x).abs(), ((u.tileZ ?? 0) - b.z).abs());

    // An unstaffed site pulls the nearest villager working a producer.
    for (final MapEntry(key: e, value: b) in blds.entries) {
      if (b.isComplete || (claims[e] ?? 0) > 0) continue;
      RtsUnit? best;
      var bestD = 1 << 30;
      for (final (_, u) in vills) {
        if (u.owner != b.owner || u.manual) continue;
        final j = u.job;
        if (j != null && !(blds[j]?.isComplete ?? false)) continue;
        final d = dist(u, b);
        if (d < bestD) {
          bestD = d;
          best = u;
        }
      }
      if (best == null) continue;
      if (best.job case final old?) claims[old] = (claims[old] ?? 1) - 1;
      best
        ..job = e
        ..destX = null
        ..destZ = null;
      claims[e] = 1;
    }

    // Idle villagers find work: a site with room first, else a producer.
    // Producers are shared out so every resource gets hands, with farms
    // first whenever there are too few farmers to feed the town.
    final hands = <(int, RtsResource), int>{};
    for (final MapEntry(key: j, value: n) in claims.entries) {
      final b = blds[j]!;
      if (!b.isComplete) continue;
      final def = GameContent.building(b.kind);
      if (def == null || def.workers == 0) continue;
      final k = (b.owner, def.production);
      hands[k] = (hands[k] ?? 0) + n;
    }
    for (final (_, u) in vills) {
      if (u.job != null || u.manual || u.destX != null) continue;
      final p = _player(world, u.owner);
      int? pick;
      var bestD = 1 << 30;
      for (final MapEntry(key: e, value: b) in blds.entries) {
        if (b.owner != u.owner || b.isComplete) continue;
        if ((claims[e] ?? 0) >= GameContent.maxBuilders) continue;
        final d = dist(u, b);
        if (d < bestD) {
          bestD = d;
          pick = e;
        }
      }
      if (pick == null) {
        final farmers = hands[(u.owner, RtsResource.food)] ?? 0;
        final hungry = farmers < farmersNeeded(p?.population ?? 0);
        var bestRank = 1 << 30;
        for (final MapEntry(key: e, value: b) in blds.entries) {
          if (b.owner != u.owner || !b.isComplete) continue;
          final def = GameContent.building(b.kind);
          if (def == null || def.workers == 0 || b.exhausted) continue;
          if ((claims[e] ?? 0) >= def.workers) continue;
          final res = def.production;
          // Rank: farms first when hungry, then the resource with the fewest
          // hands, then the lowest stock; nearest building breaks ties.
          final rank = (hungry && res == RtsResource.food ? 0 : 1) *
                  1000000 +
              (hands[(u.owner, res)] ?? 0) * 10000 +
              math.min<int>(9999, p?.resource(res) ?? 0);
          final d = dist(u, b);
          if (rank < bestRank || (rank == bestRank && d < bestD)) {
            bestRank = rank;
            bestD = d;
            pick = e;
          }
        }
        if (pick != null) {
          final res = GameContent.building(blds[pick]!.kind)!.production;
          hands[(u.owner, res)] = (hands[(u.owner, res)] ?? 0) + 1;
        }
      }
      if (pick == null) continue;
      u.job = pick;
      claims[pick] = (claims[pick] ?? 0) + 1;
    }

    // Walk to the job; count the ones on site. A worker on a producer that
    // harvests goes out to its own resource tile instead (see below).
    final slot = <int, int>{};
    final tileClaims = <int, int>{};
    for (final (_, u) in vills) {
      if (u.job == null || u.srcX == null) continue;
      final k = _tileKey(u.srcX!, u.srcZ!);
      tileClaims[k] = (tileClaims[k] ?? 0) + 1;
    }
    for (final (_, u) in vills) {
      final j = u.job;
      if (j == null) {
        u
          ..srcX = null
          ..srcZ = null;
        continue;
      }
      final b = blds[j]!;
      final src = b.isComplete ? GameContent.sourceOf(b.kind) : null;
      if (src != null) {
        _harvestAt(world, u, b, src, tileClaims);
        continue;
      }
      u
        ..srcX = null
        ..srcZ = null;
      final k = slot[j] ?? 0;
      slot[j] = k + 1;
      if (dist(u, b) <= 1 && u.destX == null) {
        b.crew++;
        continue;
      }
      if (u.destX == null) {
        final (sx, sz) = _workSpot(world, b, k);
        u
          ..destX = sx
          ..destZ = sz
          ..chase = null;
      }
    }
  }

  /// A worker on producer [b], which harvests [src] terrain: keep it on a
  /// stocked tile within reach (taking a fresh one, least-worked first, when
  /// its tile is used up), walk it beside that tile, and count it into [b]'s
  /// crew and harvest once it is there.
  void _harvestAt(f3d.World world, RtsUnit u, RtsBuilding b,
      TerrainType src, Map<int, int> tileClaims) {
    var t = u.srcX == null ? null : rtsTileAt(world, u.srcX!, u.srcZ!);
    final ok = t != null &&
        t.terrain == src &&
        t.stock > 0 &&
        t.occupant == null &&
        math.max((t.x - b.x).abs(), (t.z - b.z).abs()) <=
            GameContent.gatherReach;
    if (!ok) {
      if (u.srcX != null) {
        final old = _tileKey(u.srcX!, u.srcZ!);
        tileClaims[old] = (tileClaims[old] ?? 1) - 1;
      }
      t = _nearestSource(world, b, src, u.tileX ?? b.x, u.tileZ ?? b.z,
          claims: tileClaims);
      if (t == null) {
        u
          ..job = null
          ..srcX = null
          ..srcZ = null;
        return;
      }
      final k = _tileKey(t.x, t.z);
      tileClaims[k] = (tileClaims[k] ?? 0) + 1;
      u
        ..srcX = t.x
        ..srcZ = t.z
        ..destX = null
        ..destZ = null;
    }
    final ux = u.tileX ?? b.x, uz = u.tileZ ?? b.z;
    if (math.max((ux - t.x).abs(), (uz - t.z).abs()) <= 1 && u.destX == null) {
      b
        ..crew += 1
        ..harvest.add(t);
      return;
    }
    if (u.destX == null) {
      final (sx, sz) = _besideTile(world, t, ux, uz, b);
      u
        ..destX = sx
        ..destZ = sz
        ..chase = null;
    }
  }

  /// The land tile beside [t] nearest to (fromX, fromZ) that no building
  /// stands on ([t] itself when there is none): where a woodcutter or miner
  /// stands to work it. Spots right next to its own building [b] come last,
  /// so the worker is plainly out at the tree or rock, not at the camp.
  (int, int) _besideTile(
      f3d.World world, RtsTile t, int fromX, int fromZ, RtsBuilding b) {
    (int, int)? best;
    var bestD = 1 << 30;
    for (int ox = -1; ox <= 1; ox++) {
      for (int oz = -1; oz <= 1; oz++) {
        if (ox == 0 && oz == 0) continue;
        final x = t.x + ox, z = t.z + oz;
        final n = rtsTileAt(world, x, z);
        if (n == null || n.terrain == TerrainType.coast || n.occupant != null) {
          continue;
        }
        final nearB = math.max((x - b.x).abs(), (z - b.z).abs()) <= 1;
        final d = math.max((x - fromX).abs(), (z - fromZ).abs()) +
            (nearB ? 100 : 0);
        if (d < bestD) {
          bestD = d;
          best = (x, z);
        }
      }
    }
    return best ?? (t.x, t.z);
  }

  /// The [k]th free land tile around [b] (its own tile when none is free),
  /// so a crew spreads out around its building.
  (int, int) _workSpot(f3d.World world, RtsBuilding b, int k) {
    const ring = <(int, int)>[
      (0, 1), (1, 0), (0, -1), (-1, 0), (1, 1), (-1, 1), (1, -1), (-1, -1),
    ];
    final free = <(int, int)>[];
    for (final (ox, oz) in ring) {
      final t = rtsTileAt(world, b.x + ox, b.z + oz);
      if (t == null || t.terrain == TerrainType.coast || t.occupant != null) {
        continue;
      }
      free.add((t.x, t.z));
    }
    if (free.isEmpty) return (b.x, b.z);
    return free[k % free.length];
  }
}

/// Construction system — unfinished buildings tick toward completion.
class RtsConstructionSystem extends f3d.System {
  RtsConstructionSystem();

  @override
  void update(f3d.World world, double dt) {
    final crewed = GameContent.villagerWork;
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.buildTicksLeft > 0) {
        // With villager work on, a site only rises while villagers build it,
        // faster with more hands.
        b.buildTicksLeft -= crewed
            ? math.min(b.crew, GameContent.maxBuilders)
            : 1;
        if (b.buildTicksLeft < 0) b.buildTicksLeft = 0;
      }
    }
  }
}

/// Research system — in-progress research ticks toward completion.
class RtsResearchSystem extends f3d.System {
  RtsResearchSystem();

  @override
  void update(f3d.World world, double dt) {
    for (final e in world.query<RtsResearch>()) {
      final r = world.componentOf<RtsResearch>(e);
      if (r == null) continue;
      if (r.ticksLeft > 0) {
        r.ticksLeft -= 1;
      }
      if (r.ticksLeft <= 0) {
        final p = _player(world, r.owner);
        if (p != null && r.tier > p.researchTier) {
          p.researchTier = r.tier;
        }
        // Finished: remove the study so it doesn't linger in the world.
        world.despawn(e);
      }
    }
  }
}

/// Economy/production system — completed production buildings yield their
/// resource to their owner on a fixed cadence.
///
/// Each completed producer ticks [RtsBuilding.productionCooldown] down; when
/// it reaches 0 it credits [BuildingDef.rate] of its [BuildingDef.production]
/// to the owning [RtsPlayer] and resets the cooldown. The interval is a
/// compile-time constant so every client + the authoritative server produce
/// identical income at identical ticks — pure deterministic data, no IO.
class RtsEconomySystem extends f3d.System {
  RtsEconomySystem();

  /// Ticks between production yields. Tuned so producers pay for themselves:
  /// a farm (cost 15 wood, rate 3 food) breaks even in ~5 intervals at 20 tps.
  static const int kProductionInterval = 20;

  @override
  void update(f3d.World world, double dt) {
    // Recompute income (sum of rates across completed producers) once per
    // tick so destroy/construction immediately updates the HUD readout.
    final incomes = <int, int>{};
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || !b.isComplete) continue;
      final def = GameContent.building(b.kind);
      if (def == null || def.rate <= 0) continue;
      final p = _player(world, b.owner);
      // M42 Economy specialization: each completed producer yields +1 extra
      // per interval for an economy-specialized owner (and the income readout
      // reflects it too). Deterministic: specialization is serialized state.
      final bonus = p != null && p.specialization == Specialization.economy
          ? 1
          : 0;
      // With villager work on, each worker yields the full rate and an
      // unworked producer yields nothing.
      final hands = GameContent.villagerWork
          ? math.min(b.crew, def.workers)
          : 1;
      final yield_ = hands == 0 ? 0 : def.rate * hands + bonus;
      incomes[b.owner] = (incomes[b.owner] ?? 0) + yield_;

      if (b.productionCooldown > 0) {
        b.productionCooldown -= 1;
        continue;
      }
      b.productionCooldown = kProductionInterval - 1;
      if (p == null || yield_ == 0) continue;
      // Harvesters take their yield out of the tiles they work (each worker
      // its own), so trees and outcrops run out.
      if (GameContent.villagerWork &&
          GameContent.sourceOf(b.kind) != null) {
        var got = 0;
        for (final t in b.harvest.take(def.workers)) {
          got += rtsDeplete(world, t, def.rate);
        }
        if (got > 0) p.credit(def.production, got + bonus);
        continue;
      }
      p.credit(def.production, yield_);
    }
    for (final p in _players(world)) {
      p.income = incomes[p.id] ?? 0;
    }
  }
}

/// Population/food system — completed houses raise each player's population
/// cap, and citizens consume food on the production cadence.
///
/// Each tick the cap is recomputed as the sum of [BuildingDef.housing] across
/// completed houses. Citizens eat `kFoodPerCitizen` food per
/// [RtsEconomySystem.kProductionInterval]; when a player's food runs out,
/// they starve and lose population (down to 0) until food recovers.
class RtsPopulationSystem extends f3d.System {
  RtsPopulationSystem();

  /// Base population cap every player starts with (before houses).
  static const int kBaseCap = 10;

  /// Food consumed per citizen per production interval.
  static const int kFoodPerCitizen = 1;

  /// Population lost per production interval while starving.
  static const int kStarveLoss = 1;

  /// Production intervals between meals. With villager work on, food is
  /// farmed by hand, so a citizen eats once every 3 intervals (one farmer
  /// feeds nine); otherwise every interval.
  static int get mealIntervals => GameContent.villagerWork ? 3 : 1;

  @override
  void update(f3d.World world, double dt) {
    // Recompute cap from completed houses, and consume food on the interval.
    final caps = <int, int>{};
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || !b.isComplete) continue;
      final def = GameContent.building(b.kind);
      if (def == null) continue;
      caps[b.owner] = (caps[b.owner] ?? 0) + def.housing;
    }
    for (final p in _players(world)) {
      p.populationCap = kBaseCap + (caps[p.id] ?? 0);
      // Consume food once per production interval (aligned cadence).
      p.populationTick += 1;
      if (p.populationTick <
          RtsEconomySystem.kProductionInterval * mealIntervals) {
        continue;
      }
      p.populationTick = 0;
      if (p.population <= 0) continue;
      final need = p.population * kFoodPerCitizen;
      if (p.food >= need) {
        p.food -= need;
      } else {
        // Starvation: eat what food remains, then lose population.
        p.food = 0;
        p.population -= kStarveLoss;
        if (p.population < 0) p.population = 0;
      }
    }
  }
}

/// Unit system — units recover cooldown and step toward their destination.
/// Garrisoned units do not move (their destinations are cleared on entry).
///
/// A unit that steps toward a tile occupied by a **non-passable** building
/// (a defensive wall) stops just before it instead of entering that tile;
/// passable buildings (gates, and ordinary structures) let it through. This
/// makes walls real movement barriers while gates open them — deterministic
/// pure data, so every client + the authoritative server resolve the same way.
class RtsUnitSystem extends f3d.System {
  RtsUnitSystem();

  @override
  void update(f3d.World world, double dt) {
    final garrisoned = <int>{};
    final blocked = <int, bool>{}; // building entity -> non-passable?
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null) continue;
      garrisoned.addAll(b.garrison);
      final def = GameContent.building(b.kind);
      if (def != null && !def.passable) blocked[e] = true;
    }
    // Distance fields toward each destination, shared by every unit headed
    // there this tick (see [_pathStep]).
    final fields = <int, _Field>{};
    if (GameContent.aggroRange > 0) _autoEngage(world, garrisoned, blocked);
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u == null || garrisoned.contains(e)) continue;
      if (u.attackCooldown > 0) u.attackCooldown -= 1;
      if (u.destX != null && u.destZ != null) {
        final dx = u.destX!;
        final dz = u.destZ!;
        final cx = u.tileX ?? 0;
        final cz = u.tileZ ?? 0;
        if (cx == dx && cz == dz) {
          u.destX = null;
          u.destZ = null;
        } else if (u.stepWait > 0) {
          u.stepWait -= 1;
        } else {
          final sx = (dx - cx).sign, sz = (dz - cz).sign;
          // A tile can be entered unless a wall (non-passable building)
          // stands on it or its terrain is wrong for this unit (M43: ships
          // stay on water, land units stay off it).
          bool open(int x, int z) {
            final blocker = _buildingAt(world, x, z);
            if (blocker != null && blocked[blocker] == true) return false;
            return _passableTerrain(world, x, z, u);
          }

          // Step straight at the destination; when a diagonal step is blocked,
          // slide along whichever axis is open so a unit rounds the corner of
          // a wall or shoreline instead of freezing beside it. A unit walking
          // straight into a wall still stops at the perimeter.
          // Route around water (bays, lakes, a winding shore) with a
          // breadth-first distance field over terrain. Buildings are not
          // routed around: a wall in the way still stops the unit, so walled
          // perimeters keep their meaning. With no terrain route, fall back to
          // the straight-line step below.
          final routed = _pathStep(world, u, cx, cz, dx, dz, fields);
          int nx = routed?.$1 ?? cx + sx, nz = routed?.$2 ?? cz + sz;
          bool ok = open(nx, nz);
          if (routed == null && !ok && sx != 0 && sz != 0) {
            if (open(cx + sx, cz)) {
              nx = cx + sx;
              nz = cz;
              ok = true;
            } else if (open(cx, cz + sz)) {
              nx = cx;
              nz = cz + sz;
              ok = true;
            }
          }
          if (ok) {
            u.tileX = nx;
            u.tileZ = nz;
            u.stepWait = GameContent.ticksPerStep - 1;
          } else {
            u.destX = null;
            u.destZ = null;
          }
        }
      }
    }
  }
}

/// Combat system — units with cooldown 0 strike adjacent enemy units, or
/// adjacent enemy buildings (siege). Buildings have defense, so a unit's
/// attack is reduced by the building's defense; destroyed buildings are
/// despawned and free their tile. Garrisoned units are hidden from the field
/// and never participate in melee/siege.
///
/// M44 naval combat: melee respects terrain. A waterOnly ship may only ram
/// another ship — land units cannot melee ships at sea (they are safe from
/// beach strikes), and ships cannot board land units (they siege coastal
/// buildings instead). Ranged garrison arrows (see [RtsGarrisonSystem])
/// are the coastal defense that can still reach ships from shore towers.
///
/// M46 boarding: a ship grapples an adjacent crippled enemy ship (hp <= half
/// its max) that is also strictly weaker and captures it — ownership flips
/// to the captor and the crew is replaced at [kCaptureHpRatio] hp, so the
/// prize sails on instead of sinking. Healthy ships still ram (M44).
class RtsCombatSystem extends f3d.System {
  RtsCombatSystem();

  /// Ticks a unit must wait after striking before it can strike again.
  static const int kAttackCooldown = 15;

  /// Boarding (M46): a ship whose hp is at or below this fraction of its max
  /// is crippled and can be captured by an adjacent enemy ship instead of
  /// sunk. Healthy ships still ram each other (M44).
  static const double kBoardThreshold = 0.5;

  /// HP a captured ship is restored to (M46): a boarding party replaces the
  /// captured crew, so the prize ship sails on at half health under the
  /// captor's flag.
  static const int kCaptureHpRatio = 50;

  @override
  void update(f3d.World world, double dt) {
    final garrisoned = <int>{};
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) garrisoned.addAll(b.garrison);
    }
    final units = <int, RtsUnit>{};
    final buildings = <int, RtsBuilding>{};
    for (final e in rtsActors(world)) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && !garrisoned.contains(e)) units[e] = u;
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) buildings[e] = b;
    }

    // Nothing joins or leaves the field until the strikes are done, so the
    // lists are taken once rather than once per striker.
    final unitIds = units.keys.toList(growable: false);
    final unitList = units.values.toList(growable: false);
    final buildingIds = buildings.keys.toList(growable: false);
    final buildingList = buildings.values.toList(growable: false);

    final toKill = <int>[];
    final toRaze = <int>[];
    for (int i = 0; i < unitIds.length; i++) {
      final u = unitList[i];
      if (u.attackCooldown > 0) continue;

      // M42 Military specialization: +1 attack for every friendly unit whose
      // owner specialized in Military (applies to unit and siege strikes).
      final ownerP = _player(world, u.owner);
      final atkBonus = ownerP != null && ownerP.specialization == Specialization.military
          ? 1
          : 0;
      final effAttack = u.attack + atkBonus;

      // Strike an adjacent enemy unit first; otherwise an adjacent enemy
      // building (siege).
      int? targetEnt;
      RtsBuilding? targetBuilding;
      for (int j = 0; j < unitIds.length; j++) {
        if (j == i) continue;
        final t = unitList[j];
        if (t.owner == u.owner) continue;
        if (_adjacent(u, t) && _combatReachable(u, t)) {
          targetEnt = unitIds[j];
          break;
        }
      }
      if (targetEnt == null) {
        // No enemy unit in reach: look for an adjacent enemy building.
        final bx = u.tileX ?? 0;
        final bz = u.tileZ ?? 0;
        for (int j = 0; j < buildingIds.length; j++) {
          final b = buildingList[j];
          if (b.owner == u.owner) continue;
          if ((b.x - bx).abs() <= 1 && (b.z - bz).abs() <= 1) {
            targetEnt = buildingIds[j];
            targetBuilding = b;
            break;
          }
        }
      }
      if (targetEnt == null) continue;

      // M46 boarding: a ship grapples an adjacent crippled enemy ship and
      // captures it instead of sinking it. Both must be ships (waterOnly), the
      // target must be crippled (hp <= half its max) AND strictly weaker (lower
      // hp), so a boarding is a decisive capture rather than a mutual swap. On
      // capture the prize ship flips to the captor's flag and its crew is
      // replaced at [kCaptureHpRatio] hp; we skip the ram (the boarding party
      // replaces the crew instead of sinking the hull). Boarding only applies
      // to unit targets (a ship sieging a building still bombards it).
      if (targetBuilding == null) {
        final target = units[targetEnt]!;
        if (u.waterOnlyDef && target.waterOnlyDef) {
          final tMax = GameContent.unit(target.kind)?.hp ?? target.hp;
          final crippled = target.hp <= tMax * kBoardThreshold;
          final weaker = target.hp < u.hp;
          if (crippled && weaker) {
            target.owner = u.owner;
            target.hp = kCaptureHpRatio;
            u.attackCooldown = kAttackCooldown;
            continue;
          }
        }
      }

      if (targetBuilding != null) {
        // Siege: damage reduced by the building's defense.
        final dmg = (effAttack - targetBuilding.defense).clamp(1, effAttack);
        targetBuilding.hp -= dmg;
        u.attackCooldown = kAttackCooldown;
        if (targetBuilding.hp <= 0) {
          toRaze.add(targetEnt);
        }
        continue;
      }

      // Ram / melee strike: deal damage to the unit target and sink it if it
      // reaches zero. `target` is a unit here because targetBuilding is null.
      final targetU = units[targetEnt]!;
      targetU.hp -= effAttack;
      u.attackCooldown = kAttackCooldown;
      if (targetU.hp <= 0) {
        toKill.add(targetEnt);
        final attacker = _player(world, u.owner);
        if (attacker != null) attacker.kills += 1;
      }
    }

    // Several attackers can finish the same target on one tick, so each
    // casualty may be listed more than once: handle it only the first time.
    for (final e in toKill) {
      if (units.remove(e) == null) continue;
      world.despawn(e);
    }
    for (final e in toRaze) {
      final b = buildings.remove(e);
      if (b == null) continue;
      final tile = _tile(world, b.x, b.z);
      if (tile != null && tile.occupant == e) {
        tile.occupant = null;
      }
      world.despawn(e);
    }
  }
}

/// Garrison system — garrisoned units in a completed garrison-capable
/// building fire arrows at nearby enemy units. Each garrisoned unit draws a
/// ranged attack on its own cooldown cadence; the tower itself also fires if
/// it holds at least one garrisoned unit (a built-in arrow from the structure).
///
/// Arrows only reach enemy units within a fixed range (Chebyshev distance), so
/// a tower protects its immediate surroundings — it does not snipe across the
/// whole map. This is deterministic pure data: same world + tick -> same damage.
class RtsGarrisonSystem extends f3d.System {
  RtsGarrisonSystem();

  /// Maximum Chebyshev distance (dx/dz <= range) an arrow can reach.
  static const int kRange = 3;

  /// Ticks between arrow shots from a single garrisoned unit.
  static const int kArrowTicks = 10;

  /// Base arrow damage from the building's own defense.
  static const int kTowerArrowDamage = 6;

  /// Extra arrow damage a garrisoned **Archer** deals on top of its own
  /// attack + the tower's base damage. Archers are ranged specialists, so a
  /// defended tower/gate with an archer is meaningfully stronger than one
  /// holding a generic unit — a reason to garrison archers specifically.
  static const int kArcherGarrisonBonus = 4;

  @override
  void update(f3d.World world, double dt) {
    final field = <int, RtsUnit>{};
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null) field[e] = u;
    }

    for (final bEnt in rtsActors(world)) {
      final b = world.componentOf<RtsBuilding>(bEnt);
      if (b == null || b.garrison.isEmpty) continue;

      // Each garrisoned unit fires on its own cooldown cadence (the UnitSystem
      // already skips garrisoned units, so attackCooldown is free here).
      final shots = <int, int>{}; // target entity -> damage
      for (final uid in b.garrison.toList()) {
        final gu = world.componentOf<RtsUnit>(uid);
        if (gu == null) continue;
        if (gu.attackCooldown > 0) {
          gu.attackCooldown -= 1;
          continue;
        }
        // Each garrisoned unit contributes its attack as arrow damage; a
        // garrisoned Archer (ranged specialist) adds a bonus on top (M34).
        final archerBonus = gu.kind == UnitKind.archer
            ? kArcherGarrisonBonus
            : 0;
        // M42 Military specialization: +1 arrow damage for every garrisoned
        // unit whose owner specialized in Military (a military city defends
        // harder).
        final ownerP = _player(world, gu.owner);
        final atkBonus = ownerP != null && ownerP.specialization == Specialization.military
            ? 1
            : 0;
        final dmg = gu.attack + kTowerArrowDamage + archerBonus + atkBonus;
        final target = _nearestEnemy(world, field, b, gu.owner);
        if (target != null) {
          shots[target] = (shots[target] ?? 0) + dmg;
        }
        gu.attackCooldown = kArrowTicks;
      }
      for (final tEnt in shots.keys.toList()) {
        final tu = world.componentOf<RtsUnit>(tEnt);
        if (tu != null && tu.hp > 0) {
          tu.hp -= shots[tEnt]!;
          if (tu.hp <= 0) tu.hp = 0;
        }
      }
      _cleanup(world, field);
    }
  }

  /// The nearest enemy field unit within [kRange] of building [b], or null.
  int? _nearestEnemy(f3d.World world, Map<int, RtsUnit> field, RtsBuilding b, int owner) {
    int? best;
    var bestDist = 1 << 30;
    for (final e in field.keys.toList()) {
      final u = field[e]!;
      if (u.owner == owner) continue;
      final dx = (u.tileX ?? 0) - b.x;
      final dz = (u.tileZ ?? 0) - b.z;
      final dist = dx.abs() > dz.abs() ? dx.abs() : dz.abs();
      if (dist <= kRange && dist < bestDist) {
        bestDist = dist;
        best = e;
      }
    }
    return best;
  }

  /// Remove dead field units from [field] and despawn them.
  void _cleanup(f3d.World world, Map<int, RtsUnit> field) {
    final dead = <int>[];
    for (final e in field.keys.toList()) {
      final u = field[e]!;
      if (u.hp <= 0) dead.add(e);
    }
    for (final e in dead) {
      field.remove(e);
      world.despawn(e);
    }
  }
}

/// Repair system — completed defensive buildings (walls/gates/towers) slowly
/// regenerate HP toward their max each tick, so siege damage doesn't
/// permanently weaken a perimeter. A building's `repair` rate comes from its
/// [BuildingDef]; 0 = no self-repair. Repair is **gated on upkeep**: a building
/// only repairs while its owner can afford the building's [BuildingDef.upkeep]
/// gold cost (paid by [RtsUpkeepSystem]). Deterministic pure data.
class RtsRepairSystem extends f3d.System {
  RtsRepairSystem();

  @override
  void update(f3d.World world, double dt) {
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || !b.isComplete) continue;
      final def = GameContent.building(b.kind);
      if (def == null || def.repair <= 0) continue;
      // Repair only while the owner can still pay this building's upkeep.
      final p = _player(world, b.owner);
      if (p == null || p.gold < def.upkeep) continue;
      if (b.hp < b.maxHp) {
        b.hp += def.repair;
        if (b.hp > b.maxHp) b.hp = b.maxHp;
      }
    }
  }
}

/// Upkeep system — completed buildings with a [BuildingDef.upkeep] gold cost
/// drain gold from their owner once per [RtsEconomySystem.kProductionInterval]
/// (aligned with production). This is the "gate upkeep": defensive structures
/// are free to build but cost gold to keep standing. Gold floors at 0, so a
/// bankrupt civilization's defenses stop being maintained (and [RtsRepairSystem]
/// stops repairing them). Deterministic pure data.
class RtsUpkeepSystem extends f3d.System {
  RtsUpkeepSystem();

  /// Ticks between upkeep payments; aligned with [RtsEconomySystem].
  static const int kUpkeepInterval = 20;

  @override
  void update(f3d.World world, double dt) {
    for (final e in rtsActors(world)) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || !b.isComplete) continue;
      final def = GameContent.building(b.kind);
      if (def == null || def.upkeep <= 0) continue;

      if (b.upkeepCooldown > 0) {
        b.upkeepCooldown -= 1;
        continue;
      }
      final p = _player(world, b.owner);
      if (p != null) {
        final cost = def.upkeep;
        if (p.gold > cost) {
          p.gold -= cost;
        } else {
          p.gold = 0;
        }
      }
      b.upkeepCooldown = kUpkeepInterval - 1;
    }
  }
}

/// Elimination system — a player is eliminated when they own no buildings
/// and no units (their civilization is gone). Drives [RtsPlayer.alive] so
/// [rtsCheckVictory] can declare an elimination winner.
class RtsEliminationSystem extends f3d.System {
  RtsEliminationSystem();

  @override
  void update(f3d.World world, double dt) {
    // Count each player's owned buildings + units. Garrisoned units belong to
    // their owner and count toward survival (they are hidden, not dead).
    final counts = <int, int>{};
    for (final e in rtsActors(world)) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) counts[b.owner] = (counts[b.owner] ?? 0) + 1;
      final u = world.componentOf<RtsUnit>(e);
      if (u != null) counts[u.owner] = (counts[u.owner] ?? 0) + 1;
    }
    // If no one owns anything yet (game just started, nothing built), nobody
    // is eliminated yet.
    if (counts.isEmpty) return;
    for (final p in _players(world)) {
      final owned = counts[p.id] ?? 0;
      if (owned == 0 && p.alive) {
        p.alive = false;
      }
    }
  }
}

/// True when [unitId]'s next step onto tile (nx, nz) is permitted by terrain
/// (M43 naval). A waterOnly unit may step only onto water (coast) tiles; any
/// land unit may step only onto non-water tiles.
bool _passableTerrain(f3d.World world, int nx, int nz, RtsUnit u) {
  final tile = _tile(world, nx, nz);
  if (tile == null) return true; // absent tile -> free grass, passable
  final isWater = tile.terrain == TerrainType.coast;
  final def = GameContent.unit(u.kind);
  final waterOnly = def != null && def.waterOnly;
  if (waterOnly) return isWater;
  return !isWater;
}

/// True when [a] can strike [b] in melee (M44 naval). A waterOnly ship may
/// only ram another ship: land units cannot melee ships at sea (beach units
/// are Chebyshev-adjacent but the ship is unreachable from shore), and ships
/// cannot board land units — they siege coastal buildings instead (see
/// [RtsCombatSystem]). Both-land pairs keep the existing melee rules.
bool _combatReachable(RtsUnit a, RtsUnit b) {
  final aw = a.waterOnlyDef;
  final bw = b.waterOnlyDef;
  if (aw || bw) return aw && bw; // both ships -> ram; mixed -> no melee
  return true; // land vs land
}

/// Idle soldiers (and ones already chasing) go after the nearest enemy unit
/// within [GameContent.aggroRange] tiles: they head for a free tile beside
/// it and stop there, where [RtsCombatSystem] does the fighting. A chase is
/// dropped when the enemy dies or gets away. Villagers never chase, and a
/// unit following an order is left alone.
void _autoEngage(f3d.World world, Set<int> garrisoned, Map<int, bool> blocked) {
  final range = GameContent.aggroRange;
  final all = <(int, RtsUnit)>[];
  for (final e in world.query<RtsUnit>()) {
    final u = world.componentOf<RtsUnit>(e);
    if (u != null && !garrisoned.contains(e)) all.add((e, u));
  }
  for (final (e, u) in all) {
    if (u.kind == UnitKind.villager) continue;
    if (u.destX != null && u.chase == null) continue; // obeying an order
    final ux = u.tileX ?? 0, uz = u.tileZ ?? 0;
    RtsUnit? foe;
    int? foeEnt;
    var best = range + 1;
    for (final (te, t) in all) {
      if (t.owner == u.owner || !_combatReachable(u, t)) continue;
      final d = math.max(((t.tileX ?? 0) - ux).abs(), ((t.tileZ ?? 0) - uz).abs());
      if (d < best) {
        best = d;
        foe = t;
        foeEnt = te;
      }
    }
    if (foe == null) {
      if (u.chase != null) {
        u
          ..chase = null
          ..destX = null
          ..destZ = null;
      }
      continue;
    }
    u.chase = foeEnt;
    // Two soldiers coming for each other would step toward each other on the
    // same tick and could land on one tile (where nobody fights): only the
    // lower entity id walks, the other holds its ground.
    final mutual = foe.chase == e && foeEnt! < e;
    final sameTile = foe.tileX == u.tileX && foe.tileZ == u.tileZ;
    if (_adjacent(u, foe) || (mutual && !sameTile)) {
      u
        ..destX = null
        ..destZ = null;
      continue;
    }
    // The free tile beside the foe nearest to us.
    final fx = foe.tileX ?? 0, fz = foe.tileZ ?? 0;
    (int, int)? spot;
    var spotD = 1 << 30;
    for (int ox = -1; ox <= 1; ox++) {
      for (int oz = -1; oz <= 1; oz++) {
        if (ox == 0 && oz == 0) continue;
        final x = fx + ox, z = fz + oz;
        if (!_passableTerrain(world, x, z, u)) continue;
        final b = _buildingAt(world, x, z);
        if (b != null && blocked[b] == true) continue;
        final d = (x - ux).abs() + (z - uz).abs();
        if (d < spotD) {
          spotD = d;
          spot = (x, z);
        }
      }
    }
    if (spot == null) continue;
    u
      ..destX = spot.$1
      ..destZ = spot.$2;
  }
}

/// True when two units occupy the same or orthogonally adjacent tile.
bool _adjacent(RtsUnit a, RtsUnit b) {
  final ax = a.tileX ?? 0;
  final az = a.tileZ ?? 0;
  final bx = b.tileX ?? 0;
  final bz = b.tileZ ?? 0;
  final dx = (ax - bx).abs();
  final dz = (az - bz).abs();
  return dx <= 1 && dz <= 1 && !(dx == 0 && dz == 0);
}

// --- helpers --------------------------------------------------------------

RtsPlayer? _player(f3d.World world, int playerId) {
  for (final p in _players(world)) {
    if (p.id == playerId) return p;
  }
  return null;
}

/// Cached players for one world, rebuilt when a player is added or removed.
class _PlayerIndex {
  int version = -1;
  List<RtsPlayer> players = const <RtsPlayer>[];
}

final Expando<_PlayerIndex> _playerIndexes = Expando<_PlayerIndex>('rtsPlayers');

RtsTile? _tile(f3d.World world, int x, int z) => rtsTileAt(world, x, z);

/// Steps to one destination from every tile a kind of unit can stand on: a
/// grid over the mapped area, -1 where there is no route.
class _Field {
  _Field(this.x0, this.z0, this.w, this.h) : dist = Int32List(w * h)..fillRange(0, w * h, -1);
  final int x0, z0, w, h;
  final Int32List dist;

  int at(int x, int z) {
    final ix = x - x0, iz = z - z0;
    if (ix < 0 || iz < 0 || ix >= w || iz >= h) return -1;
    return dist[iz * w + ix];
  }
}

const List<int> _stepX = <int>[1, -1, 0, 0, 1, 1, -1, -1];
const List<int> _stepZ = <int>[0, 0, 1, -1, 1, -1, 1, -1];

/// The next tile on a shortest terrain route from (cx, cz) toward (dx, dz)
/// for [u] (8-way steps, land units on land, ships on water), or null when
/// there is no route. [fields] caches one distance field per destination and
/// unit medium for the current tick. Deterministic: ties prefer the straight
/// step, then a fixed neighbor order.
(int, int)? _pathStep(f3d.World world, RtsUnit u, int cx, int cz, int dx,
    int dz, Map<int, _Field> fields) {
  final water = u.waterOnlyDef;
  final fieldKey = _tileKey(dx, dz) * 2 + (water ? 1 : 0);
  final field = fields[fieldKey] ??= _cachedField(world, u, dx, dz, fieldKey);
  final here = field.at(cx, cz);
  if (here < 0) return null;
  final sx = (dx - cx).sign, sz = (dz - cz).sign;
  var bestD = here, bx = 0, bz = 0;
  var found = false;
  void consider(int ox, int oz) {
    if (ox == 0 && oz == 0) return;
    final d = field.at(cx + ox, cz + oz);
    if (d >= 0 && d < bestD) {
      bestD = d;
      bx = cx + ox;
      bz = cz + oz;
      found = true;
    }
  }

  consider(sx, sz);
  consider(sx, 0);
  consider(0, sz);
  for (int i = 0; i < 8; i++) {
    consider(_stepX[i], _stepZ[i]);
  }
  return found ? (bx, bz) : null;
}

/// Distance fields depend only on terrain, which never changes once a tile
/// exists, so they are kept across ticks per world and dropped whenever the
/// set of tiles changes (or the cache grows past a few dozen destinations).
class _FieldCache {
  int tiles = -1;
  final Map<int, _Field> fields = <int, _Field>{};
}

final Expando<_FieldCache> _fieldCaches = Expando<_FieldCache>('rtsFields');

_Field _cachedField(
    f3d.World world, RtsUnit u, int dx, int dz, int fieldKey) {
  final tiles = world.versionOf<RtsTile>();
  final cache = _fieldCaches[world] ??= _FieldCache();
  if (cache.tiles != tiles || cache.fields.length > 48) {
    cache.fields.clear();
    cache.tiles = tiles;
  }
  return cache.fields[fieldKey] ??= _distanceField(world, u, dx, dz);
}

/// Breadth-first steps-to-(dx, dz) over the tiles [u] can stand on, within
/// the mapped area (plus a small margin for unmapped grass).
_Field _distanceField(f3d.World world, RtsUnit u, int dx, int dz) {
  final idx = _tilesOf(world);
  final x0 = math.min(idx.minX, dx) - 2, x1 = math.max(idx.maxX, dx) + 2;
  final z0 = math.min(idx.minZ, dz) - 2, z1 = math.max(idx.maxZ, dz) + 2;
  final w = x1 - x0 + 1, h = z1 - z0 + 1;
  final field = _Field(x0, z0, w, h);
  final dist = field.dist;
  final waterOnly = u.waterOnlyDef;
  // A ring buffer is not needed: each cell is queued at most once.
  final queue = Int32List(w * h);
  var head = 0, tail = 0;
  final start = (dz - z0) * w + (dx - x0);
  dist[start] = 0;
  queue[tail++] = start;
  while (head < tail) {
    final cell = queue[head++];
    final x = cell % w, z = cell ~/ w;
    final d = dist[cell] + 1;
    for (int oz = -1; oz <= 1; oz++) {
      final nz = z + oz;
      if (nz < 0 || nz >= h) continue;
      for (int ox = -1; ox <= 1; ox++) {
        final nx = x + ox;
        if (nx < 0 || nx >= w || (ox == 0 && oz == 0)) continue;
        final k = nz * w + nx;
        if (dist[k] >= 0) continue;
        // An absent tile is free grass: land units may cross it.
        final tile = idx.byKey[_tileKey(nx + x0, nz + z0)];
        final isWater = tile != null && tile.terrain == TerrainType.coast;
        if (tile != null && isWater != waterOnly) continue;
        dist[k] = d;
        queue[tail++] = k;
      }
    }
  }
  return field;
}

/// Cached (x, z) -> tile lookup for one world. Tile lookups happen thousands
/// of times a tick (movement, placement rules, the AI's site search), and a
/// scan over every entity made big maps crawl.
class _TileIndex {
  int version = -1;
  int minX = 0, maxX = 0, minZ = 0, maxZ = 0;
  final Map<int, RtsTile> byKey = <int, RtsTile>{};
}

final Expando<_TileIndex> _tileIndexes = Expando<_TileIndex>('rtsTiles');

void _growBounds(_TileIndex idx, int x, int z) {
  if (x < idx.minX) idx.minX = x;
  if (x > idx.maxX) idx.maxX = x;
  if (z < idx.minZ) idx.minZ = z;
  if (z > idx.maxZ) idx.maxZ = z;
}

int _tileKey(int x, int z) => (x + 4096) * 8192 + (z + 4096);

void _rebuildTileIndex(f3d.World world, _TileIndex idx) {
  idx.byKey.clear();
  idx
    ..minX = 1 << 20
    ..minZ = 1 << 20
    ..maxX = -(1 << 20)
    ..maxZ = -(1 << 20);
  for (final e in world.query<RtsTile>()) {
    final t = world.componentOf<RtsTile>(e)!;
    idx.byKey[_tileKey(t.x, t.z)] = t;
    _growBounds(idx, t.x, t.z);
  }
  if (idx.byKey.isEmpty) {
    idx
      ..minX = 0
      ..minZ = 0
      ..maxX = 0
      ..maxZ = 0;
  }
  idx.version = world.versionOf<RtsTile>();
}

/// The world's tile index, rebuilt when a tile is added or removed (the
/// engine counts those per component type, so trained units and new
/// buildings don't disturb it).
_TileIndex _tilesOf(f3d.World world) {
  final idx = _tileIndexes[world] ??= _TileIndex();
  if (idx.version != world.versionOf<RtsTile>()) _rebuildTileIndex(world, idx);
  return idx;
}

/// The tile at (x, z), or null when the map has none there.
RtsTile? rtsTileAt(f3d.World world, int x, int z) =>
    _tilesOf(world).byKey[_tileKey(x, z)];

/// The building entity occupying tile (x,z), or null.
int? _buildingAt(f3d.World world, int x, int z) {
  for (final e in world.query<RtsBuilding>()) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b != null && b.x == x && b.z == z) return e;
  }
  return null;
}

/// Find tile at (x,z), creating a free grass tile when none exists.
RtsTile _tileOrCreate(f3d.World world, int x, int z) {
  final existing = _tile(world, x, z);
  if (existing != null) return existing;
  final e = world.spawn();
  final t = RtsTile(x: x, z: z, terrain: TerrainType.grass);
  world.addComponent(e, t);
  return t;
}

List<RtsPlayer> _players(f3d.World world) {
  final idx = _playerIndexes[world] ??= _PlayerIndex();
  final version = world.versionOf<RtsPlayer>();
  if (idx.version != version) {
    idx.players = <RtsPlayer>[
      for (final e in world.query<RtsPlayer>())
        world.componentOf<RtsPlayer>(e)!,
    ];
    idx.version = version;
  }
  return idx.players;
}

/// Whether [playerId] owns a *completed* building of [kind] on the map.
/// Used by M39 trade (Market) and M40 research (Academy) requirements.
bool _hasCompletedBuilding(f3d.World world, int playerId, int kind) {
  for (final e in world.query<RtsBuilding>()) {
    final b = world.componentOf<RtsBuilding>(e);
    if (b == null || b.owner != playerId || !b.isComplete) continue;
    if (b.kind == kind) return true;
  }
  return false;
}
