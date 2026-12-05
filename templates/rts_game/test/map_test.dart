/// Big map: seeded layout, tile index, pathfinding, camera focus.
library;

import 'dart:ui';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/renderer.dart';
import 'package:rts_game/src/sim.dart';

void _tile(f3d.World w, int x, int z, TerrainType t) {
  final e = w.spawn();
  w.addComponent(e, RtsTile(x: x, z: z, terrain: t));
}

void main() {
  test('seeded map is 64x64 with both towns on land and a legal dock', () {
    final sim = buildSimulation(RtsMode.ai);
    final w = sim.world;
    var tiles = 0;
    for (final e in w.entities) {
      if (w.componentOf<RtsTile>(e) != null) tiles++;
    }
    expect(tiles, kGridSize * kGridSize);
    expect(kGridSize, 64);
    for (final (x, z) in <(int, int)>[kHumanTown, kAiTown]) {
      expect(rtsTileAt(w, x, z)!.terrain, isNot(TerrainType.coast));
    }
    RtsBuilding? dock;
    for (final e in w.entities) {
      final b = w.componentOf<RtsBuilding>(e);
      if (b != null && b.kind == BuildingKind.dock) dock = b;
    }
    expect(dock, isNotNull);
    expect(rtsDockSiteOk(w, dock!.x, dock.z), isTrue);
  });

  test('tile index follows new tiles and a reloaded world', () {
    final w = f3d.World();
    _tile(w, 1, 1, TerrainType.grass);
    expect(rtsTileAt(w, 1, 1), isNotNull);
    expect(rtsTileAt(w, 2, 2), isNull);
    _tile(w, 2, 2, TerrainType.forest);
    expect(rtsTileAt(w, 2, 2)!.terrain, TerrainType.forest);
    w.clear();
    _tile(w, 1, 1, TerrainType.coast);
    expect(rtsTileAt(w, 1, 1)!.terrain, TerrainType.coast);
  });

  test('player lookups follow a cleared and rebuilt world', () {
    final w = f3d.World();
    rtsAddPlayer(w, 0, 0xFF4466AA);
    expect(rtsPlaceBuilding(w, 0, BuildingKind.house, 1, 1), isNotNull);
    // A reload: same entity count, brand new player objects.
    w.clear();
    rtsAddPlayer(w, 0, 0xFF4466AA);
    RtsPlayer p() => w.entities
        .map((e) => w.componentOf<RtsPlayer>(e))
        .whereType<RtsPlayer>()
        .single;
    final woodBefore = p().wood;
    expect(rtsPlaceBuilding(w, 0, BuildingKind.house, 2, 2), isNotNull);
    expect(p().wood, lessThan(woodBefore), reason: 'charged the new player');
  });

  test('a land unit walks around a bay instead of stopping at it', () {
    final w = f3d.World();
    rtsAddPlayer(w, 0, 0xFF4466AA);
    w.systems.add(RtsUnitSystem());
    // 12x9 land with a water barrier at x=6 for z=0..6 (open at z=7..8).
    for (int x = 0; x < 12; x++) {
      for (int z = 0; z < 9; z++) {
        _tile(w, x, z,
            x == 6 && z <= 6 ? TerrainType.coast : TerrainType.grass);
      }
    }
    final e = w.spawn();
    final u = RtsUnit(
      owner: 0,
      kind: UnitKind.hoplite,
      hp: 120,
      attack: 10,
      speed: 1,
      attackCooldown: 0,
      tileX: 2,
      tileZ: 2,
    )
      ..destX = 10
      ..destZ = 2;
    w.addComponent(e, u);
    for (int i = 0; i < 40; i++) {
      w.tick(0.05);
    }
    expect((u.tileX, u.tileZ), (10, 2));
  });

  test('camera focus centers the view and the minimap maps back to tiles', () {
    final proj = f3d.IsoProjectionMatrix(
        tileWidth: 64, tileHeight: 32, originX: 0, originY: 0);
    final r = RtsRenderer(projection: proj, gridSize: 40)
      ..focusX = 30.5
      ..focusZ = 6.5;
    const size = Size(1000, 700);
    r.centerOn(size);
    expect(r.tileAt(500, 350), (x: 30, z: 6));

    // Dragging the map right moves the view toward lower x.
    r.pan(200, 0);
    r.centerOn(size);
    expect(r.tileAt(500, 350)!.x, lessThan(30));

    final mm = r.minimapRect(size);
    final p = r.minimapPoint(mm.center, size)!;
    expect(p.$1, closeTo(20, 1e-9));
    expect(p.$2, closeTo(20, 1e-9));
    expect(r.minimapPoint(const Offset(500, 10), size), isNull);
  });
}
