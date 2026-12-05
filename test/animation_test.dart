import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('SkeletonAnimationSystem', () {
    Skeleton skeleton() => Skeleton(<Joint>[
      Joint(name: 'root'),
      Joint(name: 'upper', parentIndex: 0),
      Joint(name: 'hand', parentIndex: 1),
    ]);

    AnimationClip clip(String name, Vector3 offset, {double duration = 1.0}) {
      return AnimationClip(
        name: name,
        duration: duration,
        tracks: [
          // Track 0: root stays put.
          JointTrack(<JointKeyframe>[
            JointKeyframe(time: 0, position: Vector3.zero()),
            JointKeyframe(time: duration, position: Vector3.zero()),
          ]),
          // Track 1: upper arm slides to [offset].
          JointTrack(<JointKeyframe>[
            JointKeyframe(time: 0, position: Vector3.zero()),
            JointKeyframe(time: duration, position: offset),
          ]),
          // Track 2: hand mirrors the offset.
          JointTrack(<JointKeyframe>[
            JointKeyframe(time: 0, position: Vector3.zero()),
            JointKeyframe(time: duration, position: offset),
          ]),
        ],
      );
    }

    test('a single full-weight clip reproduces its sampled pose', () {
      final world = World();
      final system = SkeletonAnimationSystem();
      world.systems.add(system);

      final e = world.spawn();
      final anim = AnimatorComponent(skeleton());
      anim.play(clip('wave', Vector3(0, 1, 0)), weight: 1.0);
      world.addComponent(e, anim);

      world.tick(0.5); // halfway through the clip

      final pose = world.componentOf<PoseComponent>(e)!;
      // Root: 0; upper: 0.5 * (0,1,0) = (0,0.5,0); hand: same.
      expect(pose.positions[0], Vector3.zero());
      expect(pose.positions[1].y, closeTo(0.5, 1e-9));
      expect(pose.positions[2].y, closeTo(0.5, 1e-9));
    });

    test('weighted blend of two clips averages the poses', () {
      final world = World();
      final system = SkeletonAnimationSystem();
      world.systems.add(system);

      final e = world.spawn();
      final anim = AnimatorComponent(skeleton());
      // Clip A pushes upper arm up, clip B pushes it forward, equal weight.
      anim.play(clip('up', Vector3(0, 1, 0)), weight: 1.0);
      anim.play(clip('fwd', Vector3(0, 0, 1)), weight: 1.0);
      world.addComponent(e, anim);

      world.tick(0.5); // both at their midpoint

      final pose = world.componentOf<PoseComponent>(e)!;
      // Equal weights => average of (0,0.5,0) and (0,0,0.5) = (0,0.25,0.25).
      expect(pose.positions[1].y, closeTo(0.25, 1e-9));
      expect(pose.positions[1].z, closeTo(0.25, 1e-9));
    });

    test('loop wraps clip time back into the window', () {
      final world = World();
      final system = SkeletonAnimationSystem();
      world.systems.add(system);

      final e = world.spawn();
      final anim = AnimatorComponent(skeleton());
      anim.play(clip('wave', Vector3(0, 1, 0), duration: 1.0), weight: 1.0);
      world.addComponent(e, anim);

      // Advance well past the clip duration; looping resets time.
      world.tick(2.5);
      final pose = world.componentOf<PoseComponent>(e)!;
      // 2.5 % 1.0 = 0.5 => upper arm at midpoint again.
      expect(pose.positions[1].y, closeTo(0.5, 1e-9));
    });

    test('no clips -> bind pose (all zeros)', () {
      final world = World();
      final system = SkeletonAnimationSystem();
      world.systems.add(system);

      final e = world.spawn();
      world.addComponent(e, AnimatorComponent(skeleton()));

      world.tick(0.5);
      final pose = world.componentOf<PoseComponent>(e)!;
      expect(pose.positions[0], Vector3.zero());
      expect(pose.positions[1], Vector3.zero());
      expect(pose.positions[2], Vector3.zero());
    });
  });

  group('slerpQuat / lerpVec3 helpers', () {
    test('lerpVec3 interpolates linearly', () {
      final a = Vector3(0, 0, 0);
      final b = Vector3(10, 20, 30);
      final m = lerpVec3(a, b, 0.5);
      expect(m.x, closeTo(5, 1e-9));
      expect(m.y, closeTo(10, 1e-9));
      expect(m.z, closeTo(15, 1e-9));
    });

    test('slerpQuat interpolates between identity and 90° around Y', () {
      final id = Quaternion.identity();
      final q = Quaternion.axisAngle(Vector3(0, 1, 0), math.pi / 2);
      final half = slerpQuat(id, q, 0.5);
      // Halfway rotation: 45° around Y => cos(45°/2) in w.
      expect(half.w, closeTo(math.cos(math.pi / 8), 1e-6));
    });
  });
}
