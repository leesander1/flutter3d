/// RTS Game lockstep simulation — wires the deterministic world, command
/// dispatcher, and AI seats into the engine's [f3d.LockstepSimulation].
///
/// Every action (human or AI) is a JSON [f3d.ScheduledCommand] executed at a
/// shared deterministic tick by [onCommand]. AI seats are triggered by
/// AI_DECIDE commands scheduled on the same queue, so AI play reproduces
/// identically on every client + the authoritative server.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'ai.dart';
import 'commands.dart';
import 'content.dart';
import 'sim.dart';

/// The RTS Game lockstep simulation. Owns the ECS world (registered systems) and
/// the command dispatch loop.
class RtsSimulation extends f3d.LockstepSimulation {
  RtsSimulation({List<RtsAI>? aiSeats, super.ticksPerSecond = 20})
      : _aiSeats = aiSeats ?? <RtsAI>[] {
    world.systems
      ..add(RtsWorkSystem())
      ..add(RtsConstructionSystem())
      ..add(RtsEconomySystem())
      ..add(RtsUpkeepSystem())
      ..add(RtsPopulationSystem())
      ..add(RtsResearchSystem())
      ..add(RtsUnitSystem())
      ..add(RtsCombatSystem())
      ..add(RtsGarrisonSystem())
      ..add(RtsRepairSystem())
      ..add(RtsEliminationSystem());
    // Schedule the first AI decision window for each seat.
    _scheduleAiDecide(_kFirstDecideTick);
  }

  /// Ticks at which each AI seat is asked to decide (aligned with the AI's
  /// internal 20-tick cadence starting at 10).
  static const int _kFirstDecideTick = 10;

  final List<RtsAI> _aiSeats;

  /// The AI seats driving this sim (for save/load: their mutable RNG + build
  /// cursor state must persist or replay diverges).
  List<RtsAI> get aiSeats => _aiSeats;

  /// Serializable snapshot of every AI seat's deterministic mutable state.
  List<Map<String, dynamic>> snapshotAiSeats() =>
      _aiSeats.map((ai) => ai.snapshot()).toList();

  /// Restore AI seats from a [snapshotAiSeats] snapshot (after a load).
  void restoreAiSeats(List<Map<String, dynamic>> snaps) {
    final n = snaps.length > _aiSeats.length ? _aiSeats.length : snaps.length;
    for (int i = 0; i < n; i++) {
      _aiSeats[i].restore(snaps[i]);
    }
  }

  /// Dispatch a scheduled command to the matching simulation action.
  @override
  void onCommand(f3d.ScheduledCommand command) {
    final data = command.data;
    final playerId = command.playerId;
    switch (data['type']) {
      case Cmd.placeBuilding:
        rtsPlaceBuilding(world, playerId, data['kind'] as int,
            data['x'] as int, data['z'] as int);
      case Cmd.trainUnit:
        rtsTrainUnit(world, playerId, data['kind'] as int,
            data['x'] as int, data['z'] as int);
      case Cmd.research:
        rtsResearch(world, playerId, data['tier'] as int);
      case Cmd.moveUnit:
        rtsMoveUnit(world, playerId, data['unitId'] as int,
            data['x'] as int, data['z'] as int);
      case Cmd.work:
        rtsAssignWork(world, playerId, data['unitId'] as int,
            data['x'] as int, data['z'] as int);
      case Cmd.attack:
        rtsAttack(world, playerId, data['attackerId'] as int,
            data['targetId'] as int);
            case Cmd.destroy:
        rtsDestroyBuilding(world, playerId, data['x'] as int, data['z'] as int);
      case Cmd.garrison:
        rtsGarrisonUnit(world, playerId, data['unitId'] as int,
            data['x'] as int, data['z'] as int);
      case Cmd.ungarrison:
        rtsUngarrisonUnit(world, playerId, data['unitId'] as int,
            data['x'] as int, data['z'] as int);
      case Cmd.trade:
        rtsTrade(world, playerId,
            RtsResource.values[data['from'] as int],
            RtsResource.values[data['to'] as int],
            data['amount'] as int);
      case Cmd.seaTrade:
        rtsSeaTrade(world, playerId,
            RtsResource.values[data['from'] as int],
            RtsResource.values[data['to'] as int],
            data['amount'] as int);
      case Cmd.specialize:
        rtsSpecialize(world, playerId, data['spec'] as int);
      case Cmd.aiDecide:
        _runAiDecide(playerId);
      default:
        // Unknown command types are ignored deterministically.
    }
  }

  /// Ask the AI seat owning [playerId] to decide, then schedule its emitted
  /// commands and the next decision window on the shared queue.
  void _runAiDecide(int playerId) {
    for (final ai in _aiSeats) {
      if (ai.playerId != playerId) continue;
      final batch = ai.decide(world, currentTick);
      for (final c in batch) {
        addCommandForTick(c.tick, c);
      }
      addCommandForTick(
        currentTick + 20,
        aiDecideCmd(playerId: playerId, tick: currentTick + 20),
      );
    }
  }

  void _scheduleAiDecide(int tick) {
    for (final ai in _aiSeats) {
      addCommandForTick(tick, aiDecideCmd(playerId: ai.playerId, tick: tick));
    }
  }
}
