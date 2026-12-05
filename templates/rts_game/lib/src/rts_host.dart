/// RTS Game hosted-native multiplayer host (dart:io only).
///
/// M6: this is the real-transport side of live PvP. It binds a `dart:io`
/// [HttpServer], upgrades each connection to a [WebSocket], adapts that socket
/// to the flutter3d [NetworkTransport] seam, and attaches it to an
/// authoritative [RtsServer]. The host then ticks the deterministic sim on a
/// fixed-rate timer and fans every full-state `SNAPSHOT` out to each connected
/// replica — so web clients and native clients on other devices can join a
/// live game across processes/devices.
///
/// This file is io-only (mirrors `flutter3d/src/authoritative_server_io.dart`);
/// web and pure-Dart targets use [RtsServer] with an in-memory [MockSocket]
/// for local hosted-PvP instead.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'net.dart';
import 'simulation.dart';

/// A minimal [f3d.NetworkTransport] adapter over a single `dart:io` [WebSocket].
///
/// Lets [RtsServer] treat a real socket exactly like an in-memory
/// [MockSocket]: `send` writes a text frame, `incoming` delivers decoded
/// frames, and a dropped connection surfaces through [f3d.NetworkTransport.onDisconnected].
class _SocketTransport implements f3d.NetworkTransport {
  _SocketTransport(this._socket) {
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
    // the host simply drops the client and a fresh JOIN reclaims its slot.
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

/// A hosted-native rts_game multiplayer host.
///
/// Binds a loopback (or caller-supplied) [InternetAddress] on an ephemeral
/// port, upgrades every HTTP request to a [WebSocket], adapts each socket to
/// a [NetworkTransport], and attaches it to the authoritative [RtsServer]
/// via [RtsServer.attachClient]. A fixed-rate [Timer] drives
/// [RtsServer.step] so the host stays authoritative over remote replicas.
class RtsHostServer {
  RtsHostServer({
    required RtsSimulation simulation,
    RtsServer? server,
    InternetAddress? host,
    this._ticksPerSecond = 20,
  })  : _server = server ??
            RtsServer(simulation: simulation, transport: f3d.MockSocket()),
        _host = host ?? InternetAddress.loopbackIPv4;

  final RtsServer _server;
  final InternetAddress _host;
  final int _ticksPerSecond;

  final List<f3d.NetworkTransport> _clients = <f3d.NetworkTransport>[];
  HttpServer? _httpServer;
  Timer? _timer;
  int _nextSessionId = 0;

  /// The authoritative tick the host has most recently stepped to.
  int get currentTick => _server.currentTick;

  /// Number of connected replicas.
  int get clientCount => _clients.length;

  /// Bind the socket and start the authoritative tick loop.
  ///
  /// Returns the bound port (ephemeral when [host] is loopback) so a client
  /// can construct a `ws://<host>:<port>` URL to join.
  Future<int> start() async {
    _httpServer = await HttpServer.bind(_host, 0);
    _httpServer!.listen(_handle);
    _timer = Timer.periodic(
      Duration(microseconds: (1e6 / _ticksPerSecond).round()),
      _onTick,
    );
    return _httpServer!.port;
  }

  /// Stop the tick loop and close every client socket + the listener.
  Future<void> shutdown() async {
    _timer?.cancel();
    _timer = null;
    for (final c in _clients) {
      c.close();
    }
    _clients.clear();
    await _httpServer?.close();
    _httpServer = null;
  }

  void _handle(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    final transport = _SocketTransport(socket);
    _clients.add(transport);
    // A fresh connection reclaims a stable session slot; the server assigns a
    // stable player id and broadcasts the authoritative snapshot to it.
    _server.attachClient(
      transport: transport,
      sessionId: _nextSessionId++,
    );
  }

  void _onTick(Timer _) {
    _server.step();
  }
}
