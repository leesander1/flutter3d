# Changelog

## Unreleased

- **Cartoon shading.** `Surface.toonBands` lights a surface in flat steps
  (all the lamps banded together, the darkest step keeping 45% of the light)
  with even sky light, on the GPU, web and canvas devices.
- **Ink outlines.** `outlineShell` and `outlineSurface` (`modeling.dart`)
  give any mesh a solid outline with the inverted-hull trick, with no
  renderer support needed.
- **Showroom:** `Luna.cartoon`, Luna drawn like Luna World's 2D art.

## 0.1.0

First release, published as `flutter3d_engine`.

- **Scene.** `Scene3D` and `Scene3DView` provide:
  - a camera, lights, meshes and parenting;
  - picking and projection;
  - tweens (`MotionSystem`) and particles;
  - an orbit camera (`OrbitController`) and an isometric camera
    (`IsoCamera`).
- **Rendering.**
  - `GpuSceneDevice` (Flutter GPU on native, WebGPU on the web) supports:
    - a depth buffer and multisampling;
    - cascaded, soft-edged shadow maps;
    - normal, roughness, emissive and ambient-occlusion maps;
    - instancing;
    - GPU skinning and morph targets;
    - per-pass culling.
  - `CanvasRenderDevice` runs the same draw list on a Flutter canvas.
  - Post-processing (`PostEffects`): SSAO, bloom, tone mapping, grading and
    a vignette.
  - Level of detail (`LevelOfDetail`, `simplifyMesh`).
- **Models.**
  - `MeshBuilder` builds models in code.
  - glTF 2.0 (`loadGlb`, `loadGltf`) supports PBR maps, skins, animations,
    morph targets, cameras and meshopt.
  - OBJ import (`loadObj`).
- **Isometric.** `IsoProjectionMatrix` and `IsoModelPainter`, with
  `BspModel` depth-tree models for canvas renderers.
- **Physics.** A rigid-body engine:
  - shapes: boxes, spheres, capsules, convex hulls, static meshes and
    terrain;
  - an impulse solver with friction;
  - point, distance and hinge joints;
  - swept collision, layers, raycasts and sleeping.
- **Game loop and multiplayer.**
  - An ECS, `Engine`, and the deterministic `LockstepSimulation`.
  - `LockstepNetworkSynchronizer`, with WebSocket transports.
  - An authoritative server, and client prediction with rollback.
  - Save/load.
- **Extras.**
  - Two demos (`demos/`) and an example sandbox (`example/`).
  - An RTS game template (`templates/rts_game`, generated with
    `tool/rts_template.dart`).

- **Modelling library** (`package:flutter3d_engine/modeling.dart`): lofts,
  side-view extrusions, airfoil lifting surfaces, ellipsoid lofts, beams and
  tubes between points, decals and strip decals on curved surfaces, the
  `Vehicle` base class (wheels, lamps, a per-frame `tick`) and
  `measureModel` (triangles, meshes, size). Moved from the showroom demo.
- **glTF export**: `exportGlb` saves a scene, or part of one, as a `.glb`
  file with its node tree, vertex colours and materials;
  `subtreeOf` and `worldMatrixOf` walk the entity tree.
- **Pinch to zoom** in `Scene3DView` (two fingers or a trackpad pinch); one
  finger still orbits.
- **Depth-buffered stills:** `Scene3D.renderImage` (and
  `CanvasRenderDevice.renderImage`) draws a frame on the CPU with a depth
  buffer and the GPU devices' depth bias, so overlapping and intersecting
  surfaces come out right where the canvas device's triangle sort can't.
  `renderPreviews` uses it.
- **Docs:** `docs/MODELING.md`, a guide to building models in code.
