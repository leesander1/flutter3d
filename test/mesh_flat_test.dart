import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/src/gpu_scene_common.dart' show packSceneVertices;

void main() {
  Mesh listMesh() => Mesh(
        positions: <Vector3>[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)],
        colors: <Vector4>[for (int i = 0; i < 4; i++) Vector4(1, 0.5, 0.25, 1)],
        indices: <int>[0, 1, 2, 0, 2, 3],
        uvs: <Vector2>[Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)],
      );

  test('a list-built mesh exposes the same data as flat arrays', () {
    final m = listMesh();
    expect(m.positionData, <double>[0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0]);
    expect(m.colorData.sublist(0, 4), <double>[1, 0.5, 0.25, 1]);
    expect(m.indexData, <int>[0, 1, 2, 0, 2, 3]);
    expect(m.uvData!.sublist(4, 6), <double>[1, 1]);
    expect(m.normalData, isNull, reason: 'none given');
    // Computed: the quad faces +z.
    expect(m.normalDataOrComputed.sublist(0, 3), <double>[0, 0, 1]);
    expect(identical(m.positionData, m.positionData), isTrue, reason: 'flattened once');
  });

  test('a flat mesh offers vector views, and shares the arrays it was given', () {
    final pos = Float32List.fromList(<double>[0, 0, 0, 2, 0, 0, 0, 2, 0]);
    final m = Mesh.flat(positions: pos);
    expect(m.vertexCount, 3);
    expect(identical(m.positionData, pos), isTrue);
    expect(m.positions[1], Vector3(2, 0, 0));
    expect(m.colors.first, Vector4(1, 1, 1, 1), reason: 'white when no colours');
    expect(m.indices, isNull);
    expect(m.computeNormals().first, Vector3(0, 0, 1));
  });

  test('both kinds render identically', () async {
    final a = listMesh();
    final b = Mesh.flat(
        positions: a.positionData, colors: a.colorData, indices: a.indexData, uvs: a.uvData);
    final pa = packSceneVertices(a), pb = packSceneVertices(b);
    expect(pa.count, 6);
    expect(pb.data, pa.data);
    expect(pb.center, pa.center);
  });

  test('withColors keeps the geometry and replaces the colours', () {
    final m = listMesh();
    final red = m.withColors(<Vector4>[for (int i = 0; i < 4; i++) Vector4(1, 0, 0, 1)]);
    expect(identical(red.positionData, m.positionData), isTrue);
    expect(red.colorData.sublist(4, 8), <double>[1, 0, 0, 1]);
    expect(m.colorData.sublist(4, 8), <double>[1, 0.5, 0.25, 1], reason: 'source untouched');
  });

  test('skinning writes flat meshes that share colours, UVs and indices with the source', () {
    final world = World()
      ..systems.add(SkeletonAnimationSystem())
      ..systems.add(SkinningSystem());
    final skeleton = Skeleton(<Joint>[Joint(name: 'root')]);
    final mesh = listMesh();
    final e = world.spawn();
    world.addComponent(e, AnimatorComponent(skeleton));
    world.addComponent(
        e,
        SkinnedMesh(
            mesh: mesh,
            skeleton: skeleton,
            joints: List<int>.filled(16, 0),
            weights: <double>[for (int i = 0; i < 4; i++) ...<double>[1, 0, 0, 0]]));
    world.tick(0);
    final drawn = world.componentOf<MeshRender>(e)!.mesh;
    expect(identical(drawn.colorData, mesh.colorData), isTrue);
    expect(identical(drawn.uvData, mesh.uvData), isTrue);
    expect(identical(drawn.indexData, mesh.indexData), isTrue);
    expect(drawn.positionData, mesh.positionData);
  });
}
