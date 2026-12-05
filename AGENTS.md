# Notes for AI agents

- **Building 3D models:** read [docs/MODELING.md](docs/MODELING.md) first. It
  covers the conventions (metres; +y up, +z forward, +x left; origin on the
  ground), the `MeshBuilder` toolbox and the modelling library
  (`package:flutter3d_engine/modeling.dart`), how to pick a technique for a shape,
  materials, animation, budgets, checking your work in the showroom (hot
  reload, wireframe, grid, stats), exporting to glTF, and the pitfalls that
  have cost real debugging time.
- **Every model is a `Model`** (`package:flutter3d_engine/modeling.dart`), and every
  app lists its models in `lib/bench.dart` for the engine's model bench
  (`package:flutter3d_engine/bench.dart`): build and check a model there with
  `flutter run -t lib/bench.dart`, and the game uses the same class.
- **Worked examples:** `demos/showroom/lib/src/` (two cars, an airplane, a
  fire engine and a fighter jet with missiles, all built in code).
- **Shaders:** sources are in `shaders/*.frag`; rebuild the bundle with
  `sh shaders/build_bundle.sh`. The web device has WGSL twins in
  `lib/src/gpu_scene_device_web.dart`; keep both in step.
- **Engine tools:** use the Flutter SDK's `dart`, not an older system one.
