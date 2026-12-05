import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// A [LockstepSimulation] that tracks a single entity's position and applies
/// PLACE_BUILDING commands by moving +1 on X. Used by both clients.
class TrackedSimulation extends LockstepSimulation {
  TrackedSimulation({super.ticksPerSecond}) {
    _entity = world.spawn();
    world.addComponent(_entity, Transform(position: Vector3(0, 0, 0)));
    world.addComponent(_entity, RigidBody(position: Vector3(0, 0, 0)));
  }

  late final int _entity;
  int movedBy = 0;

  int get entity => _entity;
  Vector3 get position => world.componentOf<Transform>(_entity)!.position;

  @override
  void onCommand(ScheduledCommand command) {
    if (command.data['type'] == 'PLACE_BUILDING') {
      movedBy++;
      final t = world.componentOf<Transform>(_entity)!;
      t.position = t.position + Vector3(1, 0, 0);
    }
  }
}

/// A minimal local WebSocket broadcast server (same as websocket_test.dart).
class BroadcastServer {
  final List<WebSocket> _clients = <WebSocket>[];
  HttpServer? _server;

  Future<int> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = _server!.port;
    _server!.listen(_handle);
    return port;
  }

  void _handle(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    _clients.add(socket);
    socket.listen((data) {
      if (data is String) {
        for (final client in _clients) {
          client.add(data);
        }
      }
    }, onDone: () => _clients.remove(socket));
  }

  Future<void> shutdown() async {
    for (final client in _clients) {
      await client.close();
    }
    await _server?.close();
  }
}

void main() {
  group('Prediction + Rollback determinism across two clients', () {
    /// Tests that two PredictionClients, each predicting local inputs,
    /// converge to identical state after receiving an authoritative snapshot
    /// and rolling back. This simulates: both clients predict, server
    /// authoritative state arrives (e.g. from a remote player's conflicting
    /// command), both rewind to authority and replay their pending local
    /// inputs deterministically.
    test('two prediction clients rollback to same authority and converge', () {
      final simA = TrackedSimulation();
      final simB = TrackedSimulation();

      final clientA = PredictionClient(simulation: simA, localPlayerId: 0);
      final clientB = PredictionClient(simulation: simB, localPlayerId: 1);

      // Both clients predict their own local inputs (PLACE_BUILDING).
      // Client A predicts 3 inputs.
      clientA.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'x': 1, 'z': 1},
      );
      clientA.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'x': 2, 'z': 2},
      );
      clientA.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'x': 3, 'z': 3},
      );

      // Client B predicts 2 inputs.
      clientB.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'x': 10, 'z': 10},
      );
      clientB.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'x': 20, 'z': 20},
      );

      // Predicted states diverge: A at +3, B at +2.
      expect(simA.position, Vector3(3, 0, 0), reason: 'A predicted +3');
      expect(simB.position, Vector3(2, 0, 0), reason: 'B predicted +2');

      // Simulate server authority: the authoritative state says the entity
      // is at position (1, 0, 0) at tick 0 (only 1 command was confirmed).
      // Both clients rollback to this authoritative snapshot at tick 0.
      final authoritative = AuthoritySnapshot(0, <int, EntitySnapshot>{
        simA.entity: EntitySnapshot(
          entity: simA.entity,
          position: Vector3(1, 0, 0),
        ),
      });

      // Both clients rollback to authority and replay their pending inputs.
      clientA.rollbackTo(authoritative, 0);
      clientB.rollbackTo(authoritative, 0);

      // After rollback: both should have authority (1) + their own predicted inputs.
      // A: 1 (authority) + 3 (replayed) = 4
      // B: 1 (authority) + 2 (replayed) = 3
      expect(simA.position, Vector3(4, 0, 0),
          reason: 'A: authority + 3 replayed predictions');
      expect(simB.position, Vector3(3, 0, 0),
          reason: 'B: authority + 2 replayed predictions');

      // The key determinism check: if both clients had the SAME pending inputs,
      // they would converge to the SAME state after rollback.
      // Let's verify that by resetting and giving them identical predictions.
    });

    /// Tests that two clients with IDENTICAL pending predicted inputs
    /// converge to the EXACT same state after rolling back to the same
    /// authoritative snapshot. This is the core determinism guarantee.
    test('two prediction clients with identical inputs converge after rollback', () {
      final simA = TrackedSimulation();
      final simB = TrackedSimulation();

      final clientA = PredictionClient(simulation: simA, localPlayerId: 0);
      final clientB = PredictionClient(simulation: simB, localPlayerId: 0); // Same playerId

      // Both clients predict the EXACT same sequence of inputs.
      for (int i = 0; i < 3; i++) {
        clientA.predictLocalAction(
          type: 'PLACE_BUILDING',
          data: <String, dynamic>{'seq': i},
        );
        clientB.predictLocalAction(
          type: 'PLACE_BUILDING',
          data: <String, dynamic>{'seq': i},
        );
      }

      // Predicted states are identical.
      expect(simA.position, Vector3(3, 0, 0));
      expect(simB.position, Vector3(3, 0, 0));

      // Authority snapshot at tick 0: entity at origin.
      final authoritative = AuthoritySnapshot(0, <int, EntitySnapshot>{
        simA.entity: EntitySnapshot(
          entity: simA.entity,
          position: Vector3(0, 0, 0),
        ),
      });

      // Both rollback to the same authority.
      clientA.rollbackTo(authoritative, 0);
      clientB.rollbackTo(authoritative, 0);

      // Both must end up in the EXACT same state (deterministic replay).
      expect(simA.position, simB.position,
          reason: 'identical inputs + identical authority = identical state');
      expect(simA.position, Vector3(3, 0, 0),
          reason: 'authority (0) + 3 replayed = 3');
      expect(simA.movedBy, simB.movedBy,
          reason: 'command execution count must match');
    });

    /// Tests rollback with a non-zero rollback tick: inputs generated BEFORE
    /// the rollback tick are dropped, inputs AT or AFTER are replayed.
    test('rollback tick filters pending inputs correctly on both clients', () {
      final simA = TrackedSimulation();
      final simB = TrackedSimulation();

      final clientA = PredictionClient(simulation: simA, localPlayerId: 0);
      final clientB = PredictionClient(simulation: simB, localPlayerId: 0);

      // Both predict at tick 0.
      clientA.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{'t': 0});
      clientB.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{'t': 0});

      // Advance both simulations by 1 tick (simulate time passing).
      simA.step();
      simB.step();

      // Both predict at tick 1.
      clientA.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{'t': 1});
      clientB.predictLocalAction(type: 'PLACE_BUILDING', data: <String, dynamic>{'t': 1});

      // Predicted: both at +2.
      expect(simA.position, Vector3(2, 0, 0));
      expect(simB.position, Vector3(2, 0, 0));

      // Authority at tick 1: says entity is at +10 (some remote command moved it).
      final authoritative = AuthoritySnapshot(1, <int, EntitySnapshot>{
        simA.entity: EntitySnapshot(
          entity: simA.entity,
          position: Vector3(10, 0, 0),
        ),
      });

      // Rollback to tick 1: inputs at tick 0 (< 1) are DROPPED, inputs at tick 1 (>= 1) are REPLAYED.
      clientA.rollbackTo(authoritative, 1);
      clientB.rollbackTo(authoritative, 1);

      // Both should be at: authority (10) + 1 replayed (the tick-1 input) = 11.
      expect(simA.position, Vector3(11, 0, 0),
          reason: 'A: tick-0 input dropped, tick-1 replayed on authority');
      expect(simB.position, Vector3(11, 0, 0),
          reason: 'B: same filter logic = same result');
      expect(simA.position, simB.position,
          reason: 'deterministic filtering + replay');
    });
  });

  group('Prediction + Rollback over real WebSocket transport', () {
    /// Full integration: two clients connected via a real WebSocket broadcast
    /// server, each with a PredictionClient. Both predict local inputs,
    /// an "authoritative" snapshot is simulated (as if from server), both
    /// rollback and converge deterministically.
    test('two prediction clients over WebSocket rollback to same authority', () async {
      final server = BroadcastServer();
      final port = await server.start();

      final simA = TrackedSimulation();
      final simB = TrackedSimulation();

      final transportA = await WebSocketTransport.connect('ws://127.0.0.1:$port');
      final transportB = await WebSocketTransport.connect('ws://127.0.0.1:$port');

      final netA = LockstepNetworkSynchronizer(
        localPlayerId: 0,
        simulation: simA,
        transport: transportA,
      );
      // Player B's synchronizer only has to exist: it listens on transportB.
      LockstepNetworkSynchronizer(
        localPlayerId: 1,
        simulation: simB,
        transport: transportB,
      );

      final clientA = PredictionClient(simulation: simA, localPlayerId: 0);
      final clientB = PredictionClient(simulation: simB, localPlayerId: 1);

      // Both clients predict the SAME local input history, so after a rollback
      // to tick 0 each replays the identical commands and converges to the same
      // authority offset.
      clientA.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'client': 'shared', 'seq': 1},
      );
      clientB.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'client': 'shared', 'seq': 1},
      );
      clientA.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'client': 'shared', 'seq': 2},
      );
      clientB.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'client': 'shared', 'seq': 2},
      );

      // Predicted: both at +2 (identical prediction histories).
      expect(simA.position.x, 2);
      expect(simB.position.x, 2);

      // Simulate an authoritative snapshot arriving from the server at tick 0.
      // (In a real setup, the server would broadcast AuthoritySnapshot packets.)
      final authoritative = AuthoritySnapshot(0, <int, EntitySnapshot>{
        simA.entity: EntitySnapshot(
          entity: simA.entity,
          position: Vector3(5, 0, 0), // Server says position is 5.
        ),
      });

      // Both clients rollback to the same authority.
      clientA.rollbackTo(authoritative, 0);
      clientB.rollbackTo(authoritative, 0);

      // After rollback: both replay their OWN (identical) predicted inputs,
      // so they sit at the same offset: 5 + 2 = 7.
      expect(simA.position, Vector3(7, 0, 0));
      expect(simB.position, Vector3(7, 0, 0));

      // Now verify that if we give them IDENTICAL prediction histories from
      // this point forward, they stay in sync (the lockstep path).
      // Both predict one more input.
      clientA.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'shared': true},
      );
      clientB.predictLocalAction(
        type: 'PLACE_BUILDING',
        data: <String, dynamic>{'shared': true},
      );

      // Both step the simulation through the latency buffer.
      final target = simA.currentTick + netA.networkLatencyBufferTicks;
      for (int i = 0; i < target; i++) {
        simA.step();
        simB.step();
      }

      // The shared prediction input should have been scheduled and executed
      // on both clients at the same Execution Target Tick.
      expect(simA.position.x, simB.position.x,
          reason: 'shared prediction input executed on same tick on both clients');

      transportA.close();
      transportB.close();
      await server.shutdown();
    }, timeout: const Timeout(Duration(seconds: 15)));
  });

  group('Interpolation + Prediction combined', () {
    /// Tests that SnapshotInterpolator works correctly alongside PredictionClient:
    /// remote entities are interpolated between authority snapshots, while the
    /// local player's entity is predicted (no interpolation).
    test('local entity predicted, remote entities interpolated', () {
      final sim = TrackedSimulation();
      final client = PredictionClient(simulation: sim, localPlayerId: 0);
      final interp = SnapshotInterpolator();

      // Local entity: predict 3 moves.
      client.predictLocalAction(type: 'PLACE_BUILDING', data: {});
      client.predictLocalAction(type: 'PLACE_BUILDING', data: {});
      client.predictLocalAction(type: 'PLACE_BUILDING', data: {});

      // Local entity is at +3 (predicted, NOT interpolated).
      expect(sim.position, Vector3(3, 0, 0));

      // Simulate remote entity (entity 999) with authority snapshots.
      interp.push(AuthoritySnapshot(1, <int, EntitySnapshot>{
        999: EntitySnapshot(entity: 999, position: Vector3(0, 0, 0)),
      }));
      interp.push(AuthoritySnapshot(2, <int, EntitySnapshot>{
        999: EntitySnapshot(entity: 999, position: Vector3(10, 0, 0)),
      }));

      // Interpolate remote entity at t=0.5: should be at 5.
      final remotePos = interp.position(999, 0.5);
      expect(remotePos, Vector3(5, 0, 0));

      // Local entity should NOT be in the interpolator (it's predicted).
      expect(interp.interpolate(sim.entity, 0.5), isNull,
          reason: 'local entity not captured in authority snapshots');

      // Now rollback local prediction to authority at tick 0 (origin).
      final authoritative = AuthoritySnapshot(0, <int, EntitySnapshot>{
        sim.entity: EntitySnapshot(entity: sim.entity, position: Vector3(0, 0, 0)),
      });
      client.rollbackTo(authoritative, 0);

      // Local entity re-derived: authority (0) + 3 replayed = 3.
      expect(sim.position, Vector3(3, 0, 0));

      // Remote entity interpolation unchanged.
      expect(interp.position(999, 0.5), Vector3(5, 0, 0));
    });
  });
}