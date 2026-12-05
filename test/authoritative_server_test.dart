
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

/// A [LockstepSimulation] that tracks a single entity's position and applies
/// PLACE_BUILDING commands by moving +1 on X (mirrors the harness in
/// prediction_integration_test.dart).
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

void main() {
  group('Authoritative server', () {
    test('JOIN assigns a player id and HELLO carries the current tick', () async {
      final server = AuthoritativeServer(simulation: TrackedSimulation());
      final port = await server.start();

      final client = ServerClient(simulation: TrackedSimulation());
      var helloReceived = false;
      client.onReady.listen((_) {
        helloReceived = true;
      });
      await client.connect('ws://127.0.0.1:$port');

      // HELLO arrives async; wait briefly for it.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(client.isReady, isTrue, reason: 'client joined and got a player id');
      expect(client.playerId, 0, reason: 'first client gets player id 0');
      expect(client.serverTick >= 0, isTrue,
          reason: 'HELLO carries a valid server tick');
      expect(helloReceived, isTrue);

      client.close();
      await server.shutdown();
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('encodeSnapshot/decodeSnapshot round-trips all pose fields', () {
      final snap = AuthoritySnapshot(7, <int, EntitySnapshot>{
        1: EntitySnapshot(
          entity: 1,
          position: Vector3(1, 2, 3),
          rotation: Quaternion(0, 0, 0, 1),
          scale: Vector3(2, 2, 2),
          velocity: Vector3(0, 0, -9.8),
          angularVelocity: Vector3(0, 1, 0),
        ),
        2: EntitySnapshot(entity: 2, position: Vector3(4, 5, 6)),
      });

      final wire = encodeSnapshot(snap);
      expect(wire['op'], 'SNAPSHOT');
      expect(wire['tick'], 7);

      final decoded = decodeSnapshot(wire);
      expect(decoded.tick, 7);

      final e1 = decoded.entity(1)!;
      expect(e1.position, Vector3(1, 2, 3));
      expect(e1.rotation!.x, 0);
      expect(e1.rotation!.w, 1);
      expect(e1.scale, Vector3(2, 2, 2));
      expect(e1.velocity, Vector3(0, 0, -9.8));
      expect(e1.angularVelocity, Vector3(0, 1, 0));

      final e2 = decoded.entity(2)!;
      expect(e2.position, Vector3(4, 5, 6));
      expect(e2.rotation, isNull);
      expect(e2.scale, isNull);
    });

    test('server executes INPUT authoritatively and broadcasts snapshots', () async {
      final serverSim = TrackedSimulation();
      final server = AuthoritativeServer(simulation: serverSim);
      final port = await server.start();

      final clientSim = TrackedSimulation();
      final client = ServerClient(simulation: clientSim);
      await client.connect('ws://127.0.0.1:$port');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Client submits a local input; the server should execute it and the
      // client's own prediction gives instant local feedback.
      client.sendInput(type: 'PLACE_BUILDING', data: {'x': 1, 'z': 1});
      client.sendInput(type: 'PLACE_BUILDING', data: {'x': 2, 'z': 2});

      // Wait several server ticks so INPUTs get scheduled and executed, and
      // SNAPSHOTs arrive + reconcile the client.
      await Future<void>.delayed(const Duration(milliseconds: 400));

      // The server is authority: its tracked entity must reflect both commands.
      expect(serverSim.position, Vector3(2, 0, 0),
          reason: 'server executed both INPUT commands');

      // The client reconciles to the server snapshot; with no pending inputs
      // beyond the confirmed ones, its position matches authority.
      expect(clientSim.position, Vector3(2, 0, 0),
          reason: 'client reconciled to server authority');

      client.close();
      await server.shutdown();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('two clients converge to server authority after prediction', () async {
      final server = AuthoritativeServer(simulation: TrackedSimulation());
      final port = await server.start();

      final simA = TrackedSimulation();
      final simB = TrackedSimulation();
      final clientA = ServerClient(simulation: simA);
      final clientB = ServerClient(simulation: simB);
      await clientA.connect('ws://127.0.0.1:$port');
      await clientB.connect('ws://127.0.0.1:$port');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(clientA.playerId, 0);
      expect(clientB.playerId, 1);

      // Both predict the same single input.
      clientA.sendInput(type: 'PLACE_BUILDING', data: {'s': 1});
      clientB.sendInput(type: 'PLACE_BUILDING', data: {'s': 1});

      await Future<void>.delayed(const Duration(milliseconds: 400));

      // Both clients converge to the server's authoritative state. Each client
      // sent its own INPUT command, so the server executed two total (one per
      // client) and both replicas reconcile to that shared authority.
      expect(simA.position, simB.position,
          reason: 'both clients reconcile to the same server authority');
      expect(simA.position, Vector3(2, 0, 0),
          reason: 'two inputs (one per client) executed on server');

      clientA.close();
      clientB.close();
      await server.shutdown();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('game-layer clients converge on gold + buildings after authority', () async {
      // The server owns a GameSimulation (build-&-economy layer). Clients are
      // replicas that submit PLACE_BUILDING inputs and reconcile to each full
      // authoritative SNAPSHOT (world components + tick + command queue, plus
      // the global gold inventory), so economy state converges exactly.
      final assets = AssetLibrary()
        ..addMesh('cube', cuboidMesh())
        ..addMesh('building_0', cuboidMesh());
      final serverSim = GameSimulation(assets: assets);
      final server = AuthoritativeServer(simulation: serverSim);
      final port = await server.start();

      final simA = GameSimulation(assets: assets);
      final simB = GameSimulation(assets: assets);
      final clientA = ServerClient(simulation: simA);
      final clientB = ServerClient(simulation: simB);
      await clientA.connect('ws://127.0.0.1:$port');
      await clientB.connect('ws://127.0.0.1:$port');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(clientA.playerId, 0);
      expect(clientB.playerId, 1);

      // Each client places a mine (type 0) on its own tile via a lockstep input.
      clientA.sendInput(type: 'PLACE_BUILDING', data: {'x': 1, 'z': 1, 'buildingType': 0});
      clientB.sendInput(type: 'PLACE_BUILDING', data: {'x': 2, 'z': 2, 'buildingType': 0});

      // Let the server schedule + execute the inputs and broadcast snapshots
      // that both clients reconcile against.
      await Future<void>.delayed(const Duration(milliseconds: 500));

      // The server is authority: both placements executed and gold deducted.
      // Buildings also mint gold per tick window (the economy is now a
      // registered ECS system), so the exact balance depends on how many
      // windows fired during the wait — we assert the deterministic bounds
      // (deduction happened: < 200 and >= 180) rather than a flaky absolute.
      expect(serverSim.world.entities.toList(), hasLength(2),
          reason: 'server placed both buildings');
      // cost = (1+1)*0 + 10 = 10 and (2+2)*0 + 10 = 10 => gold 200 - 20 = 180.
      final serverGold = serverSim.economy.playerInventory.totalGold;
      expect(serverGold < 200, isTrue,
          reason: 'server deducted both placement costs');
      expect(serverGold >= 180, isTrue,
          reason: 'at most the two deductions reduced the starting 200');

      // Both replicas converge to the exact same economy + world state.
      expect(simA.economy.playerInventory.totalGold, serverGold,
          reason: 'client A gold reconciles to server authority');
      expect(simB.economy.playerInventory.totalGold, serverGold,
          reason: 'client B gold reconciles to server authority');
      expect(simA.world.entities.toList().length, 2,
          reason: 'client A rebuilt the authoritative buildings');
      expect(simB.world.entities.toList().length, 2,
          reason: 'client B rebuilt the authoritative buildings');

      clientA.close();
      clientB.close();
      await server.shutdown();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('a client re-JOINing with its sessionId reclaims its playerId', () async {
      final server = AuthoritativeServer(simulation: TrackedSimulation());
      final port = await server.start();

      final client = ServerClient(simulation: TrackedSimulation());
      await client.connect('ws://127.0.0.1:$port');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.playerId, 0);
      final sessionId = client.sessionId!;

      // Drop the socket and re-JOIN with the same sessionId (reconnect).
      client.close();
      await client.connect('ws://127.0.0.1:$port');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(client.isReady, isTrue);
      expect(client.sessionId, sessionId,
          reason: 'the server keeps the opaque session id');
      expect(client.playerId, 0,
          reason: 're-JOIN with the same sessionId reclaims playerId 0');

      client.close();
      await server.shutdown();
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('saveState/loadState round-trips the authoritative sim (host migration)', () async {
      // Host A: run a session, place a building, then persist it.
      final simA = GameSimulation(assets: _assets());
      final serverA = AuthoritativeServer(simulation: simA);
      final portA = await serverA.start();

      final client = ServerClient(simulation: GameSimulation(assets: _assets()));
      await client.connect('ws://127.0.0.1:$portA');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      client.sendInput(
          type: 'PLACE_BUILDING',
          data: {'x': 1, 'z': 1, 'buildingType': 0});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // Production runs, so gold is not an absolute 190; capture the exact
      // authoritative balance to verify migration preserves it exactly.
      final goldAtSave = simA.economy.playerInventory.totalGold;
      expect(goldAtSave < 200, isTrue,
          reason: 'host A deducted the placement cost');

      // Persist host A's authoritative session.
      final saved = serverA.saveState();
      await serverA.shutdown();

      // Host B (a fresh process) loads the state and serves the migrated session.
      final simB = GameSimulation(assets: _assets());
      final serverB = AuthoritativeServer(simulation: simB);
      serverB.loadState(saved);
      final portB = await serverB.start();

      // The migrated host resumed the identical authoritative state.
      expect(simB.economy.playerInventory.totalGold, goldAtSave,
          reason: 'host B resumed the persisted gold exactly');
      expect(simB.world.entities.toList().length, 1,
          reason: 'host B restored the placed building');

      // A reconnecting client re-JOINs with its stable sessionId and reconciles.
      client.close();
      await client.connect('ws://127.0.0.1:$portB');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(client.isReady, isTrue, reason: 'client re-joined the migrated host');
      expect(client.playerId, 0, reason: 'session id reclaimed the same player id');
      final clientSim = client.simulation as GameSimulation;
      expect(clientSim.economy.playerInventory.totalGold, goldAtSave,
          reason: 'client reconciled to the migrated authority');

      client.close();
      await serverB.shutdown();
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}

/// Shared assets for game-layer tests.
AssetLibrary _assets() => AssetLibrary()
  ..addMesh('cube', cuboidMesh())
  ..addMesh('building_0', cuboidMesh());
