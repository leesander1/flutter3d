/// RTS Game lobby + session flow — create/join by URL, seat assignment, start
/// handshake, and reconnect with a stable session id.
///
/// M8: multiplayer graduates from M6's single shared netcode session to a real
/// matchmaking flow. A host [RtsLobby] creates a lobby (a stable `lobbyId`
/// that doubles as the join URL), remote replicas join into seats, and the
/// host starts the match. Once started, gameplay is delegated to the wrapped
/// authoritative [RtsServer]: the host steps the deterministic sim and the
/// lobby fans every full-state `SNAPSHOT` out to each seated replica.
///
/// Reconnect / host-migration ride on the stable `sessionId`: a client that
/// re-joins with a known `sessionId` reclaims its prior seat (and player id)
/// instead of being re-seated, so a dropped connection resumes the same game
/// on a new host without changing identities.
///
/// Wire ops: replica → host `JOIN_LOBBY` / `INPUT` / `START`; host → replica
/// `LOBBY_JOINED` / `LOBBY_STARTED` / `SNAPSHOT` (full rts_game state).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'net.dart';
import 'simulation.dart';

/// Wire operation identifiers.
const String kOpJoinLobby = 'JOIN_LOBBY';
const String kOpLobbyJoined = 'LOBBY_JOINED';
const String kOpStart = 'START';
const String kOpLobbyStarted = 'LOBBY_STARTED';
const String kOpSnapshot = 'SNAPSHOT';

/// A lobby replica — the client side of a hosted match.
///
/// Sends `JOIN_LOBBY` to receive a stable [playerId] + [sessionId], submits
/// local actions as `INPUT` packets, and reconciles its local [RtsSimulation]
/// to each authoritative `SNAPSHOT` the host broadcasts. It never steps its
/// local sim itself — authority lives on the host; the replica only applies
/// confirmed snapshots (mirrors [RtsClient], but speaks the lobby ops).
class RtsLobbyClient {
  RtsLobbyClient({
    required this.simulation,
    required this._transport,
  }) {
    _listen();
    _join();
  }

  final RtsSimulation simulation;
  final f3d.NetworkTransport _transport;
  final StreamController<void> _startedController =
      StreamController<void>.broadcast();
  int? _playerId;
  int? _sessionId;
  int _serverTick = 0;
  bool _started = false;

  /// The replica's assigned player id (set after `LOBBY_JOINED`).
  int? get playerId => _playerId;

  /// The stable session id echoed by the host.
  int? get sessionId => _sessionId;

  /// The latest authoritative tick observed from the host.
  int get serverTick => _serverTick;

  /// Whether the host has started the match.
  bool get started => _started;

  /// Fires once when the host starts the match (after `LOBBY_STARTED`).
  Stream<void> get onStarted => _startedController.stream;

  void _listen() {
    _transport.incoming.listen(_onMessage);
  }

  void _join() {
    _transport.send(jsonEncode(<String, dynamic>{
      'op': kOpJoinLobby,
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
      case kOpLobbyJoined:
        _playerId = msg['playerId'] as int;
        _sessionId = msg['sessionId'] as int;
      case kOpLobbyStarted:
        _started = true;
        if (!_startedController.isClosed) {
          _startedController.sink.add(null);
        }
      case kOpSnapshot:
        _serverTick = msg['tick'] as int;
        decodeRtsState(simulation, msg['state'] as Map<String, dynamic>);
    }
  }

  /// Submit a local action for authoritative execution on the next host tick.
  void sendInput(Map<String, dynamic> data) {
    _transport.send(jsonEncode(<String, dynamic>{
      'op': kOpInput,
      'playerId': _playerId,
      'data': data,
    }));
  }
}

/// A seated player in a lobby.
class RtsSeat {
  RtsSeat({
    required this.playerId,
    required this.sessionId,
    required this.transport,
  });

  final int playerId;

  /// Stable session id — reclaiming the same seat on reconnect / host-migration.
  final int sessionId;

  /// The replica's transport (swapped on reconnect).
  f3d.NetworkTransport transport;
}

/// The authoritative lobby host.
///
/// Owns the lobby lifecycle (roster, started state) and, once the match
/// starts, delegates deterministic stepping to the wrapped authoritative
/// [RtsServer] and broadcasts the full-state snapshot to every seated
/// replica transport.
class RtsLobby {
  RtsLobby({
    required RtsSimulation simulation,
    int ticksPerSecond = 20,
  })  : _simulation = simulation,
        _server = RtsServer(
          simulation: simulation,
          transport: f3d.MockSocket(),
          ticksPerSecond: ticksPerSecond,
        );

  final RtsSimulation _simulation;
  final RtsServer _server;
  final StreamController<void> _seatChangedController =
      StreamController<void>.broadcast();

  final Map<int, RtsSeat> _seats = <int, RtsSeat>{}; // playerId -> seat
  final Map<int, int> _sessionToPlayer = <int, int>{}; // sessionId -> playerId
  int _nextSessionId = 0;
  String _lobbyId = '';
  bool _started = false;

  /// Fires whenever the roster changes (a replica joins or reconnects).
  Stream<void> get onSeatChanged => _seatChangedController.stream;

  /// The authoritative simulation the host steps.
  RtsSimulation get simulation => _simulation;

  /// The lobby's stable id (the join URL).
  String get lobbyId => _lobbyId;

  /// Number of seated players.
  int get seatCount => _seats.length;

  /// Whether the host has started the match.
  bool get started => _started;

  /// Every seated player, ordered by player id.
  List<RtsSeat> get seats {
    final ids = _seats.keys.toList()..sort();
    return ids.map((id) => _seats[id]!).toList();
  }

  /// The transport of the first-seated (host) player — the socket the host's
  /// own view listens on for authoritative SNAPSHOT broadcasts.
  f3d.NetworkTransport get hostTransport => _seats.values.first.transport;

  /// Create a lobby. Returns the lobby id (join URL) replicas use.
  String create() {
    _lobbyId = 'lobby-${DateTime.now().millisecondsSinceEpoch}';
    return _lobbyId;
  }

  /// Seat a replica into the lobby and return its assigned player id.
  ///
  /// When [sessionId] is already seated (reconnect / host-migration) the prior
  /// seat is reclaimed and its transport swapped for [transport].
  int join(f3d.NetworkTransport transport, {int? sessionId}) {
    // Reclaim a stable seat by sessionId on reconnect (a fresh transport
    // carrying a known sessionId takes over the prior seat).
    if (sessionId != null && _sessionToPlayer.containsKey(sessionId)) {
      final playerId = _sessionToPlayer[sessionId]!;
      final seat = _seats[playerId]!;
      seat.transport = transport;
      transport.incoming.listen((raw) => _onSeat(transport, raw));
      _reply(transport, kOpLobbyJoined, playerId: playerId, sessionId: sessionId);
      _notifySeatChanged();
      return playerId;
    }

    // Idempotent seat: if this transport is already seated (e.g. the host
    // pre-seated it on connect and the replica's JOIN_LOBBY op arrives right
    // after), do NOT allocate a second seat. Return the existing seat so the
    // client keeps one stable player id and the authoritative sim is not
    // handed a phantom player that owns nothing.
    for (final seat in _seats.values) {
      if (identical(seat.transport, transport)) {
        _reply(transport, kOpLobbyJoined,
            playerId: seat.playerId, sessionId: seat.sessionId);
        _notifySeatChanged();
        return seat.playerId;
      }
    }

    final playerId = seatCount;
    final newSessionId = _nextSessionId++;
    _seats[playerId] = RtsSeat(
      playerId: playerId,
      sessionId: newSessionId,
      transport: transport,
    );
    _sessionToPlayer[newSessionId] = playerId;
    transport.incoming.listen((raw) => _onSeat(transport, raw));
    _reply(transport, kOpLobbyJoined,
        playerId: playerId, sessionId: newSessionId);
    _notifySeatChanged();
    return playerId;
  }

  /// Start the match: mark started and step the authoritative sim once so
  /// every seated replica immediately sees the started state.
  void start() {
    if (_started) return;
    _started = true;
    for (final seat in _seats.values) {
      _reply(seat.transport, kOpLobbyStarted, playerId: seat.playerId);
    }
    _notifySeatChanged();
    step();
  }

  void _notifySeatChanged() {
    if (!_seatChangedController.isClosed) {
      _seatChangedController.sink.add(null);
    }
  }

  /// Submit a host-view input to the authoritative queue.
  ///
  /// The host's own view is player 0 (it seats itself first), so its bare
  /// action map is wrapped in the same `INPUT` frame the wire protocol uses
  /// (top-level `playerId` + `data`) so [RtsServer.step] attributes it to
  /// the host seat exactly like a remote replica's input.
  void submitInput(Map<String, dynamic> msg) {
    _server.submitInput(<String, dynamic>{
      'op': kOpInput,
      'playerId': 0,
      'data': msg,
    });
  }

  /// Advance the authoritative simulation one deterministic tick and broadcast
  /// the full-state snapshot to every seated replica.
  void step() {
    if (!_started) return;
    _server.step();
    final payload = jsonEncode(<String, dynamic>{
      'op': kOpSnapshot,
      'tick': _simulation.currentTick,
      'state': encodeRtsState(_simulation),
    });
    for (final seat in _seats.values) {
      seat.transport.send(payload);
    }
  }

  /// Route a replica message: INPUT goes to the authoritative server, START
  /// begins the match.
  void _onSeat(f3d.NetworkTransport transport, String raw) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['op']) {
      case kOpJoinLobby:
        join(transport, sessionId: msg['sessionId'] as int?);
      case kOpInput:
        _server.submitInput(msg);
      case kOpStart:
        start();
      default:
        // Ignore unknown ops deterministically.
    }
  }

  void _reply(f3d.NetworkTransport transport, String op,
      {int? playerId, int? sessionId}) {
    transport.send(jsonEncode(<String, dynamic>{
      'op': op,
      if (playerId != null) 'playerId': playerId,
      if (sessionId != null) 'sessionId': sessionId,
      'seatCount': seatCount,
      'started': _started,
    }));
  }
}
