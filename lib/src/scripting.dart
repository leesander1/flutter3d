/// Deterministic data-driven scripting system (ECS).
///
/// Gameplay is authored as *data*, not hard-coded Dart: an entity carries a
/// [ScriptComponent] whose [ScriptAction] list is run by the [ScriptSystem]
/// at a fixed tick. Actions are plain data bags (pure, no closures, no IO),
/// which keeps the whole script deterministic across io/web/stub targets and
/// serializable through the engine's save/load (`save.dart`) — so authored
/// gameplay survives persistence and lockstep replay exactly.
///
/// Example:
///
///     final e = world.spawn();
///     world.addComponent(e, ScriptComponent(<ScriptAction>[
///       WaitAction(ticks: 30),
///       SpawnAction(meshAsset: 'hero', position: Vector3(0, 3, 0)),
///       MintAction(amount: 5),
///     ]));
///
/// The system advances each component's [ScriptComponent.pc] (program counter)
/// and current tick, running the action at `pc` when its delay has elapsed.
library;

import 'package:vector_math/vector_math.dart';

import 'assets.dart';
import 'ecs.dart';
import 'economy.dart';
import 'model_loader.dart';
import 'physics.dart';
import 'transform.dart';

/// A single data-driven script step. Subclasses are pure data bags.
abstract class ScriptAction {
  const ScriptAction();
}

/// Pause the script for [ticks] simulation ticks before the next action.
class WaitAction extends ScriptAction {
  const WaitAction({required this.ticks});

  final int ticks;
}

/// Spawn a new entity carrying a [RigidBody] (falling from [position]) and a
/// [MeshRender] built from the named [meshAsset] in the [AssetLibrary].
class SpawnAction extends ScriptAction {
  SpawnAction({
    required this.meshAsset,
    Vector3? position,
    Vector3? size,
  })  : position = position ?? Vector3.zero(),
        size = size ?? Vector3.all(1.0);

  final String meshAsset;
  final Vector3 position;
  final Vector3 size;
}

/// Mint [amount] gold into an [EconomyComponent] on this entity (creating one
/// if absent), matching the deterministic economy's resource model.
class MintAction extends ScriptAction {
  const MintAction({required this.amount, this.productionRateTicks = 10});

  final int amount;
  final int productionRateTicks;
}

/// Apply a velocity to this entity's [RigidBody] (e.g. a projectile).
class ImpulseAction extends ScriptAction {
  const ImpulseAction({required this.velocity});

  final Vector3 velocity;
}

/// Move the entity's [Transform] position by [delta].
class TranslateAction extends ScriptAction {
  const TranslateAction({required this.delta});

  final Vector3 delta;
}

/// Attach a named [Material] to the entity's [MeshRender] tint via [AssetLibrary].
class SetTintAction extends ScriptAction {
  const SetTintAction({required this.materialAsset});

  final String materialAsset;
}

/// The ECS component holding an entity's authored script.
///
/// [pc] is the index of the next action to run and [ticksAtPc] is the tick the
/// current action started, so the system can wait out [WaitAction] delays. Both
/// are plain ints — serializable for save/load.
class ScriptComponent implements Component {
  ScriptComponent(
    this.actions, {
    this.scriptParameters = const <String, dynamic>{},
    this.isRunning = true,
  });

  final List<ScriptAction> actions;

  /// Data-driven parameters describing the script (spawn targets, amounts, ...).
  final Map<String, dynamic> scriptParameters;

  /// Program counter: index of the next action to execute.
  int pc = 0;

  /// The tick at which the current action (index [pc]) was entered.
  int ticksAtPc = 0;

  /// Whether this script is active. A [SpawnerSystem] fires (spawns a new
  /// entity) while its wrapped component is running.
  bool isRunning;

  /// Activate the script (used to re-fire a spawner).
  void runScript() => isRunning = true;
}

/// Runs every entity's [ScriptComponent] once per simulation tick.
///
/// A [WaitAction] parks the script until the wait elapses; all other actions
/// execute immediately when reached and advance the program counter. The
/// [AssetLibrary] supplies mesh/material lookups for authored spawns.
class ScriptSystem extends System {
  ScriptSystem(this.assets, {this.worldTick = 0});

  final AssetLibrary assets;

  /// The current simulation tick counter. The simulation (or tests) drives it;
  /// the system reads it to timestamp actions.
  int worldTick;

  @override
  void update(World world, double dt) {
    worldTick++;
    final tick = worldTick;

    for (final e in world.entities.toList()) {
      final script = world.componentOf<ScriptComponent>(e);
      if (script == null) continue;

      while (script.pc < script.actions.length) {
        final action = script.actions[script.pc];

        if (action is WaitAction) {
          if (tick - script.ticksAtPc < action.ticks) break; // parked.
          // Wait elapsed: advance past it and run the next actions this tick.
          script.pc++;
          script.ticksAtPc = tick;
          continue;
        }

        _execute(world, e, script, action);
        script.pc++;
        script.ticksAtPc = tick;
      }
    }
  }

  void _execute(World world, Entity e, ScriptComponent script, ScriptAction action) {
    if (action is SpawnAction) {
      final mesh = assets.mesh(action.meshAsset);
      final body = RigidBody(
        position: action.position.clone(),
        size: action.size.clone(),
      );
      final id = world.spawn();
      world.addComponent(id, body);
      if (mesh != null) world.addComponent(id, MeshRender(mesh));
    } else if (action is MintAction) {
      var economy = world.componentOf<EconomyComponent>(e);
      if (economy == null) {
        economy = EconomyComponent(productionRateTicks: action.productionRateTicks);
        world.addComponent(e, economy);
      }
      economy
        ..accumulatedGold += action.amount
        ..foodProducedCount += 1;
    } else if (action is ImpulseAction) {
      final body = world.componentOf<RigidBody>(e);
      if (body != null) body.velocity.add(action.velocity);
    } else if (action is TranslateAction) {
      final transform = world.componentOf<Transform>(e);
      if (transform != null) transform.position = transform.position + action.delta;
    } else if (action is SetTintAction) {
      final render = world.componentOf<MeshRender>(e);
      final material = assets.material(action.materialAsset);
      if (render != null && material != null) {
        render.tint = material.color.clone();
      }
    }
  }
}
