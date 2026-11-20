/// Core game loop + deterministic lockstep simulation.
///
/// The [Engine] hooks into Flutter's `SchedulerBinding` post-frame callback to
/// drive a fixed-timestep simulation. Every frame we:
/// 1. process input,
/// 2. run the lockstep tick (execute commands scheduled for this tick),
/// 3. update ECS systems,
/// 4. queue the next frame.
///
/// [LockstepSimulation] is the deterministic heart: network commands are not
/// run the moment they arrive — they are pushed into a future tick queue and
/// executed on the agreed **Execution Target Tick** so every client sees the
/// exact same sequence of events.
library;

import 'package:flutter/scheduler.dart';

import 'ecs.dart';

/// A network command scheduled to execute at a deterministic future tick.
class ScheduledCommand {
  ScheduledCommand({
    required this.tick,
    required this.playerId,
    required this.data,
  });

  /// The deterministic tick at which this command must execute.
  final int tick;

  /// The originating player.
  final int playerId;

  /// Payload (e.g. PLACE_BUILDING).
  final Map<String, dynamic> data;
}

/// Fixed-timestep deterministic simulation with a tick-scheduled command queue.
class LockstepSimulation {
  LockstepSimulation({this.ticksPerSecond = 20});

  /// Number of simulation ticks per second (20 => 50ms per tick).
  final int ticksPerSecond;

  int _currentTick = 0;
  final Map<int, List<ScheduledCommand>> _queue = <int, List<ScheduledCommand>>{};
  final World world = World();

  /// The simulation tick currently being executed.
  int get currentTick => _currentTick;

  /// Advance one deterministic tick.
  void step() {
    _currentTick++;
    final commands = _queue[_currentTick];
    if (commands != null) {
      for (final command in commands) {
        onCommand(command);
      }
      _queue.remove(_currentTick);
    }
    // Tick the ECS systems with the fixed step.
    world.tick(1.0 / ticksPerSecond);
  }

  /// Register a command to run at a future [tick]. Called by the network layer.
  void addCommandForTick(int tick, ScheduledCommand command) {
    _queue.putIfAbsent(tick, () => <ScheduledCommand>[]).add(command);
  }

  /// All scheduled commands grouped by their execution tick (used by
  /// save/load to serialize the deterministic queue).
  Map<int, List<ScheduledCommand>> get scheduledCommands =>
      Map<int, List<ScheduledCommand>>.unmodifiable(_queue);

  /// Replace the current tick and the pending command queue (used by
  /// save/load to resume deterministically).
  void restoreTickAndQueue(int tick, Map<int, List<ScheduledCommand>> queue) {
    _currentTick = tick;
    _queue
      ..clear()
      ..addAll(queue);
  }

  /// Hook for game-specific command handling (override in subclasses).
  void onCommand(ScheduledCommand command) {}

  /// Tick seconds per simulation tick.
  double get dt => 1.0 / ticksPerSecond;
}

/// The Flutter-driven game loop. Runs [LockstepSimulation] at a fixed rate and
/// calls [onRender] after each simulated tick.
class Engine {
  Engine({required this.simulation, this.onStep});

  final LockstepSimulation simulation;

  /// Optional hook that replaces [simulation.step] as the authoritative step
  /// (e.g. to advance a [PolisSession] whose server broadcasts snapshots). When
  /// null the engine steps [simulation] directly.
  final void Function()? onStep;

  /// Most ticks run in one frame (see [_tick]).
  static int maxCatchUpSteps = 8;

  bool _running = false;
  double _accumulator = 0.0;
  Duration? _lastTick;

  /// Start the loop. [onRender] is called after each simulation tick.
  void start({required void Function() onRender}) {
    if (_running) return;
    _running = true;
    _lastTick = null;
    SchedulerBinding.instance.scheduleFrameCallback(_tick);
    _onRender = onRender;
  }

  void stop() {
    _running = false;
  }

  void _tick(Duration timestamp) {
    if (!_running) return;
    final last = _lastTick;
    _lastTick = timestamp;
    if (last != null) {
      final dt = timestamp - last;
      _accumulator += dt.inMicroseconds / 1000000.0;
    }

    final step = simulation.dt;
    // After a stall (a hidden tab, a slow frame) catch up at most
    // [maxCatchUpSteps] ticks: running every missed tick in one frame makes
    // that frame slower still. The game runs slower instead of freezing.
    if (_accumulator > step * maxCatchUpSteps) {
      _accumulator = step * maxCatchUpSteps;
    }
    while (_accumulator >= step) {
      final stepFn = onStep;
      if (stepFn != null) {
        stepFn();
      } else {
        simulation.step();
      }
      _accumulator -= step;
    }

    _onRender?.call();

    if (_running) {
      SchedulerBinding.instance.scheduleFrameCallback(_tick);
    }
  }

  void Function()? _onRender;
}
