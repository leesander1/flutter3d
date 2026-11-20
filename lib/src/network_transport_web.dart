/// Web WebSocket transport (wasm-compatible).
///
/// Wraps the browser's native `WebSocket` (via `package:web` on top of
/// `dart:js_interop`) behind the [NetworkTransport] interface so the lockstep
/// synchronizer can send and receive JSON command packets over a real socket
/// in a browser build. This is the counterpart to `network_transport_io.dart`
/// and compiles on web targets for both dart2js and wasm.
///
/// Unlike the older `dart:html` API, `package:web` is wasm-compatible, which
/// removes the wasm dry-run incompatibility and the `deprecated_member_use`
/// / `avoid_web_libraries_in_flutter` lints.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'network.dart' show NetworkTransport;

/// A [NetworkTransport] backed by the browser's native WebSocket.
class WebSocketTransport implements NetworkTransport {
  WebSocketTransport._(this._socket) {
    _controller = StreamController<String>.broadcast();
    _disconnectController = StreamController<void>.broadcast();
    _listen(_socket);
  }

  /// Connect to [url] and return a [WebSocketTransport] once the socket opens.
  static Future<WebSocketTransport> connect(String url) async {
    final socket = web.WebSocket(url);
    final completer = Completer<WebSocketTransport>();
    web.EventStreamProviders.openEvent
        .forTarget(socket)
        .listen((Object? _) => completer.complete(WebSocketTransport._(socket).._url = url));
    return completer.future;
  }

  StreamController<String> _controller = StreamController<String>.broadcast();
  StreamController<void> _disconnectController =
      StreamController<void>.broadcast();
  web.WebSocket _socket;
  String _url = '';

  @override
  Stream<String> get incoming => _controller.stream;

  @override
  Stream<void> get onDisconnected => _disconnectController.stream;

  @override
  void send(String message) => _socket.send(message.toJS);

  /// Open a fresh browser WebSocket to [_url], swap it in, and resume
  /// delivering to [incoming]. The command queue is untouched, so lockstep
  /// determinism is preserved across a reconnect.
  @override
  Future<void> reconnect() async {
    final socket = web.WebSocket(_url);
    final completer = Completer<void>();
    web.EventStreamProviders.openEvent
        .forTarget(socket)
        .listen((Object? _) => completer.complete());
    await completer.future;
    _socket = socket;
    _listen(socket);
  }

  @override
  void close() {
    _socket.close();
    _controller.close();
    _disconnectController.close();
  }

  void _listen(web.WebSocket socket) {
    web.EventStreamProviders.messageEvent
        .forTarget(socket)
        .listen(_onMessage);
    web.EventStreamProviders.closeEvent
        .forTarget(socket)
        .listen((Object? _) => _disconnectController.sink.add(null));
    web.EventStreamProviders.errorEvent
        .forTarget(socket)
        .listen((Object? _) => _disconnectController.sink.add(null));
  }

  void _onMessage(web.MessageEvent event) {
    final data = event.data.dartify();
    if (data is String) {
      _controller.sink.add(data);
    }
  }
}
