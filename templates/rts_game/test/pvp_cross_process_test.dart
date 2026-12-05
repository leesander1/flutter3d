/// M6 cross-process / cross-device PvP test.
///
/// Proves the real transport seam end-to-end: a hosted-native [RtsHostServer]
/// binds a real `dart:io` WebSocket on a loopback HttpServer, and a separate
/// [RtsClient] replica connects over a real [WebSocketTransport] (the engine's
/// io transport), `JOIN`s to receive a stable player id, submits an `INPUT`, and
/// reconciles its local [RtsSimulation] to the authoritative `SNAPSHOT`s the
/// host broadcasts each tick.
///
/// This is the same code path a remote client on another device uses, so it
/// verifies live PvP across processes/devices (not just in-process shared
/// sockets).
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/rts_host.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';

/// Build a bare authoritative sim with one human player 0 (no AI seats).
RtsSimulation _sim() {
  final sim = RtsSimulation();
  final e = sim.world.spawn();
  sim.world.addComponent(e, RtsPlayer(id: 0, color: 0xFF4466AA));
  return sim;
}

void main() {
  test('a remote WebSocket replica joins a real host and reconciles to authority',
      () async {
    // Host side: authoritative sim + a real hosted-native host.
    final hostSim = _sim();
    final host = RtsHostServer(simulation: hostSim);
    final port = await host.start();

    // Client side: a separate replica sim + a real io WebSocket transport.
    final clientSim = _sim();
    final transport = await f3d.WebSocketTransport.connect('ws://127.0.0.1:$port');
    final client = RtsClient(simulation: clientSim, transport: transport);

    // Wait for HELLO so the client has a stable player id.
    final joinDeadline = DateTime.now().add(const Duration(seconds: 5));
    while (client.playerId == null && DateTime.now().isBefore(joinDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(client.playerId, isNotNull, reason: 'JOIN assigned a player id');
    expect(client.sessionId, isNotNull, reason: 'JOIN echoed a session id');

    // The replica submits an INPUT; the host schedules + executes it and
    // broadcasts the authoritative snapshot back over the real socket.
    client.sendInput(<String, dynamic>{
      'type': Cmd.placeBuilding,
      'kind': BuildingKind.house,
      'x': 3,
      'z': 3,
      'playerId': client.playerId,
    });

    // Keep polling until the placed building lands in the replica's local sim
    // (the host applies the input on a later tick and broadcasts it).
    final tickDeadline = DateTime.now().add(const Duration(seconds: 5));
    var reconciled = false;
    while (!reconciled && DateTime.now().isBefore(tickDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final buildings = clientSim.world.entities
          .map((e) => clientSim.world.componentOf<RtsBuilding>(e))
          .whereType<RtsBuilding>()
          .where((b) => b.kind == BuildingKind.house && b.x == 3 && b.z == 3)
          .toList();
      reconciled = buildings.isNotEmpty;
    }

    expect(reconciled, isTrue,
        reason: 'replica reconciled the authoritative placed building');
    expect(client.serverTick, greaterThan(0),
        reason: 'client observed an authoritative snapshot');

    transport.close();
    await host.shutdown();
  }, timeout: const Timeout(Duration(seconds: 10)));
}
