/// Platform-conditional authoritative-server runner.
///
/// Native (io) targets host a real in-process [AuthoritativeServer] +
/// [ServerClient] and render the server-confirmed game state. Web and other
/// targets have no `dart:io` server, so they get a stub screen that explains
/// the authoritative path is native-only (client-side prediction remains the
/// fallback there).
library;

export 'authoritative_sandbox_io.dart'
    if (dart.library.io) 'authoritative_sandbox_io.dart';
