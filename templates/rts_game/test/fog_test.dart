/// Fog of war: vision, exploration memory, remembered enemy buildings.
library;

import 'dart:ui' as ui;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/fog.dart';
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/renderer.dart';
import 'package:rts_game/src/sim.dart';

RtsBuilding _building(int owner, int kind, int x, int z) => RtsBuilding(
      owner: owner,
      kind: kind,
      hp: 100,
      maxHp: 100,
      defense: 0,
      buildTicksLeft: 0,
      x: x,
      z: z,
    );

RtsUnit _scout(int owner, int x, int z) => RtsUnit(
      owner: owner,
      kind: UnitKind.hoplite,
      hp: 120,
      attack: 10,
      speed: 1,
      attackCooldown: 0,
      tileX: x,
      tileZ: z,
    );

void main() {
  test('your buildings and units see around them; the rest is hidden', () {
    final w = f3d.World();
    w.addComponent(w.spawn(), _building(0, BuildingKind.townCenter, 5, 5));
    final fog = RtsFog(viewer: 0, gridSize: 30)..update(w);
    expect(fog.level(5, 5), FogLevel.visible);
    expect(fog.level(10, 5), FogLevel.visible, reason: 'town center sees 7.5');
    expect(fog.level(14, 5), FogLevel.hidden);
    expect(fog.level(-1, 0), FogLevel.hidden);
    expect(fog.amount(14, 5), 1);
  });

  test('explored land stays revealed and enemy buildings are remembered', () {
    final w = f3d.World();
    final scoutEnt = w.spawn();
    final scout = _scout(0, 10, 10);
    w.addComponent(scoutEnt, scout);
    final houseEnt = w.spawn();
    w.addComponent(houseEnt, _building(1, BuildingKind.house, 12, 10));
    final fog = RtsFog(viewer: 0, gridSize: 30)..update(w);
    expect(fog.isVisible(12, 10), isTrue);
    expect(fog.remembered.keys, contains(12 * 30 + 10));

    // The scout walks away: the house tile is explored but out of sight.
    scout.tileX = 25;
    fog.update(w);
    expect(fog.level(12, 10), FogLevel.explored);
    expect(fog.amount(12, 10), closeTo(0.45, 1e-9));

    // Razed out of sight, it is still remembered...
    w.despawn(houseEnt);
    fog.update(w);
    expect(fog.remembered.keys, contains(12 * 30 + 10));

    // ...until you look again.
    scout.tileX = 11;
    fog.update(w);
    expect(fog.remembered, isEmpty);
  });

  test('switching the fog off shows the whole map', () {
    final fog = RtsFog(viewer: 0, gridSize: 10)..off = true;
    expect(fog.level(9, 9), FogLevel.visible);
  });

  test('the renderer draws the seeded map through fog', () {
    final sim = buildSimulation(RtsMode.ai);
    final r = RtsRenderer(
      projection: f3d.IsoProjectionMatrix(
          tileWidth: 40, tileHeight: 20, originX: 0, originY: 0),
      gridSize: kGridSize,
    )..fog = RtsFog(viewer: kHumanPlayerId, gridSize: kGridSize);
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    r.paint(canvas, const ui.Size(800, 600), sim.world);
    r.paintMinimap(canvas, sim.world, canvasSize: const ui.Size(800, 600));
    rec.endRecording().dispose();
    final (ax, az) = kAiTown;
    expect(r.fog!.isExplored(ax, az), isFalse,
        reason: 'the rival town starts out of sight');
    final (hx, hz) = kHumanTown;
    expect(r.fog!.isVisible(hx, hz), isTrue);
  });
}
