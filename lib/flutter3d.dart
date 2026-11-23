/// flutter3d — a from-scratch 3D game engine library for Flutter, built on
/// Flutter GPU.
///
/// Architecture (three layers):
/// 1. Render devices — [GpuSceneDevice] (depth-buffered: WebGPU on the web,
///    Flutter GPU on native) and [CanvasRenderDevice] (a Flutter canvas,
///    everywhere), both fed the same draw list.
/// 2. [Scene3D] + [World] — a scene and the ECS that organizes its content.
/// 3. [Engine] — the core game loop that ticks systems and redraws.
///
/// [Scene3DView] shows a [Scene3D] with the GPU device where the platform
/// has one and the canvas device otherwise. [MeshBuilder] makes models in
/// code; [loadGlb] and [loadObj] import them.
///
/// Rendering support adds [Frustum] culling, [SkeletonAnimationSystem]
/// (multi-clip blending), and [IsoProjectionMatrix] (2D isometric grid
/// projection).
///
/// Multiplayer determinism comes from [LockstepNetworkSynchronizer]: commands
/// are never run at generation time; they are scheduled into a future tick
/// (the Execution Target Tick) and executed simultaneously on all clients.
library;

export 'src/scene.dart';
export 'src/engine.dart';
export 'src/ecs.dart';
export 'src/network.dart';
export 'src/network_transport.dart';
export 'src/terrain.dart';
export 'src/economy.dart';
export 'src/frustum.dart';
export 'src/mesh.dart';
export 'src/mesh_builder.dart';
export 'src/bsp_model.dart';
export 'src/iso_model_painter.dart';
export 'src/surface.dart';
export 'src/image_texture.dart';
export 'src/texture_tools.dart';
export 'src/canvas_render_device.dart';
export 'src/orbit_camera.dart';
export 'src/scene3d.dart';
export 'src/gpu_scene_device.dart';
export 'src/picking.dart';
export 'src/motion.dart';
export 'src/instancing.dart';
export 'src/lod.dart';
export 'src/post_effects.dart';
export 'src/particles.dart';
export 'src/gltf_loader.dart';
export 'src/gltf_writer.dart';
export 'src/camera.dart';
export 'src/math.dart';
export 'src/transform.dart';
export 'src/animation.dart';
export 'src/skinning.dart';
export 'src/morph.dart';
export 'src/node_animation.dart';
export 'src/isometric.dart';
export 'src/input.dart';
export 'src/model_loader.dart';
export 'src/physics.dart';
export 'src/ui.dart';
export 'src/render_system.dart';
export 'src/lighting.dart';
export 'src/prediction.dart';
export 'src/authoritative_server.dart';
export 'src/save.dart';
export 'src/assets.dart';
export 'src/scripting.dart';
export 'src/spawner.dart';
export 'src/game.dart';
export 'src/game_runner.dart';
