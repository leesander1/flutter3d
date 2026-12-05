/// M10/M11: real-transport lobby PvP integration test.
///
/// Proves the M8/M9 lobby protocol works over a real `dart:io` WebSocket, not
/// just the in-process MockSockets used by `test/lobby_test.dart`. It uses the
/// reusable [RtsLobbyHost] from `lib/src/lobby_host.dart` (M11): a hosted
/// [RtsLobby] bound to a loopback HttpServer, each upgraded connection seated
/// via [RtsLobbyHost] into the authoritative lobby, and a fixed-rate timer
/// driving [RtsLobby.step] so the host stays authoritative over the remote
/// replica.
///
/// A separate [RtsLobbyClient] connects over the engine's real
/// [f3d.WebSocketTransport] and exercises the full wire protocol:
///   JOIN_LOBBY -> LOBBY_JOINED (stable player id + session id),
///   INPUT      -> authoritative SNAPSHOT reconciled into the replica sim,
///   START      -> LOBBY_STARTED (the host starts the match).
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/lobby.dart';
import 'package:rts_game/src/lobby_host.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';

/// Build a bare authoritative sim with one human player 0 (no AI seats).
RtsSimulation _sim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  final e = sim.world.spawn();
  sim.world.addComponent(e, RtsPlayer(id: 0, color: 0xFF4466AA));
  return sim;
}

void main() {
  test(
      'a remote RtsLobbyClient joins a hosted lobby over a real WebSocket '
      'and reconciles to authority', () async {
    final host = RtsLobbyHost(simulation: _sim());
    final port = await host.start();
    addTearDown(host.shutdown);

    // The replica connects over the engine's real io transport.
    final transport =
        await f3d.WebSocketTransport.connect('ws://127.0.0.1:$port');
    final client = RtsLobbyClient(
        simulation: RtsSimulation(ticksPerSecond: 20), transport: transport);
    addTearDown(transport.close);

    // JOIN_LOBBY -> LOBBY_JOINED assigns a stable player id + session id.
    final joinDeadline = DateTime.now().add(const Duration(seconds: 5));
    while (client.playerId == null && DateTime.now().isBefore(joinDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(client.playerId, isNotNull,
        reason: 'host seated the remote replica with a player id');
    expect(client.sessionId, isNotNull,
        reason: 'LOBBY_JOINED echoed a stable session id');

    // The host starts the match; the replica observes LOBBY_STARTED.
    host.lobby.start();
    final startDeadline = DateTime.now().add(const Duration(seconds: 5));
    while (!client.started && DateTime.now().isBefore(startDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(client.started, isTrue,
        reason: 'host START reached the remote replica as LOBBY_STARTED');

    // The replica submits an INPUT; the host executes it and broadcasts an
    // authoritative SNAPSHOT back over the real socket.
    client.sendInput(<String, dynamic>{
      'type': Cmd.placeBuilding,
      'kind': BuildingKind.house,
      'x': 3,
      'z': 3,
      'playerId': client.playerId,
    });

    final tickDeadline = DateTime.now().add(const Duration(seconds: 5));
    var reconciled = false;
    while (!reconciled && DateTime.now().isBefore(tickDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final buildings = client.simulation.world.entities
          .map((e) => client.simulation.world.componentOf<RtsBuilding>(e))
          .whereType<RtsBuilding>()
          .where((b) =>
              b.kind == BuildingKind.house && b.x == 3 && b.z == 3)
          .toList();
      reconciled = buildings.isNotEmpty;
    }

    expect(reconciled, isTrue,
        reason: 'replica reconciled the authoritative placed building');
    expect(client.serverTick, greaterThan(0),
        reason: 'replica observed an authoritative SNAPSHOT tick');
  }, timeout: const Timeout(Duration(seconds: 10)));
}
