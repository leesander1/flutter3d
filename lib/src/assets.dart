/// Deterministic asset / authoring pipeline.
///
/// Content is authored as a JSON *manifest* and baked into an [AssetLibrary] at
/// runtime by [buildAssetLibrary]. The library is a named registry of meshes,
/// materials, and textures that gameplay (e.g. the [ScriptSystem] in
/// `scripting.dart`) can look up by name.
///
/// The pipeline is pure Dart — no IO, no binary formats — so it stays
/// deterministic and io/web/stub portable, matching the rest of the engine:
///
///     {
///       "assets": {
///         "cube":  { "type": "mesh",      "builder": "cuboid" },
///         "grid":  { "type": "mesh",      "builder": "iso", "gridSize": 7 },
///         "hero":  { "type": "mesh",      "obj": "v -1 -1 0\nv 1 -1 0\n..." },
///         "gold":  { "type": "material",  "color": [1, 0.85, 0.2, 1] },
///         "check": { "type": "texture",   "checks": 4 }
///       }
///     }
///
/// Supported mesh builders: `cuboid` (a unit cube), `iso` (an isometric grid),
/// and `obj` (inline Wavefront OBJ text, via [loadObj]).
library;

import 'dart:convert';

import 'package:vector_math/vector_math.dart';

import 'isometric.dart';
import 'lighting.dart';
import 'mesh.dart';
import 'model_loader.dart';

/// A named [Mesh] asset.
class MeshAsset {
  MeshAsset({required this.name, required this.mesh});

  final String name;
  final Mesh mesh;
}

/// A named [Material] asset.
class MaterialAsset {
  MaterialAsset({required this.name, required this.material});

  final String name;
  final Material material;
}

/// A named [Texture] asset.
class TextureAsset {
  TextureAsset({required this.name, required this.texture});

  final String name;
  final Texture texture;
}

/// A runtime registry of named assets, produced by the authoring pipeline.
///
/// Lookups are by name and return `null` when absent, so gameplay can safely
/// degrade if an asset isn't authored.
class AssetLibrary {
  AssetLibrary({
    Map<String, Mesh>? meshes,
    Map<String, Material>? materials,
    Map<String, Texture>? textures,
  })  : _meshes = meshes ?? <String, Mesh>{},
        _materials = materials ?? <String, Material>{},
        _textures = textures ?? <String, Texture>{};

  final Map<String, Mesh> _meshes;
  final Map<String, Material> _materials;
  final Map<String, Texture> _textures;

  void addMesh(String name, Mesh mesh) => _meshes[name] = mesh;
  void addMaterial(String name, Material material) => _materials[name] = material;
  void addTexture(String name, Texture texture) => _textures[name] = texture;

  Mesh? mesh(String name) => _meshes[name];
  Material? material(String name) => _materials[name];
  Texture? texture(String name) => _textures[name];

  Iterable<String> get meshNames => _meshes.keys;
  Iterable<String> get materialNames => _materials.keys;
  Iterable<String> get textureNames => _textures.keys;

  int get meshCount => _meshes.length;
  int get materialCount => _materials.length;
  int get textureCount => _textures.length;
}

/// Build an [AssetLibrary] from an authoring JSON manifest.
///
/// The manifest maps asset names to descriptors:
/// - `{"type":"mesh","builder":"cuboid"}` — a unit cube.
/// - `{"type":"mesh","builder":"iso","gridSize":7}` — an isometric grid.
/// - `{"type":"mesh","obj":"..."}` — inline OBJ geometry.
/// - `{"type":"material","color":[r,g,b,a]}` — a flat [Material].
/// - `{"type":"texture","checks":4}` — a procedural checkerboard [Texture].
///
/// Returns `null` if [manifest] is not valid JSON or a descriptor is unknown,
/// so a malformed manifest never crashes the simulation.
AssetLibrary? buildAssetLibrary(String manifest) {
  dynamic decoded;
  try {
    decoded = jsonDecode(manifest);
  } catch (_) {
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;
  final assets = decoded['assets'];
  if (assets is! Map<String, dynamic>) return null;

  final library = AssetLibrary();
  assets.forEach((name, raw) {
    if (raw is! Map<String, dynamic>) return;
    final type = raw['type'] as String?;

    if (type == 'mesh') {
      final builder = raw['builder'] as String?;
      if (builder == 'cuboid') {
        library.addMesh(name, cuboidMesh());
      } else if (builder == 'iso') {
        final gridSize = raw['gridSize'] as int? ?? 7;
        library.addMesh(name, isoMesh(gridSize: gridSize));
      } else if (builder == 'obj' || raw['obj'] != null) {
        final obj = raw['obj'] as String?;
        if (obj != null) library.addMesh(name, loadObj(obj).mesh);
      }
    } else if (type == 'material') {
      final color = raw['color'] as List<dynamic>?;
      final c = Vector4(
        color != null && color.isNotEmpty ? (color[0] as num).toDouble() : 1.0,
        color != null && color.length > 1 ? (color[1] as num).toDouble() : 1.0,
        color != null && color.length > 2 ? (color[2] as num).toDouble() : 1.0,
        color != null && color.length > 3 ? (color[3] as num).toDouble() : 1.0,
      );
      library.addMaterial(name, Material(color: c));
    } else if (type == 'texture') {
      final checks = raw['checks'] as int? ?? 4;
      library.addTexture(name, Texture(checks: checks));
    }
  });

  return library;
}

/// A convenience wrapper exposing every [AssetLibrary] entry as typed assets.
class AssetManifest {
  AssetManifest(this.library);

  final AssetLibrary library;

  MeshAsset? mesh(String name) {
    final m = library.mesh(name);
    return m == null ? null : MeshAsset(name: name, mesh: m);
  }

  MaterialAsset? material(String name) {
    final m = library.material(name);
    return m == null ? null : MaterialAsset(name: name, material: m);
  }

  TextureAsset? texture(String name) {
    final t = library.texture(name);
    return t == null ? null : TextureAsset(name: name, texture: t);
  }
}
