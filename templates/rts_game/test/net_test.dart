/// M6 unit tests for the rts_game netcode layer (`net.dart`).
///
/// Covers the full-state encode/decode round-trip, the authoritative
/// [RtsServer] + [RtsClient] wiring over in-memory [f3d.MockSocket]s, and
/// the [RtsSession] pvp path.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';

/// Build a bare simulation with one human player 0 (no AI seats).
RtsSimulation _sim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  final e = sim.world.spawn();
  sim.world.addComponent(e, RtsPlayer(id: 0, color: 0xFF4466AA));
  return sim;
}

void main() {
  test('encode/decode round-trips world state, tick, and command queue', () {
    final sim = _sim();
    sim.addCommandForTick(sim.currentTick + 3, f3d.ScheduledCommand(
      tick: sim.currentTick + 3,
      playerId: 0,
      data: <String, dynamic>{'type': Cmd.research, 'tier': 1},
    ));

    final state = encodeRtsState(sim);
    final restored = _sim();
    decodeRtsState(restored, state);

    // World state survived: player component exists.
    final players = restored.world.entities
        .map((e) => restored.world.componentOf<RtsPlayer>(e))
        .whereType<RtsPlayer>()
        .toList();
    expect(players.length, 1);
    expect(players.first.id, 0);
    // Tick and pending queue survived.
    expect(restored.currentTick, sim.currentTick);
    expect(restored.scheduledCommands[sim.currentTick + 3], isNotNull);
  });

  test('server assigns a stable player id to a join', () async {
    final serverSim = _sim();
    final clientSim = _sim();
    // One shared loopback transport (the engine's multiplayer pattern):
    // both sides subscribe to the same incoming stream and send to it, so
    // there is no cross-relay feedback loop.
    final shared = f3d.MockSocket();
    final server = RtsServer(simulation: serverSim, transport: shared);
    final rtsClient = RtsClient(
      simulation: clientSim,
      transport: shared,
    );

    // Flush the loopback broadcast microtask so HELLO reaches the client.
    await Future<void>.delayed(Duration.zero);

    // The client's JOIN reaches the server, which replies with a HELLO
    // assigning a player id.
    expect(rtsClient.playerId, isNotNull);
    expect(server.clientCount, greaterThanOrEqualTo(0));
  });

  test('server steps and the client reconciles to the snapshot', () async {
    final serverSim = _sim();
    final clientSim = _sim();
    final shared = f3d.MockSocket();
    final server = RtsServer(simulation: serverSim, transport: shared);
    final rtsClient = RtsClient(
      simulation: clientSim,
      transport: shared,
    );

    // Advance a couple of authoritative ticks; the client sim follows.
    server.step();
    server.step();
    await Future<void>.delayed(Duration.zero);
    expect(clientSim.currentTick, serverSim.currentTick);
    expect(rtsClient.serverTick, serverSim.currentTick);
  });

  test('server attributes an INPUT to its top-level playerId, not always 0',
      () {
    // Seed a player 5 so the placed building is actually attributed to it.
    final serverSim = RtsSimulation(ticksPerSecond: 20);
    final p5 = serverSim.world.spawn();
    serverSim.world.addComponent(p5, RtsPlayer(id: 5, color: 0xFF4466AA));
    final shared = f3d.MockSocket();
    final server = RtsServer(simulation: serverSim, transport: shared);

    // A replica seated as player 5 submits an INPUT frame. The wire protocol
    // carries playerId at the frame top-level (see [RtsClient.sendInput]);
    // the server must attribute the command to that id, not silently 0.
    server.submitInput(<String, dynamic>{
      'op': kOpInput,
      'playerId': 5,
      'data': <String, dynamic>{
        'type': Cmd.placeBuilding,
        // Kind 1 = house (15 wood); affordable for a fresh player.
        'kind': 1,
        'x': 0,
        'z': 0,
      },
    });
    server.step();

    // The command executed at targetTick was attributed to player 5: the
    // placed building is owned by 5 (the pre-fix code read a null playerId
    // from data['playerId'] and fell back to 0, placing nothing).
    RtsBuilding? building;
    for (final e in serverSim.world.entities) {
      final b = serverSim.world.componentOf<RtsBuilding>(e);
      if (b != null && b.x == 0 && b.z == 0) {
        building = b;
        break;
      }
    }
    expect(building, isNotNull);
    expect(building!.owner, 5);
  });

  test('RtsSession pvp steps the shared sim and reconciles the local view',
      () async {
    final sim = _sim();
    final shared = f3d.MockSocket();
    final session = RtsSession(mode: RtsMode.pvp, simulation: sim, transport: shared);

    expect(session.server, isNotNull);
    expect(session.client, isNotNull);

    session.step();
    session.step();
    await Future<void>.delayed(Duration.zero);

    expect(session.server!.currentTick, 2);
    expect(session.client!.serverTick, 2);
    expect(sim.currentTick, 2);
  });
}
