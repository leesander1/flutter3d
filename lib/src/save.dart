/// Deterministic simulation save/load.
///
/// Serializes a [LockstepSimulation]'s *deterministic* state — the ECS [World]
/// (every entity's core gameplay components), the current tick, and the pending
/// scheduled command queue — into a JSON string that can be written to disk and
/// restored later to resume the simulation *identically*. Because the engine's
/// determinism comes from lockstep (fixed ticks + an agreed command queue),
/// capturing those two things is sufficient to resume a multiplayer session:
/// on load we restore the world, tick, and queue, and future ticks replay
/// exactly as they would have on the original process.
///
/// Frame-transient state is intentionally skipped: [PoseComponent],
/// [ScreenPosition], [ScreenTap]/[TileSelection], [LightingComponent], and
/// shaded mesh color copies are derived per-frame from the core state and are
/// recomputed by their systems on the next tick.
///
/// The format is a plain JSON map (no binary, no IO beyond the caller-provided
/// strings) so it is deterministic and io/web portable:
///
///     {"simulation": {
///       "tick": 42,
///       "nextEntityId": 57,
///       "entities": { "0": {"transform": {...}, "rigidBody": {...}, ...} },
///       "commands": { "43": [ {"tick":43,"playerId":0,"data":{...}}, ... ] },
///       "gold": 120, "food": 50  // game-capable sims carry the inventory
///     }}
library;

import 'dart:convert';

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'engine.dart';
import 'economy.dart';
import 'game.dart';
import 'isometric.dart';
import 'lighting.dart';
import 'mesh.dart';
import 'model_loader.dart';
import 'physics.dart';
import 'scripting.dart';
import 'transform.dart';

/// Serialize a [LockstepSimulation] into a JSON string.
///
/// Covers the deterministic gameplay components: [Transform], [RigidBody],
/// [IsoGridPosition], [EconomyComponent], [BuildingComponent], and [MeshRender]
/// (mesh geometry + tint). See the library doc for what is intentionally skipped.
String saveSimulation(LockstepSimulation simulation) {
  final world = simulation.world;

  final entities = <String, dynamic>{};
  for (final entity in world.entities) {
    final bag = world.bagOf(entity)!;
    final e = <String, dynamic>{};

    final transform = bag.get<Transform>();
    if (transform != null) {
      e['transform'] = <String, dynamic>{
        'p': transform.position.storage.toList(),
        'r': transform.rotation.storage.toList(),
        's': transform.scale.storage.toList(),
      };
    }

    final body = bag.get<RigidBody>();
    if (body != null) {
      e['rigidBody'] = <String, dynamic>{
        'p': body.position.storage.toList(),
        'v': body.velocity.storage.toList(),
        'av': body.angularVelocity.storage.toList(),
        'size': body.size.storage.toList(),
        'mass': body.mass,
        'friction': body.friction,
        'angularRestitution': body.angularRestitution,
        'angularDamping': body.angularDamping,
        'r': body.rotation.storage.toList(),
        'dynamic': body.dynamic,
        'radius': body.radius,
        'capsuleHalfHeight': body.capsuleHalfHeight,
        'layer': body.collisionLayer,
        'mask': body.collisionMask,
        'sleeping': body.sleeping,
      };
    }

    final iso = bag.get<IsoGridPosition>();
    if (iso != null) {
      e['iso'] = <String, dynamic>{'x': iso.x, 'z': iso.z};
    }

    final building = bag.get<BuildingComponent>();
    if (building != null) {
      e['building'] = <String, dynamic>{
        'type': building.type,
        'rate': building.productionRateTicks,
        'cost': building.cost,
      };
    }

    final economy = bag.get<EconomyComponent>();
    if (economy != null) {
      e['economy'] = <String, dynamic>{
        'rate': economy.productionRateTicks,
        'timer': economy.tickTimer,
        'gold': economy.accumulatedGold,
        'food': economy.foodProducedCount,
      };
    }

    final script = bag.get<ScriptComponent>();
    if (script != null) {
      e['script'] = <String, dynamic>{
        'pc': script.pc,
        'ticksAtPc': script.ticksAtPc,
        'running': script.isRunning,
        'params': script.scriptParameters,
        'actions': script.actions.map(_serializeAction).toList(),
      };
    }

    final mesh = bag.get<MeshRender>();
    if (mesh != null) {
      final m = mesh.mesh;
      e['meshRender'] = <String, dynamic>{
        'positions': m.positions.map((p) => p.storage.toList()).toList(),
        'colors': m.colors.map((c) => c.storage.toList()).toList(),
        'indices': m.indices,
        'normals': m.normals?.map((n) => n.storage.toList()).toList(),
        'uvs': m.uvs?.map((u) => u.storage.toList()).toList(),
        'tint': mesh.tint?.storage.toList(),
      };
    }

    if (e.isNotEmpty) entities['$entity'] = e;
  }

  // Pending scheduled commands, grouped by execution tick.
  final commands = <String, dynamic>{};
  simulation.scheduledCommands.forEach((tick, list) {
    commands['$tick'] = list.map((c) => <String, dynamic>{
      'tick': c.tick,
      'playerId': c.playerId,
      'data': c.data,
    }).toList();
  });

  final sim = <String, dynamic>{
    'tick': simulation.currentTick,
    'nextEntityId': world.nextId,
    'entities': entities,
    'commands': commands,
  };
  // The global player inventory lives on the [EconomySystem] (not per-entity),
  // so a game-capable simulation carries it explicitly to round-trip exactly.
  if (simulation is GameSimulation) {
    final inv = simulation.economy.playerInventory;
    sim['gold'] = inv.totalGold;
    sim['food'] = inv.totalFood;
  }
  return jsonEncode(<String, dynamic>{'simulation': sim});
}

/// Restore a [LockstepSimulation] from a string produced by [saveSimulation].
///
/// Clears the current world, re-spawns every saved entity with its saved
/// components, restores the tick and pending command queue, and resets the
/// entity id counter so future spawns keep ids deterministic. Systems already
/// registered on [simulation.world] are untouched and continue running.
void loadSimulation(LockstepSimulation simulation, String json) {
  final root = jsonDecode(json) as Map<String, dynamic>;
  final sim = root['simulation'] as Map<String, dynamic>;

  final world = simulation.world;
  world.clear();

  final nextId = sim['nextEntityId'] as int;
  final entities = sim['entities'] as Map<String, dynamic>;

  // Spawn in ascending entity-id order so ids match the save.
  final ids = entities.keys.map(int.parse).toList()..sort();
  for (final id in ids) {
    final e = entities['$id'] as Map<String, dynamic>;
    // spawn() assigns the next id; since ids were saved in ascending order and
    // _nextId starts at 0, this reproduces the exact original ids.
    final entity = world.spawn();
    assert(entity == id, 'saved entity id $id != spawned $entity');

    final transform = e['transform'] as Map<String, dynamic>?;
    if (transform != null) {
      world.addComponent(entity, Transform(
        position: _vec3(transform['p']),
        rotation: _quat(transform['r']),
        scale: _vec3(transform['s']),
      ));
    }

    final body = e['rigidBody'] as Map<String, dynamic>?;
    if (body != null) {
      final radius = body['radius'];
      final dynamic_ = body['dynamic'] as bool;
      final rb = RigidBody(
        position: _vec3(body['p']),
        velocity: _vec3(body['v']),
        angularVelocity: _vec3(body['av']),
        size: _vec3(body['size']),
        mass: (body['mass'] as num).toDouble(),
        friction: (body['friction'] as num).toDouble(),
        angularRestitution: (body['angularRestitution'] as num).toDouble(),
        angularDamping: (body['angularDamping'] as num).toDouble(),
        rotation: _quat(body['r']),
        dynamic: dynamic_,
        radius: radius?.toDouble(),
        capsuleHalfHeight: (body['capsuleHalfHeight'] as num?)?.toDouble(),
        collisionLayer: body['layer'] as int,
        collisionMask: body['mask'] as int,
      );
      rb.sleeping = body['sleeping'] as bool;
      world.addComponent(entity, rb);
    }

    final iso = e['iso'] as Map<String, dynamic>?;
    if (iso != null) {
      world.addComponent(entity, IsoGridPosition(
        x: iso['x'] as int,
        z: iso['z'] as int,
      ));
    }

    final building = e['building'] as Map<String, dynamic>?;
    if (building != null) {
      world.addComponent(entity, BuildingComponent(
        type: building['type'] as int,
        productionRateTicks: building['rate'] as int,
        cost: building['cost'] as int,
      ));
    }

    final economy = e['economy'] as Map<String, dynamic>?;
    if (economy != null) {
      final ec = EconomyComponent(
        productionRateTicks: economy['rate'] as int,
      )
        ..tickTimer = economy['timer'] as int
        ..accumulatedGold = economy['gold'] as int
        ..foodProducedCount = economy['food'] as int;
      world.addComponent(entity, ec);
    }

    final script = e['script'] as Map<String, dynamic>?;
    if (script != null) {
      final actions = (script['actions'] as List)
          .map((a) => _deserializeAction(a as Map<String, dynamic>))
          .toList();
      final params = script['params'];
      final component = ScriptComponent(
        actions,
        scriptParameters: params is Map<String, dynamic>
            ? params
            : const <String, dynamic>{},
        isRunning: script['running'] as bool? ?? true,
      )
        ..pc = script['pc'] as int
        ..ticksAtPc = script['ticksAtPc'] as int;
      world.addComponent(entity, component);
    }

    final mesh = e['meshRender'] as Map<String, dynamic>?;
    if (mesh != null) {
      final positions = (mesh['positions'] as List)
          .map((l) => _vec3(l)).toList();
      final colors = (mesh['colors'] as List)
          .map((l) => _vec4(l)).toList();
      final normals = mesh['normals'] == null
          ? null
          : (mesh['normals'] as List).map((l) => _vec3(l)).toList();
      final uvs = mesh['uvs'] == null
          ? null
          : (mesh['uvs'] as List).map((l) => _vec2(l)).toList();
      final indices = mesh['indices'] == null
          ? null
          : (mesh['indices'] as List).map((i) => i as int).toList();
      final tint = mesh['tint'] == null
          ? null
          : _vec4(mesh['tint']);
      world.addComponent(entity, MeshRender(
        Mesh(
          positions: positions,
          colors: colors,
          indices: indices,
          normals: normals,
          uvs: uvs,
        ),
        tint: tint,
      ));
    }
  }

  // Restore the pending command queue (grouped by tick).
  final commands = sim['commands'] as Map<String, dynamic>;
  final queue = <int, List<ScheduledCommand>>{};
  commands.forEach((tickStr, list) {
    final tick = int.parse(tickStr);
    queue[tick] = (list as List).map((c) {
      final m = c as Map<String, dynamic>;
      return ScheduledCommand(
        tick: m['tick'] as int,
        playerId: m['playerId'] as int,
        data: m['data'] as Map<String, dynamic>,
      );
    }).toList();
  });

  simulation.restoreTickAndQueue(sim['tick'] as int, queue);
  world.resetEntityCounter(nextId);

  // Restore the global player inventory when the simulation is game-capable.
  if (simulation is GameSimulation) {
    final inv = simulation.economy.playerInventory;
    if (sim['gold'] != null) inv.totalGold = sim['gold'] as int;
    if (sim['food'] != null) inv.totalFood = sim['food'] as int;
    // Rebuild the economy's tracking map so the restored buildings keep minting
    // gold: loadSimulation restores EconomyComponents directly into the world,
    // so without this the economy system would silently stop producing after a
    // rollback or a host migration.
    simulation.economy.reattachFromWorld(world);
  }
}

/// Serialize a [ScriptAction] as a `{type, ...params}` map for save/load.
///
/// Action subclasses are pure data bags, so each type maps to a stable key:
/// `wait`, `mint`, `spawn`, `impulse`, `translate`, `set_tint`. Vectors are
/// stored as plain lists so the JSON stays deterministic and portable.
Map<String, dynamic> _serializeAction(ScriptAction action) {
  if (action is WaitAction) {
    return <String, dynamic>{'type': 'wait', 'ticks': action.ticks};
  }
  if (action is MintAction) {
    return <String, dynamic>{
      'type': 'mint',
      'amount': action.amount,
      'rate': action.productionRateTicks,
    };
  }
  if (action is SpawnAction) {
    return <String, dynamic>{
      'type': 'spawn',
      'mesh': action.meshAsset,
      'position': action.position.storage.toList(),
      'size': action.size.storage.toList(),
    };
  }
  if (action is ImpulseAction) {
    return <String, dynamic>{
      'type': 'impulse',
      'velocity': action.velocity.storage.toList(),
    };
  }
  if (action is TranslateAction) {
    return <String, dynamic>{
      'type': 'translate',
      'delta': action.delta.storage.toList(),
    };
  }
  if (action is SetTintAction) {
    return <String, dynamic>{'type': 'set_tint', 'material': action.materialAsset};
  }
  // Unknown action subclass: degrade to a no-op marker so save never crashes.
  return <String, dynamic>{'type': 'unknown'};
}

/// Restore a [ScriptAction] from the map produced by [_serializeAction].
ScriptAction _deserializeAction(Map<String, dynamic> map) {
  final type = map['type'] as String;
  switch (type) {
    case 'wait':
      return WaitAction(ticks: map['ticks'] as int);
    case 'mint':
      return MintAction(
        amount: map['amount'] as int,
        productionRateTicks: map['rate'] as int? ?? 10,
      );
    case 'spawn':
      return SpawnAction(
        meshAsset: map['mesh'] as String,
        position: _vec3(map['position'] as List),
        size: _vec3(map['size'] as List),
      );
    case 'impulse':
      return ImpulseAction(velocity: _vec3(map['velocity'] as List));
    case 'translate':
      return TranslateAction(delta: _vec3(map['delta'] as List));
    case 'set_tint':
      return SetTintAction(materialAsset: map['material'] as String);
    default:
      // Unknown action: return a zero-duration wait so the script parks safely
      // instead of crashing the load.
      return const WaitAction(ticks: 0);
  }
}

Vector3 _vec3(List l) => Vector3(
    (l[0] as num).toDouble(), (l[1] as num).toDouble(), (l[2] as num).toDouble());

Vector4 _vec4(List l) => Vector4(
    (l[0] as num).toDouble(), (l[1] as num).toDouble(),
    (l[2] as num).toDouble(), (l[3] as num).toDouble());

Vector2 _vec2(List l) => Vector2((l[0] as num).toDouble(), (l[1] as num).toDouble());

Quaternion _quat(List l) => Quaternion(
    (l[0] as num).toDouble(), (l[1] as num).toDouble(),
    (l[2] as num).toDouble(), (l[3] as num).toDouble());
