import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// A minimal local WebSocket broadcast server.
///
/// Every text frame received from any connected client is relayed back to
/// *all* connected clients (including the sender), mirroring how a real
/// lockstep host fans a command packet out to every player.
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
        // Relay to every client (including the sender) — lockstep broadcast.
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

/// A [LockstepSimulation] that records every command it executes.
class RecordingSimulation extends LockstepSimulation {
  final List<Map<String, dynamic>> executed = <Map<String, dynamic>>[];

  @override
  void onCommand(ScheduledCommand command) {
    executed.add(command.data);
  }
}

void main() {
  test('two clients sync a broadcast command over a real WebSocket', () async {
    final server = BroadcastServer();
    final port = await server.start();

    // Two clients, each on its own socket + simulation.
    final simA = RecordingSimulation();
    final simB = RecordingSimulation();
    final transportA = await WebSocketTransport.connect('ws://127.0.0.1:$port');
    final transportB = await WebSocketTransport.connect('ws://127.0.0.1:$port');

    final netA = LockstepNetworkSynchronizer(
      localPlayerId: 0,
      simulation: simA,
      transport: transportA,
    );
    final netB = LockstepNetworkSynchronizer(
      localPlayerId: 1,
      simulation: simB,
      transport: transportB,
    );

    // Player A broadcasts a PLACE_BUILDING command.
    dispatchPlaceBuilding(
      network: netA,
      tileX: 2,
      tileZ: 3,
      buildingType: 1,
    );

    // Wait for the broadcast to arrive at BOTH clients over the real socket
    // (A -> server -> relay -> A and B) before stepping, so the command is in
    // each deterministic queue at the Execution Target Tick.
    final received = <String>[];
    transportA.incoming.listen(received.add);
    transportB.incoming.listen(received.add);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (received.length < 2 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(received, hasLength(2), reason: 'both clients got the broadcast');

    // Advance both simulations through the latency buffer so the command is
    // executed on the agreed Execution Target Tick.
    final target = simA.currentTick + netA.networkLatencyBufferTicks;
    for (int i = 0; i < target; i++) {
      simA.step();
      simB.step();
    }

    // Both clients must have received and executed the identical command.
    expect(netB.transport, transportB, reason: 'client B is wired to its socket');
    expect(simA.currentTick, target);
    expect(simB.currentTick, target);
    expect(simA.executed, isNotEmpty, reason: 'client A executed the command');
    expect(simB.executed.length, simA.executed.length,
        reason: 'both clients ran the same number of commands');
    expect(simB.executed.first['type'], 'PLACE_BUILDING');
    expect(simA.executed.first['x'], 2);
    expect(simA.executed.first['z'], 3);

    transportA.close();
    transportB.close();
    await server.shutdown();
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('MockSocket drops and reconnects while preserving lockstep queue', () async {
    final sim = RecordingSimulation();
    final mock = MockSocket();

    // Wire a synchronizer onto the mock transport.
    final net = LockstepNetworkSynchronizer(
      localPlayerId: 0,
      simulation: sim,
      transport: mock,
    );

    // Subscribe BEFORE the drop so we catch the broadcast signal.
    var disconnected = false;
    mock.onDisconnected.listen((_) => disconnected = true);

    // Simulate a dropped connection: onDisconnected fires, sends are dropped.
    mock.disconnect();
    await Future<void>.delayed(Duration.zero);
    expect(disconnected, isTrue, reason: 'onDisconnected fired on drop');

    // Sends while disconnected are silently discarded (like a dead socket).
    net.broadcastLocalAction(type: 'DROP', data: <String, dynamic>{'n': 1});
    await Future<void>.delayed(Duration.zero);
    expect(sim.executed, isEmpty, reason: 'dropped messages never reach the sim');

    // Reconnect: the transport is live again and commands flow.
    await mock.reconnect();
    net.broadcastLocalAction(type: 'RESUME', data: <String, dynamic>{'n': 2});
    await Future<void>.delayed(Duration.zero);
    // Step the simulation through the latency buffer so queued commands
    // execute into `executed`.
    final target = sim.currentTick + net.networkLatencyBufferTicks;
    for (int i = 0; i < target; i++) {
      sim.step();
    }
    expect(sim.executed, isNotEmpty, reason: 'commands flow again after reconnect');

    mock.close();
  });

  test('two clients stay deterministic over a shared transport', () async {
    // Same command stream, two simulations, one shared loopback transport —
    // both must execute identically and end in the same observable state.
    final simA = RecordingSimulation();
    final simB = RecordingSimulation();
    final shared = MockSocket();

    final netA = LockstepNetworkSynchronizer(
      localPlayerId: 0,
      simulation: simA,
      transport: shared,
    );
    final netB = LockstepNetworkSynchronizer(
      localPlayerId: 1,
      simulation: simB,
      transport: shared,
    );

    dispatchPlaceBuilding(
      network: netA,
      tileX: 4,
      tileZ: 7,
      buildingType: 2,
    );

    // Flush the loopback broadcast microtask so both clients receive it.
    await Future<void>.delayed(Duration.zero);

    final target = simA.currentTick + netA.networkLatencyBufferTicks;
    for (int i = 0; i < target; i++) {
      simA.step();
      simB.step();
    }

    // Identical execution tick + identical command payload on both clients.
    expect(netB.transport, shared, reason: 'client B shares the loopback transport');
    expect(simA.currentTick, simB.currentTick);
    expect(simA.executed.length, simB.executed.length);
    expect(simA.executed.first, simB.executed.first);
    expect(simA.executed.first['buildingType'], 2);
    expect(simA.executed.first['x'], 4);
    expect(simA.executed.first['z'], 7);
  });
}
