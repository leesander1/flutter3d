/// Skeletal animation + blending.
///
/// A [Skeleton] is a hierarchy of [Joint]s (bones). An [AnimationClip] stores
/// keyframes per joint. [SkeletonAnimationSystem] plays clips on an entity and
/// **blends** multiple running clips together by normalized weight so a
/// character can smoothly transition between (or layer) animations — e.g. a
/// walk cycle blended with a torso aim animation.
///
/// Blending is done in pose space: each clip samples its own joint pose at its
/// own time, then poses are combined with a normalized weighted average.
/// Translations lerp linearly; rotations slerp on the shortest arc.
library;

import 'dart:math' as math;
import 'package:vector_math/vector_math.dart';

import 'ecs.dart';

/// A single joint/bone in the skeleton hierarchy.
class Joint {
  Joint({required this.name, this.parentIndex = -1});

  final String name;

  /// Index of the parent joint, or -1 for the root.
  final int parentIndex;

  /// Bind pose (rest) transform — local space, used to re-anchor skinning.
  Vector3 bindPosition = Vector3.zero();
  Quaternion bindRotation = Quaternion.identity();
  Vector3 bindScale = Vector3.all(1);
}

/// A skeleton: an ordered list of joints forming a bone hierarchy.
class Skeleton {
  Skeleton(this.joints);

  final List<Joint> joints;

  Joint joint(int index) => joints[index];
  int get jointCount => joints.length;
}

/// A single keyframe for one joint at a clip time.
class JointKeyframe {
  JointKeyframe({required this.time, Vector3? position, Quaternion? rotation, Vector3? scale})
      : position = position ?? Vector3.zero(),
        rotation = rotation ?? Quaternion.identity(),
        scale = scale ?? Vector3.all(1);

  final double time;
  Vector3 position;
  Quaternion rotation;
  Vector3 scale;
}

/// A keyframe track for one joint within a clip.
class JointTrack {
  JointTrack(this.keyframes);

  final List<JointKeyframe> keyframes;

  /// Sample this track at [time] into the out parameters ([outScale] is
  /// optional). A track with a single keyframe holds it.
  void sample(double time, Vector3 outPosition, Quaternion outRotation, [Vector3? outScale]) {
    final n = keyframes.length;
    if (n == 0) {
      outPosition.setFrom(Vector3.zero());
      outRotation.setFrom(Quaternion.identity());
      outScale?.setValues(1, 1, 1);
      return;
    }
    if (n == 1) {
      outPosition.setFrom(keyframes[0].position);
      outRotation.setFrom(keyframes[0].rotation);
      outScale?.setFrom(keyframes[0].scale);
      return;
    }

    // Hold the first and last poses outside the track's window. (Looping
    // is the clip's job: [AnimationState] wraps its time.)
    final first = keyframes.first.time;
    final last = keyframes.last.time;
    if (time <= first) {
      outPosition.setFrom(keyframes.first.position);
      outRotation.setFrom(keyframes.first.rotation);
      outScale?.setFrom(keyframes.first.scale);
      return;
    }
    if (time >= last) {
      outPosition.setFrom(keyframes.last.position);
      outRotation.setFrom(keyframes.last.rotation);
      outScale?.setFrom(keyframes.last.scale);
      return;
    }
    final t = time;

    // Find the surrounding keyframe pair.
    int i = 0;
    while (i < n - 2 && keyframes[i + 1].time < t) {
      i++;
    }
    final k0 = keyframes[i];
    final k1 = keyframes[i + 1];
    final local = (t - k0.time) / (k1.time - k0.time);
    final k = math.max(0.0, math.min(1.0, local));

    outPosition.setFrom(lerpVec3(k0.position, k1.position, k));
    outRotation.setFrom(slerpQuat(k0.rotation, k1.rotation, k));
    outScale?.setFrom(lerpVec3(k0.scale, k1.scale, k));
  }
}

/// A named animation clip: per-joint keyframe tracks, optional loop.
class AnimationClip {
  AnimationClip({
    required this.name,
    required this.tracks,
    required this.duration,
    this.looping = true,
  });

  final String name;
  final List<JointTrack> tracks;

  /// Seconds of animation when played at 1.0 speed.
  final double duration;
  final bool looping;
}

/// An animation clip currently running on an entity: which clip, its local
/// time, playback speed, and its blend weight toward the final pose.
class AnimationState {
  AnimationState({
    required this.clip,
    this.speed = 1.0,
    this.weight = 1.0,
    this.looping = true,
  });

  final AnimationClip clip;
  double speed;
  double weight;
  bool looping;
  double time = 0.0;

  /// Advance local time by [dt] * [speed], wrapping for looping clips.
  void advance(double dt) {
    time += dt * speed;
    if (looping && time >= clip.duration) {
      time = time % clip.duration;
    }
  }
}

/// Component: the skeleton + the set of animation clips playing on an entity.
class AnimatorComponent implements Component {
  AnimatorComponent(this.skeleton);

  final Skeleton skeleton;

  /// Running clips. The system blends all of them by normalized weight.
  final List<AnimationState> states = <AnimationState>[];

  /// Add a clip to the mix.
  void play(AnimationClip clip,
      {double weight = 1.0, double speed = 1.0, bool loop = true}) {
    states.add(AnimationState(
      clip: clip,
      speed: speed,
      weight: weight,
      looping: loop,
    ));
  }

  /// Stop all clips (pose resets to bind).
  void stop() => states.clear();
}

/// Component: the final blended pose, sampled per joint. Read by the render
/// /skin system after the animation system writes it.
class PoseComponent implements Component {
  PoseComponent(this.jointCount)
      : positions = List<Vector3>.generate(
          jointCount, (_) => Vector3.zero(),
          growable: false,
        ),
        rotations = List<Quaternion>.generate(
          jointCount, (_) => Quaternion.identity(),
          growable: false,
        ),
        scales = List<Vector3>.generate(jointCount, (_) => Vector3.all(1), growable: false);

  final int jointCount;
  final List<Vector3> positions;
  final List<Quaternion> rotations;

  /// Local scale per joint (1 unless the animation scales the joint).
  final List<Vector3> scales;

  Vector3 positionAt(int index) => positions[index];
  Quaternion rotationAt(int index) => rotations[index];
}

/// Animation system: advance every [AnimatorComponent]'s clips and write the
/// normalized weighted blend into a [PoseComponent] on the same entity.
class SkeletonAnimationSystem extends System {
  SkeletonAnimationSystem();

  @override
  void update(World world, double dt) {
    for (final entity in world.query<AnimatorComponent>()) {
      final animator = world.componentOf<AnimatorComponent>(entity);
      if (animator == null) continue;

      final skeleton = animator.skeleton;
      final jointCount = skeleton.jointCount;

      // Ensure a pose component exists.
      PoseComponent? pose = world.componentOf<PoseComponent>(entity);
      if (pose == null || pose.jointCount != jointCount) {
        pose = PoseComponent(jointCount);
        world.addComponent(entity, pose);
      }

      final states = animator.states;
      if (states.isEmpty) {
        // No clips → bind pose.
        for (int j = 0; j < jointCount; j++) {
          pose.positions[j].setFrom(skeleton.joint(j).bindPosition);
          pose.rotations[j].setFrom(skeleton.joint(j).bindRotation);
          pose.scales[j].setFrom(skeleton.joint(j).bindScale);
        }
        continue;
      }

      // Advance all running clips.
      for (final state in states) {
        state.advance(dt);
      }

      // Normalize weights so the blend is a true weighted average.
      double total = 0.0;
      for (final state in states) {
        total += state.weight;
      }
      if (total <= 0.0) total = 1.0;

      // Accumulate weighted joint poses across clips.
      final accumPos = List<Vector3>.generate(
          jointCount, (_) => Vector3.zero(),
          growable: false);
      final accumQuat = List<Quaternion>.generate(
          jointCount, (_) => Quaternion.identity(),
          growable: false);
      final accumScale = List<Vector3>.generate(jointCount, (_) => Vector3.zero(), growable: false);

      for (final state in states) {
        final w = state.weight / total;
        final clip = state.clip;
        for (int j = 0; j < jointCount; j++) {
          final track = j < clip.tracks.length ? clip.tracks[j] : null;
          final vPos = Vector3.zero();
          final vQuat = Quaternion.identity();
          final vScale = Vector3.all(1);
          if (track != null) {
            track.sample(state.time, vPos, vQuat, vScale);
          } else {
            vPos.setFrom(skeleton.joint(j).bindPosition);
            vQuat.setFrom(skeleton.joint(j).bindRotation);
            vScale.setFrom(skeleton.joint(j).bindScale);
          }
          accumPos[j].add(vPos * w);
          accumScale[j].add(vScale * w);
          accumQuat[j] = slerpQuat(accumQuat[j], vQuat, w);
        }
      }

      // Write final blended pose.
      for (int j = 0; j < jointCount; j++) {
        pose.positions[j].setFrom(accumPos[j]);
        pose.rotations[j].setFrom(accumQuat[j]);
        pose.scales[j].setFrom(accumScale[j]);
      }
    }
  }
}

/// Spherical-linear interpolation between two unit quaternions.
Quaternion slerpQuat(Quaternion a, Quaternion b, double t) {
  var dot = (a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w);
  if (dot < 0.0) {
    // Take the shorter arc by flipping the second quaternion.
    b = b.clone()..negate();
    dot = -dot;
  }
  final theta = math.acos(math.max(-1.0, math.min(1.0, dot)));
  if (theta < 1e-6) {
    return slerpQuatApprox(a, b, t);
  }
  final sinTheta = math.sin(theta);
  final wa = math.sin((1.0 - t) * theta) / sinTheta;
  final wb = math.sin(t * theta) / sinTheta;
  return Quaternion(
    a.x * wa + b.x * wb,
    a.y * wa + b.y * wb,
    a.z * wa + b.z * wb,
    a.w * wa + b.w * wb,
  );
}

/// Cheap linear interpolation fallback for tiny angles.
Quaternion slerpQuatApprox(Quaternion a, Quaternion b, double t) {
  final q = Quaternion(
    a.x + (b.x - a.x) * t,
    a.y + (b.y - a.y) * t,
    a.z + (b.z - a.z) * t,
    a.w + (b.w - a.w) * t,
  );
  final len = math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
  if (len > 1e-8) q.scale(1.0 / len);
  return q;
}

/// Linear interpolation between two [Vector3]s by [t] in [0, 1].
Vector3 lerpVec3(Vector3 a, Vector3 b, double t) =>
    Vector3(
      a.x + (b.x - a.x) * t,
      a.y + (b.y - a.y) * t,
      a.z + (b.z - a.z) * t,
    );
