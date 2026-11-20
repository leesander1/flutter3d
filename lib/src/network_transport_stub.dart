/// Stub network transport for non-io / non-web targets (e.g. pure Dart tests).
///
/// Provides the same public API surface as the io/web transports but with an
/// in-memory loopback, so tests that exercise [NetworkTransport] logic can run
/// on any Dart target without a real socket server. It mirrors the semantics
/// of [MockSocket] in `network.dart`.
library;

import 'dart:async';

import 'network.dart' show NetworkTransport;

/// A stub [WebSocketTransport] that behaves like a loopback [MockSocket].
/// Provided so callers that construct `WebSocketTransport` compile on stub
/// targets; it never actually connects.
class WebSocketTransport implements NetworkTransport {
  WebSocketTransport._();

  /// Return an already-open loopback transport (no real connection).
  static Future<WebSocketTransport> connect(String url) async =>
      WebSocketTransport._();

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final StreamController<void> _disconnectController =
      StreamController<void>.broadcast();

  @override
  Stream<String> get incoming => _controller.stream;

  @override
  Stream<void> get onDisconnected => _disconnectController.stream;

  @override
  void send(String message) => _controller.sink.add(message);

  @override
  Future<void> reconnect() async {} // loopback never drops

  @override
  void close() {
    _controller.close();
    _disconnectController.close();
  }
}
