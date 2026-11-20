/// Native (io) WebSocket transport.
///
/// Wraps a `dart:io` [WebSocket] (from `dart:io`) behind the
/// [NetworkTransport] interface so the lockstep synchronizer can send and
/// receive JSON command packets over a real socket. This is the counterpart
/// to `network_transport_web.dart` and compiles only on native (io) targets.
///
/// A dropped connection (socket done/error) is surfaced through
/// [onDisconnected]; call [reconnect] to open a fresh socket and resume
/// delivering to [incoming] without touching the command queue.
library;

import 'dart:async';
import 'dart:io';

import 'network.dart' show NetworkTransport;

/// A [NetworkTransport] backed by a real `dart:io` [WebSocket].
class WebSocketTransport implements NetworkTransport {
  WebSocketTransport._(this._socket, this._url) {
    _listen(_socket);
  }

  /// Connect to [url] and return a [WebSocketTransport] once the socket is up.
  static Future<WebSocketTransport> connect(
    String url, {
    Map<String, String>? headers,
  }) async {
    final ws = await WebSocket.connect(url, headers: headers);
    return WebSocketTransport._(ws, url);
  }

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final StreamController<void> _disconnectController =
      StreamController<void>.broadcast();
  WebSocket _socket;
  final String _url;

  @override
  Stream<String> get incoming => _controller.stream;

  @override
  Stream<void> get onDisconnected => _disconnectController.stream;

  @override
  void send(String message) => _socket.add(message);

  /// Open a fresh socket to the same URL, swap it in, and resume delivering to
  /// [incoming]. The previously dropped socket is closed so no stale frames
  /// leak into the stream.
  @override
  Future<void> reconnect() async {
    final ws = await WebSocket.connect(_url);
    _socket = ws;
    _listen(ws);
    if (!_disconnectController.isClosed) {
      _disconnectController.sink.add(null);
    }
  }

  @override
  void close() {
    _socket.close();
    _controller.close();
    _disconnectController.close();
  }

  /// Wire [socket]'s data / done / error events into the stream.
  void _listen(WebSocket socket) {
    socket.listen(
      _onData,
      onDone: _onDone,
      onError: _onError,
      cancelOnError: true,
    );
  }

  void _onData(dynamic data) {
    // WebSocket text frames arrive as String; guard against binary frames.
    if (data is String && !_controller.isClosed) {
      _controller.sink.add(data);
    }
  }

  void _onDone() {
    if (!_disconnectController.isClosed) {
      _disconnectController.sink.add(null);
    }
  }

  void _onError(Object? error, StackTrace? stackTrace) {
    if (!_controller.isClosed) {
      _controller.addError(error ?? Object());
    }
    if (!_disconnectController.isClosed) {
      _disconnectController.sink.add(null);
    }
  }
}
