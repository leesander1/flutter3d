# Changelog

## 0.1.0

First release.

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
