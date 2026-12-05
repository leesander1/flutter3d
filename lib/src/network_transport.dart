/// Platform-conditional network transport facade.
///
/// Exposes a single public API surface ([NetworkTransport],
/// [WebSocketTransport]) regardless of target:
/// * native (io) targets use the real `dart:io` `WebSocket` (`network_transport_io.dart`),
/// * web targets (dart2js and wasm) use the `package:web` / `dart:js_interop`
///   `WebSocket` (`network_transport_web.dart`),
/// * everything else (pure Dart tests) uses an in-memory stub
///   (`network_transport_stub.dart`) so tests can run without a socket server.
///
/// This keeps `package:flutter3d_engine/flutter3d.dart` compiling on every target
/// while still wiring real WebSockets on native and web builds.
library;

export 'network_transport_web.dart'
    if (dart.library.io) 'network_transport_io.dart'
    if (dart.library.js_interop) 'network_transport_web.dart'
    if (dart.library.js_util) 'network_transport_stub.dart';
