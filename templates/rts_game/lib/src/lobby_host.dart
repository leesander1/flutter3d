/// A reusable host for a [RtsLobby] match over real WebSockets (M11).
///
/// Binds a loopback HttpServer, upgrades each incoming connection to a
/// WebSocket, seats it into the authoritative [RtsLobby] via
/// [RtsLobby.join], and ticks the authoritative sim on a fixed-rate timer —
/// the same loop the game screen drives for a hosted match. This extracts the
/// host pattern from `test/lobby_cross_process_test.dart` into lib so the game
/// screen (and tests) can host remote PvP lobby matches without duplicating
/// the socket + tick wiring.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'lobby.dart';
import 'simulation.dart';

/// A minimal [f3d.NetworkTransport] over a single `dart:io` WebSocket, so the
/// hosted lobby can seat remote replicas (mirrors the engine's io transport).
class _HostTransport implements f3d.NetworkTransport {
  _HostTransport(this._socket) {
    _socket.listen(
      _onData,
      onDone: _onDone,
      onError: (Object? _) => _onDone(),
      cancelOnError: true,
    );
  }

  final WebSocket _socket;
  final StreamController<String> _incoming =
      StreamController<String>.broadcast();
  final StreamController<void> _disconnected =
      StreamController<void>.broadcast();
  bool _closed = false;

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  Stream<void> get onDisconnected => _disconnected.stream;

  @override
  void send(String message) {
    if (_closed) return;
    _socket.add(message);
  }

  @override
  Future<void> reconnect() async {
    // A dropped TCP/WebSocket cannot be transparently reopened without a URL;
    // a fresh JOIN reclaims the prior seat.
  }

  @override
  void close() {
    _closed = true;
    _socket.close();
    _incoming.close();
    _disconnected.close();
  }

  void _onData(dynamic data) {
    if (data is String && !_incoming.isClosed) {
      _incoming.sink.add(data);
    }
  }

  void _onDone() {
    if (!_disconnected.isClosed) {
      _disconnected.sink.add(null);
    }
  }
}

/// Hosts a [RtsLobby] match over a loopback WebSocket server.
class RtsLobbyHost {
  RtsLobbyHost({
    required RtsSimulation simulation,
    int ticksPerSecond = 20,
  })  : _lobby = RtsLobby(simulation: simulation, ticksPerSecond: ticksPerSecond)
            ..create(),
        _ticksPerSecond = ticksPerSecond;

  final RtsLobby _lobby;
  final int _ticksPerSecond;
  final List<f3d.NetworkTransport> _seats = <f3d.NetworkTransport>[];

  HttpServer? _httpServer;
  Timer? _timer;
  int _nextSessionId = 0;

  /// The authoritative lobby the host drives.
  RtsLobby get lobby => _lobby;

  /// Binds the loopback server and starts the authoritative tick loop.
  /// Returns the bound port (clients connect to `ws://127.0.0.1:$port`).
  Future<int> start() async {
    _httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _httpServer!.listen(_handle);
    _timer = Timer.periodic(
      Duration(microseconds: (1e6 / _ticksPerSecond).round()),
      _onTick,
    );
    return _httpServer!.port;
  }

  /// Stops the tick loop and closes every seated transport + the server.
  Future<void> shutdown() async {
    _timer?.cancel();
    _timer = null;
    for (final s in _seats) {
      s.close();
    }
    _seats.clear();
    await _httpServer?.close();
    _httpServer = null;
  }

  void _handle(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    final transport = _HostTransport(socket);
    _seats.add(transport);
    // Seat the remote replica into the authoritative lobby, reclaiming a
    // stable seat across reconnects (reconnect / host-migration).
    _lobby.join(transport, sessionId: _nextSessionId++);
  }

  void _onTick(Timer _) {
    _lobby.step();
  }
}
