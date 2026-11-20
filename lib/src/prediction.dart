/// Client-side prediction, interpolation, and rollback for lockstep multiplayer.
///
/// Lockstep runs commands on an agreed future tick so every client stays
/// deterministic, but that latency buffer makes the local player's own inputs
/// feel delayed. This library adds the three classic compensating layers on top
/// of the deterministic [LockstepSimulation]:
///
/// 1. **Client-side prediction** — the local player's own inputs are applied
///    immediately (at the current tick) so the view responds instantly, while
///    the same input is still scheduled for the authoritative tick.
/// 2. **Interpolation** — *remote* entities are rendered by lerp/slerping
///    between the two most recent authoritative snapshots, instead of stepping
///    them tick-by-tick, so their motion stays smooth across the latency gap.
/// 3. **Rollback / reconciliation** — when authoritative state at a tick
///    differs from the predicted state (e.g. a remote command conflicted), the
///    local view rewinds to the authoritative checkpoint and re-applies the
///    pending local inputs to re-derive the correct predicted state.
///
/// State capture here is at prediction granularity (pose + velocity), which is
/// the standard client-side prediction surface; full simulation state (sleep,
/// accumulated contact impulses, etc.) is still owned by the shared
/// deterministic authoritative path.
library;

import 'package:vector_math/vector_math.dart';

import 'animation.dart';
import 'ecs.dart';
import 'engine.dart';
import 'network.dart';
import 'physics.dart';
import 'save.dart';
import 'transform.dart';

/// A value-copied pose capture of a single entity at a point in time.
///
/// Fields are clones of the live components, so a snapshot stays valid even as
/// the world keeps simulating. `null` means the entity lacked that component.
class EntitySnapshot {
  EntitySnapshot({
    required this.entity,
    Vector3? position,
    Quaternion? rotation,
    Vector3? scale,
    Vector3? velocity,
    Vector3? angularVelocity,
  })  : position = position?.clone(),
        rotation = rotation?.clone(),
        scale = scale?.clone(),
        velocity = velocity?.clone(),
        angularVelocity = angularVelocity?.clone();

  /// The entity id this snapshot captures.
  final int entity;

  /// World-space translation (from [Transform]).
  final Vector3? position;

  /// World-space rotation (from [Transform]).
  final Quaternion? rotation;

  /// World-space scale (from [Transform]).
  final Vector3? scale;

  /// Linear velocity (from [RigidBody]).
  final Vector3? velocity;

  /// Angular velocity (from [RigidBody]).
  final Vector3? angularVelocity;

  /// Linear-interpolate toward [other] by [t] (0..1).
  EntitySnapshot lerpTo(EntitySnapshot other, double t) {
    final p = position != null && other.position != null
        ? lerpVec3(position!, other.position!, t)
        : null;
    final r = rotation != null && other.rotation != null
        ? slerpQuat(rotation!, other.rotation!, t)
        : null;
    final v = velocity != null && other.velocity != null
        ? lerpVec3(velocity!, other.velocity!, t)
        : null;
    final av = angularVelocity != null && other.angularVelocity != null
        ? lerpVec3(angularVelocity!, other.angularVelocity!, t)
        : null;
    final s = scale != null && other.scale != null
        ? lerpVec3(scale!, other.scale!, t)
        : null;
    return EntitySnapshot(
      entity: entity,
      position: p,
      rotation: r,
      scale: s,
      velocity: v,
      angularVelocity: av,
    );
  }
}

/// A point-in-time capture of every entity pose in a [World] at a tick.
///
/// When [gameState] is present (the JSON produced by `save.dart`'s
/// [saveSimulation]), it carries the *full deterministic state* of a game
/// simulation (world components + tick + pending command queue) so an
/// authoritative server can reconcile rich game layers (economy, buildings,
/// scripts), not just poses.
class AuthoritySnapshot {
  AuthoritySnapshot(this.tick, this.entities, {this.gameState});

  /// The simulation tick this snapshot was taken at.
  final int tick;

  /// Entity id → pose capture.
  final Map<int, EntitySnapshot> entities;

  /// Full deterministic game state as a `saveSimulation` JSON string, when the
  /// authority also snapshotted game components. `null` means pose-only.
  final String? gameState;

  /// The pose snapshot for [entity], or `null` if it wasn't captured.
  EntitySnapshot? entity(int entity) => entities[entity];

  /// Interpolate entity pose between this snapshot and [next] by [t] (0..1).
  EntitySnapshot? interpolateTo(AuthoritySnapshot next, int entity, double t) {
    final a = entities[entity];
    final b = next.entities[entity];
    if (a == null) return b;
    if (b == null) return a;
    return a.lerpTo(b, t);
  }
}

/// Capture every entity's pose from [world] at [tick] into an
/// [AuthoritySnapshot] (value copies, not live references).
///
/// [gameState] may carry a full deterministic snapshot (from `save.dart`'s
/// [saveSimulation]) so game-capable authorities reconcile more than poses.
AuthoritySnapshot captureSnapshot(World world, int tick, {String? gameState}) {
  final entities = <int, EntitySnapshot>{};
  for (final e in world.entities) {
    final transform = world.componentOf<Transform>(e);
    final body = world.componentOf<RigidBody>(e);
    if (transform == null && body == null) continue;
    entities[e] = EntitySnapshot(
      entity: e,
      position: transform?.position,
      rotation: transform?.rotation,
      scale: transform?.scale,
      velocity: body?.velocity,
      angularVelocity: body?.angularVelocity,
    );
  }
  return AuthoritySnapshot(tick, entities, gameState: gameState);
}

/// Restore [snap]'s captured poses back into [world].
///
/// Only fields that both the snapshot and the live component carry are
/// written back, so this never clobbers state the snapshot didn't capture.
void restoreSnapshot(World world, AuthoritySnapshot snap) {
  for (final es in snap.entities.values) {
    final transform = world.componentOf<Transform>(es.entity);
    if (transform != null) {
      if (es.position != null) transform.position = es.position!;
      if (es.rotation != null) transform.rotation = es.rotation!;
      if (es.scale != null) transform.scale = es.scale!;
    }
    final body = world.componentOf<RigidBody>(es.entity);
    if (body != null) {
      if (es.position != null) body.position = es.position!;
      if (es.rotation != null) body.rotation = es.rotation!;
      if (es.velocity != null) body.velocity = es.velocity!;
      if (es.angularVelocity != null) {
        body.angularVelocity = es.angularVelocity!;
      }
    }
  }
}

/// Holds the two most recent authoritative snapshots and interpolates remote
/// entity poses between them for smooth rendering across the latency gap.
class SnapshotInterpolator {
  AuthoritySnapshot? _previous;
  AuthoritySnapshot? _current;

  /// Push a new authoritative [snap]. The prior `_current` becomes `_previous`.
  void push(AuthoritySnapshot snap) {
    _previous = _current;
    _current = snap;
  }

  /// The most recent authoritative snapshot, or `null` if none yet.
  AuthoritySnapshot? get current => _current;

  /// The snapshot before [current], or `null` if fewer than two exist.
  AuthoritySnapshot? get previous => _previous;

  /// Interpolated pose for [entity] at fraction [t] between the previous and
  /// current snapshots (0 = previous tick, 1 = current tick). Returns `null`
  /// when there isn't enough history to interpolate.
  EntitySnapshot? interpolate(int entity, double t) {
    final a = _previous;
    final b = _current;
    if (b == null) return null;
    if (a == null) return b.entity(entity);
    return a.interpolateTo(b, entity, t.clamp(0.0, 1.0));
  }

  /// Interpolated position for [entity] at fraction [t], or `null`.
  Vector3? position(int entity, double t) {
    final s = interpolate(entity, t);
    return s?.position;
  }
}

/// A locally predicted command awaiting authoritative confirmation.
class PredictedInput {
  PredictedInput(this.generatedTick, this.command);

  /// The tick the local player generated this input at (when it was predicted).
  final int generatedTick;

  /// The command to apply to the deterministic simulation via `onCommand`.
  final ScheduledCommand command;
}

/// Adds client-side prediction and rollback around a deterministic
/// [LockstepSimulation].
///
/// The deterministic simulation still owns the authoritative path: game logic
/// implements [LockstepSimulation.onCommand] to apply commands. This client
/// layers instant local response on top, and reconciles with authority via
/// [rollbackTo].
class PredictionClient {
  PredictionClient({required this.simulation, required this.localPlayerId});

  /// The deterministic simulation this client predicts over.
  final LockstepSimulation simulation;

  /// This client's own player id (used to tag predicted inputs).
  final int localPlayerId;

  /// Local inputs applied predictively but not yet confirmed authoritative.
  final List<PredictedInput> _pending = <PredictedInput>[];

  /// All locally predicted inputs since the last rollback.
  List<PredictedInput> get pending => List<PredictedInput>.unmodifiable(_pending);

  /// Apply a local input immediately (client-side prediction) and record it so
  /// [rollbackTo] can re-apply it on top of authoritative state.
  ///
  /// The command is dispatched to [LockstepSimulation.onCommand] at the
  /// *current* tick — before the latency buffer would normally deliver it —
  /// giving the local player instant feedback. The authoritative delivery is
  /// scheduled separately by the caller (e.g. via
  /// [LockstepNetworkSynchronizer.broadcastLocalAction]).
  void predictLocalAction({required String type, required Map<String, dynamic> data}) {
    final generatedTick = simulation.currentTick;
    final command = ScheduledCommand(
      tick: generatedTick,
      playerId: localPlayerId,
      data: <String, dynamic>{
        'playerId': localPlayerId,
        'type': type,
        ...data,
      },
    );
    // Run the predicted effect immediately.
    simulation.onCommand(command);
    _pending.add(PredictedInput(generatedTick, command));
  }

  /// Drop all pending predicted inputs (e.g. after they reach authority).
  void clearPending() => _pending.clear();

  /// Reconcile the predicted view with authority.
  ///
  /// Restores the authoritative state captured at [tick] (which already
  /// reflects all confirmed remote commands), then re-applies every pending
  /// local input generated at or after [tick] so the local view re-derives the
  /// correct predicted state. This is the classic "rewind to last confirmed
  /// state and replay local inputs" rollback.
  ///
  /// When [authoritative] carries full game state (`gameState` JSON), the world
  /// is rebuilt deterministically via [loadSimulation] — restoring components,
  /// tick, and the authority's pending command queue — before replaying pending
  /// local inputs. Pose-only snapshots keep the lightweight pose-restore path.
  void rollbackTo(AuthoritySnapshot authoritative, int tick) {
    if (authoritative.gameState != null) {
      loadSimulation(simulation, authoritative.gameState!);
    } else {
      restoreSnapshot(simulation.world, authoritative);
    }
    for (final input in _pending) {
      if (input.generatedTick >= tick) {
        simulation.onCommand(input.command);
      }
    }
  }
}
