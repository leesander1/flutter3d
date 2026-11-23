/// Save a scene, or part of one, as a binary glTF 2.0 file (`.glb`), so
/// models built in code open in Blender, three.js, Unity, Godot or any
/// glTF viewer.
///
/// glTF shares the engine's axes (+y up, the front facing +z, +x to the
/// model's left) and units (metres), so nothing is converted. What is
/// written:
///
/// - the entity tree as nodes, with each entity's position, rotation and
///   scale (the pose at the moment of export);
/// - each mesh with positions, normals and its vertex colours (`COLOR_0`),
///   times the entity's tint;
/// - a material per drawn entity from its [Surface]: rough or glossy from
///   `shininess` and `specular`, metallic when it is strongly reflective,
///   alpha blending when any vertex is see-through, an emissive colour for
///   lamps, `KHR_materials_unlit` for unlit surfaces, and double sides.
///
/// Hidden entities keep their node but not their mesh. Textures, skins and
/// morph targets are not written.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' show Matrix4, Vector3;

import 'ecs.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'scene3d.dart';
import 'skinning.dart' show SkinnedMesh;
import 'surface.dart';
import 'transform.dart';

/// [root] and every entity under it, each parent before its children. With
/// no [root], every entity in the world.
List<Entity> subtreeOf(World world, [Entity? root]) {
  final children = <Entity, List<Entity>>{};
  final tops = <Entity>[];
  for (final e in world.entities) {
    final p = world.componentOf<Parent>(e)?.entity;
    if (p == null) {
      tops.add(e);
    } else {
      (children[p] ??= <Entity>[]).add(e);
    }
  }
  final out = <Entity>[];
  void walk(Entity e) {
    out.add(e);
    for (final c in children[e] ?? const <Entity>[]) {
      walk(c);
    }
  }

  if (root != null) {
    walk(root);
  } else {
    tops.forEach(walk);
  }
  return out;
}

/// The mesh [e] draws: its `MeshRender`'s, or for a skinned mesh not yet
/// posed (no `MeshRender` until the skinning system first runs) the mesh
/// in its rest pose. Null if it draws nothing.
Mesh? drawnMeshOf(World world, Entity e) =>
    world.componentOf<MeshRender>(e)?.mesh ?? world.componentOf<SkinnedMesh>(e)?.mesh;

/// The matrix taking [e]'s local space to world space (its transform and
/// its parents').
Matrix4 worldMatrixOf(World world, Entity e) {
  final local = world.componentOf<Transform>(e)?.toMatrix() ?? Matrix4.identity();
  final p = world.componentOf<Parent>(e)?.entity;
  return p == null ? local : worldMatrixOf(world, p) * local;
}

/// The scene (or the part under [root]) as `.glb` bytes.
Uint8List exportGlb(Scene3D scene, {Entity? root, String generator = 'flutter3d'}) {
  final world = scene.world;
  final entities = subtreeOf(world, root);
  final index = <Entity, int>{for (int i = 0; i < entities.length; i++) entities[i]: i};

  final bin = BytesBuilder();
  final bufferViews = <Map<String, Object?>>[];
  final accessors = <Map<String, Object?>>[];
  final meshes = <Map<String, Object?>>[];
  final materials = <Map<String, Object?>>[];
  var unlitUsed = false;

  void align() {
    while (bin.length % 4 != 0) {
      bin.addByte(0);
    }
  }

  int view(Uint8List bytes, int target) {
    align();
    bufferViews.add(<String, Object?>{
      'buffer': 0,
      'byteOffset': bin.length,
      'byteLength': bytes.length,
      'target': target,
    });
    bin.add(bytes);
    return bufferViews.length - 1;
  }

  int accessor(Float32List data, String type, int width, {bool bounds = false}) {
    final count = data.length ~/ width;
    final a = <String, Object?>{
      'bufferView': view(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), 34962),
      'componentType': 5126, // float
      'count': count,
      'type': type,
    };
    if (bounds) {
      final lo = List<double>.filled(width, double.infinity), hi = List<double>.filled(width, -double.infinity);
      for (int i = 0; i < data.length; i++) {
        lo[i % width] = math.min(lo[i % width], data[i]);
        hi[i % width] = math.max(hi[i % width], data[i]);
      }
      a['min'] = lo;
      a['max'] = hi;
    }
    accessors.add(a);
    return accessors.length - 1;
  }

  int indexAccessor(Int32List data, int vertices) {
    final u = Uint32List.fromList(data);
    accessors.add(<String, Object?>{
      'bufferView': view(u.buffer.asUint8List(), 34963),
      'componentType': 5125, // unsigned int
      'count': u.length,
      'type': 'SCALAR',
      'min': <int>[0],
      'max': <int>[math.max(0, vertices - 1)],
    });
    return accessors.length - 1;
  }

  // One glTF mesh per (mesh, surface, tint) drawn, shared by every entity
  // that draws the same combination (the wheels).
  final shared = <(Mesh, Surface?, String), int>{};

  int meshFor(Mesh mesh, Surface? surface, MeshRender? render) {
    final tint = render?.tint;
    final key = (mesh, surface, tint == null ? '' : tint.storage.join(','));
    final known = shared[key];
    if (known != null) return known;

    final n = mesh.vertexCount;
    final positions = Float32List.fromList(mesh.positionData);
    final normals = Float32List.fromList(mesh.normalDataOrComputed);
    for (int i = 0; i < normals.length; i += 3) {
      final l = math.sqrt(normals[i] * normals[i] + normals[i + 1] * normals[i + 1] + normals[i + 2] * normals[i + 2]);
      if (l < 1e-9) {
        normals[i + 1] = 1;
      } else {
        normals[i] /= l;
        normals[i + 1] /= l;
        normals[i + 2] /= l;
      }
    }
    final colors = Float32List.fromList(mesh.colorData);
    var seeThrough = false;
    var r = 0.0, g = 0.0, b = 0.0;
    for (int i = 0; i < colors.length; i += 4) {
      if (tint != null) {
        for (int c = 0; c < 4; c++) {
          colors[i + c] *= tint[c];
        }
      }
      for (int c = 0; c < 4; c++) {
        colors[i + c] = colors[i + c].clamp(0.0, 1.0);
      }
      r += colors[i];
      g += colors[i + 1];
      b += colors[i + 2];
      if (colors[i + 3] < 0.999) seeThrough = true;
    }

    final s = surface ?? Surface.standard;
    final roughness = (math.sqrt(2 / (s.shininess + 2)) + (1 - s.specular.clamp(0.0, 1.0)) * 0.5).clamp(0.04, 1.0);
    final material = <String, Object?>{
      'pbrMetallicRoughness': <String, Object?>{
        'baseColorFactor': <double>[1, 1, 1, 1],
        'metallicFactor': !seeThrough && s.reflectivity >= 0.45 ? 1.0 : 0.0,
        'roughnessFactor': roughness,
      },
      if (seeThrough) 'alphaMode': 'BLEND',
      if (s.doubleSided) 'doubleSided': true,
    };
    if (s.emissive > 0 && n > 0) {
      // glTF's emissive is a colour of its own: the mesh's mean colour.
      material['emissiveFactor'] = <double>[
        for (final v in <double>[r, g, b]) (v / n * s.emissive).clamp(0.0, 1.0),
      ];
    }
    if (s.unlit) {
      unlitUsed = true;
      material['extensions'] = <String, Object?>{'KHR_materials_unlit': <String, Object?>{}};
    }
    materials.add(material);

    // Meshes from MeshBuilder list three vertices per triangle; corners
    // that match exactly (position, normal and colour) are written once,
    // with an index list, which makes the file several times smaller.
    var (wp, wn, wc, idx) = (positions, normals, colors, mesh.indexData);
    if (idx == null) {
      final at = <String, int>{};
      final order = Int32List(n);
      final keep = <int>[];
      for (int v = 0; v < n; v++) {
        final key = '${positions[v * 3]},${positions[v * 3 + 1]},${positions[v * 3 + 2]},'
            '${normals[v * 3]},${normals[v * 3 + 1]},${normals[v * 3 + 2]},'
            '${colors[v * 4]},${colors[v * 4 + 1]},${colors[v * 4 + 2]},${colors[v * 4 + 3]}';
        order[v] = at.putIfAbsent(key, () {
          keep.add(v);
          return keep.length - 1;
        });
      }
      Float32List pick(Float32List src, int width) {
        final out = Float32List(keep.length * width);
        for (int k = 0; k < keep.length; k++) {
          for (int c = 0; c < width; c++) {
            out[k * width + c] = src[keep[k] * width + c];
          }
        }
        return out;
      }

      (wp, wn, wc, idx) = (pick(positions, 3), pick(normals, 3), pick(colors, 4), order);
    }
    final prim = <String, Object?>{
      'attributes': <String, Object?>{
        'POSITION': accessor(wp, 'VEC3', 3, bounds: true),
        'NORMAL': accessor(wn, 'VEC3', 3),
        'COLOR_0': accessor(wc, 'VEC4', 4),
      },
      'indices': indexAccessor(idx, wp.length ~/ 3),
      'material': materials.length - 1,
      'mode': 4, // triangles
    };
    meshes.add(<String, Object?>{
      'primitives': <Object?>[prim],
    });
    return shared[key] = meshes.length - 1;
  }

  final nodes = <Map<String, Object?>>[];
  final roots = <int>[];
  for (final e in entities) {
    final t = world.componentOf<Transform>(e);
    final node = <String, Object?>{'name': 'entity_${index[e]}'};
    if (t != null) {
      final p = t.position, q = t.rotation, sc = t.scale;
      if (p.length2 > 0) node['translation'] = <double>[p.x, p.y, p.z];
      if (q.w < 0.9999999) node['rotation'] = <double>[q.x, q.y, q.z, q.w];
      if ((sc - Vector3.all(1)).length2 > 0) node['scale'] = <double>[sc.x, sc.y, sc.z];
    }
    final drawn = drawnMeshOf(world, e);
    if (drawn != null && drawn.vertexCount > 0 && world.componentOf<Hidden>(e) == null) {
      node['mesh'] = meshFor(drawn, world.componentOf<Surface>(e), world.componentOf<MeshRender>(e));
    }
    nodes.add(node);
    final parent = world.componentOf<Parent>(e)?.entity;
    final pi = parent == null ? null : index[parent];
    if (pi == null || e == root) {
      roots.add(index[e]!);
    } else {
      ((nodes[pi]['children'] ??= <int>[]) as List<int>).add(index[e]!);
    }
  }

  align();
  final binBytes = bin.takeBytes();
  final json = <String, Object?>{
    'asset': <String, Object?>{'version': '2.0', 'generator': generator},
    if (unlitUsed) 'extensionsUsed': <String>['KHR_materials_unlit'],
    'scene': 0,
    'scenes': <Object?>[
      <String, Object?>{'nodes': roots},
    ],
    'nodes': nodes,
    if (meshes.isNotEmpty) 'meshes': meshes,
    if (materials.isNotEmpty) 'materials': materials,
    if (accessors.isNotEmpty) 'accessors': accessors,
    if (bufferViews.isNotEmpty) 'bufferViews': bufferViews,
    if (binBytes.isNotEmpty)
      'buffers': <Object?>[
        <String, Object?>{'byteLength': binBytes.length},
      ],
  };

  // The JSON chunk is padded with spaces, the binary one with zeros.
  final jsonBytes = BytesBuilder()..add(utf8.encode(jsonEncode(json)));
  while (jsonBytes.length % 4 != 0) {
    jsonBytes.addByte(0x20);
  }
  final jsonChunk = jsonBytes.takeBytes();
  final total = 12 + 8 + jsonChunk.length + (binBytes.isEmpty ? 0 : 8 + binBytes.length);
  final out = ByteData(total);
  var o = 0;
  void u32(int v) {
    out.setUint32(o, v, Endian.little);
    o += 4;
  }

  void bytes(Uint8List b) {
    out.buffer.asUint8List().setRange(o, o + b.length, b);
    o += b.length;
  }

  u32(0x46546C67); // 'glTF'
  u32(2);
  u32(total);
  u32(jsonChunk.length);
  u32(0x4E4F534A); // 'JSON'
  bytes(jsonChunk);
  if (binBytes.isNotEmpty) {
    u32(binBytes.length);
    u32(0x004E4942); // 'BIN\0'
    bytes(binBytes);
  }
  return out.buffer.asUint8List();
}
