/// RTS Game deterministic content — Greek data tables.
///
/// All game data is authored here as pure, deterministic Dart data (no IO, no
/// closures) so every client + the authoritative server derive the exact same
/// catalog from the same source. Building/unit/research stats are the single
/// source of truth for the simulation, the economy, the AI, and the renderer.
library;

/// Resource kinds tracked per player.
enum RtsResource { food, wood, stone, marble, gold }

/// Terrain type of a tile. Determines buildability + render color.
enum TerrainType { grass, coast, forest, rock, farmland, marble, ore }

/// Stable building kind ids (match [BuildingDef.kind]).
class BuildingKind {
  static const int townCenter = 0;
  static const int house = 1;
  static const int granary = 2;
  static const int farm = 3;
  static const int lumberCamp = 4;
  static const int quarry = 5;
  static const int marbleQuarry = 6;
  static const int mine = 7;
  static const int market = 8;
  static const int temple = 9;
  static const int academy = 10;
  static const int barracks = 11;
  static const int stable = 13;
  static const int armory = 14;
  static const int siegeWorkshop = 15;
  static const int wall = 16;
  static const int tower = 17;
  static const int gate = 18;
  static const int dock = 19;
}

/// Stable unit kind ids (match [UnitDef.kind]).
class UnitKind {
  static const int villager = 0;
  static const int hoplite = 1;
  static const int archer = 2;
  static const int cavalry = 3;
  static const int swordsman = 4;
  static const int catapult = 5;
  static const int trireme = 6;
}

/// A building definition in the catalog.
class BuildingDef {
  const BuildingDef({
    required this.kind,
    required this.name,
    required this.cost,
    required this.buildTicks,
    required this.hp,
    required this.defense,
    this.production = RtsResource.food,
    this.rate = 0,
    this.housing = 0,
    this.requiresResearch = 0,
    this.garrison = 0,
    this.passable = true,
    this.repair = 0,
    this.upkeep = 0,
    this.workers = 0,
  });

  final int kind;
  final String name;
  final Map<RtsResource, int> cost;
  final int buildTicks;

  /// Villagers that can work this producer at once (see
  /// [GameContent.villagerWork]); each one yields [rate]. 0 = no workers.
  final int workers;
  final int hp;
  final int defense;
  final RtsResource production;

  /// How much of [production] this building yields per production interval
  /// (see [RtsEconomySystem.kProductionInterval]). 0 = not a producer.
  final int rate;

  /// Population cap contributed by each completed building of this kind
  /// (see [RtsPopulationSystem]). 0 = provides no housing.
  final int housing;
  final int requiresResearch;

  /// Maximum number of friendly units this building can garrison (see
  /// [RtsGarrisonSystem]). 0 = cannot garrison units.
  final int garrison;

  /// Whether a unit may step onto this building's tile. Non-passable
  /// buildings (defensive walls) block movement; gates stay passable so a
  /// walled perimeter has a way through. See [RtsUnitSystem].
  final bool passable;

  /// HP regenerated toward max each tick for a completed defensive building
  /// (see [RtsRepairSystem]). 0 = no self-repair.
  final int repair;

  /// Gold drained per production interval to maintain a completed building
  /// (see [RtsUpkeepSystem]). 0 = no upkeep. Defensive buildings that
  /// self-repair also cost upkeep: a perimeter is free to build but not free
  /// to keep standing, and repair only happens while the owner can pay it.
  final int upkeep;
}

/// A unit definition in the roster.
class UnitDef {
  const UnitDef({
    required this.kind,
    required this.name,
    required this.cost,
    required this.hp,
    required this.attack,
    required this.speed,
    required this.attackTicks,
    required this.trainedAt,
    this.requiresResearch = 0,
    this.waterOnly = false,
  });

  final int kind;
  final String name;
  final Map<RtsResource, int> cost;
  final int hp;
  final int attack;
  final int speed; // tiles per tick
  final int attackTicks;
  final int trainedAt; // BuildingKind that trains this unit

  /// Research tier required before this unit can be trained
  /// (see [ResearchDef.tier] / [RtsPlayer.researchTier]). 0 = always.
  final int requiresResearch;

  /// Naval units (M43) can only step onto water tiles (coast terrain); land
  /// units cannot step onto water. This makes a coastline a naval lane the
  /// land army cannot cross — see [RtsUnitSystem].
  final bool waterOnly;
}

/// A research tier definition at the academy.
class ResearchDef {
  const ResearchDef({
    required this.tier,
    required this.name,
    required this.cost,
    required this.ticks,
  });

  final int tier;
  final String name;
  final Map<RtsResource, int> cost;
  final int ticks;
}

/// The deterministic Greek catalog. Built once; immutable data.
class GameContent {
  GameContent._();

  /// Multiplier on every building's [BuildingDef.buildTicks]. The rules data
  /// (and the test suite) use 1; the app raises it at startup so construction
  /// lasts long enough to watch a building go up. Set it once, before any
  /// simulation is built, and to the same value on every peer of a match.
  static int buildTimeScale = 1;

  /// Ticks [def] takes to build at the current [buildTimeScale].
  static int buildTicksFor(BuildingDef def) => def.buildTicks * buildTimeScale;

  /// Sim ticks a unit spends on each tile step. The rules data and tests use
  /// 1 (a step per tick); the app raises it so units walk at a pace you can
  /// follow. Like [buildTimeScale], set it once on every peer before a match.
  static int ticksPerStep = 1;

  /// Tiles within which an idle soldier goes after an enemy unit on its own
  /// (0 = never: soldiers only fight what they are sent at or stand beside).
  /// The app turns it on; rules tests keep it off. Same on every peer.
  static int aggroRange = 0;

  /// When true, villagers do the work: a building only goes up while a
  /// villager builds it, and a producer only yields while villagers work it
  /// ([BuildingDef.rate] per worker, up to [BuildingDef.workers]). When false
  /// (the rules tests) buildings finish and produce on their own. The app
  /// turns it on; same on every peer.
  static bool villagerWork = false;

  /// Builders that can speed one construction site (each adds a tick of
  /// progress per tick).
  static const int maxBuilders = 3;

  /// The terrain a producer's workers harvest (with [villagerWork] on), or
  /// null when it yields from its own ground (a farm). Workers go out to a
  /// stocked tile of this terrain within [gatherReach] of the building, and
  /// each yield is taken out of that tile until it is used up.
  static TerrainType? sourceOf(int kind) => switch (kind) {
        BuildingKind.lumberCamp => TerrainType.forest,
        BuildingKind.quarry => TerrainType.rock,
        BuildingKind.marbleQuarry => TerrainType.marble,
        BuildingKind.mine => TerrainType.ore,
        _ => null,
      };

  /// Tiles (in each direction) a producer's workers will go out to harvest.
  static const int gatherReach = 5;

  /// What a fresh tile of [t] holds: a stand of trees is felled for its
  /// wood, an outcrop quarried or mined out. A used-up tile turns to grass.
  static int stockOf(TerrainType t) => switch (t) {
        TerrainType.forest => 150,
        TerrainType.rock => 400,
        TerrainType.ore => 400,
        TerrainType.marble => 250,
        _ => 0,
      };

  /// All building definitions, indexed by [BuildingDef.kind].
  static const List<BuildingDef> buildings = <BuildingDef>[
    BuildingDef(
      kind: BuildingKind.townCenter,
      name: 'Town Center',
      cost: {RtsResource.wood: 40, RtsResource.stone: 20},
      buildTicks: 40,
      hp: 600,
      defense: 10,
      housing: 10,
    ),
    BuildingDef(
      kind: BuildingKind.house,
      name: 'House',
      cost: {RtsResource.wood: 15},
      buildTicks: 10,
      hp: 100,
      defense: 0,
      housing: 4,
    ),
    BuildingDef(
      kind: BuildingKind.granary,
      name: 'Granary',
      cost: {RtsResource.wood: 20, RtsResource.stone: 10},
      buildTicks: 20,
      hp: 250,
      defense: 2,
    ),
    BuildingDef(
      kind: BuildingKind.farm,
      name: 'Farm',
      cost: {RtsResource.wood: 15},
      buildTicks: 15,
      hp: 150,
      defense: 0,
      production: RtsResource.food,
      rate: 3,
      workers: 3,
    ),
    BuildingDef(
      kind: BuildingKind.lumberCamp,
      name: 'Lumber Camp',
      cost: {RtsResource.wood: 10},
      buildTicks: 10,
      hp: 120,
      defense: 0,
      production: RtsResource.wood,
      rate: 3,
      workers: 3,
    ),
    BuildingDef(
      kind: BuildingKind.quarry,
      name: 'Quarry',
      cost: {RtsResource.wood: 10, RtsResource.stone: 5},
      buildTicks: 10,
      hp: 120,
      defense: 0,
      production: RtsResource.stone,
      rate: 2,
      workers: 3,
    ),
    BuildingDef(
      kind: BuildingKind.marbleQuarry,
      name: 'Marble Quarry',
      cost: {RtsResource.stone: 15},
      buildTicks: 20,
      hp: 180,
      defense: 0,
      production: RtsResource.marble,
      rate: 1,
      workers: 2,
    ),
    BuildingDef(
      kind: BuildingKind.mine,
      name: 'Mine',
      cost: {RtsResource.wood: 10, RtsResource.stone: 10},
      buildTicks: 20,
      hp: 180,
      defense: 0,
      production: RtsResource.gold,
      rate: 2,
      workers: 3,
    ),
    BuildingDef(
      kind: BuildingKind.market,
      name: 'Market',
      cost: {RtsResource.wood: 20, RtsResource.gold: 10},
      buildTicks: 20,
      hp: 200,
      defense: 0,
    ),
    BuildingDef(
      kind: BuildingKind.temple,
      name: 'Temple',
      cost: {RtsResource.marble: 20},
      buildTicks: 30,
      hp: 250,
      defense: 3,
      // Temples house worshippers: each completed temple raises the population
      // cap (housing 8, between a house's 4 and the town center's 10), giving
      // a mid-game population source beyond spamming houses. See
      // [RtsPopulationSystem] for how housing feeds the cap.
      housing: 8,
    ),
    BuildingDef(
      kind: BuildingKind.academy,
      name: 'Academy',
      cost: {RtsResource.stone: 25, RtsResource.gold: 15},
      buildTicks: 30,
      hp: 300,
      defense: 5,
    ),
    BuildingDef(
      kind: BuildingKind.barracks,
      name: 'Barracks',
      cost: {RtsResource.wood: 20, RtsResource.stone: 15},
      buildTicks: 25,
      hp: 350,
      defense: 6,
    ),
    BuildingDef(
      kind: BuildingKind.stable,
      name: 'Stable',
      cost: {RtsResource.wood: 20, RtsResource.gold: 15},
      buildTicks: 25,
      hp: 350,
      defense: 6,
      requiresResearch: 1,
    ),
    BuildingDef(
      kind: BuildingKind.armory,
      name: 'Armory',
      cost: {RtsResource.stone: 25, RtsResource.gold: 20},
      buildTicks: 30,
      hp: 400,
      defense: 7,
      requiresResearch: 2,
    ),
    BuildingDef(
      kind: BuildingKind.siegeWorkshop,
      name: 'Siege Workshop',
      cost: {RtsResource.wood: 30, RtsResource.stone: 20, RtsResource.gold: 15},
      buildTicks: 35,
      hp: 450,
      defense: 8,
      // Tier 3 (Bronze Weapons) gates the workshop; tier 4 gates the catapult
      // it trains, so the extended tree keeps every tier gating real content.
      requiresResearch: 3,
    ),
    BuildingDef(
      kind: BuildingKind.wall,
      name: 'Wall',
      cost: {RtsResource.stone: 25},
      buildTicks: 30,
      hp: 800,
      defense: 20,
      // Walls are non-passable: units stop before a wall tile, so a walled
      // perimeter truly blocks movement (see [RtsUnitSystem]). Gates stay
      // passable and are the way through such a perimeter. Walls slowly
      // self-repair so siege damage doesn't permanently weaken the perimeter.
      passable: false,
      repair: 4,
      upkeep: 2,
    ),
    BuildingDef(
      kind: BuildingKind.tower,
      name: 'Tower',
      cost: {RtsResource.wood: 25, RtsResource.stone: 25},
      buildTicks: 30,
      hp: 500,
      defense: 8,
      garrison: 3,
      repair: 4,
      upkeep: 3,
    ),
    BuildingDef(
      kind: BuildingKind.gate,
      name: 'Gate',
      cost: {RtsResource.wood: 15, RtsResource.stone: 15},
      buildTicks: 25,
      hp: 500,
      defense: 10,
      // Gates are passable (the way through a wall) and can hold 2 garrisoned
      // archers that fire like a tower's — so a gate both opens the perimeter
      // and defends it.
      garrison: 2,
      repair: 4,
      upkeep: 2,
    ),
    BuildingDef(
      kind: BuildingKind.dock,
      name: 'Dock',
      cost: {RtsResource.wood: 30, RtsResource.stone: 20, RtsResource.gold: 20},
      buildTicks: 35,
      hp: 400,
      defense: 5,
      // The Dock is the naval trainer (M43): it trains Triremes, the water
      // units that sail along the coast. It has no garrison and no upkeep.
    ),
  ];

  /// All unit definitions, indexed by [UnitDef.kind].
  static const List<UnitDef> units = <UnitDef>[
    UnitDef(
      kind: UnitKind.villager,
      name: 'Villager',
      cost: {RtsResource.food: 20},
      hp: 60,
      attack: 2,
      speed: 2,
      attackTicks: 20,
      trainedAt: BuildingKind.townCenter,
    ),
    UnitDef(
      kind: UnitKind.hoplite,
      name: 'Hoplite',
      cost: {RtsResource.wood: 15, RtsResource.gold: 15},
      hp: 120,
      attack: 12,
      speed: 2,
      attackTicks: 15,
      trainedAt: BuildingKind.barracks,
    ),
    UnitDef(
      kind: UnitKind.archer,
      name: 'Archer',
      cost: {RtsResource.wood: 20, RtsResource.gold: 10},
      hp: 80,
      attack: 9,
      speed: 3,
      attackTicks: 10,
      trainedAt: BuildingKind.barracks,
    ),
    UnitDef(
      kind: UnitKind.cavalry,
      name: 'Cavalry',
      cost: {RtsResource.food: 20, RtsResource.gold: 20},
      hp: 140,
      attack: 10,
      speed: 4,
      attackTicks: 20,
      trainedAt: BuildingKind.stable,
      // Cavalry unlocks at tier 2 (Hoplite Tactics), so both research tiers
      // gate real content: tier 1 Masonry gates the Stable, tier 2 gates the
      // Cavalry it trains.
      requiresResearch: 2,
    ),
    UnitDef(
      kind: UnitKind.swordsman,
      name: 'Swordsman',
      cost: {RtsResource.wood: 25, RtsResource.gold: 25},
      hp: 150,
      attack: 16,
      speed: 2,
      attackTicks: 14,
      trainedAt: BuildingKind.armory,
      // Swordsman is the tier-3 elite infantry: tier 2 gates the Armory,
      // tier 3 (Bronze Weapons) gates the swordsman it trains.
      requiresResearch: 3,
    ),
    UnitDef(
      kind: UnitKind.catapult,
      name: 'Catapult',
      cost: {RtsResource.wood: 40, RtsResource.stone: 30, RtsResource.gold: 20},
      hp: 60,
      attack: 30,
      speed: 1,
      attackTicks: 25,
      trainedAt: BuildingKind.siegeWorkshop,
      // Catapult is the tier-4 siege engine: tier 3 gates the Siege Workshop,
      // tier 4 (Iron Siege) gates the catapult it trains.
      requiresResearch: 4,
    ),
    UnitDef(
      kind: UnitKind.trireme,
      name: 'Trireme',
      cost: {RtsResource.wood: 40, RtsResource.stone: 20, RtsResource.gold: 20},
      hp: 90,
      attack: 10,
      speed: 2,
      attackTicks: 15,
      trainedAt: BuildingKind.dock,
      // The Trireme is the naval unit (M43): it sails on water tiles only
      // (coast terrain), so it cannot cross land, and land units cannot step
      // onto its water lane.
      waterOnly: true,
    ),
  ];

  /// All research tiers, indexed by [ResearchDef.tier].
  static const List<ResearchDef> research = <ResearchDef>[
    ResearchDef(
      tier: 1,
      name: 'Masonry',
      cost: {RtsResource.stone: 30, RtsResource.gold: 20},
      ticks: 40,
    ),
    ResearchDef(
      tier: 2,
      name: 'Hoplite Tactics',
      cost: {RtsResource.gold: 50, RtsResource.wood: 30},
      ticks: 50,
    ),
    ResearchDef(
      tier: 3,
      name: 'Bronze Weapons',
      cost: {RtsResource.gold: 60, RtsResource.wood: 40, RtsResource.stone: 20},
      ticks: 60,
    ),
    ResearchDef(
      tier: 4,
      name: 'Iron Siege',
      cost: {RtsResource.gold: 80, RtsResource.wood: 50, RtsResource.stone: 40},
      ticks: 70,
    ),
    // Tier 5 (Marble Wonders) extends the tree: the deepest tier, gating the
    // Temple's marble-wonder bonus and giving a late-game research sink after
    // the military line (tiers 3-4) is complete.
    ResearchDef(
      tier: 5,
      name: 'Marble Wonders',
      cost: {RtsResource.marble: 60, RtsResource.gold: 100, RtsResource.wood: 40},
      ticks: 80,
    ),
  ];

  /// The building definition for [kind], or null when absent.
  static BuildingDef? building(int kind) {
    for (final b in buildings) {
      if (b.kind == kind) return b;
    }
    return null;
  }

  /// The unit definition for [kind], or null when absent.
  static UnitDef? unit(int kind) {
    for (final u in units) {
      if (u.kind == kind) return u;
    }
    return null;
  }

  /// The research definition for [tier], or null when absent.
  static ResearchDef? researchDef(int tier) {
    for (final r in research) {
      if (r.tier == tier) return r;
    }
    return null;
  }
}
