/// RTS Game netcode — deterministic multiplayer over the flutter3d transport seam.
///
/// M6: three play modes share one deterministic [RtsSimulation] core:
///   * solo  — a single local sim (economy free-play, no opponents).
///   * ai    — a local sim plus AI seats that drive the same command queue.
///   * pvp   — an authoritative [RtsServer] hosts the sim; each
///             [RtsClient] replica submits INPUTs and reconciles to the
///             server's SNAPSHOTs (full rts_game state, not just poses).
///
/// Wire protocol mirrors docs/PROTOCOL.md: client → `JOIN`/`INPUT`,
/// server → `HELLO`/`SNAPSHOT`. State serialization is rts_game-owned so the
/// custom ECS components ([RtsPlayer], [RtsTile], [RtsBuilding],
/// [RtsUnit], [RtsResearch]) round-trip exactly across the wire — the
/// engine's pose-only snapshots cannot carry them.
///
/// The host is in-process and deterministic (cross-platform, testable); a
/// hosted-native server that binds a real `dart:io` socket can wrap
/// [RtsServer] with any [f3d.NetworkTransport] listener.
library;

import 'dart:convert';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';
import 'sim.dart';
import 'simulation.dart';

/// Wire operation identifiers (mirror docs/PROTOCOL.md).
const String kOpJoin = 'JOIN';
const String kOpHello = 'HELLO';
const String kOpInput = 'INPUT';
const String kOpSnapshot = 'SNAPSHOT';

/// Serialize a [RtsSimulation]'s full deterministic state to a JSON map.
///
/// Covers every rts_game component (players, tiles, buildings, units, research),
/// the current tick, the pending scheduled command queue, and the next entity
/// id — so a client replica can rebuild the world identically and future ticks
/// replay exactly as on the authoritative host.
Map<String, dynamic> encodeRtsState(RtsSimulation sim) {
  final world = sim.world;
  final entities = <String, dynamic>{};
  for (final e in world.entities) {
    final bag = world.bagOf(e)!;
    final ent = <String, dynamic>{};

    final p = bag.get<RtsPlayer>();
    if (p != null) {
      ent['player'] = <String, dynamic>{
        'id': p.id,
        'color': p.color,
        'food': p.food,
        'wood': p.wood,
        'stone': p.stone,
        'marble': p.marble,
        'gold': p.gold,
        'population': p.population,
        'populationCap': p.populationCap,
        'populationTick': p.populationTick,
        'researchTier': p.researchTier,
        'specialization': p.specialization,
        'kills': p.kills,
        'alive': p.alive,
        'income': p.income,
      };
    }

    final t = bag.get<RtsTile>();
    if (t != null) {
      ent['tile'] = <String, dynamic>{
        'x': t.x,
        'z': t.z,
        'terrain': t.terrain.index,
        'stock': t.stock,
        'occupant': t.occupant,
      };
    }

    final b = bag.get<RtsBuilding>();
    if (b != null) {
      ent['building'] = <String, dynamic>{
        'owner': b.owner,
        'kind': b.kind,
        'hp': b.hp,
        'maxHp': b.maxHp,
        'defense': b.defense,
        'buildTicksLeft': b.buildTicksLeft,
        'productionCooldown': b.productionCooldown,
        'upkeepCooldown': b.upkeepCooldown,
        'garrison': b.garrison.toList(),
        'x': b.x,
        'z': b.z,
      };
    }

    final u = bag.get<RtsUnit>();
    if (u != null) {
      ent['unit'] = <String, dynamic>{
        'owner': u.owner,
        'kind': u.kind,
        'hp': u.hp,
        'attack': u.attack,
        'speed': u.speed,
        'attackCooldown': u.attackCooldown,
        'tileX': u.tileX,
        'tileZ': u.tileZ,
        'destX': u.destX,
        'destZ': u.destZ,
        'stepWait': u.stepWait,
        'chase': u.chase,
        'job': u.job,
        'srcX': u.srcX,
        'srcZ': u.srcZ,
        'manual': u.manual,
      };
    }

    final r = bag.get<RtsResearch>();
    if (r != null) {
      ent['research'] = <String, dynamic>{
        'owner': r.owner,
        'tier': r.tier,
        'ticksLeft': r.ticksLeft,
      };
    }

    if (ent.isNotEmpty) entities['$e'] = ent;
  }

  // Pending scheduled commands, grouped by execution tick.
  final commands = <String, dynamic>{};
  sim.scheduledCommands.forEach((tick, list) {
    commands['$tick'] = list.map((c) => <String, dynamic>{
      'tick': c.tick,
      'playerId': c.playerId,
      'data': c.data,
    }).toList();
  });

  return <String, dynamic>{
    'tick': sim.currentTick,
    'nextEntityId': world.nextId,
    'entities': entities,
    'commands': commands,
    // AI seats carry deterministic mutable state (RNG seed, build cursor,
    // decide tick) that MUST persist across save/load or replay diverges.
    'aiSeats': sim.snapshotAiSeats(),
  };
}

/// Restore a [RtsSimulation] from a map produced by [encodeRtsState].
/// Systems already registered on [sim].world are untouched and keep running.
void decodeRtsState(RtsSimulation sim, Map<String, dynamic> root) {
  final world = sim.world;
  world.clear();

  final nextId = root['nextEntityId'] as int;
  final entities = root['entities'] as Map<String, dynamic>;
  final ids = entities.keys.map(int.parse).toList()..sort();
  for (final id in ids) {
    final ent = entities['$id'] as Map<String, dynamic>;
    final e = world.spawn();
    assert(e == id, 'saved entity id $id != spawned $e');

    final p = ent['player'] as Map<String, dynamic>?;
    if (p != null) {
      world.addComponent(e,
          RtsPlayer(id: p['id'] as int, color: p['color'] as int)
            ..food = p['food'] as int
            ..wood = p['wood'] as int
            ..stone = p['stone'] as int
            ..marble = p['marble'] as int
            ..gold = p['gold'] as int
            ..population = p['population'] as int
            ..populationCap = p['populationCap'] as int
            ..populationTick = p['populationTick'] as int? ?? 0
            ..researchTier = p['researchTier'] as int
            ..specialization = p['specialization'] as int? ?? 0
            ..kills = p['kills'] as int
            ..alive = p['alive'] as bool
            ..income = p['income'] as int? ?? 0);
    }

    final t = ent['tile'] as Map<String, dynamic>?;
    if (t != null) {
      world.addComponent(e, RtsTile(
        x: t['x'] as int,
        z: t['z'] as int,
        terrain: TerrainType.values[t['terrain'] as int],
        stock: t['stock'] as int?,
      )..occupant = t['occupant'] as int?);
    }

    final b = ent['building'] as Map<String, dynamic>?;
    if (b != null) {
      final building = RtsBuilding(
        owner: b['owner'] as int,
        kind: b['kind'] as int,
        hp: b['hp'] as int,
        maxHp: b['maxHp'] as int,
        defense: b['defense'] as int,
        buildTicksLeft: b['buildTicksLeft'] as int,
        x: b['x'] as int,
        z: b['z'] as int,
      );
      building.productionCooldown = b['productionCooldown'] as int? ?? 0;
      building.upkeepCooldown = b['upkeepCooldown'] as int? ?? 0;
      final garrison = b['garrison'] as List<dynamic>?;
      if (garrison != null) {
        building.garrison.addAll(garrison.cast<int>());
      }
      world.addComponent(e, building);
    }

    final u = ent['unit'] as Map<String, dynamic>?;
    if (u != null) {
      world.addComponent(e, RtsUnit(
        owner: u['owner'] as int,
        kind: u['kind'] as int,
        hp: u['hp'] as int,
        attack: u['attack'] as int,
        speed: u['speed'] as int,
        attackCooldown: u['attackCooldown'] as int,
        tileX: u['tileX'] as int? ?? 0,
        tileZ: u['tileZ'] as int? ?? 0,
      )
        ..destX = u['destX'] as int?
        ..destZ = u['destZ'] as int?
        ..stepWait = u['stepWait'] as int? ?? 0
        ..chase = u['chase'] as int?
        ..job = u['job'] as int?
        ..srcX = u['srcX'] as int?
        ..srcZ = u['srcZ'] as int?
        ..manual = u['manual'] as bool? ?? false);
    }

    final r = ent['research'] as Map<String, dynamic>?;
    if (r != null) {
      world.addComponent(e, RtsResearch(
        owner: r['owner'] as int,
        tier: r['tier'] as int,
        ticksLeft: r['ticksLeft'] as int,
      ));
    }
  }

  // Restore the pending scheduled command queue (grouped by tick).
  final commands = root['commands'] as Map<String, dynamic>;
  final queue = <int, List<f3d.ScheduledCommand>>{};
  commands.forEach((tickStr, list) {
    final tick = int.parse(tickStr);
    queue[tick] = (list as List).map((c) {
      final m = c as Map<String, dynamic>;
      return f3d.ScheduledCommand(
        tick: m['tick'] as int,
        playerId: m['playerId'] as int,
        data: m['data'] as Map<String, dynamic>,
      );
    }).toList();
  });

  sim.restoreTickAndQueue(root['tick'] as int, queue);
  world.resetEntityCounter(nextId);

  // Restore AI seats so their RNG + build cursor resume identically after load
  // (otherwise replaying the restored sim would diverge from the original).
  final aiSeats = root['aiSeats'] as List<dynamic>?;
  if (aiSeats != null) {
    sim.restoreAiSeats(
        aiSeats.map((s) => (s as Map).cast<String, dynamic>()).toList());
  }
}

/// A per-connection client session held by [RtsServer].
class _ClientSession {
  _ClientSession(this.transport);

  final f3d.NetworkTransport transport;
  int? playerId;
  int? sessionId;
}

/// The authoritative rts_game host.
///
/// Owns the single authoritative [RtsSimulation]. Each client transport
/// speaks the wire protocol: a `JOIN` assigns a stable [playerId] (+ sessionId),
/// and `INPUT` packets are collected and scheduled for the next authoritative
/// tick. After every [step] the full rts_game state is encoded and broadcast to
/// every connected client as a `SNAPSHOT`.
///
/// [transport] is the host's inbound listener (the engine's io/web/stub
/// `WebSocketTransport` or a `MockSocket`). [onClientInput] is an optional
/// hook so a hosted-native server can relay raw wire messages.
class RtsServer {
  RtsServer({
    required this.simulation,
    required this._transport,
    int ticksPerSecond = 20,
  }) {
    _listen();
  }

  final RtsSimulation simulation;
  final f3d.NetworkTransport _transport;

  final List<_ClientSession> _clients = <_ClientSession>[];
  final List<Map<String, dynamic>> _pendingInputs = <Map<String, dynamic>>[];
  final Map<int, int> _sessionToPlayer = <int, int>{};
  int _nextPlayerId = 0;
  int _nextSessionId = 0;

  /// The authoritative tick the host has most recently stepped to.
  int get currentTick => simulation.currentTick;

  /// Number of clients currently connected.
  int get clientCount => _clients.length;

  void _listen() {
    _transport.incoming.listen((raw) => _onMessage(_transport, raw));
  }

  /// Route a message arriving from [src] (the host's own shared transport or an
  /// attached replica socket) into the protocol dispatcher.
  void _onMessage(f3d.NetworkTransport src, String raw) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['op']) {
      case kOpJoin:
        _onJoin(src, msg);
      case kOpInput:
        _pendingInputs.add(msg);
    }
  }

  /// Submit an input packet directly to the authoritative queue (used by
  /// lobby seats that have already been assigned a player id).
  void submitInput(Map<String, dynamic> msg) {
    _pendingInputs.add(msg);
  }

  /// Assign a stable player id to a JOIN. A re-JOIN with a known [sessionId]
  /// reclaims its prior [playerId] (reconnect / host-migration friendly).
  ///
  /// The HELLO reply is sent back on the transport [src] that carried the JOIN
  /// so a remote replica on its own socket receives its assignment.
  void _onJoin(f3d.NetworkTransport src, Map<String, dynamic> msg) {
    final requestedSession = msg['sessionId'] as int?;
    final prior = requestedSession == null
        ? null
        : _sessionToPlayer[requestedSession];
    final playerId = prior ?? _nextPlayerId++;
    final sessionId = requestedSession ?? _nextSessionId++;
    _sessionToPlayer[sessionId] = playerId;

    src.send(jsonEncode(<String, dynamic>{
      'op': kOpHello,
      'playerId': playerId,
      'sessionId': sessionId,
      'tick': simulation.currentTick,
    }));
    _broadcastSnapshot();
  }

  /// Register a client transport as a connected session (the host side of a
  /// replica). [sessionId] lets the client reclaim its stable player id.
  ///
  /// The transport's incoming stream is wired into the server so a remote
  /// replica's `JOIN` / `INPUT` frames route to the authoritative dispatcher;
  /// its HELLO reply and every broadcast `SNAPSHOT` are sent back on it.
  void attachClient({
    required f3d.NetworkTransport transport,
    int? sessionId,
  }) {
    final client = _ClientSession(transport)
      ..sessionId = sessionId ?? _nextSessionId++;
    if (sessionId == null) {
      client.playerId = _nextPlayerId++;
      _sessionToPlayer[client.sessionId!] = client.playerId!;
    } else {
      client.playerId = _sessionToPlayer[sessionId];
    }
    _clients.add(client);
    transport.incoming.listen((raw) => _onMessage(transport, raw));
  }

  /// Schedule every input received since the last step for the next tick, then
  /// advance the authoritative sim by one tick and broadcast a snapshot.
  void step() {
    final targetTick = simulation.currentTick + 1;
    for (final input in _pendingInputs) {
      final data = input['data'] as Map<String, dynamic>;
      simulation.addCommandForTick(
        targetTick,
        f3d.ScheduledCommand(
          tick: targetTick,
          // The wire protocol carries playerId at the frame top-level
          // (`JOIN`/`INPUT` frames, see [RtsClient.sendInput] and
          // [RtsLobbyClient.sendInput]); fall back to the data map so a
          // host-seeded input that embeds it still works.
          playerId: input['playerId'] as int? ?? data['playerId'] as int? ?? 0,
          data: data,
        ),
      );
    }
    _pendingInputs.clear();
    simulation.step();
    _broadcastSnapshot();
  }

  void _broadcastSnapshot() {
    final payload = jsonEncode(<String, dynamic>{
      'op': kOpSnapshot,
      'tick': simulation.currentTick,
      'state': encodeRtsState(simulation),
    });
    // Broadcast on the host's own transport (shared-socket clients) and on
    // every attached client transport (hosted-native replicas).
    _transport.send(payload);
    for (final c in _clients) {
      c.transport.send(payload);
    }
  }
}

/// A rts_game client replica that reconciles to server authority.
///
/// Connects to a [RtsServer] over a transport, `JOIN`s to receive a stable
/// [playerId] + [sessionId], submits local inputs as `INPUT` packets, and
/// restores the authoritative [RtsSimulation] state on each arriving
/// `SNAPSHOT`.
class RtsClient {
  RtsClient({
    required this.simulation,
    required this._transport,
  }) {
    _listen();
    _join();
  }

  final RtsSimulation simulation;
  final f3d.NetworkTransport _transport;
  int? _playerId;
  int? _sessionId;
  int _serverTick = 0;

  /// The client's assigned player id (set after `HELLO`).
  int? get playerId => _playerId;

  /// The stable session id echoed by the server.
  int? get sessionId => _sessionId;

  /// The latest authoritative tick observed from the server.
  int get serverTick => _serverTick;

  void _listen() {
    _transport.incoming.listen(_onMessage);
  }

  void _join() {
    _transport.send(jsonEncode(<String, dynamic>{
      'op': kOpJoin,
      if (_sessionId != null) 'sessionId': _sessionId,
    }));
  }

  void _onMessage(String raw) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['op']) {
      case kOpHello:
        _playerId = msg['playerId'] as int;
        _sessionId = msg['sessionId'] as int;
        _serverTick = msg['tick'] as int;
      case kOpSnapshot:
        _serverTick = msg['tick'] as int;
        decodeRtsState(simulation, msg['state'] as Map<String, dynamic>);
    }
  }

  /// Submit a local action for authoritative execution on the next server tick.
  void sendInput(Map<String, dynamic> data) {
    _transport.send(jsonEncode(<String, dynamic>{
      'op': kOpInput,
      'playerId': _playerId,
      'data': data,
    }));
  }
}

/// The three rts_game play modes (shared simulation core).
///
/// Mirrors [RtsMode] in `app.dart` so the netcode layer can be wired without
/// a Flutter dependency.
enum RtsMode { solo, ai, pvp }

/// A rts_game play session — solo free-play, AI skirmish, or live PvP.
///
/// All three modes share one deterministic [RtsSimulation]. [mode] selects
/// the wiring: solo/AI run a single local sim (AI seats drive the queue via
/// [RtsSimulation.runAiDecide]); PvP runs an authoritative [RtsServer] + a
/// local [RtsClient] replica that reconciles to each server snapshot.
class RtsSession {
  RtsSession({
    required this.mode,
    required RtsSimulation simulation,
    this.transport,
  }) : _sim = simulation {
    if (mode == RtsMode.pvp) {
      _server = RtsServer(
        simulation: simulation,
        transport: transport!,
      );
      // The local replica shares the same transport and the same sim: the
      // server broadcasts snapshots onto the shared socket, and the client
      // reconciles to them (so the local view renders server-confirmed state).
      _client = RtsClient(
        simulation: simulation,
        transport: transport!,
      );
    }
  }

  final RtsMode mode;
  final RtsSimulation _sim;
  final f3d.NetworkTransport? transport;
  RtsServer? _server;
  RtsClient? _client;

  /// The authoritative host (PvP only).
  RtsServer? get server => _server;

  /// The local replica (PvP only).
  RtsClient? get client => _client;

  /// Advance the session by one deterministic tick.
  ///
  /// In PvP the authoritative [RtsServer.step] advances the sim and
  /// broadcasts a snapshot, which the local replica immediately reconciles to
  /// (so the local view renders the server-confirmed state). In solo/AI the
  /// local sim steps directly; AI seats are triggered by the simulation's own
  /// AI_DECIDE queue.
  void step() {
    if (mode == RtsMode.pvp) {
      _server!.step();
    } else {
      _sim.step();
    }
  }
}


