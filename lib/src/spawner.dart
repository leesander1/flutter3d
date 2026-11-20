/// Deterministic spawner pattern (game framework) on top of scripting.
///
/// A [SpawnerEntity] wraps an ECS [Entity] id and its [ScriptComponent]; when
/// that script is *running* ([SpawnerEntity.isRunning]) the [SpawnerSystem]
/// spawns a brand-new entity carrying a [ScriptComponent] built from the
/// spawner's data-driven [SpawnerSystem.scriptParameters]. This is the "data
/// driven" gameplay hook: authored spawn parameters ({"amount": 5,
/// "productionRateTicks": 10}) become a live entity's script, so a spawner can
/// mint resources, drop physics bodies, or tint meshes without hard-coding the
/// spawn in Dart.
///
/// Everything stays deterministic (pure data bags + fixed ticks), so it
/// survives save/load and lockstep replay exactly like the rest of the engine.
library;

import 'package:vector_math/vector_math.dart';

import 'assets.dart';
import 'ecs.dart';
import 'scripting.dart';

/// Wraps an ECS entity and its script component, exposing the spawn lifecycle.
///
/// The wrapped [ScriptComponent] carries [ScriptComponent.scriptParameters] —
/// the data bag the [SpawnerSystem] uses to build the spawned entity's script.
class SpawnerEntity {
  SpawnerEntity({required this.entity, required this.scriptComponent});

  final Entity entity;
  final ScriptComponent scriptComponent;

  /// Whether the spawner's script is active (should fire on the next system
  /// update).
  bool get isRunning => scriptComponent.isRunning;

  /// The data-driven parameters describing the spawned entity's script.
  Map<String, dynamic> get scriptParameters => scriptComponent.scriptParameters;

  /// Re-activate the spawner so it fires again on the next [SpawnerSystem] tick.
  void runScript() => scriptComponent.runScript();
}

/// A system that spawns new entities carrying a [ScriptComponent] whenever its
/// own spawner script is running.
///
/// On each tick it first runs every live world entity's script (via the parent
/// [ScriptSystem]), then — if the spawner is active — spawns exactly one new
/// entity with a script derived from [scriptParameters], and marks the spawner
/// as fired (so it does not re-fire every tick). Re-activate it with
/// [SpawnerEntity.runScript] to spawn again.
class SpawnerSystem extends ScriptSystem {
  SpawnerSystem({
    required this.spawnerEntity,
    required this.scriptParameters,
    required AssetLibrary assets,
  }) : super(assets);

  final SpawnerEntity spawnerEntity;

  /// Data-driven parameters used to build the spawned entity's script.
  final Map<String, dynamic> scriptParameters;

  @override
  void update(World world, double dt) {
    super.update(world, dt);
    if (spawnerEntity.isRunning) {
      spawnEntityWithScriptComponent(world, spawnerEntity);
      spawnerEntity.scriptComponent.isRunning = false; // fired once.
    }
  }

  /// Spawns a new world entity carrying a [ScriptComponent] built from
  /// [spawner]'s script parameters.
  void spawnEntityWithScriptComponent(World world, SpawnerEntity spawner) {
    final component = scriptComponentFromParameters(spawner.scriptParameters);
    final id = world.spawn();
    world.addComponent(id, component);
  }
}

/// Builds a [ScriptComponent] from a data-driven parameter bag.
///
/// Recognized keys (all optional, deterministic):
///  - `amount` + `productionRateTicks`  → [MintAction]
///  - `meshAsset` + `position`/`size`    → [SpawnAction]
///  - `velocity`                        → [ImpulseAction]
///  - `delta`                           → [TranslateAction]
///  - `materialAsset`                   → [SetTintAction]
ScriptComponent scriptComponentFromParameters(Map<String, dynamic> p) {
  final actions = <ScriptAction>[
    if (p['amount'] != null)
      MintAction(
        amount: p['amount'] as int,
        productionRateTicks: p['productionRateTicks'] as int? ?? 10,
      ),
    if (p['meshAsset'] is String)
      SpawnAction(
        meshAsset: p['meshAsset'] as String,
        position: _vec3(p['position']),
        size: _vec3(p['size']),
      ),
    if (p['velocity'] != null)
      ImpulseAction(velocity: _vec3(p['velocity'])),
    if (p['delta'] != null) TranslateAction(delta: _vec3(p['delta'])),
    if (p['materialAsset'] is String)
      SetTintAction(materialAsset: p['materialAsset'] as String),
  ];
  return ScriptComponent(actions, scriptParameters: p);
}

Vector3 _vec3(Object? v) {
  if (v == null) return Vector3.zero();
  final l = v as List;
  return Vector3((l[0] as num).toDouble(), (l[1] as num).toDouble(),
      (l[2] as num).toDouble());
}
