/// Platform-conditional authoritative-server runner facade.
///
/// The real [GameRunner] (see `game_runner_io.dart`) hosts an in-process
/// [AuthoritativeServer] that owns a deterministic [GameSimulation], joins a
/// [ServerClient] replica, relays inputs over the wire, and reconciles the
/// local view to authority — the live runner story from docs/PROTOCOL.md.
///
/// Because the authoritative server is a `dart:io` `HttpServer` + `WebSocket`,
/// only native (io) targets get it. Web and pure-Dart targets get a stub
/// [GameRunner] that runs a single local [GameSimulation] with client-side
/// prediction + rollback (`prediction.dart`) as the deterministic fallback.
library;

export 'game_runner_stub.dart'
    if (dart.library.io) 'game_runner_io.dart';
