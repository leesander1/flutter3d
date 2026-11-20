/// Multiplayer Websocket Lockstep Synchronizer (mock network layer).
///
/// In a deterministic game you cannot run a command the moment it is generated
/// locally — you broadcast it to all players and wait until an agreed-upon
/// future tick (the **Execution Target Tick**) to run it simultaneously. This
/// hides network latency and keeps every client's simulation identical.
library;

import 'dart:async';
import 'dart:convert';

import 'engine.dart';

/// A serializable network command packet.
class NetworkCommandPacket {
  NetworkCommandPacket({
    required this.scheduledTick,
    required this.commandData,
  });

  /// The deterministic tick the receiver must execute this command on.
  final int scheduledTick;
  final Map<String, dynamic> commandData;

  /// Encode this packet as JSON for broadcast.
  String toJsonString() => jsonEncode(<String, dynamic>{
        'tick': scheduledTick,
        'data': commandData,
      });
}

/// A minimal transport abstraction for network commands.
///
/// [incoming] delivers raw JSON strings received from the network, and
/// [send] pushes a JSON string out to the network. [close] shuts the
/// connection down. Platform implementations live in
/// `network_transport_io.dart` / `network_transport_web.dart`; the in-memory
/// [MockSocket] here is the deterministic default for single-process tests.
///
/// A dropped connection is surfaced through [onDisconnected] and can be
/// re-established with [reconnect]; implementations attempt to open a fresh
/// connection and resume delivering to [incoming].
abstract class NetworkTransport {
  /// Raw JSON strings arriving from the network.
  Stream<String> get incoming;

  /// Emits a signal whenever the underlying connection drops (socket close or
  /// error). This fires at most once per dropped connection and is the signal
  /// a caller should use to decide when to call [reconnect].
  Stream<void> get onDisconnected;

  /// Send a raw JSON string out to the network.
  void send(String message);

  /// Attempt to re-establish a dropped connection.
  ///
  /// Returns once a fresh connection is up and [incoming] is delivering again.
  /// If the transport is already connected this is a no-op. Implementations
  /// should keep the command queue untouched so lockstep determinism is
  /// preserved across a reconnect.
  Future<void> reconnect();

  /// Close the underlying connection.
  void close();
}

/// An in-memory [NetworkTransport] used for deterministic testing and as the
/// default when no real transport is supplied.
///
/// Every message sent is immediately delivered back to [incoming], mirroring
/// a server that fans a broadcast command out to every connected client. The
/// connection can be dropped with [disconnect] and re-established with
/// [reconnect] so reconnection logic can be tested deterministically.
class MockSocket implements NetworkTransport {
  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final StreamController<void> _disconnectController =
      StreamController<void>.broadcast();
  bool _disconnected = false;

  @override
  Stream<String> get incoming => _controller.stream;

  @override
  Stream<void> get onDisconnected => _disconnectController.stream;

  @override
  void send(String message) {
    // A dropped connection silently discards outbound messages, matching a
    // socket that is no longer wired to the server.
    if (_disconnected) return;
    _controller.sink.add(message);
  }

  /// Simulate a dropped connection: emits on [onDisconnected] and stops
  /// delivering messages until [reconnect] is called.
  void disconnect() {
    _disconnected = true;
    _disconnectController.sink.add(null);
  }

  @override
  Future<void> reconnect() async {
    _disconnected = false;
  }

  @override
  void close() {
    _controller.close();
    _disconnectController.close();
  }
}

/// Coordinates inputs across players using a fixed network-latency buffer.
class LockstepNetworkSynchronizer {
  LockstepNetworkSynchronizer({
    required this.localPlayerId,
    required this.simulation,
    this.networkLatencyBufferTicks = 4,
    NetworkTransport? transport,
  }) : transport = transport ?? MockSocket() {
    // Listen for incoming network packets from all players.
    this.transport.incoming.listen(_onMessageReceived);
  }

  final int localPlayerId;
  final LockstepSimulation simulation;

  /// Adds a 4-tick (~200ms at 20 tps) buffer for connection latency.
  final int networkLatencyBufferTicks;

  /// The transport this synchronizer sends/receives commands over.
  final NetworkTransport transport;

  /// Re-establish the network connection after a disconnect.
  ///
  /// Delegates to the transport's [NetworkTransport.reconnect]. The
  /// tick-scheduled command queue lives on [simulation] and is never touched
  /// here, so a reconnect keeps the deterministic lockstep semantics intact.
  Future<void> reconnect() => transport.reconnect();

  /// 1. Client generates an input action locally.
  void broadcastLocalAction({
    required String type,
    required Map<String, dynamic> data,
  }) {
    // Schedule execution into the future to allow network travel time.
    final targetExecutionTick =
        simulation.currentTick + networkLatencyBufferTicks;

    final packet = NetworkCommandPacket(
      scheduledTick: targetExecutionTick,
      commandData: <String, dynamic>{
        'playerId': localPlayerId,
        'type': type,
        ...data,
      },
    );

    // Send out to the server / other clients over the transport.
    transport.send(packet.toJsonString());
  }

  /// 2. Network messages arrive at all clients identically.
  void _onMessageReceived(String rawJson) {
    final Map<String, dynamic> data = jsonDecode(rawJson) as Map<String, dynamic>;
    final int targetTick = data['tick'] as int;
    final Map<String, dynamic> cmd = data['data'] as Map<String, dynamic>;

    // Register the command into the deterministic queue at the identical tick.
    simulation.addCommandForTick(
      targetTick,
      ScheduledCommand(
        tick: targetTick,
        playerId: cmd['playerId'] as int,
        data: cmd,
      ),
    );
  }
}

/// Convenience builder for a PLACE_BUILDING command.
ScheduledCommand placeBuildingCommand({
  required int playerId,
  required int tileX,
  required int tileZ,
  required int buildingType,
  required int tick,
}) {
  return ScheduledCommand(
    tick: tick,
    playerId: playerId,
    data: <String, dynamic>{
      'type': 'PLACE_BUILDING',
      'buildingType': buildingType,
      'x': tileX,
      'z': tileZ,
    },
  );
}
