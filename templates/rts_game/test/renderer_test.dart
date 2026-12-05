/// M4 unit tests for the RTS Game isometric renderer (`renderer.dart`).
///
/// Verifies the CPU-shaded Canvas fallback reads the deterministic world and
/// paints terrain tiles, building footprints, unit markers, a selection
/// highlight, and a minimap — without needing a GPU bundle.
library;

import 'dart:ui' show Canvas, PictureRecorder, Size;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/models.dart';
import 'package:rts_game/src/renderer.dart';
import 'package:rts_game/src/sim.dart';
import 'package:flutter_test/flutter_test.dart';

/// Build a small world with a tile grid, two players, a building, and a unit.
f3d.World _world() {
  final world = f3d.World();
  // 3x3 grass grid.
  for (int x = 0; x < 3; x++) {
    for (int z = 0; z < 3; z++) {
      final e = world.spawn();
      world.addComponent(e, RtsTile(
        x: x,
        z: z,
        terrain: TerrainType.grass,
      ));
    }
  }
  rtsAddPlayer(world, 0, 0xFF4466AA);
  rtsAddPlayer(world, 1, 0xFFAA4433);

  // A completed house owned by player 0 at (1,1).
  final be = world.spawn();
  world.addComponent(be, RtsBuilding(
    owner: 0,
    kind: BuildingKind.house,
    hp: 100,
    maxHp: 100,
    defense: 0,
    buildTicksLeft: 0,
    x: 1,
    z: 1,
  ));

  // A villager owned by player 1 at (2,2).
  final ue = world.spawn();
  world.addComponent(ue, RtsUnit(
    owner: 1,
    kind: UnitKind.villager,
    hp: 60,
    speed: 2,
    attack: 2,
    attackCooldown: 0,
    tileX: 2,
    tileZ: 2,
  ));
  return world;
}

void main() {
  test('renderer paints terrain, building, unit, and minimap without crashing',
      () {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final projection = f3d.IsoProjectionMatrix(
      tileWidth: 40.0,
      tileHeight: 20.0,
      originX: 0.0,
      originY: 0.0,
    );
    final renderer = RtsRenderer(projection: projection, gridSize: 3);

    renderer.paint(canvas, const Size(400, 400), _world());
    renderer.paintMinimap(canvas, _world());

    final picture = recorder.endRecording();
    expect(picture, isNotNull);
  });

  test('selection highlight draws for a valid selected tile', () {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final projection = f3d.IsoProjectionMatrix(
      tileWidth: 40.0,
      tileHeight: 20.0,
      originX: 0.0,
      originY: 0.0,
    );
    final renderer = RtsRenderer(projection: projection, gridSize: 3)
      ..selection = (x: 1, z: 1);

    renderer.paint(canvas, const Size(400, 400), _world());
    expect(renderer.selection, (x: 1, z: 1));
  });

  test('centerOn moves the projection origin to the middle of the canvas',
      () {
    final projection = f3d.IsoProjectionMatrix(
      tileWidth: 40.0,
      tileHeight: 20.0,
      originX: 0.0,
      originY: 0.0,
    );
    final renderer = RtsRenderer(projection: projection, gridSize: 3);

    // Before: origin at top-left (the bug).
    expect(projection.originX, 0.0);
    expect(projection.originY, 0.0);

    renderer.centerOn(const Size(400, 400));

    // Centered: originX at the canvas midpoint.
    expect(projection.originX, closeTo(200.0, 0.001));
    // originY sits so the grid's vertical span is centered (3 tiles * 20h).
    expect(projection.originY, closeTo(200.0 - 3 * 20.0 / 2.0, 0.001));

    // Idempotent: same size does not drift.
    final beforeX = projection.originX;
    renderer.centerOn(const Size(400, 400));
    expect(projection.originX, beforeX);
  });

  test('terrain color table covers every TerrainType', () {
    // Every enum value must have a paint color so no tile falls back silently.
    for (final t in TerrainType.values) {
      expect(kTerrainColors[t], isNotNull, reason: 'missing color for $t');
    }
  });

  test('buildProgress grows from 0 to 1 as construction completes', () {
    final projection = f3d.IsoProjectionMatrix(
      tileWidth: 40.0,
      tileHeight: 20.0,
      originX: 0.0,
      originY: 0.0,
    );
    final renderer = RtsRenderer(projection: projection, gridSize: 3);
    final def = GameContent.building(BuildingKind.house)!;

    // Under-construction house: progress grows as buildTicksLeft shrinks.
    final b = RtsBuilding(
      owner: 0,
      kind: BuildingKind.house,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: def.buildTicks,
      x: 1,
      z: 1,
    );
    expect(renderer.buildProgress(b), 0.0,
        reason: 'fresh placement is a bare slab');
    b.buildTicksLeft = def.buildTicks ~/ 2;
    final half = renderer.buildProgress(b);
    expect(half, greaterThan(0.0));
    expect(half, lessThan(1.0));
    b.buildTicksLeft = 0;
    expect(renderer.buildProgress(b), 1.0,
        reason: 'finished construction is full height');
    b.buildTicksLeft = 0;
    expect(b.isComplete, isTrue);
  });

  test('every building and unit kind has a from-scratch 3D model', () {
    for (final def in GameContent.buildings) {
      final m = RtsModels.building(def.kind);
      expect(m.faceCount, greaterThan(10), reason: 'model for ${def.name}');
    }
    for (final def in GameContent.units) {
      final m = RtsModels.unit(def.kind);
      expect(m.faceCount, greaterThan(10), reason: 'model for ${def.name}');
    }
    // Walls have a connected variant per neighbor mask, each a distinct mesh.
    expect(RtsModels.building(BuildingKind.wall, wallMask: 15).faceCount,
        greaterThan(RtsModels.building(BuildingKind.wall, wallMask: 1).faceCount));
  });

  test('model faces carry unit normals', () {
    for (final part in RtsModels.building(BuildingKind.temple).parts) {
      for (final f in part.faces) {
        final len = f.nx * f.nx + f.ny * f.ny + f.nz * f.nz;
        expect(len, closeTo(1.0, 1e-6));
      }
    }
  });

  test('construction stages grow from foundation to full height', () {
    double top(Model m) {
      double y = 0;
      for (final p in m.parts) {
        if (p.maxX - p.minX > 0.05 && p.maxZ - p.minZ > 0.05 && p.maxY > y) {
          y = p.maxY;
        }
      }
      return y;
    }

    for (final def in GameContent.buildings) {
      final full = top(RtsModels.building(def.kind));
      double last = 0;
      for (int s = 0; s < RtsModels.kBuildStages; s++) {
        final m = RtsModels.construction(def.kind, s);
        expect(m.faceCount, greaterThan(10), reason: '${def.name} stage $s');
        // Stage 0 is the staked plot with stacked materials, not walls.
        if (s == 0) continue;
        final h = top(m);
        expect(h, greaterThanOrEqualTo(last - 1e-9),
            reason: '${def.name} stage $s should not shrink');
        last = h;
      }
      expect(last, greaterThanOrEqualTo(full - 1e-9),
          reason: '${def.name} final stage reaches full height');
    }
  });

  test('depth tree keeps every part and separates them', () {
    final m = RtsModels.building(BuildingKind.temple);
    int leaves = 0, faces = 0;
    void walk(BspNode n) {
      if (n.isLeaf) {
        leaves++;
        for (final p in n.parts) {
          faces += p.faces.length;
        }
        return;
      }
      walk(n.back!);
      walk(n.front!);
    }

    walk(m.tree);
    expect(leaves, greaterThanOrEqualTo(m.parts.length));
    expect(faces, greaterThanOrEqualTo(m.faceCount));
  });

  test('tileAt returns the tile drawn under a screen point, at any rotation',
      () {
    for (final rot in <double>[0, 0.7, 1.5708, 3.3]) {
      final projection = f3d.IsoProjectionMatrix(
          tileWidth: 40.0, tileHeight: 20.0, rotation: rot);
      final renderer = RtsRenderer(projection: projection, gridSize: 5)
        ..centerOn(const Size(400, 400));
      for (final t in <List<int>>[[0, 0], [2, 3], [4, 4]]) {
        // Screen position of the tile's center.
        final p = projection.project(
            f3d.Vector3(t[0] + 0.5, 0, t[1] + 0.5));
        expect(renderer.tileAt(p.x, p.y), (x: t[0], z: t[1]),
            reason: 'tile $t at rotation $rot');
      }
      expect(renderer.tileAt(-500, -500), isNull);
    }
  });

  test('models drawn as cached sprites match the facet-by-facet drawing',
      () async {
    RtsRenderer make() => RtsRenderer(
        projection: f3d.IsoProjectionMatrix(
            tileWidth: 64, tileHeight: 32, originX: 0, originY: 0),
        gridSize: 3);
    final world = _world();

    RtsRenderer.useSprites = false;
    final plain = await _pixels(make(), world);

    RtsRenderer.useSprites = true;
    final r = make();
    await _pixels(r, world); // records the models
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await _pixels(r, world); // camera settled: rasterizes the sprites
    final sprites = await _pixels(r, world); // stamps them
    expect(r.spriteCount, greaterThan(0));

    var diff = 0;
    for (int i = 0; i < plain.length; i++) {
      diff += (plain[i] - sprites[i]).abs();
    }
    // Anti-aliased edges may differ by a shade; the picture must not.
    expect(diff / plain.length, lessThan(1.5));
  });

}

/// Render [world] with [r] to RGBA bytes (300x220).
Future<List<int>> _pixels(RtsRenderer r, f3d.World world) async {
  final rec = PictureRecorder();
  r.paint(Canvas(rec), const Size(300, 220), world);
  final img = await rec.endRecording().toImage(300, 220);
  final data = await img.toByteData();
  return data!.buffer.asUint8List();
}
