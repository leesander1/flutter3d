/// Input & picking system: converts screen taps into grid tiles.
///
/// Click-to-tile is the inverse of [IsoProjectionMatrix]: a screen point
/// (sx, sy) is un-projected back to a tile (x, z) at an optional elevation
/// [y]. The conversion is pure arithmetic (no randomness), so it stays
/// deterministic across the lockstep simulation.
///
/// [IsoInputSystem] is the ECS pass: every frame it scans entities carrying
/// a [ScreenTap] component, resolves the tapped tile with
/// [IsoProjectionMatrix.screenToTile], writes a [TileSelection], and clears
/// the tap so one tap never fires twice. A game layer can then read
/// [TileSelection] or route it through
/// [LockstepNetworkSynchronizer.broadcastLocalAction] to schedule a
/// deterministic command.
library;

import 'ecs.dart';
import 'isometric.dart';
import 'network.dart';

/// A pending screen-space tap awaiting tile resolution (one-shot).
class ScreenTap implements Component {
  ScreenTap({
    required this.x,
    required this.y,
    this.elevation = 0.0,
  });

  /// Screen-space X (iso plane).
  final double x;

  /// Screen-space Y (iso plane).
  final double y;

  /// Assumed elevation [y] used for the inverse projection.
  final double elevation;
}

/// The resolved tile under a tap (or `null` when off-grid).
class TileSelection implements Component {
  TileSelection({this.x, this.z});

  /// The selected tile column, or null if the tap was off-grid.
  int? x;

  /// The selected tile row, or null if the tap was off-grid.
  int? z;
}

/// ECS system that resolves [ScreenTap]s into [TileSelection]s each tick.
///
/// Uses the shared [IsoProjectionMatrix] so the click matches what the
/// renderer draws. Off-grid taps produce a [TileSelection] whose `x`/`z` are
/// null. Consumed taps are cleared so the same tap can't re-fire.
class IsoInputSystem extends System {
  IsoInputSystem({IsoProjectionMatrix? matrix})
      : matrix = matrix ?? IsoProjectionMatrix();

  /// The projection used for click-to-tile.
  final IsoProjectionMatrix matrix;

  @override
  void update(World world, double dt) {
    for (final entity in world.query<ScreenTap>()) {
      final tap = world.componentOf<ScreenTap>(entity);
      if (tap == null) continue;

      TileSelection? sel = world.componentOf<TileSelection>(entity);
      if (sel == null) {
        sel = TileSelection();
        world.addComponent(entity, sel);
      }

      final tile = matrix.screenToTile(
        tap.x,
        tap.y,
        y: tap.elevation,
      );
      sel.x = tile?.x;
      sel.z = tile?.z;

      // Consume the tap so it fires exactly once.
      world.removeComponent<ScreenTap>(entity);
    }
  }
}

/// Dispatch a PLACE_BUILDING command for the tile at (tileX, tileZ) through
/// the deterministic lockstep network. Returns the scheduled execution tick,
/// or `null` if the tile is off-grid.
///
/// This is the multiplayer-safe path: the action is not run locally — it is
/// broadcast and executed on the agreed future tick on every client.
int? dispatchPlaceBuilding({
  required LockstepNetworkSynchronizer network,
  required int tileX,
  required int tileZ,
  required int buildingType,
}) {
  if (tileX < 0 || tileZ < 0) return null;
  final targetTick =
      network.simulation.currentTick + network.networkLatencyBufferTicks;
  network.broadcastLocalAction(
    type: 'PLACE_BUILDING',
    data: <String, dynamic>{
      'buildingType': buildingType,
      'x': tileX,
      'z': tileZ,
    },
  );
  return targetTick;
}

/// Convenience: resolve a bare screen point to a tile without an entity.
/// Returns null when the tap is off-grid.
({int x, int z})? screenToTile({
  required IsoProjectionMatrix matrix,
  required double sx,
  required double sy,
  double elevation = 0.0,
}) =>
    matrix.screenToTile(sx, sy, y: elevation);
