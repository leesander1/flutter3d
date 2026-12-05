/// RTS Game command builders + wire types.
///
/// Every player + AI action is a JSON [ScheduledCommand] executed at a shared
/// deterministic tick. These builders produce the exact payload shapes the
/// [RtsSimulation.onCommand] dispatcher consumes, so the UI, AI, and network
/// layers all speak one language.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';

/// Command type constants (stable wire strings).
class Cmd {
  static const String placeBuilding = 'PLACE_BUILDING';
  static const String trainUnit = 'TRAIN_UNIT';
  static const String research = 'RESEARCH';
  static const String moveUnit = 'MOVE_UNIT';
  static const String attack = 'ATTACK';
  static const String destroy = 'DESTROY';
  static const String garrison = 'GARRISON';
  static const String ungarrison = 'UNGARRISON';
  static const String aiDecide = 'AI_DECIDE';
  static const String trade = 'TRADE';
  static const String seaTrade = 'SEA_TRADE';
  static const String specialize = 'SPECIALIZE';
  static const String work = 'WORK';
}

/// Build a WORK command scheduled at [tick]: send villager [unitId] to build
/// or work the issuing player's building at tile (x, z).
f3d.ScheduledCommand workCmd({
  required int playerId,
  required int tick,
  required int unitId,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.work,
        'unitId': unitId,
        'x': x,
        'z': z,
      },
    );

/// Build a PLACE_BUILDING command scheduled at [tick].
f3d.ScheduledCommand placeBuildingCmd({
  required int playerId,
  required int tick,
  required int kind,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.placeBuilding,
        'kind': kind,
        'x': x,
        'z': z,
      },
    );

/// Build a TRAIN_UNIT command scheduled at [tick].
f3d.ScheduledCommand trainUnitCmd({
  required int playerId,
  required int tick,
  required int kind,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.trainUnit,
        'kind': kind,
        'x': x,
        'z': z,
      },
    );

/// Build a RESEARCH command scheduled at [tick].
f3d.ScheduledCommand researchCmd({
  required int playerId,
  required int tick,
  required int tier,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{'type': Cmd.research, 'tier': tier},
    );

/// Build a MOVE_UNIT command scheduled at [tick].
f3d.ScheduledCommand moveUnitCmd({
  required int playerId,
  required int tick,
  required int unitId,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.moveUnit,
        'unitId': unitId,
        'x': x,
        'z': z,
      },
    );

/// Build an ATTACK command scheduled at [tick].
f3d.ScheduledCommand attackCmd({
  required int playerId,
  required int tick,
  required int attackerId,
  required int targetId,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.attack,
        'attackerId': attackerId,
        'targetId': targetId,
      },
    );

/// Build a DESTROY command scheduled at [tick]: demolish the building the
/// issuing player owns at tile (x,z).
f3d.ScheduledCommand destroyCmd({
  required int playerId,
  required int tick,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.destroy,
        'x': x,
        'z': z,
      },
    );

/// Build an AI_DECIDE command scheduled at [tick].
f3d.ScheduledCommand aiDecideCmd({
  required int playerId,
  required int tick,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{'type': Cmd.aiDecide},
    );

/// Build a GARRISON command scheduled at [tick]: move friendly unit [unitId]
/// into the garrison-capable building at tile (x, z).
f3d.ScheduledCommand garrisonCmd({
  required int playerId,
  required int tick,
  required int unitId,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.garrison,
        'unitId': unitId,
        'x': x,
        'z': z,
      },
    );

/// Build an UNGARRISON command scheduled at [tick]: release garrisoned unit
/// [unitId] from the building at tile (x, z) back onto the field.
f3d.ScheduledCommand ungarrisonCmd({
  required int playerId,
  required int tick,
  required int unitId,
  required int x,
  required int z,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.ungarrison,
        'unitId': unitId,
        'x': x,
        'z': z,
      },
    );

/// Build a TRADE command scheduled at [tick]: convert [amount] of resource
/// [from] into [to] for the issuing player at their completed Market.
/// The command carries the enum [RtsResource.index] so it serializes as a
/// stable integer over the wire (see [content.RtsResource]).
f3d.ScheduledCommand tradeCmd({
  required int playerId,
  required int tick,
  required RtsResource from,
  required RtsResource to,
  required int amount,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.trade,
        'from': from.index,
        'to': to.index,
        'amount': amount,
      },
    );

/// Build a SEA_TRADE command scheduled at [tick]: convert [amount] of resource
/// [from] into [to] at the player's coastal Dock. Mirrors [tradeCmd] but
/// routes through [rtsSeaTrade] (Dock-gated, 1:1 rate).
f3d.ScheduledCommand seaTradeCmd({
  required int playerId,
  required int tick,
  required RtsResource from,
  required RtsResource to,
  required int amount,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.seaTrade,
        'from': from.index,
        'to': to.index,
        'amount': amount,
      },
    );

/// Build a SPECIALIZE command scheduled at [tick]: pick Academy specialization
/// [spec] for the issuing player at their completed Academy (M42). The spec is
/// a stable integer id (see [Specialization]).
f3d.ScheduledCommand specializeCmd({
  required int playerId,
  required int tick,
  required int spec,
}) =>
    f3d.ScheduledCommand(
      tick: tick,
      playerId: playerId,
      data: <String, dynamic>{
        'type': Cmd.specialize,
        'spec': spec,
      },
    );
