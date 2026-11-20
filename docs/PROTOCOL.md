# flutter3d — Authoritative Server Wire Protocol

The messages between `AuthoritativeServer` (`dart:io`,
[`lib/src/authoritative_server_io.dart`](../lib/src/authoritative_server_io.dart))
and its clients (`ServerClient`, and the browser through the web
`NetworkTransport`). It reuses the lockstep client types
(`NetworkCommandPacket` in `lib/src/network.dart`, and `AuthoritySnapshot` /
`EntitySnapshot` in `lib/src/prediction.dart`) rather than a parallel format.

---

## 1. Message envelope

Every message is a single JSON object with an `op` discriminator. Text frames
only (the io `WebSocketTransport` already drops binary frames).

```json
{"op": "...", ...fields}
```

### Client → server

| op     | purpose                              | fields                                   |
|--------|---------------------------------------|------------------------------------------|
| `JOIN` | request an id + the current state     | `sessionId` (optional, on reconnect)      |
| `INPUT`| submit a local action for execution   | `tick`, `data` (see §3)                  |

### Server → client

| op      | purpose                                  | fields                                   |
|---------|-------------------------------------------|------------------------------------------|
| `HELLO` | reply to `JOIN`                           | `playerId`, `sessionId`, `tick`          |
| `SNAPSHOT`| authoritative world state at a tick   | `tick`, `entities` (see §4)              |

There is no server `CLOSE`; dropping the socket is the disconnect signal (the
existing `onDisconnected` / `reconnect` path already handles re-joining).

---

## 2. Tick authority model

The server owns **the single authoritative `LockstepSimulation`** (default
`ticksPerSecond = 20`). Clients are pure replicas:

- **Server loop** per tick `T`:
  1. Collect every `INPUT` received during tick `T` (or while `T` was the
     current tick).
  2. Register them for execution at `T+1` via `simulation.addCommandForTick`.
     Server-side execution happens on its own tick boundary, so the *server's*
     command queue is the source of truth — **no client-side latency buffer is
     needed** for correctness.
  3. `simulation.step()` → `T+1`.
  4. `captureSnapshot(simulation.world, T+1)` → broadcast `SNAPSHOT` to all
     connected clients.

- **Client side** keeps the existing responsiveness model:
  `PredictionClient.predictLocalAction` runs the input locally at the current
  tick (instant feedback), and the *same* input is sent to the server as an
  `INPUT`. When a `SNAPSHOT` arrives, the client reconciles via
  `rollbackTo(snapshot, tick)`: restore the authoritative pose, re-apply
  pending local inputs generated at `>= tick`, drop older ones. This is exactly
  the existing two-client test harness, with the server replacing the second
  client as the authority.

- **Why no client latency buffer:** with a server authority there is only one
  sim owner, so clients never need to agree on a *future* execution tick. The
  buffer's whole job (masking peer latency to keep sims identical) is replaced
  by the server ticking and pushing state. Local prediction covers the
  remaining latency.

---

## 3. `INPUT` packet (reuses `NetworkCommandPacket`)

The existing packet shape is unchanged — only its meaning shifts from
"broadcast to peers for a future tick" to "submit to the server for the next
tick":

```json
{"op":"INPUT", "tick": 12, "data": {"playerId": 0, "type": "PLACE_BUILDING", "x": 3, "z": 5}}
```

- `tick` = the client's *generated* tick, used by the client for prediction
  bookkeeping (which pending inputs to replay/keep on rollback). The server
  ignores it for scheduling — it executes on its own `T+1`.
- `data.playerId` is echoed for server-side attribution and for the client's
  own `PredictionClient` tagging.

---

## 4. `SNAPSHOT` packet (serializes `AuthoritySnapshot`)

`AuthoritySnapshot` is `{tick, entities: Map<int, EntitySnapshot>}`. `EntitySnapshot`
carries nullable `Vector3`/`Quaternion` clones. On the wire, encode each
component as a 3-element array (quaternion as `[x,y,z,w]`, matching
`vector_math`'s storage order):

```json
{"op":"SNAPSHOT", "tick": 21, "entities": {
  "5":  {"p": [1.0, 2.0, 3.0], "r": [0,0,0,1], "s": [1,1,1],
         "v": [0,0,-9.8], "av": [0,0,0]},
  "11": {"p": [0.5, 0.25, 0.0], "r": [0,0,0,1], "s": [1,1,1]}
}}
```

Keying rule (mirrors `captureSnapshot`): an entity is included only if it has a
`Transform` **or** a `RigidBody`. A component may be omitted if it is `null` on
that entity. On decode, `restoreSnapshot` writes back only fields the live
component carries (the existing `restoreSnapshot` already guards this).

---

## 5. JOIN / HELLO (session-stable identity)

- `JOIN` → server assigns the next free `playerId` (0,1,2,…) **and** an opaque
  `sessionId`, replies `HELLO` with both plus the *current* server tick, then
  immediately sends the latest `SNAPSHOT` so the new client starts from
  authority.
- A client keeps its `sessionId` for the life of the session and sends it back
  on every subsequent `JOIN`. When the server sees a `sessionId` whose prior
  socket has dropped, it **reclaims the same `playerId`** for that session, so
  a reconnect (or a host migration) keeps the client's stable identity instead
  of burning a fresh id.

### Reconnect

- On transport drop (`onDisconnected`), the client re-`JOIN`s with the same
  `sessionId`. The server reclaims the `playerId` and re-sends the latest
  `SNAPSHOT` (full state incl. `gameState` when present), so the replica
  reconciles to authority and resumes where it left off.

### Host migration

- The authoritative server can persist its whole session via `saveState()`
  (simulation state from `save.dart`, plus the player/session counters and the
  session→player map). A new host process calls `loadState()` on a fresh
  `LockstepSimulation` subclass, binds a new port, and serves the migrated
  session.
- Clients reconnect to the new host's URL and re-`JOIN` with the same
  `sessionId`; the migrated host reclaims each `playerId` and broadcasts
  `SNAPSHOT`s from the migrated authoritative world, so all replicas converge
  to the resumed session.

---

## 6. Implementation mapping

| protocol piece | existing code                                             |
|----------------|-----------------------------------------------------------|
| `INPUT`        | `NetworkCommandPacket.toJsonString()` + `op` wrapper       |
| `SNAPSHOT`     | `encodeSnapshot` / `decodeSnapshot` over `AuthoritySnapshot` |
| client reconcile| `PredictionClient.rollbackTo(snap, tick)`                 |
| disconnect     | `NetworkTransport.onDisconnected` / `reconnect`           |
| server sim     | `LockstepSimulation` + `World` + `captureSnapshot`        |
| session id     | `JOIN.sessionId` / `HELLO.sessionId`                      |
| host migration | `AuthoritativeServer.saveState()` / `loadState()`         |
