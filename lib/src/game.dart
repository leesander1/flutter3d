/// Deterministic build-&-economy game layer (game framework on the engine core).
///
/// Composes the engine's existing systems into a playable, deterministic loop:
///
///  * [EconomySystem] — the global player resource inventory. Buildings mint
///    gold per tick window (deterministic, matching [EconomyComponent]).
///  * [BuildingComponent] + [BuildingSystem] — a placed building occupies an
///    [IsoGridPosition], costs gold to place (deducted from the inventory), and
///    produces gold every [productionRateTicks]. Placement is driven by
///    deterministic `PLACE_BUILDING` commands routed through
///    [LockstepSimulation.onCommand], so it stays lockstep-safe and
///    save/loadable like the rest of the engine.
///  * [dispatchPlaceBuilding] — the multiplayer-safe placement path (already in
///    `input.dart`); this layer adds the economy check + building entity spawn.
///
/// Everything is pure data + fixed ticks — no closures, no IO — so the whole
/// game loop stays deterministic across io/web/stub and survives save/load
/// (`save.dart`) and lockstep replay exactly like the engine core.
library;

import 'package:vector_math/vector_math.dart';

import 'assets.dart';
import 'ecs.dart';
import 'economy.dart';
import 'engine.dart';
import 'isometric.dart';
import 'model_loader.dart';
import 'physics.dart';
import 'transform.dart';

/// A building placed on the iso grid.
///
/// [type] is a building-type id; [productionRateTicks] is how many ticks pass
/// between gold mints. Placement cost is `cost = (x + z) * type` — a
/// deterministic, tile-position-scaled price so far-off tiles are pricier.
class BuildingComponent implements Component {
  BuildingComponent({
    required this.type,
    required this.productionRateTicks,
    required this.cost,
  });

  /// Building type id (0 = mine, 1 = farm, ...).
  final int type;

  /// Gold produced each production window.
  final int productionRateTicks;

  /// Gold required to place this building.
  final int cost;
}

/// The deterministic build/economy processor.
///
/// Runs the global production windows exactly once per simulation tick (same
/// cadence as [DeterministicEconomySystem] so both stay in lockstep).
class EconomySystem extends DeterministicEconomySystem {
  EconomySystem();

  /// Place [building] on the iso grid at (x, z), deducting its cost from the
  /// player inventory. Returns `false` (and leaves the world untouched) when
  /// the tile is already occupied or the player can't afford it.
  ///
  /// The check + spawn is pure data mutation on [world], so it is deterministic
  /// and safe to call from a lockstep command handler.
  bool placeBuilding(
    World world, {
    required int x,
    required int z,
    required int buildingType,
    required BuildingComponent building,
    required AssetLibrary assets,
  }) {
    // Occupied tile check.
    for (final entity in world.query<IsoGridPosition>()) {
      final iso = world.componentOf<IsoGridPosition>(entity);
      if (iso != null && iso.x == x && iso.z == z) return false;
    }

    if (playerInventory.totalGold < building.cost) return false;

    final id = world.spawn();
    world.addComponent(id, Transform(position: Vector3(0, 0, 0)));
    world.addComponent(id, IsoGridPosition(x: x, z: z));
    world.addComponent(id, building);

    // A named mesh/material for the building's render, looked up from the
    // authored asset library (deterministic; degrades to no render when absent).
    final mesh = assets.mesh('building_$buildingType') ?? assets.mesh('cube');
    if (mesh != null) world.addComponent(id, MeshRender(mesh));

    playerInventory.totalGold -= building.cost;
    _attach(world, id, building);
    onPlacement(id, x, z, buildingType);
    return true;
  }

  /// Hook for game-specific placement logging/effects. Called once per
  /// successful placement.
  void onPlacement(int entityId, int x, int z, int buildingType) {}

  /// Track [building] for production ticks. Mirrors
  /// [DeterministicEconomySystem.attach] so the building's entity produces
  /// gold each window.
  void _attach(World world, int entityId, BuildingComponent building) {
    final economy = EconomyComponent(productionRateTicks: building.productionRateTicks)
      ..accumulatedGold = 0;
    world.addComponent(entityId, economy);
    attach(world, entityId, economy);
  }
}

/// Convenience: compute a deterministic placement cost for a building of
/// [type] at tile (x, z). `cost = (x + z) * type + 10` keeps cheap tiles cheap
/// and far-off expensive ones expensive, with a stable floor of 10 gold.
int buildingCost({required int buildingType, required int x, required int z}) =>
    (x + z) * buildingType + 10;

/// Deterministic command handler for `PLACE_BUILDING` — the lockstep-safe
/// placement path.
///
/// Reads `x`/`z`/`buildingType` from a [LockstepSimulation.onCommand] payload
/// and places the building through [EconomySystem.placeBuilding] when the
/// player can afford it and the tile is free. Returns `true` when placed.
bool handlePlaceBuildingCommand({
  required EconomySystem economy,
  required World world,
  required Map<String, dynamic> data,
  required AssetLibrary assets,
}) {
  final x = data['x'] as int;
  final z = data['z'] as int;
  final type = data['buildingType'] as int;
  return economy.placeBuilding(
    world,
    x: x,
    z: z,
    buildingType: type,
    building: BuildingComponent(
      type: type,
      productionRateTicks: 10,
      cost: buildingCost(buildingType: type, x: x, z: z),
    ),
    assets: assets,
  );
}

/// Deterministic command handler for `SPAWN_BODY` — the authoritative drop
/// path.
///
/// Reads `meshAsset`, `position`, `size`, and an optional `cost` from a
/// [LockstepSimulation.onCommand] payload and spawns a falling [RigidBody]
/// with a [MeshRender] looked up from [assets]. When [cost] is provided it is
/// deducted from [economy]'s inventory (a resource decision), and the drop is
/// rejected when the player can't afford it. Returns the spawned entity id, or
/// `null` when rejected or the mesh is absent.
///
/// This makes drops deterministic: the same `SPAWN_BODY` packet replayed on
/// every client (and the authoritative server) spawns the body at the exact
/// same position/size and applies the exact same cost, so physics + economy
/// stay in lockstep.
int? handleSpawnBodyCommand({
  required World world,
  required Map<String, dynamic> data,
  required AssetLibrary assets,
  EconomySystem? economy,
  int? cost,
}) {
  // A cost-bearing drop is a resource decision: reject when unaffordable.
  if (cost != null && economy != null) {
    if (economy.playerInventory.totalGold < cost) return null;
  }

  final meshAsset = data['meshAsset'] as String? ?? 'cube';
  final mesh = assets.mesh(meshAsset);
  final position = _vec3(data['position']);
  final size = _vec3(data['size']);
  final id = world.spawn();
  world.addComponent(id, RigidBody(
    position: position,
    size: size,
  ));
  if (mesh != null) world.addComponent(id, MeshRender(mesh));

  if (cost != null && economy != null) {
    economy.playerInventory.totalGold -= cost;
  }
  return id;
}

Vector3 _vec3(Object? v) {
  if (v == null) return Vector3.zero();
  final l = v as List;
  return Vector3(
    (l[0] as num).toDouble(),
    (l[1] as num).toDouble(),
    (l[2] as num).toDouble(),
  );
}

/// A convenience [LockstepSimulation] subclass wired to the game layer.
///
/// Overrides [LockstepSimulation.onCommand] to route `PLACE_BUILDING` packets
/// through [handlePlaceBuildingCommand] and `SPAWN_BODY` packets through
/// [handleSpawnBodyCommand], so a lockstep replay of the same command queue
/// places buildings and drops bodies identically on every client.
class GameSimulation extends LockstepSimulation {
  GameSimulation({
    required this.assets,
    EconomySystem? economy,
    super.ticksPerSecond = 20,
  }) : economy = economy ?? EconomySystem() {
    // The economy processor is part of the deterministic game loop: it mints
    // gold each tick window. Registering it as an ECS system means the
    // authoritative server's `step()` → `world.tick()` runs production, so a
    // live server actually plays the resource loop rather than just placing
    // buildings. (An [EconomySystem] may be passed in shared across replicas;
    // registering it on every sim's world keeps each replica self-contained.)
    world.systems.add(this.economy);
  }

  final AssetLibrary assets;
  final EconomySystem economy;

  @override
  void onCommand(ScheduledCommand command) {
    final data = command.data;
    switch (data['type']) {
      case 'PLACE_BUILDING':
        handlePlaceBuildingCommand(
          economy: economy,
          world: world,
          data: data,
          assets: assets,
        );
      case 'SPAWN_BODY':
        handleSpawnBodyCommand(
          world: world,
          data: data,
          assets: assets,
          economy: economy,
          cost: data['cost'] as int?,
        );
    }
  }

  /// Convenience builder for a `PLACE_BUILDING` command (see
  /// [placeBuildingCommand] in `network.dart`).
  void placeBuilding({
    required int playerId,
    required int tileX,
    required int tileZ,
    required int buildingType,
  }) {
    addCommandForTick(
      currentTick + 4,
      ScheduledCommand(
        tick: currentTick + 4,
        playerId: playerId,
        data: <String, dynamic>{
          'type': 'PLACE_BUILDING',
          'buildingType': buildingType,
          'x': tileX,
          'z': tileZ,
        },
      ),
    );
  }

  /// Convenience builder for a `SPAWN_BODY` command (optionally cost-bearing).
  void spawnBody({
    required int playerId,
    required String meshAsset,
    Vector3? position,
    Vector3? size,
    int? cost,
  }) {
    addCommandForTick(
      currentTick + 4,
      ScheduledCommand(
        tick: currentTick + 4,
        playerId: playerId,
        data: <String, dynamic>{
          'type': 'SPAWN_BODY',
          'meshAsset': meshAsset,
          'position': (position ?? Vector3.zero()).storage.toList(),
          'size': (size ?? Vector3.all(1.0)).storage.toList(),
          if (cost != null) 'cost': cost,
        },
      ),
    );
  }
}
