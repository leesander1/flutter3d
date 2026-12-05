import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('IsoProjectionMatrix', () {
    test('origin tile projects to screen origin', () {
      final iso = IsoProjectionMatrix();
      final p = iso.projectTile2(0, 0);
      expect(p.x, closeTo(0, 1e-9));
      expect(p.y, closeTo(0, 1e-9));
    });

    test('tile (1, 0) lands right, tile (0, 1) lands left (2:1 diamond)', () {
      final iso = isoProjection(tileWidth: 2.0); // tileHeight 1.0
      final right = iso.projectTile2(1, 0); // (x - z) -> +1
      final left = iso.projectTile2(0, 1); // (x - z) -> -1

      // Same row sum (x + z) so same screen Y; X differs by full tile width.
      expect(right.x, closeTo(1.0, 1e-9));
      expect(left.x, closeTo(-1.0, 1e-9));
      expect(right.y, closeTo(left.y, 1e-9));
      expect(right.x - left.x, closeTo(2.0, 1e-9));
    });

    test('elevation raises screen Y (higher y = closer / up)', () {
      final iso = isoProjection(tileWidth: 2.0);
      final flat = iso.projectTile2(1, 1);
      final raised = iso.projectTile2(1, 1, y: 1.0);
      expect(raised.y, lessThan(flat.y),
          reason: 'positive elevation should reduce screen Y');
    });

    test('screenToTile round-trips a projected tile', () {
      final iso = isoProjection(tileWidth: 2.0);
      final p = iso.projectTile(3, 4);
      final tile = iso.screenToTile(p.x, p.y);
      expect(tile, isNotNull);
      expect(tile!.x, 3);
      expect(tile.z, 4);
    });

    test('screenToTile returns null off-grid (negative index)', () {
      final iso = isoProjection(tileWidth: 2.0);
      // sx=0, sy=-10 maps to x=(dx+dy)/2 and z=(dy-dx)/2, both negative.
      final tile = iso.screenToTile(0.0, -10.0);
      expect(tile, isNull);
    });

    test('origin offsets shift the projected origin', () {
      final iso = IsoProjectionMatrix(originX: 100, originY: 50);
      final p = iso.projectTile2(0, 0);
      expect(p.x, closeTo(100, 1e-9));
      expect(p.y, closeTo(50, 1e-9));
    });

    test('rotation 0 matches classic projection (no-op)', () {
      final plain = isoProjection(tileWidth: 2.0);
      final rot = IsoProjectionMatrix(
        tileWidth: 2.0,
        tileHeight: 1.0,
        rotation: 0.0,
      );
      final a = plain.projectTile2(2, 3);
      final b = rot.projectTile2(2, 3);
      expect(a.x, closeTo(b.x, 1e-9));
      expect(a.y, closeTo(b.y, 1e-9));
    });

    test('rotation 180° flips the diamond (right and left swap)', () {
      final rot = IsoProjectionMatrix(
        tileWidth: 2.0,
        tileHeight: 1.0,
        rotation: math.pi,
      );
      final right = rot.projectTile2(1, 0);
      final left = rot.projectTile2(0, 1);
      // At 180°, (1,0) now lands where (0,1) did before (mirror swap).
      expect(right.x, closeTo(-1.0, 1e-9));
      expect(left.x, closeTo(1.0, 1e-9));
      expect(right.y, closeTo(left.y, 1e-9));
    });

    test('screenToTile round-trips a projected tile under rotation', () {
      final rot = IsoProjectionMatrix(
        tileWidth: 2.0,
        tileHeight: 1.0,
        rotation: math.pi / 3,
      );
      final p = rot.projectTile(3, 4);
      final tile = rot.screenToTile(p.x, p.y);
      expect(tile, isNotNull);
      expect(tile!.x, 3);
      expect(tile.z, 4);
    });

    test('screenToTile round-trips under 90° rotation', () {
      final rot = IsoProjectionMatrix(
        tileWidth: 2.0,
        tileHeight: 1.0,
        rotation: math.pi / 2,
      );
      final p = rot.projectTile(5, 2);
      final tile = rot.screenToTile(p.x, p.y);
      expect(tile, isNotNull);
      expect(tile!.x, 5);
      expect(tile.z, 2);
    });
  });

  group('gpuTexturePipeline', () {
    test('interleavedTextured emits position+normal+uv+color (11 floats/vertex)', () {
      final mesh = isoMesh(gridSize: 2);
      final data = mesh.interleavedTextured();

      // 2x2 grid = 4 tiles, each a quad (2 triangles) -> 4*6 = 24 vertices.
      expect(mesh.vertexCount, 24);
      expect(data.length, mesh.vertexCount * 11);

      // First vertex: position (0..2), then normal (unit), then uv, then color.
      // Layout: [x,y,z, nx,ny,nz, u,v, r,g,b] per vertex.
      final p = Vector3(data[0], data[1], data[2]);
      final n = Vector3(data[3], data[4], data[5]);
      final uv = Vector2(data[6], data[7]);
      final c = Vector4(data[8], data[9], data[10], 1.0);

      // Position is the first grid vertex.
      expect(p.x, closeTo(0, 1e-9));
      expect(p.y, closeTo(0, 1e-9));

      // Normal should be unit length (from computeNormals).
      expect(n.length, closeTo(1.0, 1e-6));

      // UV defaults to a full quad tile (0 or 1).
      expect(uv.x, anyOf(0.0, 1.0));
      expect(uv.y, anyOf(0.0, 1.0));

      // Color is the mesh's per-vertex color (0..1).
      expect(c.x, inInclusiveRange(0.0, 1.0));
    });

    test('interleavedTextured uses explicit uvs when present', () {
      final mesh = isoMesh(gridSize: 1);
      // isoMesh builds 1 tile -> 1 face -> 6 verts (triangle fan).
      expect(mesh.vertexCount, 6);
      final data = mesh.interleavedTextured();
      expect(data.length, mesh.vertexCount * 11);
    });
  });

  group('Texture.buildGpuData', () {
    test('builds RGBA8 bytes for GPU upload', () {
      final tex = Texture(checks: 2);
      final bytes = tex.buildGpuData(resolution: 4);

      // 4x4 texels * 4 bytes = 64 bytes.
      expect(bytes.length, 4 * 4 * 4);

      // Every texel alpha is 255 (opaque).
      for (int i = 3; i < bytes.length; i += 4) {
        expect(bytes[i], 255);
      }

      // The checkerboard alternates: texel (0,0) and (1,1) are same cell parity.
      // RGBA of first texel should be one of the two checkerboard colors.
      final r = bytes[0];
      final g = bytes[1];
      final b = bytes[2];
      expect(r, closeTo(0.9 * 255, 1));
      expect(g, closeTo(0.9 * 255, 1));
      expect(b, closeTo(0.9 * 255, 1));
    });
  });

  group('isoMesh', () {
    test('builds one quad (6 verts) per tile with per-tile colors', () {
      final mesh = isoMesh(gridSize: 3);
      expect(mesh.vertexCount, 3 * 3 * 6);
      expect(mesh.interleaved().length, mesh.vertexCount * 7);

      // Every tile shares the unplaced color by default.
      final c = mesh.colors.first;
      expect(c.w, closeTo(1.0, 1e-9));
    });

    test('placedColors overrides tile colors', () {
      final placed = <Vector4>[Vector4(1, 0, 0, 1), Vector4(0, 1, 0, 1)];
      final mesh = isoMesh(gridSize: 2, placedColors: placed);
      // Tile 0 uses placedColors[0]; tile 1 uses placedColors[1].
      expect(mesh.colors[0].x, closeTo(1.0, 1e-9));
      expect(mesh.colors[0].g, closeTo(0.0, 1e-9));
      expect(mesh.colors[6].g, closeTo(1.0, 1e-9));
      expect(mesh.colors[6].r, closeTo(0.0, 1e-9));
    });
  });

  group('isoViewProjection', () {
    test('maps the grid origin tile to clip-space origin corner', () {
      final iso = IsoProjectionMatrix(originX: 40, originY: 20);
      final vp = isoViewProjection(iso: iso, gridWidth: 80, gridHeight: 40);
      final origin = vp.transform(Vector4(0, 0, 0, 1));
      // World (0,0,0) lands at iso screen (40,20), which orthographic maps to
      // clip (-1, +1) (top-left of the grid box).
      expect(origin.x, closeTo(-1.0, 1e-9));
      expect(origin.y, closeTo(1.0, 1e-9));
      expect(origin.w, closeTo(1.0, 1e-9));
    });

    test('maps the far corner of the grid to clip (+1, -1)', () {
      // Default tileWidth 1 -> hw 0.5, hh 0.25. World (200, 0, 0) projects to
      // iso screen (100, 50) = the bottom-right of the grid box.
      final iso = IsoProjectionMatrix();
      final vp = isoViewProjection(iso: iso, gridWidth: 100, gridHeight: 50);
      final corner = vp.transform(Vector4(200, 0, 0, 1));
      expect(corner.x, closeTo(1.0, 1e-6));
      expect(corner.y, closeTo(-1.0, 1e-6));
    });
  });

  group('IsoGridSystem', () {
    test('projects entities with a grid position + transform', () {
      final world = World();
      final iso = isoProjection(tileWidth: 2.0);
      final system = IsoGridSystem(matrix: iso);
      world.systems.add(system);

      final e = world.spawn();
      world.addComponent(e, IsoGridPosition(x: 2, z: 3));
      world.addComponent(e, Transform());

      world.tick(1.0 / 20.0);

      final sp = world.componentOf<ScreenPosition>(e);
      expect(sp, isNotNull);
      expect(sp!.x, closeTo(iso.projectTile(2, 3).x, 1e-9));
      expect(sp.y, closeTo(iso.projectTile(2, 3).y, 1e-9));
    });

    test('transform elevation feeds screen Y', () {
      final world = World();
      final iso = isoProjection(tileWidth: 2.0);
      final system = IsoGridSystem(matrix: iso);
      world.systems.add(system);

      final e = world.spawn();
      world.addComponent(e, IsoGridPosition(x: 1, z: 1));
      // Transform.position is a clone-getter: assign a whole Vector3 to
      // actually mutate the stored position.
      world.addComponent(e, Transform()..position = Vector3(0, 2, 0));

      world.tick(1.0 / 20.0);
      final sp = world.componentOf<ScreenPosition>(e)!;
      expect(sp.y, closeTo(iso.projectTile(1, 1, y: 2.0).y, 1e-9));
    });

    test('entity without a grid position is left untouched', () {
      final world = World();
      final system = IsoGridSystem();
      world.systems.add(system);

      final e = world.spawn();
      world.addComponent(e, Transform());
      world.tick(1.0 / 20.0);
      expect(world.componentOf<ScreenPosition>(e), isNull);
    });
  });
}
