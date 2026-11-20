/// Authoritative-server runner facade (native io targets).
///
/// Hosts an in-process [AuthoritativeServer] that owns a deterministic
/// [GameSimulation] and ticks it on a fixed-rate timer. A local [ServerClient]
/// replica reconciles to each authoritative `SNAPSHOT`, so the local view
/// renders the *server-confirmed* game state.
///
/// [sendInput] relays a `PLACE_BUILDING` / `SPAWN_BODY` INPUT over the wire
/// (predicting on the local replica for instant feedback) and the next
/// `SNAPSHOT` confirms it against authority.
library;

import 'package:vector_math/vector_math.dart';

import 'authoritative_server_io.dart';
import 'assets.dart';
import 'game.dart';
import 'render_system.dart';
import 'physics.dart';
import 'lighting.dart';

/// A live authoritative-server runner: start a server, join a client replica,
/// and drive the build-&-economy loop reconciled to server snapshots.
///
/// The server owns the [serverSimulation] (the authoritative world); the local
/// [clientSimulation] is a replica whose view is driven by arriving
/// `SNAPSHOT`s. Tap/drop inputs become `PLACE_BUILDING`/`SPAWN_BODY` INPUTs
/// relayed to the server, and the local view reconciles to authority.
class GameRunner {
  GameRunner({required AssetLibrary assets}) {
    _serverSimulation = GameSimulation(assets: assets);
    _clientSimulation = GameSimulation(assets: assets);
    _serverSimulation.world.systems.add(PhysicsSystem());
    _clientSimulation.world.systems
      ..add(PhysicsSystem())
      ..add(LightingSystem(ambient: 0.35));
  }

  late final GameSimulation _serverSimulation;
  late final GameSimulation _clientSimulation;
  AuthoritativeServer? _server;
  ServerClient? _client;
  bool _disposed = false;
  int _port = 0;

  /// The authoritative world (server-owned, deterministic). Null until
  /// [start] completes (and always null on non-io targets).
  GameSimulation? get serverSimulation => _serverSimulation;

  /// The local replica world — renders and reconciles to authority.
  GameSimulation get clientSimulation => _clientSimulation;

  /// The connected client replica (null until [start] completes).
  ServerClient? get client => _client;

  /// The authoritative server (null until [start] completes).
  AuthoritativeServer? get server => _server;

  /// Whether the replica has joined and is receiving snapshots.
  bool get isReady => _client?.isReady ?? false;

  /// The client's assigned player id (null until joined).
  int? get playerId => _client?.playerId;

  /// Bind the server on a loopback port and join the replica over the wire.
  ///
  /// Returns the bound port once the replica has connected (not necessarily
  /// joined — that arrives async via [onReady]).
  Future<int> start() async {
    final server = AuthoritativeServer(simulation: _serverSimulation);
    _port = await server.start();
    _server = server;

    final client = ServerClient(simulation: _clientSimulation);
    _client = client;
    await client.connect('ws://127.0.0.1:$_port');
    return _port;
  }

  /// Fired once the replica has joined and received its player id.
  Stream<void> get onReady => _client?.onReady ?? const Stream<void>.empty();

  /// Relay a build/drop input to the server and predict it locally.
  ///
  /// [type] is `PLACE_BUILDING` or `SPAWN_BODY`; [data] carries the tile/body
  /// payload (plus an optional `cost` for cost-bearing drops). The next
  /// `SNAPSHOT` confirms the authoritative result and rewinds any divergence.
  void sendInput({required String type, required Map<String, dynamic> data}) {
    _client?.sendInput(type: type, data: data);
  }

  /// Run the local replica's deterministic systems for one frame (physics,
  /// lighting, economy), then render the confirmed draw list via [render].
  void stepAndRender(RenderSystem render, double dt) {
    _clientSimulation.world.tick(dt);
    render.update(_clientSimulation.world, dt);
  }

  /// Convenience: place a mine of [buildingType] at tile ([x], [z]) through
  /// the authoritative path.
  void placeBuilding({required int x, required int z, int buildingType = 0}) {
    sendInput(
      type: 'PLACE_BUILDING',
      data: <String, dynamic>{'x': x, 'z': z, 'buildingType': buildingType},
    );
  }

  /// Convenience: drop a falling body at [position] via an authoritative
  /// `SPAWN_BODY` INPUT. [cost] (if provided) is deducted on the server, and
  /// an unaffordable drop is rejected.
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

  /// Close the replica and shut the server down.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _client?.close();
    await _server?.shutdown();
  }
}
