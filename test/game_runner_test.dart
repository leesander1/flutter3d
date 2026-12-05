import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

/// Shared assets so both the server sim and client replica reference the same
/// procedural meshes.
f3d.AssetLibrary _assets() => f3d.AssetLibrary()
  ..addMesh('cube', f3d.cuboidMesh())
  ..addMesh('building_0', f3d.cuboidMesh());

/// Counts how many entities carry a [RigidBody] — i.e. spawned falling bodies.
int _bodyCount(f3d.GameSimulation sim) => sim.world.entities
    .where((e) => sim.world.componentOf<f3d.RigidBody>(e) != null)
    .length;

/// Counts entities carrying a [BuildingComponent] — i.e. placed mines.
int _buildingCount(f3d.GameSimulation sim) => sim.world.entities
    .where((e) => sim.world.componentOf<f3d.BuildingComponent>(e) != null)
    .length;

void main() {
  group('GameRunner (io: host + replica over the wire)', () {
    test('start() hosts a server and joins a replica', () async {
      // ignore: prefer_const_constructors — GameRunner is not a const constructor.
      final runner = f3d.GameRunner(assets: _assets());
      final port = await runner.start();

      expect(port, greaterThan(0), reason: 'server bound a real port');
      expect(runner.server, isNotNull, reason: 'authoritative server hosted');
      expect(runner.client, isNotNull, reason: 'client replica connected');

      // The replica joins async; wait for the HELLO/player-id assignment.
      await runner.onReady.first.timeout(const Duration(seconds: 5));
      expect(runner.isReady, isTrue, reason: 'replica joined and got a player id');
      expect(runner.playerId, 0, reason: 'first client gets player id 0');

      await runner.dispose();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('PLACE_BUILDING converges gold + buildings on server and replica',
        () async {
      // ignore: prefer_const_constructors — GameRunner is not a const constructor.
      final runner = f3d.GameRunner(assets: _assets());
      await runner.start();
      await runner.onReady.first.timeout(const Duration(seconds: 5));

      // Place two mines through the authoritative path.
      runner.placeBuilding(x: 1, z: 1, buildingType: 0);
      runner.placeBuilding(x: 2, z: 2, buildingType: 0);

      // Let the server schedule + execute and broadcast snapshots.
      await Future<void>.delayed(const Duration(milliseconds: 400));

      // Tick the replica so it processes the reconciled snapshot draw list.
      final server = runner.serverSimulation!;
      final replica = runner.clientSimulation;
      expect(_buildingCount(server), 2,
          reason: 'server placed both mines');
      expect(_buildingCount(replica), 2,
          reason: 'replica reconciled the authoritative buildings');

      // Gold converged exactly: starting 200, two placements each cost 10.
      final serverGold = server.economy.playerInventory.totalGold;
      final replicaGold = replica.economy.playerInventory.totalGold;
      expect(replicaGold, serverGold,
          reason: 'replica gold reconciles to server authority');
      expect(serverGold < 200, isTrue,
          reason: 'server deducted placement costs');
      expect(serverGold >= 180, isTrue,
          reason: 'at most the two deductions reduced the starting 200');

      await runner.dispose();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('SPAWN_BODY converges spawns + cost-bearing gold on server and replica',
        () async {
      // ignore: prefer_const_constructors — GameRunner is not a const constructor.
      final runner = f3d.GameRunner(assets: _assets());
      await runner.start();
      await runner.onReady.first.timeout(const Duration(seconds: 5));

      // Drop two falling bodies; each costs gold (resource decision).
      runner.dropBody(meshAsset: 'cube', cost: 15);
      runner.dropBody(meshAsset: 'cube', cost: 15);

      await Future<void>.delayed(const Duration(milliseconds: 400));

      final server = runner.serverSimulation!;
      final replica = runner.clientSimulation;
      expect(_bodyCount(server), 2, reason: 'server spawned both bodies');
      expect(_bodyCount(replica), 2,
          reason: 'replica reconciled the authoritative spawns');

      final serverGold = server.economy.playerInventory.totalGold;
      final replicaGold = replica.economy.playerInventory.totalGold;
      expect(replicaGold, serverGold,
          reason: 'replica gold reconciles to server authority');
      expect(serverGold < 200, isTrue,
          reason: 'server deducted drop costs');
      expect(serverGold >= 170, isTrue,
          reason: 'at most the two drop costs (30) reduced the starting 200');

      await runner.dispose();
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
