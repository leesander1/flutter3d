/// Motion — tweens and timelines for moving things over time.
///
/// A [MotionSystem] runs [Motion]s: each one feeds an eased 0..1 progress
/// to a callback for a set time, optionally after a delay, looping or
/// ping-ponging. Helpers move, turn and scale an entity's [Transform], and
/// [MotionSystem.sequence] chains steps one after another.
///
/// It is an ECS [System], so it can sit in `world.systems` and tick with
/// the simulation; `Scene3D` also owns one and ticks it every frame.
library;

import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

import 'animation.dart' show slerpQuat;
import 'ecs.dart';
import 'transform.dart';

/// Maps linear progress 0..1 to eased progress (may overshoot 0..1).
typedef EasingFunction = double Function(double t);

/// Common easing curves.
abstract final class Ease {
  static double linear(double t) => t;
  static double inQuad(double t) => t * t;
  static double outQuad(double t) => t * (2 - t);
  static double inOutQuad(double t) => t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t);
  static double inCubic(double t) => t * t * t;
  static double outCubic(double t) => 1 - math.pow(1 - t, 3).toDouble();
  static double inOutCubic(double t) =>
      t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3).toDouble() / 2;

  /// Overshoots the end a little, then settles.
  static double outBack(double t) {
    const c1 = 1.70158, c3 = c1 + 1;
    return 1 + c3 * math.pow(t - 1, 3) + c1 * math.pow(t - 1, 2);
  }

  /// Springs past the end and rings down.
  static double outElastic(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    return math.pow(2, -10 * t) * math.sin((t * 10 - 0.75) * (2 * math.pi / 3)) + 1;
  }

  /// Drops and bounces to rest.
  static double outBounce(double t) {
    const n = 7.5625, d = 2.75;
    if (t < 1 / d) return n * t * t;
    if (t < 2 / d) return n * (t -= 1.5 / d) * t + 0.75;
    if (t < 2.5 / d) return n * (t -= 2.25 / d) * t + 0.9375;
    return n * (t -= 2.625 / d) * t + 0.984375;
  }
}

/// One running tween.
class Motion {
  Motion({
    required this.duration,
    required this.onUpdate,
    this.delay = 0,
    this.ease = Ease.inOutCubic,
    this.onDone,
    this.loop = false,
    this.yoyo = false,
  });

  /// Seconds from start to end (0 jumps straight to the end).
  final double duration;

  /// Seconds to wait before starting.
  final double delay;
  final EasingFunction ease;

  /// Called with the eased progress each tick while running.
  final void Function(double t) onUpdate;

  /// Called once when it finishes (never, when [loop] is set).
  final void Function()? onDone;

  /// Start again from the beginning when it reaches the end.
  final bool loop;

  /// With [loop]: run forward, then backward, and so on.
  final bool yoyo;

  double _time = 0;
  bool _done = false, _cancelled = false;

  bool get isDone => _done || _cancelled;

  /// Stop it where it is ([onDone] is not called).
  void cancel() => _cancelled = true;

  /// Advance by [dt] seconds. Returns the time left over once it finished
  /// (0 while still running), so a sequence can pass it to the next step.
  double advance(double dt) {
    if (isDone) return dt;
    _time += dt;
    final t = _time - delay;
    if (t < 0) return 0;
    if (duration <= 0) {
      onUpdate(ease(1));
      _done = true;
      onDone?.call();
      return t;
    }
    if (loop) {
      final cycles = (t / duration).floor();
      var p = t / duration - cycles;
      if (yoyo && cycles.isOdd) p = 1 - p;
      onUpdate(ease(p));
      return 0;
    }
    if (t >= duration) {
      onUpdate(ease(1));
      _done = true;
      onDone?.call();
      return t - duration;
    }
    onUpdate(ease(t / duration));
    return 0;
  }
}

/// Runs motions. Add it to `world.systems`, or call [update] yourself.
class MotionSystem extends System {
  final List<Motion> _motions = <Motion>[];

  /// Motions still running.
  int get activeCount => _motions.length;

  /// Start [motion].
  Motion play(Motion motion) {
    _motions.add(motion);
    return motion;
  }

  /// Tween a number from [from] to [to].
  Motion tween(double from, double to, double seconds, void Function(double v) set,
          {EasingFunction ease = Ease.inOutCubic, double delay = 0, void Function()? onDone, bool loop = false, bool yoyo = false}) =>
      play(Motion(
          duration: seconds,
          delay: delay,
          ease: ease,
          onDone: onDone,
          loop: loop,
          yoyo: yoyo,
          onUpdate: (t) => set(from + (to - from) * t)));

  Transform _transform(World world, Entity e) {
    final t = world.componentOf<Transform>(e);
    if (t == null) throw StateError('entity $e has no Transform to animate');
    return t;
  }

  /// Slide [entity] to [to] (in its parent's space).
  Motion moveTo(World world, Entity entity, Vector3 to, double seconds,
      {EasingFunction ease = Ease.inOutCubic, double delay = 0, void Function()? onDone}) {
    Vector3? from;
    return play(Motion(
        duration: seconds,
        delay: delay,
        ease: ease,
        onDone: onDone,
        onUpdate: (t) {
          final tr = _transform(world, entity);
          from ??= tr.position; // read when it actually starts
          tr.position = from! + (to - from!) * t;
        }));
  }

  /// Turn [entity] to [to], the short way round.
  Motion rotateTo(World world, Entity entity, Quaternion to, double seconds,
      {EasingFunction ease = Ease.inOutCubic, double delay = 0, void Function()? onDone}) {
    Quaternion? from;
    return play(Motion(
        duration: seconds,
        delay: delay,
        ease: ease,
        onDone: onDone,
        onUpdate: (t) {
          final tr = _transform(world, entity);
          from ??= tr.rotation;
          tr.rotation = slerpQuat(from!, to, t);
        }));
  }

  /// Scale [entity] to [to].
  Motion scaleTo(World world, Entity entity, Vector3 to, double seconds,
      {EasingFunction ease = Ease.inOutCubic, double delay = 0, void Function()? onDone}) {
    Vector3? from;
    return play(Motion(
        duration: seconds,
        delay: delay,
        ease: ease,
        onDone: onDone,
        onUpdate: (t) {
          final tr = _transform(world, entity);
          from ??= tr.scale;
          tr.scale = from! + (to - from!) * t;
        }));
  }

  /// Run [steps] one after another. Each is a function that builds the next
  /// motion when its turn comes (so it can read where the last one ended).
  /// Time left over when a step finishes carries into the next.
  Motion sequence(List<Motion Function()> steps, {void Function()? onDone}) =>
      play(_Sequence(steps, onDone));

  @override
  void update(World world, double dt) {
    for (int i = 0; i < _motions.length; i++) {
      _motions[i].advance(dt);
    }
    _motions.removeWhere((m) => m.isDone);
  }
}

/// A motion that is really a chain of others.
class _Sequence extends Motion {
  _Sequence(this._steps, void Function()? onDone)
      : super(duration: 0, onUpdate: _nothing, onDone: onDone);

  static void _nothing(double t) {}

  final List<Motion Function()> _steps;
  int _index = 0;
  Motion? _current;

  @override
  double advance(double dt) {
    if (isDone) return dt;
    var left = dt;
    while (true) {
      var step = _current;
      if (step == null) {
        if (_index >= _steps.length) {
          _done = true;
          onDone?.call();
          return left;
        }
        step = _current = _steps[_index++]();
      }
      left = step.advance(left);
      if (!step.isDone) return 0;
      _current = null;
    }
  }
}
