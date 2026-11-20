/// Animating whole nodes (not skeleton joints): a door swinging, a
/// propeller turning, a crate bobbing, a face's blend-shape weights.
///
/// A [NodeClip] holds keyframe tracks by target: translation, rotation and
/// scale per target entity, and morph weights per target. A [NodeAnimator]
/// component plays clips onto a list of target entities, and
/// [NodeAnimationSystem] writes their `Transform`s and [MorphWeights] each
/// tick. Channels a clip doesn't animate keep each target's rest value.
///
/// `Scene3D.spawnGltf` builds these from a glTF file's animations, so
/// `GltfInstance.play` covers node and morph animation as well as skins.
library;

import 'package:vector_math/vector_math.dart';

import 'animation.dart';
import 'ecs.dart';
import 'morph.dart';
import 'transform.dart';

/// Keyframes for one target's transform; null lists leave that channel at
/// the target's rest value.
class NodeTrack {
  NodeTrack({this.translation, this.rotation, this.scale});

  final KeyedVectors? translation;
  final KeyedVectors? rotation;
  final KeyedVectors? scale;
}

/// Key times with [width] values per key (3 for a vector, 4 for a
/// quaternion, the target count for morph weights), linearly interpolated
/// (or held, when [step]).
class KeyedVectors {
  KeyedVectors(this.times, this.values, this.width, {this.step = false})
      : assert(values.length >= times.length * width);

  final List<double> times;
  final List<double> values;
  final int width;
  final bool step;

  /// Write the value at [t] into [out] (length [width]). Quaternions
  /// ([width] 4) are slerped.
  void sample(double t, List<double> out) {
    final n = times.length;
    if (n == 0) return;
    var i = 0;
    var f = 0.0;
    if (t <= times.first) {
      i = 0;
    } else if (t >= times.last) {
      i = n - 1;
    } else {
      while (i < n - 2 && times[i + 1] <= t) {
        i++;
      }
      final span = times[i + 1] - times[i];
      f = span <= 0 ? 0 : (t - times[i]) / span;
    }
    if (step || f == 0 || i + 1 >= n) {
      for (int k = 0; k < width; k++) {
        out[k] = values[i * width + k];
      }
      return;
    }
    if (width == 4) {
      final q = slerpQuat(
        Quaternion(values[i * 4], values[i * 4 + 1], values[i * 4 + 2], values[i * 4 + 3]),
        Quaternion(values[i * 4 + 4], values[i * 4 + 5], values[i * 4 + 6], values[i * 4 + 7]),
        f,
      );
      out
        ..[0] = q.x
        ..[1] = q.y
        ..[2] = q.z
        ..[3] = q.w;
      return;
    }
    for (int k = 0; k < width; k++) {
      final a = values[i * width + k], b = values[(i + 1) * width + k];
      out[k] = a + (b - a) * f;
    }
  }
}

/// A clip of node and morph-weight tracks, keyed by target index (into the
/// [NodeAnimator]'s targets).
class NodeClip {
  NodeClip({
    required this.name,
    required this.duration,
    this.tracks = const <int, NodeTrack>{},
    this.weights = const <int, KeyedVectors>{},
  });

  final String name;
  final double duration;
  final Map<int, NodeTrack> tracks;

  /// Morph weights per target (the target entity carries [MorphWeights]).
  final Map<int, KeyedVectors> weights;

  bool get isEmpty => tracks.isEmpty && weights.isEmpty;
}

/// A target's transform when no clip moves it.
class NodeRest {
  NodeRest(Vector3 position, Quaternion rotation, Vector3 scale, [List<double> weights = const <double>[]])
      : position = position.clone(),
        rotation = rotation.clone(),
        scale = scale.clone(),
        weights = List<double>.unmodifiable(weights);
  final Vector3 position;
  final Quaternion rotation;
  final Vector3 scale;
  final List<double> weights;
}

class _Playing {
  _Playing(this.clip, this.loop, this.speed, this.weight);
  final NodeClip clip;
  final bool loop;
  final double speed, weight;
  double time = 0;
}

/// Plays [NodeClip]s onto [targets].
class NodeAnimator implements Component {
  NodeAnimator(this.targets, this.rest) : assert(targets.length == rest.length);

  /// The entities the clips' target indices refer to.
  final List<Entity> targets;

  /// Each target's rest transform and weights.
  final List<NodeRest> rest;

  final List<_Playing> _playing = <_Playing>[];

  /// Whether any clip is playing.
  bool get isPlaying => _playing.isNotEmpty;

  /// Start [clip]; with [blend] false whatever was playing stops first.
  void play(NodeClip clip, {bool loop = true, double speed = 1, double weight = 1, bool blend = false}) {
    if (!blend) _playing.clear();
    _playing.add(_Playing(clip, loop, speed, weight));
  }

  /// Stop every clip; targets return to rest on the next update.
  void stop() {
    _playing.clear();
    _resting = false;
  }

  bool _resting = false;
}

/// Writes every [NodeAnimator]'s clips into its targets' transforms and
/// morph weights.
class NodeAnimationSystem extends System {
  @override
  void update(World world, double dt) {
    for (final e in world.query<NodeAnimator>()) {
      final a = world.componentOf<NodeAnimator>(e)!;
      if (a._playing.isEmpty) {
        if (!a._resting) {
          for (int i = 0; i < a.targets.length; i++) {
            _write(world, a, i, a.rest[i].position, a.rest[i].rotation, a.rest[i].scale, a.rest[i].weights);
          }
          a._resting = true;
        }
        continue;
      }
      a._resting = false;
      for (final p in a._playing) {
        p.time += dt * p.speed;
        if (p.loop && p.clip.duration > 0 && p.time >= p.clip.duration) p.time %= p.clip.duration;
      }
      var total = 0.0;
      for (final p in a._playing) {
        total += p.weight;
      }
      if (total <= 0) total = 1;

      // Which targets any clip touches.
      final touched = <int>{};
      for (final p in a._playing) {
        touched
          ..addAll(p.clip.tracks.keys)
          ..addAll(p.clip.weights.keys);
      }
      final v3 = List<double>.filled(3, 0), v4 = List<double>.filled(4, 0);
      for (final i in touched) {
        if (i < 0 || i >= a.targets.length) continue;
        final rest = a.rest[i];
        final pos = Vector3.zero(), scl = Vector3.zero();
        var rot = Quaternion.identity();
        final weights = List<double>.filled(rest.weights.length, 0);
        var first = true;
        for (final p in a._playing) {
          final w = p.weight / total;
          final track = p.clip.tracks[i];
          // Translation.
          final tr = track?.translation;
          if (tr != null) {
            tr.sample(p.time, v3);
            pos.add(Vector3(v3[0], v3[1], v3[2]) * w);
          } else {
            pos.add(rest.position * w);
          }
          final sc = track?.scale;
          if (sc != null) {
            sc.sample(p.time, v3);
            scl.add(Vector3(v3[0], v3[1], v3[2]) * w);
          } else {
            scl.add(rest.scale * w);
          }
          final ro = track?.rotation;
          Quaternion q;
          if (ro != null) {
            ro.sample(p.time, v4);
            q = Quaternion(v4[0], v4[1], v4[2], v4[3]);
          } else {
            q = rest.rotation;
          }
          rot = first ? q.clone() : slerpQuat(rot, q, w);
          first = false;
          final mw = p.clip.weights[i];
          if (mw != null && weights.isNotEmpty) {
            final out = List<double>.filled(mw.width, 0);
            mw.sample(p.time, out);
            for (int k = 0; k < weights.length && k < out.length; k++) {
              weights[k] += out[k] * w;
            }
          } else {
            for (int k = 0; k < weights.length; k++) {
              weights[k] += rest.weights[k] * w;
            }
          }
        }
        _write(world, a, i, pos, rot, scl, weights);
      }
    }
  }

  void _write(World world, NodeAnimator a, int i, Vector3 position, Quaternion rotation, Vector3 scale,
      List<double> weights) {
    final e = a.targets[i];
    final t = world.componentOf<Transform>(e);
    if (t != null) {
      t
        ..position = position.clone()
        ..rotation = rotation.clone()
        ..scale = scale.clone();
    }
    final mw = world.componentOf<MorphWeights>(e);
    if (mw != null) {
      for (int k = 0; k < mw.values.length && k < weights.length; k++) {
        mw.values[k] = weights[k];
      }
    }
  }
}
