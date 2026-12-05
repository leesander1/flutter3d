import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// A two-bone arm along +y: root at the origin, elbow at y = 1, tip at y = 2.
Skeleton arm() {
  final root = Joint(name: 'root');
  final elbow = Joint(name: 'elbow', parentIndex: 0)..bindPosition = Vector3(0, 1, 0);
  final tip = Joint(name: 'tip', parentIndex: 1)..bindPosition = Vector3(0, 1, 0);
  return Skeleton(<Joint>[root, elbow, tip]);
}

/// A thin strip of quads up the arm, from y = 0 to y = 2.
Mesh strip() {
  final b = MeshBuilder()..maxEdge = 0.25;
  b.quad(Vector3(-0.1, 0, 0), Vector3(0.1, 0, 0), Vector3(0.1, 2, 0), Vector3(-0.1, 2, 0));
  return b.build();
}

void main() {
  test('rest joint matrices chain parents', () {
    final m = restJointMatrices(arm());
    expect(m[1].getTranslation().y, closeTo(1, 1e-6));
    expect(m[2].getTranslation().y, closeTo(2, 1e-6));
  });

  test('auto weights follow the nearest bone and sum to one', () {
    final skin = SkinnedMesh.auto(strip(), arm());
    for (int v = 0; v < skin.mesh.vertexCount; v++) {
      var sum = 0.0;
      for (int k = 0; k < 4; k++) {
        sum += skin.weights[v * 4 + k];
      }
      expect(sum, closeTo(1, 1e-9));
      final y = skin.mesh.positions[v].y;
      // Well below the elbow follows the root; well above follows the elbow.
      if (y < 0.4) expect(skin.joints[v * 4], 0);
      if (y > 1.6) expect(skin.joints[v * 4], 1);
    }
  });

  test('the rest pose leaves the mesh where it was', () {
    final world = World();
    final e = world.spawn();
    final skin = SkinnedMesh.auto(strip(), arm());
    world.addComponent(e, skin);
    final system = SkinningSystem()..update(world, 0);
    final out = world.componentOf<MeshRender>(e)!.mesh;
    for (int v = 0; v < out.vertexCount; v++) {
      expect(out.positions[v].distanceTo(skin.mesh.positions[v]), lessThan(1e-5));
    }
    // Same pose again: nothing is rebuilt, and the mesh object is reused.
    system.update(world, 0);
    expect(system.rebuilt, 0);
    expect(identical(world.componentOf<MeshRender>(e)!.mesh, out), isTrue);
  });

  test('bending the elbow swings the upper half and keeps the lower half', () {
    final world = World();
    final e = world.spawn();
    final skeleton = arm();
    final skin = SkinnedMesh.auto(strip(), skeleton, blend: 0);
    world.addComponent(e, skin);
    final pose = PoseComponent(3);
    for (int j = 0; j < 3; j++) {
      pose.positions[j].setFrom(skeleton.joint(j).bindPosition);
    }
    // Turn the elbow a quarter turn about z: +y past the elbow becomes -x.
    pose.rotations[1].setFrom(Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 2));
    world.addComponent(e, pose);
    final system = SkinningSystem()..update(world, 0);
    expect(system.rebuilt, 1);
    final out = world.componentOf<MeshRender>(e)!.mesh;
    for (int v = 0; v < out.vertexCount; v++) {
      final rest = skin.mesh.positions[v], now = out.positions[v];
      if (rest.y < 0.99) {
        expect(now.distanceTo(rest), lessThan(1e-5));
      } else if (rest.y > 1.01) {
        // (x, y) about the elbow at (0, 1) turns to (-(y - 1), 1 + x).
        expect(now.x, closeTo(-(rest.y - 1), 1e-5));
        expect(now.y, closeTo(1 + rest.x, 1e-5));
      }
    }
    // Normals turn with it: the strip faced +z and still does (the turn is
    // about z), and they stay unit length.
    expect(out.normals!.every((n) => (n.length - 1).abs() < 1e-5), isTrue);
  });

  test('an animation clip drives the skin through Scene3D.update', () {
    final scene = Scene3D();
    final skeleton = arm();
    final e = scene.group();
    scene.world.addComponent(e, SkinnedMesh.auto(strip(), skeleton, blend: 0));
    JointTrack still(int j) => JointTrack(<JointKeyframe>[
          JointKeyframe(time: 0, position: skeleton.joint(j).bindPosition, rotation: Quaternion.identity()),
        ]);
    final clip = AnimationClip(
      name: 'bend',
      duration: 1,
      tracks: <JointTrack>[
        still(0),
        JointTrack(<JointKeyframe>[
          JointKeyframe(time: 0, position: Vector3(0, 1, 0), rotation: Quaternion.identity()),
          JointKeyframe(
              time: 1, position: Vector3(0, 1, 0), rotation: Quaternion.axisAngle(Vector3(0, 0, 1), math.pi / 2)),
        ]),
        still(2),
      ],
    );
    scene.world.addComponent(e, AnimatorComponent(skeleton)..play(clip, loop: false));
    scene.update(0.5);
    final tipX = scene.world.componentOf<MeshRender>(e)!.mesh.positions.map((p) => p.x).reduce(math.min);
    // Half way through the bend the tip has swung toward -x.
    expect(tipX, lessThan(-0.5));
  });
}
