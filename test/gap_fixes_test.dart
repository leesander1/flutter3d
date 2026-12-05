import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' hide Transform, Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// A GLB with one node (translated +5 on x, scaled 2) holding an indexed
/// quad of two triangles with normals, and a shiny half-transparent red
/// material.
Uint8List quadGlb({bool blend = true}) {
  final bin = BytesBuilder();
  final f = ByteData(4 * 12 + 4 * 12);
  const pos = <double>[0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0];
  for (int i = 0; i < 12; i++) {
    f.setFloat32(i * 4, pos[i], Endian.little);
    f.setFloat32(48 + i * 4, i % 3 == 2 ? 1 : 0, Endian.little); // normals +z
  }
  bin.add(f.buffer.asUint8List());
  bin.add(Uint16List.fromList(<int>[0, 1, 2, 0, 2, 3]).buffer.asUint8List());
  final json = <String, dynamic>{
    'asset': <String, dynamic>{'version': '2.0'},
    'scene': 0,
    'scenes': <dynamic>[
      <String, dynamic>{'nodes': <int>[0]}
    ],
    'nodes': <dynamic>[
      <String, dynamic>{'name': 'root', 'children': <int>[1], 'translation': <double>[5, 0, 0]},
      <String, dynamic>{'name': 'quad', 'mesh': 0, 'scale': <double>[2, 2, 2]},
    ],
    'meshes': <dynamic>[
      <String, dynamic>{
        'primitives': <dynamic>[
          <String, dynamic>{
            'attributes': <String, int>{'POSITION': 0, 'NORMAL': 1},
            'indices': 2,
            'material': 0
          }
        ]
      }
    ],
    'materials': <dynamic>[
      <String, dynamic>{
        'name': 'paint',
        'pbrMetallicRoughness': <String, dynamic>{
          'baseColorFactor': <double>[1, 0, 0, 0.5],
          'metallicFactor': 0.0,
          'roughnessFactor': 0.2
        },
        if (blend) 'alphaMode': 'BLEND',
        'doubleSided': true,
      }
    ],
    'buffers': <dynamic>[
      <String, dynamic>{'byteLength': 108}
    ],
    'bufferViews': <dynamic>[
      <String, dynamic>{'buffer': 0, 'byteOffset': 0, 'byteLength': 48},
      <String, dynamic>{'buffer': 0, 'byteOffset': 48, 'byteLength': 48},
      <String, dynamic>{'buffer': 0, 'byteOffset': 96, 'byteLength': 12},
    ],
    'accessors': <dynamic>[
      <String, dynamic>{'bufferView': 0, 'componentType': 5126, 'count': 4, 'type': 'VEC3'},
      <String, dynamic>{'bufferView': 1, 'componentType': 5126, 'count': 4, 'type': 'VEC3'},
      <String, dynamic>{'bufferView': 2, 'componentType': 5123, 'count': 6, 'type': 'SCALAR'},
    ],
  };
  final raw = utf8.encode(jsonEncode(json));
  final text = <int>[...raw, ...List<int>.filled((4 - raw.length % 4) % 4, 0x20)];
  final body = bin.toBytes();
  final total = 12 + 8 + text.length + 8 + body.length;
  final out = BytesBuilder();
  final head = ByteData(12)
    ..setUint32(0, 0x46546C67, Endian.little)
    ..setUint32(4, 2, Endian.little)
    ..setUint32(8, total, Endian.little);
  out.add(head.buffer.asUint8List());
  out.add((ByteData(8)
        ..setUint32(0, text.length, Endian.little)
        ..setUint32(4, 0x4E4F534A, Endian.little))
      .buffer
      .asUint8List());
  out.add(text);
  out.add((ByteData(8)
        ..setUint32(0, body.length, Endian.little)
        ..setUint32(4, 0x004E4942, Endian.little))
      .buffer
      .asUint8List());
  out.add(body);
  return out.toBytes();
}

void main() {
  group('glTF loader', () {
    test('reads nodes, an indexed mesh, normals and material factors', () {
      final model = loadGlb(quadGlb());
      expect(model.nodes.length, 2);
      expect(model.nodes[0].name, 'root');
      expect(model.nodes[1].parent, 0);
      expect(model.nodes[0].position.x, 5);
      expect(model.nodes[1].scale.x, 2);
      expect(model.triangleCount, 2);
      final prim = model.nodes[1].primitives.single;
      expect(prim.mesh.vertexCount, 4);
      expect(prim.mesh.indices, <int>[0, 1, 2, 0, 2, 3]);
      expect(prim.mesh.normals!.first.z, 1);
      expect(prim.mesh.colors.first, Vector4(1, 0, 0, 0.5));
      expect(prim.materialName, 'paint');
      expect(prim.surface.doubleSided, isTrue);
      expect(prim.surface.specular, greaterThan(0.6)); // roughness 0.2 = glossy
      expect(prim.normalImage, isNull);
      expect(prim.surface.normalMap, isNull);
      // An opaque material ignores the alpha in its base color.
      expect(loadGlb(quadGlb(blend: false)).nodes[1].primitives.single.mesh.colors.first.w, 1);
    });

    test('rejects bytes that are not GLB', () {
      expect(() => loadGlb(Uint8List(32)), throwsA(isA<GltfFormatException>()));
    });

    test('Scene3D.addGltf builds the tree and it can be picked', () {
      final scene = Scene3D(camera: Camera(position: Vector3(6, 1, 10), lookAt: Vector3(6, 1, 0)));
      final entities = scene.addGltf(loadGlb(quadGlb()));
      expect(entities.length, 2);
      const rect = Rect.fromLTWH(0, 0, 200, 200);
      // The quad spans x 5..7, y 0..2 in the world: the view centre hits it.
      final hit = scene.pick(const Offset(100, 100), rect)!;
      expect(hit.point.x, closeTo(6, 1e-3));
      expect(hit.point.y, closeTo(1, 1e-3));
      expect(hit.point.z, closeTo(0, 1e-3));
      expect(hit.distance, closeTo(10, 1e-3));
      expect(scene.pick(const Offset(2, 2), rect), isNull);
    });
  });

  group('picking', () {
    test('returns the nearest entity, follows parents, skips hidden', () {
      final scene = Scene3D(camera: Camera(position: Vector3(0, 0, 10), lookAt: Vector3.zero()));
      final box = (MeshBuilder()..box(Vector3.zero(), Vector3.all(2))).build();
      final far = scene.add(box, position: Vector3(0, 0, -5));
      final carrier = scene.group(position: Vector3(0, 0, 3));
      final near = scene.add(box, parent: carrier);
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      var hit = scene.pick(const Offset(50, 50), rect)!;
      expect(hit.entity, near);
      expect(hit.distance, closeTo(6, 1e-3)); // front face at z = 4
      scene.setVisible(near, false);
      hit = scene.pick(const Offset(50, 50), rect)!;
      expect(hit.entity, far);
      expect(scene.pick(const Offset(50, 50), rect, where: (e) => e != far), isNull);
    });
  });

  group('OBJ loader', () {
    const obj = '''
v 0 0 0
v 4 0 0
v 4 4 0
v 0 4 0
vn 0 0 1
vt 0 0
vt 1 0
vt 1 1
vt 0 1
f 1/1/1 2/2/1 3/3/1 4/4/1
''';
    test('keeps normals and UVs, and can keep the file\'s own units', () {
      final model = loadObj(obj, normalize: false, color: Vector4(1, 1, 1, 1));
      expect(model.faceCount, 2);
      expect(model.mesh.normals!.length, 6);
      expect(model.mesh.normals!.first, Vector3(0, 0, 1));
      expect(model.mesh.uvs![2], Vector2(1, 1));
      expect(model.mesh.positions[1].x, 4);
      expect(model.mesh.colors.first, Vector4(1, 1, 1, 1));
      // Default still fits the model into a unit cube.
      expect(loadObj(obj).mesh.positions[1].x, closeTo(0.5, 1e-6));
    });
  });

  group('LightingSystem', () {
    World litWorld(List<Light> lights) {
      final world = World()..systems.add(LightingSystem(lights: lights));
      return world;
    }

    test('shades from the source every tick and reuses the shaded mesh', () {
      final world = litWorld(<Light>[Light.directional(direction: Vector3(0, 0, 1), intensity: 0.5)]);
      final e = world.spawn();
      final source = cuboidMesh();
      world.addComponent(e, MeshRender(source));
      world.tick(0.05);
      final first = world.componentOf<MeshRender>(e)!.mesh;
      expect(identical(first, source), isFalse);
      final firstColor = first.colors.first.clone();
      for (int i = 0; i < 5; i++) {
        world.tick(0.05);
      }
      final later = world.componentOf<MeshRender>(e)!.mesh;
      // Same object (so a device uploads it once) and the same colors (no
      // compounding from shading the shaded copy).
      expect(identical(later, first), isTrue);
      expect(later.colors.first, firstColor);
    });

    test('reshades when the lights or the mesh change', () {
      final lights = <Light>[Light.directional(direction: Vector3(0, 0, 1), intensity: 0.5)];
      final world = litWorld(lights);
      final e = world.spawn();
      world.addComponent(e, MeshRender(cuboidMesh()));
      world.tick(0.05);
      final first = world.componentOf<MeshRender>(e)!.mesh;
      lights[0] = Light.directional(direction: Vector3(0, 0, 1), intensity: 0.9);
      world.tick(0.05);
      final second = world.componentOf<MeshRender>(e)!.mesh;
      expect(identical(second, first), isFalse);
      expect(second.colors.first.x, greaterThan(first.colors.first.x));
      world.componentOf<MeshRender>(e)!.mesh = cuboidMesh();
      world.tick(0.05);
      expect(identical(world.componentOf<MeshRender>(e)!.mesh, second), isFalse);
    });

    test('a point light is measured from the surface, not the origin', () {
      final light = Light.point(position: Vector3(10, 0, 1), radius: 3);
      Vector4 at(Vector3 p) => shade(
          baseColor: Vector4(1, 1, 1, 1), normal: Vector3(0, 0, 1), lights: <Light>[light], ambient: 0, position: p);
      // Right under the light it is lit; at the origin (10 away) it is dark.
      expect(at(Vector3(10, 0, 0)).x, greaterThan(0.5));
      expect(at(Vector3.zero()).x, 0);
    });
  });

  group('RenderSystem culling', () {
    test('a bounding volume moves with its entity', () {
      final cam = Camera(position: Vector3(0, 0, 10), lookAt: Vector3.zero(), far: 50);
      final world = World();
      final e = world.spawn();
      world.addComponent(e, MeshRender(cuboidMesh()));
      world.addComponent(e, BoundingVolume(radius: 1.8));
      world.addComponent(e, Transform(position: Vector3(500, 0, 0)));
      final rec = _Recorder();
      final sys = RenderSystem(device: rec)..frustum = Frustum.fromMatrix(cam.viewProjection(1));
      sys.update(world, 0);
      expect(sys.culledCount, 1); // far off to the side
      world.componentOf<Transform>(e)!.position = Vector3.zero();
      sys.update(world, 0);
      expect(sys.culledCount, 0);
      expect(rec.count, 1);
    });
  });

  test('light direction convention is the same on every path', () {
    // surface -> light: a light "from +z" lights a +z-facing surface.
    final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[Light.directional(direction: Vector3(0, 0, 1))],
        ambient: 0);
    expect(lit.x, closeTo(1, 1e-6));
    expect(math.max(lit.y, lit.z), closeTo(1, 1e-6));
  });
}

class _Recorder implements DrawTarget {
  int count = 0;
  @override
  void drawCommands(List<DrawCommand> c) => count = c.length;
  @override
  int get lastDrawCount => count;
}
