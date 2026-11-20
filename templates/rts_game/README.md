# RTS Game — flutter3d real-time-strategy template

A working, tested RTS you start from, the way Very Good CLI's Flame template
hands you a small real game. It is the base of the Polis city-builder with
its names made generic. The sample content (an Ancient Greek faction) is there
to be replaced.

Don't edit this folder to make a game. Generate a copy:

```bash
dart run tool/rts_template.dart create my_game --title "My Game" --prefix Dune
```

Run that from the engine checkout, with the Dart in your Flutter SDK. Options:
`--out <dir>`, `--org com.you`, `--platforms web,macos,ios,android`,
`--engine <path or git URL>`, `--no-flutter` (copy and rename only).

## What you get

| Area | File | What it does |
| --- | --- | --- |
| Rules data | `lib/src/content.dart` | Buildings, units, research, resources, terrain: plain const tables. **Start here.** |
| Simulation | `lib/src/sim.dart` | ECS components and systems: construction, harvesting, economy, population, movement and pathfinding, combat, garrisons, repair, upkeep, victory. Fixed-step and deterministic. |
| Commands | `lib/src/commands.dart` | Every player action as a serializable command, so solo, AI and network play share one path. |
| Lockstep | `lib/src/simulation.dart`, `lockstep.dart` | The sim wrapped in the engine's `LockstepSimulation`; host and guest match drivers. |
| AI | `lib/src/ai.dart` | A build-order and attack-wave opponent that plays under fog of war with the same commands as a player. |
| Fog of war | `lib/src/fog.dart` | Visible / explored / hidden per tile, per player. |
| Netcode | `lib/src/net.dart`, `lobby*.dart`, `rts_host.dart`, `relay/` | Authoritative host, lobby with room codes, and a small Go relay for live PvP. |
| Models | `lib/src/models.dart` | A code-only low-poly modeller and the sample model set. |
| Renderer | `lib/src/renderer.dart`, `fx.dart` | Isometric Canvas renderer: lit terrain, sprite-cached models, shadows, health bars, minimap, unit animation and particles. |
| GPU models | `lib/src/gpu_scene.dart` | Where there is a GPU device (Metal, Vulkan, WebGPU), buildings, units and scenery are drawn on it with a depth buffer and shadow-mapped shadows on the canvas ground (a shadow catcher), through an `IsoCamera` on the game's projection; without one the canvas draws everything. Switch Flutter GPU on in the app (`FLTEnableFlutterGPU` = true in the iOS and macOS `Info.plist`), or the canvas draws everything. |
| Screens | `lib/src/game.dart`, `ui.dart`, `app.dart` | Game screen, camera pan/zoom/rotate, selection, HUD, build / research / trade menus, mode select. |
| Sound | `lib/src/sound.dart`, `assets/sfx/` | Effect cues. |
| Save/load | `lib/src/net.dart` (`encodeRtsState` / `decodeRtsState`) | Whole-match snapshots, also used for network resync. |
| Tests | `test/` | 198 tests: rules, AI, fog, netcode, save/load, renderer, UI. |
| Benchmark | `tool/bench_sim.dart` | Times a 10-minute AI skirmish per system and prints a state checksum. |

## Making it your game

1. **Content** — edit `GameContent` in `content.dart`: rename and rebalance
   buildings and units, change costs, add research. Keep `BuildingKind` /
   `UnitKind` ids stable once you have saves or replays.
2. **Models** — each kind id maps to a model in `models.dart`. Replace the
   Greek set with your own `MeshBuilder` models.
3. **Rules** — a new mechanic is usually one component plus one `System` in
   `sim.dart`, a command in `commands.dart`, and a test.
4. **Look** — terrain and team colors are tables at the top of
   `renderer.dart`; the HUD is ordinary Flutter widgets in `ui.dart`.
5. **Multiplayer** — the relay defaults to `ws://localhost:8787/ws`. Build
   `relay/` (`go build`) and set your own address with
   `--dart-define=RTS_RELAY=wss://your.host/ws`.

Two rules keep multiplayer working: the simulation must stay deterministic
(no wall-clock time, no unseeded randomness, iterate with `world.query`), and
anything that changes game state goes through a command.

## Checks

```bash
flutter test
flutter analyze
flutter test tool/bench_sim.dart
```

## Keeping the template current (maintainers)

The template is generated from a Polis checkout; do not hand-edit generated
files here (this README and `.gitignore` are the exceptions):

```bash
dart run tool/rts_template.dart sync /path/to/polis
(cd templates/rts_game && flutter pub get && flutter test)
```
