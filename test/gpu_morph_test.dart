import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/src/gpu_scene_common.dart'
    show halfBits, kSceneDrawFloats, kSceneMorphWords, packSceneMorph, packSceneVertices, sceneVisibleCopies, writeSceneDraw;

/// IEEE half bits back to a double (as the shader's unpackHalf2x16).
double _half(int h) {
  final sign = (h & 0x8000) != 0 ? -1.0 : 1.0;
  final e = (h >> 10) & 0x1f, m = h & 0x3ff;
  if (e == 0) return sign * m / 1024 / 16384;
  return sign * (1 + m / 1024) * (1 << e) / 32768;
}

class _Recorder implements DrawTarget {
  List<DrawCommand> commands = <DrawCommand>[];
  @override
  void drawCommands(List<DrawCommand> c) => commands = List<DrawCommand>.of(c);
  @override
  int get lastDrawCount => commands.length;
}

/// A quad with [targets] morph targets; target t lifts vertex t % 4 by t + 1
/// and tilts its normal.
MorphMesh _morph(int targets) {
  final base = Mesh(
    positions: <Vector3>[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)],
    colors: <Vector4>[for (int i = 0; i < 4; i++) Vector4.all(1)],
    normals: <Vector3>[for (int i = 0; i < 4; i++) Vector3(0, 0, 1)],
    indices: <int>[0, 1, 2, 0, 2, 3],
  );
  return MorphMesh(base: base, targets: <MorphTarget>[
    for (int t = 0; t < targets; t++)
      MorphTarget(
        positions: Float32List(12)..[(t % 4) * 3 + 2] = t + 1.0,
        normals: Float32List(12)..[(t % 4) * 3] = 0.25,
      ),
  ]);
}

(World, Entity, MorphMesh, MorphWeights, MorphSystem) _world(int targets, List<double> weights) {
  final world = World();
  final e = world.spawn();
  final morph = _morph(targets);
  final w = MorphWeights(weights);
  world
    ..addComponent(e, morph)
    ..addComponent(e, w);
  return (world, e, morph, w, MorphSystem()..blendOnCpu = false);
}

void main() {
  test('half floats round-trip as the shader reads them', () {
    expect(halfBits(1), 0x3c00);
    expect(halfBits(-2), 0xc000);
    expect(halfBits(0.5), 0x3800);
    expect(halfBits(65504), 0x7bff);
    expect(halfBits(1e6), 0x7bff, reason: 'clamped, not infinity');
    expect(halfBits(0), 0);
    for (final v in <double>[0.001, -0.37, 3.14159, 123.456, 6e-5]) {
      expect(_half(halfBits(v)), closeTo(v, v.abs() * 1e-3 + 1e-7));
    }
  });

  test('on a GPU device the base mesh is drawn and the shader blends up to four targets', () {
    final (world, e, morph, w, system) = _world(6, <double>[0, 0.5, 0, 1, 0, 0]);
    system.update(world, 0);
    expect(morph.onGpu, isTrue);
    expect(system.rebuilt, 0, reason: 'no CPU blend');
    expect(identical(world.componentOf<MeshRender>(e)!.mesh, morph.base), isTrue);
    expect(morph.gpuTargets, <int>[1, 3]);
    expect(morph.gpuWeights.sublist(0, 2), <double>[0.5, 1]);
    final version = morph.targetsVersion;

    // New weights on the same targets: no re-upload.
    w.values[1] = 0.25;
    system.update(world, 0);
    expect(morph.targetsVersion, version);
    expect(morph.gpuWeights[0], 0.25);

    // The command carries it; the draw block holds the weights.
    final rec = _Recorder();
    RenderSystem(device: rec).update(world, 0);
    final cmd = rec.commands.single;
    expect(identical(cmd.morph, morph), isTrue);
    final data = Float32List(kSceneDrawFloats);
    writeSceneDraw(data, 0, cmd, Surface.standard);
    expect(data.sublist(52, 56), <double>[0.25, 1, 0, 0]);

    // The CPU paths still see the blend, made on demand.
    expect(cmd.cpuMesh.positions[1].z, closeTo(0.25 * 2, 1e-6));
    expect(cmd.cpuMesh.positions[3].z, closeTo(1 * 4, 1e-6));
  });

  test('more than four targets with weight fall back to the CPU blend', () {
    final (world, e, morph, _, system) = _world(6, <double>[1, 1, 1, 1, 1, 0]);
    system.update(world, 0);
    expect(morph.onGpu, isFalse);
    expect(system.rebuilt, 1);
    expect(identical(world.componentOf<MeshRender>(e)!.mesh, morph.base), isFalse);
    final rec = _Recorder();
    RenderSystem(device: rec).update(world, 0);
    expect(rec.commands.single.morph, isNull);
  });

  test('the packed offsets, blended as the shader does, match the CPU blend', () {
    final (world, _, morph, _, system) = _world(4, <double>[0.3, 0, 0.7, 1]);
    system.update(world, 0);
    final packed = packSceneMorph(morph);
    final rest = packSceneVertices(morph.base); // expanded triangle order
    expect(packed.length, rest.count * kSceneMorphWords);
    final blended = morph.blend(<double>[0.3, 0, 0.7, 1]);
    final order = morph.base.indexData!;
    for (int i = 0; i < rest.count; i++) {
      final h = <double>[
        for (int w = 0; w < kSceneMorphWords; w++) ...<double>[_half(packed[i * 12 + w] & 0xffff), _half(packed[i * 12 + w] >> 16)],
      ];
      final p = Vector3(rest.data[i * 12], rest.data[i * 12 + 1], rest.data[i * 12 + 2]);
      for (int k = 0; k < 4; k++) {
        p.add(Vector3(h[k * 6], h[k * 6 + 1], h[k * 6 + 2]) * morph.gpuWeights[k]);
      }
      expect(p.distanceTo(blended.positions[order[i]]), lessThan(1e-3));
    }
  });

  test('a morphed skin bent on the CPU is blended on the CPU first', () {
    final (world, e, morph, _, morphs) = _world(2, <double>[1, 0]);
    // More joints than the GPU path takes.
    final joints = <Joint>[Joint(name: 'j0')];
    for (int i = 1; i <= kMaxGpuJoints; i++) {
      joints.add(Joint(name: 'j$i', parentIndex: i - 1));
    }
    world.addComponent(
        e,
        SkinnedMesh(
            mesh: morph.base,
            skeleton: Skeleton(joints),
            joints: List<int>.filled(16, 0),
            weights: <double>[for (int i = 0; i < 4; i++) ...<double>[1, 0, 0, 0]]));
    morphs.update(world, 0);
    expect(morph.onGpu, isTrue);
    SkinningSystem()
      ..deformOnCpu = false
      ..update(world, 0);
    expect(morph.onGpu, isFalse, reason: 'the shader would add the offsets after the bend');
    expect(world.componentOf<MeshRender>(e)!.mesh.positions[0].z, closeTo(1, 1e-6));
  });

  test('instanced batches keep only the copies on screen, re-packed when that changes', () {
    final cube = (MeshBuilder()..box(Vector3.zero(), Vector3.all(1))).build();
    final batch = InstancedMesh(cube);
    for (int i = 0; i < 10; i++) {
      batch.addAt(Vector3(i * 10.0 - 45, 0, 0));
    }
    final camera = Camera(position: Vector3(-25, 0, 20), lookAt: Vector3(-25, 0, 0), fovDegrees: 40);
    final view = Frustum.fromMatrix(camera.viewProjection(1));
    final cmd = DrawCommand(mesh: cube, model: Matrix4.identity(), tint: Vector4.all(1), vertexCount: cube.vertexCount, instances: batch);
    final r = packSceneVertices(cube);
    final v = sceneVisibleCopies(cmd, r.center, r.radius, view)!;
    expect(v.count, inInclusiveRange(1, 3));
    expect(v.data[12], closeTo(-35, 10), reason: 'translation of the first copy kept');
    final version = v.version;
    expect(sceneVisibleCopies(cmd, r.center, r.radius, view)!.version, version, reason: 'same set: no re-pack');
    batch.setTransform(0, Matrix4.translationValues(-25, 0, 0));
    expect(sceneVisibleCopies(cmd, r.center, r.radius, view)!.version, greaterThan(version));
    // Everything in view: draw the batch as it is.
    final wide = Frustum.fromMatrix(Camera(position: Vector3(0, 0, 200), lookAt: Vector3.zero(), far: 1000).viewProjection(1));
    expect(sceneVisibleCopies(cmd, r.center, r.radius, wide), isNull);
  });
}
