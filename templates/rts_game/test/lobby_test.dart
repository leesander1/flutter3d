/// RTS Game lobby tests — create/join, seat assignment, reconnect, start, step.
///
/// M8: the [RtsLobby] host owns the authoritative sim + server, seats
/// replicas via [RtsLobby.join], starts the match, and steps the
/// authoritative sim (broadcasting snapshots to every seated replica).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/src/lobby.dart';
import 'package:rts_game/src/simulation.dart';

/// A transport that records every message it sends (so a test can assert the
/// lobby replied with LOBBY_JOINED / LOBBY_STARTED) and can deliver inbound
/// messages to a handler.
class _CaptureTransport implements f3d.NetworkTransport {
  final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];

  void Function(String)? onIncoming;

  @override
  Stream<String> get incoming async* {
    // The test drives inbound messages synchronously via [deliver].
  }

  @override
  Stream<void> get onDisconnected => const Stream<void>.empty();

  @override
  void send(String message) {
    final msg = jsonDecode(message) as Map<String, dynamic>;
    sent.add(msg);
    onIncoming?.call(message);
  }

  @override
  Future<void> reconnect() async {}

  @override
  void close() {}
}

void main() {
  test('create assigns a stable lobby id', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim);

    final id = lobby.create();

    expect(id, startsWith('lobby-'));
    expect(lobby.lobbyId, id);
    expect(lobby.seatCount, 0);
    expect(lobby.started, isFalse);
  });

  test('join seats a replica and replies LOBBY_JOINED', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim)..create();

    final seat = _CaptureTransport();
    final playerId = lobby.join(seat);

    expect(playerId, 0);
    expect(lobby.seatCount, 1);
    // The seat transport received a LOBBY_JOINED reply with its player id.
    final reply = seat.sent.firstWhere((m) => m['op'] == kOpLobbyJoined);
    expect(reply['playerId'], playerId);
    expect(reply['seatCount'], 1);
    expect(reply['sessionId'], isNotNull);
    expect(reply['started'], isFalse);
  });

  test('a second replica gets a distinct player id', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim)..create();

    final seatA = _CaptureTransport();
    final seatB = _CaptureTransport();
    final idA = lobby.join(seatA);
    final idB = lobby.join(seatB);

    expect(idA, 0);
    expect(idB, 1);
    expect(lobby.seatCount, 2);
  });

  test('reconnect reclaims the prior seat (same player id)', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim)..create();

    final seat1 = _CaptureTransport();
    final playerId = lobby.join(seat1);
    final sessionId = seat1.sent
        .firstWhere((m) => m['op'] == kOpLobbyJoined)['sessionId'] as int;

    // A dropped replica re-joins with its stable session id on a fresh socket.
    final seat2 = _CaptureTransport();
    final reclaimed = lobby.join(seat2, sessionId: sessionId);

    expect(reclaimed, playerId);
    expect(lobby.seatCount, 1); // no new seat allocated
    // The new transport got the LOBBY_JOINED reply too.
    final reply = seat2.sent.firstWhere((m) => m['op'] == kOpLobbyJoined);
    expect(reply['playerId'], playerId);
    expect(reply['sessionId'], sessionId);
  });

  test('start marks the lobby started, replies LOBBY_STARTED, and steps once',
      () async {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim)..create();
    final seat = _CaptureTransport();
    lobby.join(seat);

    expect(lobby.started, isFalse);
    expect(sim.currentTick, 0);

    lobby.start();

    expect(lobby.started, isTrue);
    // The seat got LOBBY_STARTED.
    seat.sent.firstWhere((m) => m['op'] == kOpLobbyStarted);
    // The authoritative sim advanced one tick (start steps once).
    expect(sim.currentTick, 1);
  });

  test('step after start advances the authoritative tick each call', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim)..create();
    lobby.join(_CaptureTransport());
    lobby.start();

    final tickAfterStart = sim.currentTick;

    lobby.step();
    expect(sim.currentTick, tickAfterStart + 1);

    lobby.step();
    expect(sim.currentTick, tickAfterStart + 2);
  });

  test('step is a no-op before start', () {
    final sim = RtsSimulation(ticksPerSecond: 20);
    final lobby = RtsLobby(simulation: sim)..create();

    expect(sim.currentTick, 0);
    lobby.step();
    expect(sim.currentTick, 0);
  });
}
