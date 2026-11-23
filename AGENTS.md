# Notes for AI agents

- **Building 3D models:** read [docs/MODELING.md](docs/MODELING.md) first. It
  covers the conventions (metres; +y up, +z forward, +x left; origin on the
  ground), the `MeshBuilder` toolbox and the showroom's shape helpers, how to
  pick a technique for a shape, materials, animation, budgets, how to check
  your work, and the pitfalls that have cost real debugging time.
- **Worked examples:** `demos/showroom/lib/src/` (an airplane, a fire engine
  and two cars, all built in code).
- **Shaders:** sources are in `shaders/*.frag`; rebuild the bundle with
  `sh shaders/build_bundle.sh`. The web device has WGSL twins in
  `lib/src/gpu_scene_device_web.dart`; keep both in step.
- **Engine tools:** use the Flutter SDK's `dart`, not an older system one.
