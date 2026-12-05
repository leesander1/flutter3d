/// Fog of war for one viewing player.
///
/// The map starts hidden. Each frame [RtsFog.update] works out what the
/// viewer's units and buildings can see:
///   * **visible** tiles are shown live,
///   * **explored** tiles (seen before, nobody looking now) stay revealed but
///     dimmed: terrain and scenery show, enemy units do not, and enemy
///     buildings show as they were last seen ([remembered]),
///   * **hidden** tiles are never seen and stay under fog.
///
/// This is a view of the world, not part of it: the deterministic sim (and
/// the AI) are untouched, so lockstep and snapshots work as before.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';
import 'sim.dart';

/// Fog state of one tile.
enum FogLevel { visible, explored, hidden }

class RtsFog {
  RtsFog({required this.viewer, required this.gridSize})
      : _explored = Uint8List(gridSize * gridSize),
        _visible = Uint8List(gridSize * gridSize);

  /// The player whose eyes the fog follows.
  final int viewer;
  final int gridSize;

  final Uint8List _explored;
  final Uint8List _visible;
  late final Uint8List _was = Uint8List(gridSize * gridSize);

  /// Bumped whenever what is visible or explored changes, so views can cache
  /// fogged drawing until it does.
  int version = 0;

  /// Enemy buildings as last seen, by tile key (x * gridSize + z). Copies, so
  /// a building razed out of sight still shows until you look again.
  final Map<int, RtsBuilding> remembered = <int, RtsBuilding>{};

  /// How many tiles a unit of [kind] sees.
  static double unitSight(int kind) => switch (kind) {
        UnitKind.villager => 3,
        UnitKind.archer || UnitKind.cavalry || UnitKind.trireme => 5.5,
        UnitKind.catapult => 3.5,
        _ => 4.5,
      };

  /// How many tiles a building of [kind] sees once complete (a site sees 2).
  static double buildingSight(int kind) => switch (kind) {
        BuildingKind.townCenter => 7.5,
        BuildingKind.tower => 8.5,
        BuildingKind.gate || BuildingKind.wall => 3.5,
        BuildingKind.dock || BuildingKind.temple => 5,
        _ => 3.5,
      };

  bool _in(int x, int z) => x >= 0 && z >= 0 && x < gridSize && z < gridSize;

  /// Fog state of tile (x, z); off the map counts as hidden.
  FogLevel level(int x, int z) {
    if (off) return FogLevel.visible;
    if (!_in(x, z)) return FogLevel.hidden;
    final k = x * gridSize + z;
    if (_visible[k] != 0) return FogLevel.visible;
    if (_explored[k] != 0) return FogLevel.explored;
    return FogLevel.hidden;
  }

  bool isVisible(int x, int z) => level(x, z) == FogLevel.visible;
  bool isExplored(int x, int z) => level(x, z) != FogLevel.hidden;

  /// 0 (clear) .. 1 (hidden) fog amount for tile (x, z), for shading.
  double amount(int x, int z) => switch (level(x, z)) {
        FogLevel.visible => 0,
        FogLevel.explored => 0.45,
        FogLevel.hidden => 1,
      };

  /// Recompute vision from [world] and remember enemy buildings in sight.
  void update(f3d.World world) {
    if (off) return;
    _was.setAll(0, _visible);
    _visible.fillRange(0, _visible.length, 0);
    final enemies = <RtsBuilding>[];
    for (final e in rtsActors(world)) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) {
        if (b.owner == viewer) {
          _reveal(b.x + 0.5, b.z + 0.5,
              b.isComplete ? buildingSight(b.kind) : 2);
        } else {
          enemies.add(b);
        }
        continue;
      }
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && u.owner == viewer) {
        _reveal((u.tileX ?? 0) + 0.5, (u.tileZ ?? 0) + 0.5, unitSight(u.kind));
      }
    }
    for (int k = 0; k < _visible.length; k++) {
      if (_visible[k] != _was[k]) {
        version++;
        break;
      }
    }
    // Whatever is in sight now replaces the memory of those tiles.
    remembered.removeWhere((k, _) => _visible[k] != 0);
    for (final b in enemies) {
      if (!isVisible(b.x, b.z)) continue;
      remembered[b.x * gridSize + b.z] = RtsBuilding(
        owner: b.owner,
        kind: b.kind,
        hp: b.hp,
        maxHp: b.maxHp,
        defense: b.defense,
        buildTicksLeft: b.buildTicksLeft,
        x: b.x,
        z: b.z,
      );
    }
  }

  void _reveal(double cx, double cz, double r) {
    final x0 = math.max(0, (cx - r).floor()), x1 = math.min(gridSize - 1, (cx + r).floor());
    final z0 = math.max(0, (cz - r).floor()), z1 = math.min(gridSize - 1, (cz + r).floor());
    final r2 = r * r;
    for (int x = x0; x <= x1; x++) {
      for (int z = z0; z <= z1; z++) {
        final dx = x + 0.5 - cx, dz = z + 0.5 - cz;
        if (dx * dx + dz * dz > r2) continue;
        final k = x * gridSize + z;
        _visible[k] = 1;
        _explored[k] = 1;
      }
    }
  }

  /// When true the whole map shows (e.g. once the match is over).
  bool get off => _off;
  set off(bool v) {
    if (v != _off) version++;
    _off = v;
  }

  bool _off = false;

  /// The nearest never-seen land tile to (x, z), or null when everything is
  /// explored. Ties break on (x, z) so the choice is deterministic.
  (int, int)? nearestUnexplored(int x, int z, bool Function(int, int) land) {
    (int, int)? best;
    var bestD = 1 << 30;
    for (int tx = 0; tx < gridSize; tx++) {
      for (int tz = 0; tz < gridSize; tz++) {
        if (_explored[tx * gridSize + tz] != 0 || !land(tx, tz)) continue;
        final d = (tx - x).abs() + (tz - z).abs();
        if (d < bestD) {
          bestD = d;
          best = (tx, tz);
        }
      }
    }
    return best;
  }

  /// Saved form: explored tile keys and remembered buildings (for an AI's
  /// fog, which must survive save/load so its decisions replay exactly).
  Map<String, dynamic> toJson() => <String, dynamic>{
        'explored': <int>[
          for (int k = 0; k < _explored.length; k++)
            if (_explored[k] != 0) k,
        ],
        'remembered': <List<int>>[
          for (final b in remembered.values)
            <int>[
              b.owner, b.kind, b.hp, b.maxHp, b.defense, b.buildTicksLeft,
              b.x, b.z,
            ],
        ],
      };

  /// Restore from [toJson] output.
  void restore(Map<String, dynamic> j) {
    version++;
    _explored.fillRange(0, _explored.length, 0);
    for (final k in (j['explored'] as List).cast<int>()) {
      if (k >= 0 && k < _explored.length) _explored[k] = 1;
    }
    remembered.clear();
    for (final r in (j['remembered'] as List)) {
      final v = (r as List).cast<int>();
      remembered[v[6] * gridSize + v[7]] = RtsBuilding(
        owner: v[0],
        kind: v[1],
        hp: v[2],
        maxHp: v[3],
        defense: v[4],
        buildTicksLeft: v[5],
        x: v[6],
        z: v[7],
      );
    }
  }
}
