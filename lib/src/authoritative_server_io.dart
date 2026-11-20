/// Authoritative multiplayer server (dart:io) + client adapter.
///
/// Implements the wire protocol from `docs/PROTOCOL.md`:
///   client → server: `JOIN`, `INPUT`
///   server → client: `HELLO`, `SNAPSHOT`
///
/// The server owns the single authoritative [LockstepSimulation] and ticks it
/// on a fixed-rate timer. Clients are replicas: they submit `INPUT`s and
/// reconcile to each arriving `SNAPSHOT` by restoring the authoritative pose,
/// so the server is the source of truth.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vector_math/vector_math.dart';

import 'engine.dart';
import 'network_transport_io.dart';
import 'save.dart';
import 'prediction.dart';

/// Wire operation identifiers (see docs/PROTOCOL.md).
const String kOpJoin = 'JOIN';
const String kOpInput = 'INPUT';
const String kOpHello = 'HELLO';
const String kOpSnapshot = 'SNAPSHOT';

/// Serialize an [AuthoritySnapshot] into a JSON-ready map for the wire.
///
/// Each component is a 3-element array (quaternion as `[x,y,z,w]`, matching
/// `vector_math` storage order). Only non-null components are emitted, and an
/// entity is included only if it carries a `Transform` or `RigidBody` — the
/// same keying rule as [captureSnapshot].
Map<String, dynamic> encodeSnapshot(AuthoritySnapshot snap) {
  final entities = <String, dynamic>{};
  snap.entities.forEach((id, es) {
    final e = <String, dynamic>{};
    if (es.position != null) e['p'] = es.position!.storage.toList();
    if (es.rotation != null) e['r'] = es.rotation!.storage.toList();
    if (es.scale != null) e['s'] = es.scale!.storage.toList();
    if (es.velocity != null) e['v'] = es.velocity!.storage.toList();
    if (es.angularVelocity != null) e['av'] = es.angularVelocity!.storage.toList();
    entities['$id'] = e;
  });
  final wire = <String, dynamic>{
    'op': kOpSnapshot,
    'tick': snap.tick,
    'entities': entities,
  };
  // Full deterministic game state (world components + tick + pending queue)
  // when the authority snapshotted a game-capable simulation.
  if (snap.gameState != null) wire['game'] = snap.gameState!;
  return wire;
}

/// Decode a `SNAPSHOT` message map into an [AuthoritySnapshot].
AuthoritySnapshot decodeSnapshot(Map<String, dynamic> msg) {
  final tick = msg['tick'] as int;
  final entities = <int, EntitySnapshot>{};
  final raw = msg['entities'] as Map<String, dynamic>;
  raw.forEach((idStr, eMap) {
    final id = int.parse(idStr);
    final e = eMap as Map<String, dynamic>;
    Vector3? v3(String key) {
      final l = e[key];
      if (l == null) return null;
      final arr = l as List;
      return Vector3(arr[0].toDouble(), arr[1].toDouble(), arr[2].toDouble());
    }

    Quaternion? q4(String key) {
      final l = e[key];
      if (l == null) return null;
      final arr = l as List;
      return Quaternion(arr[0].toDouble(), arr[1].toDouble(), arr[2].toDouble(),
          arr[3].toDouble());
    }

    entities[id] = EntitySnapshot(
      entity: id,
      position: v3('p'),
      rotation: q4('r'),
      scale: v3('s'),
      velocity: v3('v'),
      angularVelocity: v3('av'),
    );
  });
  return AuthoritySnapshot(tick, entities, gameState: msg['game'] as String?);
}

/// Per-socket client connection held by [AuthoritativeServer].
///
/// The [playerId] and [sessionId] are assigned when the client first `JOIN`s
/// (not at TCP connect time) so a client that drops and re-JOINs with the same
/// [sessionId] can reclaim its stable [playerId] across a reconnect or a host
/// migration.
class _ClientConnection {
  _ClientConnection(this.socket);

  final WebSocket socket;

  /// The player id assigned on `JOIN` (null until the first JOIN).
  int? playerId;

  /// The opaque session id echoed in `HELLO`; the client sends it back on
  /// reconnect so the server can reclaim the same [playerId].
  int? sessionId;
}

/// A `dart:io` authoritative multiplayer server.
///
/// Owns a [LockstepSimulation] (callers pass a subclass whose [onCommand]
/// implements game logic, e.g. `PLACE_BUILDING`). It collects `INPUT` packets,
/// ticks the simulation on a fixed-rate timer, and broadcasts the authoritative
/// [AuthoritySnapshot] to every connected client after each tick.
class AuthoritativeServer {
  AuthoritativeServer({
    required this.simulation,
    InternetAddress? host,
  }) : host = host ?? InternetAddress.loopbackIPv4;

  final LockstepSimulation simulation;
  final InternetAddress host;

  HttpServer? _server;
  Timer? _timer;
  int _nextPlayerId = 0;
  int _nextSessionId = 0;
  final List<_ClientConnection> _clients = <_ClientConnection>[];

  /// playerId -> client, for reclaiming freed ids on re-JOIN.
  final Map<int, _ClientConnection> _clientsByPlayerId =
      <int, _ClientConnection>{};

  /// sessionId -> playerId, so a reconnecting client keeps its stable id.
  final Map<int, int> _sessionToPlayerId = <int, int>{};

  final List<Map<String, dynamic>> _pendingInputs =
      <Map<String, dynamic>>[];

  /// The authoritative tick the server has most recently stepped to.
  int get currentTick => simulation.currentTick;

  /// Bind a loopback socket and start the fixed-rate tick loop.
  Future<int> start() async {
    _server = await HttpServer.bind(host, 0);
    _server!.listen(_handle);
    final dtUs = (simulation.dt * 1e6).round();
    _timer = Timer.periodic(Duration(microseconds: dtUs), _onTick);
    return _server!.port;
  }

  /// Stop the tick loop and close every client socket.
  Future<void> shutdown() async {
    _timer?.cancel();
    _timer = null;
    for (final c in _clients) {
      await c.socket.close();
    }
    await _server?.close();
    _server = null;
  }

  void _handle(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    final client = _ClientConnection(socket);
    _clients.add(client);
    socket.listen(
      (data) {
        if (data is String) _onClientMessage(client, data);
      },
      onDone: () => _dropClient(client),
      onError: (Object? _) => _dropClient(client),
      cancelOnError: true,
    );
  }

  /// Free a client's socket when it drops. The player slot is released (so a
  /// new occupant can reclaim it), but the session→player mapping is kept: a
  /// client that reconnects or migrates to a new host re-JOINs with the same
  /// [sessionId] and reclaims the same [playerId].
  void _dropClient(_ClientConnection client) {
    _clients.remove(client);
    final pid = client.playerId;
    // Release the player slot only if it still points to this client.
    if (pid != null && _clientsByPlayerId[pid] == client) {
      _clientsByPlayerId.remove(pid);
    }
    // Keep _sessionToPlayerId[sid] so a reconnect / host-migration can reclaim
    // the same playerId.
  }

  void _onClientMessage(_ClientConnection client, String raw) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return; // drop malformed frames
    }
    switch (msg['op']) {
      case kOpJoin:
        _onJoin(client, msg);
      case kOpInput:
        _pendingInputs.add(msg);
    }
  }

  /// Assign a stable [playerId] to a client. A re-JOIN with a known
  /// [sessionId] reclaims its prior [playerId] unconditionally (reconnect / host
  /// migration), taking the slot over from any stale occupant; an unknown
  /// session gets a fresh id.
  void _onJoin(_ClientConnection client, Map<String, dynamic> msg) {
    final requestedSession = msg['sessionId'] as int?;

    // Reclaim the prior player id for any known session, even if the slot is
    // currently occupied by a stale client.
    var playerId = client.playerId;
    final prior = requestedSession == null
        ? null
        : _sessionToPlayerId[requestedSession];
    if (prior != null) {
      playerId = prior;
    }
    playerId ??= _nextPlayerId++;

    // If the reclaimed slot still points to a different (stale) client, the
    // re-JOIN takes it over: drop the stale occupant and free its mapping.
    final stale = _clientsByPlayerId[playerId];
    if (stale != null && stale != client) {
      _clients.remove(stale);
      _clientsByPlayerId.remove(playerId);
    }

    final sessionId = requestedSession ?? _nextSessionId++;
    _sessionToPlayerId[sessionId] = playerId;
    client
      ..playerId = playerId
      ..sessionId = sessionId;
    _clientsByPlayerId[playerId] = client;

    _send(client, {
      'op': kOpHello,
      'playerId': playerId,
      'sessionId': sessionId,
      'tick': simulation.currentTick,
    });
    // Full state (incl. gameState when present) so a reconnecting client
    // reconciles to the authoritative world after a drop or host migration.
    _send(client, encodeSnapshot(_capture()));
  }

  /// Persist the authoritative simulation so a new host process can resume
  /// the session (host migration). Carries the deterministic sim state, the
  /// id/session counters, and the live session->player mapping.
  String saveState() => jsonEncode(<String, dynamic>{
        'simulation': saveSimulation(simulation),
        'nextPlayerId': _nextPlayerId,
        'nextSessionId': _nextSessionId,
        'sessions': _sessionToPlayerId.map(
            (k, v) => MapEntry('$k', v)),
      });

  /// Restore a state produced by [saveState] so a migrated host resumes the
  /// authoritative simulation identically. The [simulation] must be a fresh
  /// instance of the same subclass the original host used.
  void loadState(String json) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    loadSimulation(simulation, root['simulation'] as String);
    _nextPlayerId = root['nextPlayerId'] as int;
    _nextSessionId = root['nextSessionId'] as int;
    final sessions = root['sessions'] as Map<String, dynamic>;
    _sessionToPlayerId
      ..clear()
      ..addAll(sessions.map(
          (k, v) => MapEntry(int.parse(k), v as int)));
  }

  void _send(_ClientConnection client, Map<String, dynamic> msg) {
    client.socket.add(jsonEncode(msg));
  }

  /// Called once per simulation tick by the timer.
  void _onTick(Timer _) {
    // Schedule every input received since the previous tick for the tick after
    // the current one, then step the authoritative simulation.
    final targetTick = simulation.currentTick + 1;
    for (final input in _pendingInputs) {
      final cmd = input['data'] as Map<String, dynamic>;
      simulation.addCommandForTick(
        targetTick,
        ScheduledCommand(
          tick: targetTick,
          playerId: cmd['playerId'] as int,
          data: cmd,
        ),
      );
    }
    _pendingInputs.clear();

    simulation.step();

    final snap = _capture();
    final payload = jsonEncode(encodeSnapshot(snap));
    for (final client in _clients) {
      client.socket.add(payload);
    }
  }

  AuthoritySnapshot _capture() => captureSnapshot(
        simulation.world,
        simulation.currentTick,
        // Carry the full deterministic game state so rich game layers (economy,
        // buildings, scripts, tick, command queue) reconcile exactly.
        gameState: saveSimulation(simulation),
      );
}

/// A client replica that speaks the authoritative-server protocol.
///
/// Connects to an [AuthoritativeServer], `JOIN`s to receive an assigned
/// `playerId` and a stable `sessionId`, then submits local inputs while keeping
/// a [PredictionClient] for instant local feedback. Every arriving `SNAPSHOT`
/// rewinds the local simulation to server authority via `rollbackTo`.
///
/// A dropped transport is auto-reconnected ([onDisconnected] → [reconnect])
/// and re-`JOIN`s with the same [sessionId], so the server reclaims the same
/// [playerId] and re-sends the authoritative state. This is also how host
/// migration resumes: after the host process restarts from `saveState()`, the
/// client reconnects to the new host's URL and re-`JOIN`s with the same
/// [sessionId], reconciling to the migrated snapshots.
class ServerClient {
  ServerClient({required this.simulation});

  final LockstepSimulation simulation;

  WebSocketTransport? _transport;
  PredictionClient? _prediction;
  final StreamController<void> _readyController =
      StreamController<void>.broadcast();
  int? _playerId;
  int? _sessionId;
  int _serverTick = 0;
  String? _url;
  bool _closing = false;
  int _epoch = 0;
  bool _reconnecting = false;

  /// The client's assigned player id (set after `HELLO`).
  int? get playerId => _playerId;

  /// The stable session id echoed by `HELLO`; sent back on reconnect so the
  /// server reclaims the same [playerId]. Null until the first `HELLO`.
  int? get sessionId => _sessionId;

  /// The latest authoritative tick observed from the server.
  int get serverTick => _serverTick;

  /// Emits once after the server assigns a player id via `HELLO`.
  Stream<void> get onReady => _readyController.stream;

  /// Whether the client has joined and received its id.
  bool get isReady => _playerId != null;

  /// Connect to the server at [url] and send a `JOIN`.
  ///
  /// Reconnects are automatic: a dropped transport re-opens [url] and re-JOINs
  /// with the same [sessionId]. Point [url] at a migrated host's URL to resume
  /// a session after host migration.
  Future<void> connect(String url) async {
    _url = url;
    _closing = false;
    _reconnecting = false;
    final old = _transport;
    _transport = null;
    old?.close();
    _transport = await WebSocketTransport.connect(url);
    _openTransport();
    _sendJoin();
  }

  /// Re-establish the connection after a drop (called automatically on
  /// [onDisconnected]). Re-JOINs with the same [sessionId] so the server
  /// reclaims the same [playerId], and the fresh `SNAPSHOT` reconciles the
  /// local simulation to authority (post-reconnect or post-migration).
  ///
  /// Delegates to [_reconnect], which opens a fresh transport to [_url] and
  /// re-JOINs — the io transport's own `reconnect()` reuses the socket URL and
  /// fires `onDisconnected` on success, which would spuriously re-trigger.
  Future<void> reconnect() => _reconnect();

  /// Close the transport.
  void close() {
    _closing = true;
    _epoch++; // invalidate any in-flight drop callbacks from this transport
    _transport?.close();
    _transport = null;
  }

  /// Wire the current transport's streams and arm auto-reconnect.
  ///
  /// The [epoch] captured here lets [connect]/[close] invalidate callbacks
  /// from a *previous* transport: a stale socket's `onDone`/`onDisconnected`
  /// must never reconnect after the transport has been replaced.
  void _openTransport() {
    final transport = _transport;
    if (transport == null) return;
    final epoch = ++_epoch;
    transport.incoming.listen(_onMessage, onDone: () => _onTransportDone(epoch));
    transport.onDisconnected.listen((_) => _onTransportDone(epoch));
  }

  void _sendJoin() {
    _transport?.send(jsonEncode(<String, dynamic>{
      'op': kOpJoin,
      if (_sessionId != null) 'sessionId': _sessionId,
    }));
  }

  void _onTransportDone(int epoch) {
    if (_closing || _reconnecting || epoch != _epoch) return;
    // Drop the dead transport so sendInput stops relaying to a dead socket,
    // then reconnect (re-JOIN with the stable sessionId).
    _transport = null;
    _reconnect();
  }

  Future<void> _reconnect() async {
    if (_closing || _reconnecting) return;
    _reconnecting = true;
    try {
      final transport = await WebSocketTransport.connect(_url!);
      _transport = transport;
      _openTransport();
      _sendJoin();
    } catch (_) {
      // The host may be down (e.g. migrating); retry later.
      _scheduleRetry();
    } finally {
      _reconnecting = false;
    }
  }

  void _scheduleRetry() {
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      if (!_closing && _transport == null) _reconnect();
    });
  }

  /// Submit a local input to the server and apply it predictively.
  ///
  /// Runs the action through [PredictionClient.predictLocalAction] for instant
  /// local response, and relays it to the server for authoritative execution.
  void sendInput({required String type, required Map<String, dynamic> data}) {
    if (_prediction == null) return; // not yet joined
    _transport?.send(jsonEncode({
      'op': kOpInput,
      'tick': simulation.currentTick,
      'data': {'playerId': _playerId, 'type': type, ...data},
    }));
    _prediction!.predictLocalAction(type: type, data: data);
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
        _prediction =
            PredictionClient(simulation: simulation, localPlayerId: _playerId!);
        _readyController.add(null);
      case kOpSnapshot:
        final snap = decodeSnapshot(msg);
        _serverTick = snap.tick;
        _prediction?.rollbackTo(snap, snap.tick);
    }
  }
}
