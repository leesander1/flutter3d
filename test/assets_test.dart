import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('asset pipeline', () {
    test('buildAssetLibrary parses mesh/material/texture manifest', () {
      const manifest = '''
{
  "assets": {
    "cube":  {"type": "mesh", "builder": "cuboid"},
    "grid":  {"type": "mesh", "builder": "iso", "gridSize": 3},
    "hero":  {"type": "mesh", "obj": "v -1 -1 0\\nv 1 -1 0\\nv 0 1 0\\nf 1 2 3"},
    "gold":  {"type": "material", "color": [1.0, 0.85, 0.2, 1.0]},
    "check": {"type": "texture", "checks": 2}
  }
}
''';
      final library = buildAssetLibrary(manifest);
      expect(library, isNotNull);
      expect(library!.meshCount, 3);
      expect(library.materialCount, 1);
      expect(library.textureCount, 1);

      final cube = library.mesh('cube');
      expect(cube, isNotNull);
      expect(cube!.positions.length, greaterThan(0));

      final grid = library.mesh('grid');
      expect(grid, isNotNull);

      final hero = library.mesh('hero');
      expect(hero!.positions.length, 3); // one triangle

      final gold = library.material('gold');
      expect(gold!.color.x, 1.0);
      expect(gold.color.g, closeTo(0.85, 1e-6));

      final check = library.texture('check');
      expect(check!.checks, 2);
    });

    test('missing or malformed manifest returns null (no crash)', () {
      expect(buildAssetLibrary('not json'), isNull);
      expect(buildAssetLibrary('{"assets": 123}'), isNull);
      expect(buildAssetLibrary('{}'), isNull);
      expect(buildAssetLibrary('{"assets": {"x": {"type": "unknown"}}}'),
          isNotNull);
    });

    test('AssetManifest wraps library entries as typed assets', () {
      final library = buildAssetLibrary(
        '{"assets": {"cube": {"type": "mesh", "builder": "cuboid"}}}')!;
      final manifest = AssetManifest(library);
      final m = manifest.mesh('cube');
      expect(m, isNotNull);
      expect(m!.name, 'cube');
      expect(manifest.mesh('nope'), isNull);
    });
  });
}
