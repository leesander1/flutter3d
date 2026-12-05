import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/src/gpu_scene_common.dart'
    show kSceneDrawFloats, kSceneSkinFloats, packSceneSkin, packSceneVertices, writeSceneDraw;

/// A two-bone arm along +y: root at the origin, elbow at y = 1, tip at y = 2.
Skeleton arm() {
  final root = Joint(name: 'root');
  final elbow = Joint(name: 'elbow', parentIndex: 0)..bindPosition = Vector3(0, 1, 0);
  final tip = Joint(name: 'tip', parentIndex: 1)..bindPosition = Vector3(0, 1, 0);
  return Skeleton(<Joint>[root, elbow, tip]);
}

Mesh strip() {
  final b = MeshBuilder()..maxEdge = 0.25;
  b.quad(Vector3(-0.1, 0, 0), Vector3(0.1, 0, 0), Vector3(0.1, 2, 0), Vector3(-0.1, 2, 0));
  return b.build();
}

class _Recorder implements DrawTarget {
  List<DrawCommand> commands = <DrawCommand>[];
  @override
  void drawCommands(List<DrawCommand> c) => commands = List<DrawCommand>.of(c);
  @override
  int get lastDrawCount => commands.length;
}

/// An arm entity with its elbow bent a quarter turn.
(World, Entity, SkinnedMesh) bentArm() {
  final world = World();
  final e = world.spawn();
  final skeleton = arm();
  final skin = SkinnedMesh.auto(strip(), skeleton);
  world.addComponent(e, skin);
  final pose = PoseComponent(3);
  for (int j = 0; j < 3; j++) {
    pose.positions[j].setFrom(skeleton.joint(j).bindPosition);
  }
  pose.rotations[1].setFrom(Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 2));
  world.addComponent(e, pose);
  return (world, e, skin);
}

void main() {
  test('on a GPU device the rest mesh is drawn and the skin rides along', () {
    final (world, e, skin) = bentArm();
    final system = SkinningSystem()..deformOnCpu = false;
    system.update(world, 0);
    expect(skin.onGpu, isTrue);
    expect(identical(world.componentOf<MeshRender>(e)!.mesh, skin.mesh), isTrue,
        reason: 'the vertex shader bends it');
    expect(skin.skinMatrices, isNotNull);
    expect(skin.skinMatrices!.length, 3 * 16);

    final rec = _Recorder();
    RenderSystem(device: rec).update(world, 0);
    final cmd = rec.commands.single;
    expect(identical(cmd.skin, skin), isTrue);
    final data = Float32List(kSceneDrawFloats);
    writeSceneDraw(data, 0, cmd, Surface.standard);
    expect(data[47], 1, reason: 'the draw block tells the shader to bend');

    // Back to the CPU: the entity draws the bent mesh and no skin.
    system
      ..deformOnCpu = true
      ..update(world, 0);
    expect(skin.onGpu, isFalse);
    expect(identical(world.componentOf<MeshRender>(e)!.mesh, skin.mesh), isFalse);
    RenderSystem(device: rec).update(world, 0);
    expect(rec.commands.single.skin, isNull);
    writeSceneDraw(data, 0, rec.commands.single, Surface.standard);
    expect(data[47], 0);
  });

  test("the shader's sum of weighted joint matrices matches the CPU deform", () {
    final (world, _, skin) = bentArm();
    SkinningSystem()
      ..deformOnCpu = false
      ..update(world, 0);
    final m = skin.skinMatrices!;
    final bent = skin.deformed(skin.mesh);
    final rest = skin.mesh.positionData;
    for (int v = 0; v < skin.mesh.vertexCount; v++) {
      // As scene.vert: skin = sum(w * joints[j]); p' = skin * p (column-major).
      final p = <double>[rest[v * 3], rest[v * 3 + 1], rest[v * 3 + 2], 1];
      final out = <double>[0, 0, 0];
      for (int k = 0; k < 4; k++) {
        final w = skin.weights[v * 4 + k];
        if (w == 0) continue;
        final o = skin.joints[v * 4 + k] * 16;
        for (int r = 0; r < 3; r++) {
          var s = 0.0;
          for (int c = 0; c < 4; c++) {
            s += m[o + c * 4 + r] * p[c];
          }
          out[r] += w * s;
        }
      }
      for (int r = 0; r < 3; r++) {
        expect(out[r], closeTo(bent.positionData[v * 3 + r], 1e-4));
      }
    }
    // Cached: the same pose deforms once.
    expect(identical(skin.deformed(skin.mesh), bent), isTrue);
  });

  test('a skeleton with too many joints for the GPU is deformed on the CPU', () {
    final joints = <Joint>[Joint(name: 'j0')];
    for (int i = 1; i <= kMaxGpuJoints; i++) {
      joints.add(Joint(name: 'j$i', parentIndex: i - 1)..bindPosition = Vector3(0, 0.01, 0));
    }
    final world = World();
    final e = world.spawn();
    final skin = SkinnedMesh.auto(strip(), Skeleton(joints));
    world.addComponent(e, skin);
    SkinningSystem()
      ..deformOnCpu = false
      ..update(world, 0);
    expect(skin.onGpu, isFalse);
    final rec = _Recorder();
    RenderSystem(device: rec).update(world, 0);
    expect(rec.commands.single.skin, isNull);
  });

  test('joints and weights follow the expanded vertex order', () {
    final mesh = Mesh(
      positions: <Vector3>[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)],
      colors: <Vector4>[for (int i = 0; i < 4; i++) Vector4(1, 1, 1, 1)],
      indices: <int>[0, 1, 2, 0, 2, 3],
    );
    final skin = SkinnedMesh(
      mesh: mesh,
      skeleton: arm(),
      joints: <int>[for (int v = 0; v < 4; v++) ...<int>[v % 3, 0, 0, 0]],
      weights: <double>[for (int v = 0; v < 4; v++) ...<double>[1, 0, 0, 0]],
    );
    final data = packSceneSkin(mesh, skin);
    expect(data.length, packSceneVertices(mesh).count * kSceneSkinFloats);
    // Expanded order 0 1 2 0 2 3: the first joint of each.
    expect(<double>[for (int i = 0; i < 6; i++) data[i * kSceneSkinFloats]], <double>[0, 1, 2, 0, 2, 0]);
    expect(data[4], 1); // the first weight
  });

  testWidgets('the canvas device bends a skin a draw carries', (tester) async {
    final (world, _, skin) = bentArm();
    SkinningSystem()
      ..deformOnCpu = false
      ..update(world, 0);
    final rec = _Recorder();
    RenderSystem(device: rec).update(world, 0);
    final cmd = rec.commands.single;
    expect(identical(cmd.skin!.deformed(cmd.mesh), skin.deformed(skin.mesh)), isTrue);
    // Picking sees the bent arm too: the tip now points along -x.
    final hit = pickEntity(
        world, PickRay(Vector3(-0.9, 1, 5), Vector3(0, 0, -1)));
    expect(hit, isNotNull);
  });
}
