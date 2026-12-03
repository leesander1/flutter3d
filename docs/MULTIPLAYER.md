# Multiplayer

The engine has two ways to keep players in step. Both are built on the same
ECS `World`, so game code doesn't change when you switch between them.

| | Lockstep | Authoritative server |
|---|---|---|
| Who runs the game | Every client | The server; clients predict |
| What goes over the wire | Player commands | Commands up, snapshots down |
| Bandwidth | Tiny, and it doesn't grow with world size | Grows with the entities that change |
| Needs | A deterministic simulation | A `dart:io` host for the server |
| Good for | RTS, builders, turn-based games | Action games, games with untrusted clients |

## Deterministic lockstep

In lockstep, every client runs the whole simulation. Only commands travel
between players. A command is never run when it is made: it is scheduled for
a future tick, and every client runs it on that same tick.

```dart
class MyGame extends LockstepSimulation {
  MyGame() : super(ticksPerSecond: 20);

  @override
  void onCommand(ScheduledCommand command) {
    switch (command.data['type']) {
      case 'PLACE_BUILDING':
        placeBuilding(command.playerId, command.data['tileX'], command.data['tileZ']);
    }
  }
}

final sim = MyGame();
final net = LockstepNetworkSynchronizer(
  localPlayerId: 0,
  simulation: sim,
  networkLatencyBufferTicks: 4, // about 200 ms at 20 ticks a second
  transport: await WebSocketTransport.connect('wss://relay.example.com'),
);

// A player's tap becomes a command for tick (now + 4), everywhere.
net.broadcastLocalAction(type: 'PLACE_BUILDING', data: {'tileX': 3, 'tileZ': 2});
```

`Engine` runs the simulation from Flutter's frame callbacks at a fixed step,
however fast frames arrive:

```dart
Engine(simulation: sim).start(onRender: () => setState(() {}));
```

### Staying deterministic

Every client must reach the same state from the same commands. Inside the
simulation, avoid these:

- wall-clock time (`DateTime.now()`, `Stopwatch`): use the tick number;
- unseeded randomness: seed one `Random` per game and only use it in ticks;
- iterating over unordered collections: use `world.query`, which is ordered;
- anything driven by frame time: the systems see only the fixed step.

The physics engine steps in fixed ticks and is built for this, so rigid
bodies can live inside a lockstep game.

## Authoritative server

`AuthoritativeServer` runs the simulation on a `dart:io` host: a Dart
command-line program, a desktop app or a server. It ticks at a fixed rate,
takes clients' inputs, and sends every client the authoritative state after
each tick.

```dart
// server.dart (dart:io only)
final server = AuthoritativeServer(
  simulation: MyGame(),
  host: InternetAddress.anyIPv4, // the default is loopback only
);
final port = await server.start(); // binds a free port and returns it
print('listening on ws://0.0.0.0:$port');
```

Clients connect with `ServerClient`. It predicts the local player's inputs at
once, so controls feel instant, and rolls back to the server's state when a
snapshot arrives:

```dart
final client = ServerClient(simulation: MyGame());
await client.connect('ws://game.example.com:8080');
client.sendInput(type: 'MOVE', data: {'x': 1, 'z': 0});
```

If a client drops, it reconnects and sends back its session id, and the
server gives it the same player id. `saveState()` and `loadState()` let a
server restart, or hand the game to a new host, without ending the match.

The messages are plain JSON over WebSockets. The
[server protocol](PROTOCOL.md) documents every one, so a server written in
another language can take part.

## Snapshots and prediction

The pieces the server and client are built from are public. Use them for your
own netcode:

- `captureSnapshot(world, tick)` and `restoreSnapshot(world, snap)` save and
  restore the state of the world's entities.
- `SnapshotInterpolator` smooths remote entities between snapshots.
- `PredictionClient` applies local inputs at once and replays them on top of
  each authoritative snapshot.

## Transports

`NetworkTransport` carries strings between peers:

- `WebSocketTransport.connect(url)` opens a WebSocket. It works on `dart:io`
  and in the browser.
- `MockSocket` delivers messages in memory, for tests and for single-player
  games that share multiplayer code.

Write your own transport (WebRTC, a relay, Steam networking) by implementing
`send`, `incoming`, `onDisconnected`, `reconnect` and `close`.
