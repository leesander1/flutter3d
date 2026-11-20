/// Authoritative-server runner facade stub (web / non-io targets).
///
/// The authoritative server is a `dart:io` `HttpServer` + `WebSocket`, so it
/// can't run on web. This stub runs a single local [GameSimulation] with
/// client-side prediction + rollback (`prediction.dart`) as the deterministic
/// fallback — no server, no wire, but a consistent facade for non-native code.
library;

import 'package:vector_math/vector_math.dart';

import 'authoritative_server.dart';
import 'game.dart';
import 'render_system.dart';
import 'assets.dart';
import 'physics.dart';
import 'lighting.dart';

/// Stub [GameRunner] for web / non-io targets where no authoritative server
/// can run. Hosts a single local [GameSimulation]; inputs apply immediately
/// with no server round-trip (client-side prediction is the fallback).
class GameRunner {
  GameRunner({required AssetLibrary assets}) {
    _simulation = GameSimulation(assets: assets);
    _simulation.world.systems
      ..add(PhysicsSystem())
      ..add(LightingSystem(ambient: 0.35));
  }

  late final GameSimulation _simulation;

  /// The local simulation (there is no server on non-io targets).
  GameSimulation get clientSimulation => _simulation;

  /// No-op on non-io targets: there is no server to host or wire to join.
  /// Returns 0 (no port bound).
  Future<int> start() async => 0;

  /// The server-owned world — absent on non-io targets.
  GameSimulation? get serverSimulation => null;

  /// No authoritative server exists on non-io targets.
  AuthoritativeServer? get server => null;

  /// No client replica exists on non-io targets.
  ServerClient? get client => null;

  /// Always `false`: there is no wire/join on non-io targets.
  bool get isReady => false;

  /// No player id is assigned on non-io targets.
  int? get playerId => null;

  /// No-op on non-io targets.
  Stream<void> get onReady => const Stream<void>.empty();

  /// Apply an input directly to the local simulation (prediction fallback).
  void sendInput({required String type, required Map<String, dynamic> data}) {
    switch (type) {
      case 'PLACE_BUILDING':
        _simulation.placeBuilding(
          playerId: 0,
          tileX: data['x'] as int,
          tileZ: data['z'] as int,
          buildingType: data['buildingType'] as int? ?? 0,
        );
      case 'SPAWN_BODY':
        _simulation.spawnBody(
          playerId: 0,
          meshAsset: data['meshAsset'] as String,
          position: data['position'] is List
              ? _vec3(data['position'])
              : null,
          size: data['size'] is List ? _vec3(data['size']) : null,
          cost: data['cost'] as int?,
        );
    }
  }

  Vector3 _vec3(Object v) {
    final l = v as List;
    return Vector3(l[0].toDouble(), l[1].toDouble(), l[2].toDouble());
  }

  /// Run the local simulation's deterministic systems for one frame, then
  /// render via [render].
  void stepAndRender(RenderSystem render, double dt) {
    _simulation.world.tick(dt);
    render.update(_simulation.world, dt);
  }

  void placeBuilding({required int x, required int z, int buildingType = 0}) {
    sendInput(
      type: 'PLACE_BUILDING',
      data: <String, dynamic>{'x': x, 'z': z, 'buildingType': buildingType},
    );
  }

  void dropBody({
    required String meshAsset,
    Vector3? position,
    Vector3? size,
    int? cost,
  }) {
    sendInput(
      type: 'SPAWN_BODY',
      data: <String, dynamic>{
        'meshAsset': meshAsset,
        'position': (position ?? Vector3(0, 6.0, 0)).storage.toList(),
        'size': (size ?? Vector3(0.6, 0.6, 0.6)).storage.toList(),
        if (cost != null) 'cost': cost,
      },
    );
  }

  Future<void> dispose() async {}
}
