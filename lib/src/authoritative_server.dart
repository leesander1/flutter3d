/// Platform-conditional authoritative server facade.
///
/// The authoritative server is a `dart:io` `HttpServer` + `WebSocket`, so it
/// exists only on native (io) targets (see `authoritative_server_io.dart`).
/// Web and pure-Dart targets get no server type; client-side prediction +
/// rollback (in `prediction.dart`) remains the fallback for those targets.
library;

export 'authoritative_server_io.dart'
    if (dart.library.io) 'authoritative_server_io.dart';
