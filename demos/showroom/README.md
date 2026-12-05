# Showroom

![The showroom's models: fire engine, fighter jet, airplane, Carnival and Escalade](../../docs/media/showroom-lineup.png)

Vehicles built in code with flutter3d, on the engine's model bench
(`package:flutter3d_engine/bench.dart`): drag to orbit, pinch or scroll to zoom,
pick a model along the bottom, try its actions, and switch the lamps on and
off.

| Model | File | Actions |
| --- | --- | --- |
| Fire engine (custom-cab pumper) | `lib/src/fire_truck.dart` | warning lights flash |
| Fighter jet | `lib/src/fighter_jet.dart` | Fire missile, Afterburner on/off |
| High-wing light airplane | `lib/src/airplane.dart` | the propeller spins, strobes flash |
| 2026 Kia Carnival, Snow White Pearl | `lib/src/carnival.dart` | |
| 2025 Cadillac Escalade, matte black | `lib/src/escalade.dart` | |

![The fighter jet firing its missiles](../../docs/media/showroom-missiles.gif)

The models are built with the engine's modelling library
(`package:flutter3d_engine/modeling.dart`): lofted bodies, side-view extrusions,
airfoil wings, decals, beams and tubes, on the `Vehicle` base class. To add
one, write a `Model` or `Vehicle` subclass and list it in
`lib/src/garage.dart`. [docs/MODELING.md](../../docs/MODELING.md) is the
guide.

The bench's debug menu (the bug button) shows a wireframe, a 1 m grid with
axes, the triangle count and size, and which renderer is drawing. Hot
reload rebuilds the models from their code.

```bash
flutter run -d macos    # or -d chrome, or an iOS simulator
flutter test tool/preview_test.dart   # turnaround stills in build/preview
flutter test tool/export_test.dart    # a .glb of each model in build/export
```

For screenshots and recordings, `--dart-define=BENCH_CLEAN=true` hides the
controls (double-tap steps to the next model, a long press runs its first
action), `--dart-define=BENCH_MODEL=fighter_jet` opens on a model, and
`--dart-define=BENCH_ACTIONS=Afterburner on` runs actions at start.

On iOS and macOS the GPU device needs `FLTEnableFlutterGPU` (set in both
`Info.plist` files). Without it the view falls back to the canvas device.
