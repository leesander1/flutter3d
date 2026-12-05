# flutter3d

A 3D game engine for Flutter, written from scratch in Dart. It has the
following parts:

- a scene and ECS;
- a depth-buffered GPU renderer (Flutter GPU on native, WebGPU in the
  browser) and a canvas renderer that runs everywhere;
- a rigid-body physics engine;
- glTF and OBJ import;
- a deterministic lockstep multiplayer layer.

No game assets are needed: every model in the demos below is built in code.

On pub.dev it is [`flutter3d_engine`](https://pub.dev/packages/flutter3d_engine)
(`flutter pub add flutter3d_engine`). The website, with live examples and the
guides, is <https://flutter3d.leesander.workers.dev>.

> **Status: 0.1.0, early release.** The API may still change between minor
> versions. See [docs/STATUS.md](docs/STATUS.md) for what is verified, on
> which platforms, and the known gaps.

![Gauge cluster and infotainment screen](docs/media/cockpit.png)

## Contents

- [Features](#features)
- [Demos and template](#demos-and-template)
- [Getting started](#getting-started)
- [Guide](#guide)
- [Documentation](#documentation)
- [Development](#development)
- [License](#license)

## Features

**Rendering**

- `Scene3D` and `Scene3DView`: a camera, lights, meshes and parenting.
  Picking, projection, tweens (`MotionSystem`) and particles are built in.
- `GpuSceneDevice` is depth-buffered and multisampled, using Flutter GPU
  (Metal, Vulkan) on native and WebGPU in the browser. It supports:
  - cascaded, soft-edged shadow maps;
  - normal, roughness, emissive and ambient-occlusion maps;
  - instancing;
  - GPU skinning (up to 80 joints) and GPU morph targets;
  - per-pass frustum culling.
- `CanvasRenderDevice` runs the same draw list on a Flutter canvas, so a
  scene still draws, and tests run, where there is no GPU.
- Post-processing (`PostEffects`): screen-space ambient occlusion, bloom,
  exposure and tone mapping (Reinhard, ACES), colour grading and a vignette.
- Level of detail (`LevelOfDetail`, with `simplifyMesh` to make the levels)
  and frustum culling.
- Isometric rendering:
  - `IsoProjectionMatrix` and `IsoCamera`;
  - `IsoModelPainter`, which draws depth-tree (`BspModel`) models on a
    canvas with inked edges, team colours, cached sprites and shadows.

**Models and animation**

- `MeshBuilder` builds models in code. It provides:
  - primitives: boxes, rounded boxes, spheres, cylinders, tori and wedges;
  - extrusions, lathes, grids, and transforms of the parts;
  - UVs and smooth or flat normals.
- glTF 2.0 (`loadGlb` / `loadGltf`) supports:
  - PBR texture maps with per-map transforms and wrap modes;
  - skins, joint and node animations, and morph targets;
  - sparse accessors, cameras, and meshopt compression;
  - external files through a `resolve` callback.
- The modelling library (`package:flutter3d_engine/modeling.dart`):
  - a `Model` base class for anything built in code, and `Vehicle` with
    wheels, suspension and lamps;
  - lofted bodies, side-view extrusions, airfoil wings, decals on curved
    surfaces, and beams and tubes between points;
  - actions (buttons a model offers, such as "Fire missile") and a
    per-frame `tick`.
- The model bench (`package:flutter3d_engine/bench.dart`): a turntable studio for
  any app's models, with hot-reload rebuilds, a wireframe, a 1 m grid and
  axes, triangle and size stats, and the renderer in use.
- glTF export (`exportGlb`), so models built in code open in Blender,
  three.js, Unity or Godot.
- Wavefront OBJ import (`loadObj`).
- Skeletal animation with multi-clip blending (`SkeletonAnimationSystem`).

**Physics.** A rigid-body engine ([docs/PHYSICS.md](docs/PHYSICS.md)):

- shapes: spheres, oriented boxes, capsules, convex hulls, static triangle
  meshes, and terrain;
- multi-point contacts and a sequential-impulse solver with warm starting;
- Coulomb friction and restitution;
- point, distance and hinge joints (with limits and motors);
- swept collision, a spatial-hash broad phase, collision layers, raycasts,
  and island sleeping.

The same inputs always give the same result.

**Game loop and multiplayer**

- `Engine` and `LockstepSimulation` run a fixed-timestep loop over the ECS
  (`World`, `Component`, `System`, and `World.query`).
- `LockstepNetworkSynchronizer` schedules each command into a future tick,
  so every client runs the same commands on the same tick.
- Networking (`NetworkTransport`):
  - transports: `dart:io` WebSocket, browser WebSocket, and an in-memory
    transport for tests;
  - an authoritative server, with client prediction and rollback
    ([docs/PROTOCOL.md](docs/PROTOCOL.md));
  - save/load of the whole state.

**Platforms.** iOS, macOS and the web (WebGPU) are verified. Android,
Windows and Linux haven't been run yet ([details](docs/STATUS.md#platforms)).

## Demos and template

### Gladiator cockpit ([`demos/gladiator_cluster`](demos/README.md))

A gauge cluster with a live 3D drive view, and an infotainment screen with
Vehicle, Off-Road and Trail pages. The truck is modelled in code in
[`lib/gladiator.dart`](demos/gladiator_cluster/lib/gladiator.dart).

| Drive view | Vehicle page (drag to orbit, tap a door) |
| --- | --- |
| ![The cluster's drive view](docs/media/drive.gif) | ![The truck on a turntable](docs/media/turntable.gif) |

| Doors and hardtop off | Off-road: live pitch and roll | Trail map |
| --- | --- | --- |
| ![Doors and top removed](docs/media/doors-off.png) | ![Off-road page](docs/media/offroad.png) | ![Trail map page](docs/media/trail.png) |

### Showroom ([`demos/showroom`](demos/showroom/README.md))

A turntable studio of vehicles built in code, on the engine's model bench:
a fire engine, a fighter jet, a light airplane, a 2026 Kia Carnival and a
2025 Cadillac Escalade. Drag to orbit, pinch to zoom, and try each model's
actions: the jet lights its afterburners and fires its missiles, and the
fire engine's warning lights flash.

![The showroom's models: fire engine, fighter jet, airplane, Carnival and Escalade](docs/media/showroom-lineup.png)

| The fighter jet firing its missiles | The bench's debug tools |
| --- | --- |
| ![The fighter jet, afterburners lit, firing missiles that trail smoke](docs/media/showroom-missiles.gif) | ![The fire engine on a 1 m grid with axes, triangle and size stats, and the renderer](docs/media/model-bench.png) |

Every app on the engine opens its own models on the same bench (`flutter
run -t lib/bench.dart`), so a model checked there behaves the same in the
game. [docs/MODELING.md](docs/MODELING.md) is the guide to building them,
for people and AI agents.

### Aurora ([`demos/aurora_web`](demos/README.md))

A scroll-driven 3D web page: one scene fixed behind ordinary scrolling
Flutter widgets, with the camera flying between set pieces as you scroll.

![Scrolling through the Aurora page](docs/media/aurora.gif)

These are texture maps on a plain rounded box: the cushions are a normal
map, the matte seams a roughness map and the glow an emissive map.

![Normal, roughness and emissive maps](docs/media/texture-maps.png)

### Sandbox ([`example/`](example/README.md))

A small build-and-economy game in one file, with these parts:

- picking;
- physics crates;
- tweens;
- a HUD made of ordinary Flutter widgets.

### RTS template ([`templates/rts_game`](templates/rts_game/README.md))

A tested real-time-strategy starter, with these parts:

- a lockstep simulation;
- an AI opponent and fog of war;
- a PvP relay;
- an isometric renderer with GPU models;
- a HUD.

To generate your own game from it:

```bash
dart run tool/rts_template.dart create my_game --title "My Game" --prefix Dune
```

To run a demo:

```bash
cd demos/gladiator_cluster && flutter run -d chrome
```

Pass `-d macos` instead to run it on macOS. The captures above were made in
headless Chrome with WebGPU.

## Getting started

### Requirements

- Flutter 3.47 or later (CI uses 3.50.0) and Dart 3.13 or later.

### Install

The package is `flutter3d_engine` on pub.dev:

```bash
flutter pub add flutter3d_engine
```

Then import it:

```dart
import 'package:flutter3d_engine/flutter3d.dart';
```

To work on the engine alongside your game, use a path dependency instead
(`flutter3d_engine: {path: ../flutter3d}`).

### Switch on Flutter GPU (iOS and macOS)

The GPU device needs Flutter GPU, which is opt-in. Add this to
`ios/Runner/Info.plist` and `macos/Runner/Info.plist`:

```xml
<key>FLTEnableFlutterGPU</key>
<true/>
```

Without it, `Scene3DView` falls back to the canvas device without any error.
`scene.drawnOnGpu` tells you which device drew the frame. In the browser,
WebGPU is used where the browser has it.

### A spinning cube

```dart
import 'package:flutter3d_engine/material.dart';

void main() => runApp(const MaterialApp(home: CubePage()));

class CubePage extends StatefulWidget {
  const CubePage({super.key});

  @override
  State<CubePage> createState() => _CubePageState();
}

class _CubePageState extends State<CubePage> {
  final scene = Scene3D(
    camera: Camera(position: Vector3(3, 2, 4), lookAt: Vector3.zero(), fovDegrees: 45),
    lights: [Light.directional(direction: Vector3(0.4, 1, 0.6))],
  );
  late final Entity cube;
  double angle = 0;

  @override
  void initState() {
    super.initState();
    final mesh = (MeshBuilder(color: Vector4(0.9, 0.4, 0.2, 1))
          ..box(Vector3.zero(), Vector3.all(1.2)))
        .build();
    cube = scene.add(mesh, surface: Surface(specular: 0.5, shininess: 40));
  }

  @override
  Widget build(BuildContext context) => Scene3DView(
        scene: scene,
        onFrame: (dt) {
          angle += dt;
          scene.setRotation(cube, Quaternion.axisAngle(Vector3(0, 1, 0), angle));
        },
      );
}
```

`package:flutter3d_engine/material.dart` gives you the Material widgets and the
engine in one import, without the name clashes between Flutter's and the
engine's `Matrix4` and `Transform`. Use `package:flutter3d_engine/widgets.dart` for
the widgets library only, or `package:flutter3d_engine/flutter3d.dart` for the
engine alone.

## Guide

The snippets below assume `import 'package:flutter3d_engine/flutter3d.dart';`.

### Models in code

```dart
final b = MeshBuilder(color: Vector4(0.8, 0.8, 0.85, 1));
b.box(Vector3(0, 0.5, 0), Vector3(2, 1, 1));
b.cylinder(Vector3(0, 1.5, 0), 0.3, 1.0, segments: 24);
b.sphere(Vector3(0, 2.3, 0), 0.4, color: Vector4(0.2, 0.5, 0.9, 1));
final mesh = b.build();
```

Whole models are `Model` classes (`package:flutter3d_engine/modeling.dart`) that
an app opens on the model bench and uses in its game; see
[docs/MODELING.md](docs/MODELING.md) for the toolbox, the workflow and the
pitfalls, and `demos/showroom` for worked examples.

### Loading a glTF model

```dart
final model = loadGlb(bytes); // Uint8List of a .glb file
final instance = scene.spawnGltf(model);
if (instance.animations.isNotEmpty) instance.play(instance.animations.first);
```

### Orbit camera and picking

```dart
final orbit = OrbitController(target: Vector3.zero(), distance: 10);

Scene3DView(
  scene: scene,
  orbit: orbit, // drag to orbit, scroll or pinch to zoom
  onPick: (hit) {
    if (hit != null) print('tapped entity ${hit.entity}');
  },
);
```

### Shadows and post-processing

These settings take effect on the GPU devices:

```dart
scene.device
  ..shadowMaps = true
  ..shadowCascades = 3
  ..postEffects = PostEffects(bloom: 0.6, toneMapping: ToneMapping.aces);
```

### Physics

```dart
final physics = PhysicsSystem(gravity: Vector3(0, -9.81, 0));
final world = World()..systems.add(physics);

final crate = world.spawn();
world.addComponent(crate, RigidBody(position: Vector3(0, 5, 0), size: Vector3.all(0.6)));

final ball = world.spawn();
world.addComponent(ball, RigidBody(position: Vector3(0.2, 8, 0), radius: 0.5, restitution: 0.6));

world.tick(1 / 60);

final hit = physics.raycast(world, Vector3(0, 10, 0), Vector3(0, -1, 0));
```

In a `Scene3D`, add the `PhysicsSystem` to `scene.world`. Give a body's
entity a `MeshRender`, and the mesh is drawn at the body's pose (`size`
scales it, so use a unit mesh). [docs/PHYSICS.md](docs/PHYSICS.md) covers shapes,
joints, friction, layers and collision events.

### Deterministic lockstep

Commands are never run when they are made. Each is scheduled into a future
tick and runs on that tick on every client:

```dart
final sim = LockstepSimulation(ticksPerSecond: 20);
final net = LockstepNetworkSynchronizer(
  localPlayerId: 0,
  simulation: sim,
  networkLatencyBufferTicks: 4, // about 200 ms at 20 ticks a second
);

net.broadcastLocalAction(type: 'PLACE_BUILDING', data: {'tileX': 3, 'tileZ': 2});
```

`Engine(simulation: sim).start(onRender: ...)` drives the simulation from
Flutter's frame callbacks with a fixed step. The game's systems must stay
deterministic, which rules out three things:

- wall-clock time;
- unseeded randomness;
- iterating over unordered collections (use `world.query`).

## Documentation

- [docs/GETTING_STARTED.md](docs/GETTING_STARTED.md): from an empty app to a
  lit, animated scene.
- [docs/RENDERING.md](docs/RENDERING.md): lights, surfaces, textures,
  shadows, fog, post effects, instancing and particles.
- [docs/ASSETS.md](docs/ASSETS.md): loading, animating and exporting glTF,
  OBJ and textures.
- [docs/MULTIPLAYER.md](docs/MULTIPLAYER.md): lockstep and the authoritative
  server.
- [docs/STATUS.md](docs/STATUS.md): what is verified, the known gaps, and
  what's next.
- [docs/MODELING.md](docs/MODELING.md): building 3D models in code (for
  people and AI agents), with worked examples in `demos/showroom`.
- [docs/PHYSICS.md](docs/PHYSICS.md): physics design and API.
- [docs/PROTOCOL.md](docs/PROTOCOL.md): the authoritative-server wire
  protocol.
- [CHANGELOG.md](CHANGELOG.md).
- The API docs are in the source. Run `dart doc` to build them.
- The website (landing page, these docs, live examples) is in
  [`site/`](site/README.md).

## Development

```bash
flutter pub get
flutter analyze --fatal-infos
flutter test
```

The engine has 338 tests in `test/`. They cover the following:

- physics;
- the ECS;
- glTF and meshopt;
- skinning and morphs;
- both render devices;
- instancing and LOD;
- post effects;
- lockstep, prediction and the authoritative server;
- save/load.

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs the
analyzer and tests for the engine, the example and the RTS template.

The native GPU device loads the compiled shader bundle
`shaders/scene.ipsb`. After editing `shaders/*.vert` or `shaders/*.frag`,
rebuild it with `shaders/build_bundle.sh`.

To print a render benchmark:

```bash
flutter test tool/bench_render_test.dart
```

## License

MIT. See [LICENSE](LICENSE).
