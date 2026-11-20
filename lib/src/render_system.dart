/// Scene render traversal.
///
/// Walks the ECS world each frame and collects a flat draw list to hand to a
/// [DrawTarget] (a render device):
///
/// 1. frustum-culls entities carrying a [BoundingVolume] (via the `Visible`
///    component written by [FrustumCullingSystem]),
/// 2. resolves a model matrix from the entity's [Transform] (or the
///    `RigidBody.position`/`size` when the entity is a physics body),
/// 3. records a [DrawCommand] for every [MeshRender] entity (skipping any
///    marked [Hidden]), chaining [Parent] transforms and passing along the
///    entity's [Surface].
///
/// When [RenderSystem.cameraPosition] is set, each command carries a
/// [LightingUniforms] blob (world lights + camera/ambient/specular) so a GPU
/// device can bind real lighting uniforms instead of CPU-shaded colors.
///
/// The system is deliberately platform-agnostic: it only talks to the
/// [DrawTarget] seam, so the same traversal drives the GPU scene devices,
/// the canvas device and test recorders.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart'
    show Vector3, Vector4, Matrix4;

import 'ecs.dart';
import 'bsp_model.dart';
import 'frustum.dart';
import 'morph.dart' show MorphMesh;
import 'skinning.dart' show SkinnedMesh;
import 'instancing.dart';
import 'isometric.dart';
import 'lighting.dart';
import 'lod.dart';
import 'mesh.dart';
import 'model_loader.dart';
import 'surface.dart';
import 'transform.dart';
import 'physics.dart';

/// A resolved draw: the source [Mesh] plus the world transform/tint to apply.
///
/// Optionally carries a [LightingUniforms] blob so the GPU device can bind
/// real lighting uniforms (io `lit.vert`/`lit.frag`, webgpu WGSL) instead of
/// relying on CPU-side shaded colors. When [lighting] is null, the device
/// falls back to the existing unlit `position + color` path.
class DrawCommand {
  DrawCommand({
    required this.mesh,
    required this.model,
    required this.tint,
    required this.vertexCount,
    this.lighting,
    this.surface,
    this.instances,
    this.bsp,
    this.skin,
    this.morph,
  });

  final Mesh mesh;
  final Matrix4 model;
  final Vector4 tint;
  final int vertexCount;

  /// Optional GPU lighting uniforms (ambient/specular/camera + up to
  /// [kMaxLightsPerDraw] lights). Null = unlit draw.
  final LightingUniforms? lighting;

  /// Optional surface properties (shine, glow, layer, ...) from the entity's
  /// [Surface] component. Null = [Surface.standard].
  final Surface? surface;

  /// When set, [mesh] is drawn once per copy in it, each copy's transform
  /// applied before [model] and its tint multiplied into [tint].
  final InstancedMesh? instances;

  /// A skin a GPU device bends in its vertex shader ([mesh] is then the rest
  /// shape); null when the mesh is drawn as it is. A device that can't
  /// (the canvas device) uses [SkinnedMesh.deformed].
  final SkinnedMesh? skin;

  /// Morph targets a GPU device blends in its vertex shader ([mesh] is then
  /// the base shape; see [MorphMesh.onGpu]). Applied before [skin].
  final MorphMesh? morph;

  /// The shape the CPU paths (canvas device, picking) draw: blended, then
  /// bent, as the GPU would.
  Mesh get cpuMesh {
    final m = morph?.current ?? mesh;
    return skin?.deformed(m) ?? m;
  }

  /// Set for a depth-tree model: [mesh] is its triangles, and a canvas
  /// device draws them in the tree's exact back-to-front order.
  final BspMeshData? bsp;
}

/// The minimal seam a render traversal needs from a target. Kept as an
/// interface so tests can drive [RenderSystem] without a real GPU device.
abstract class DrawTarget {
  void drawCommands(List<DrawCommand> commands);

  /// Number of draw commands accepted by the last [drawCommands] call.
  int get lastDrawCount;
}

/// A batch's copies sorted into one batch per level of detail.
class _LodSplit {
  _LodSplit(this.lod);
  final LevelOfDetail lod;
  Int8List levels = Int8List(0);
  late final List<InstancedMesh?> parts = <InstancedMesh?>[
    for (final l in lod.levels) l.mesh == null ? null : InstancedMesh(l.mesh!),
  ];
  int batchVersion = -1;
}

final Expando<_LodSplit> _lodSplits = Expando<_LodSplit>('lodSplit');

/// Collects every [MeshRender] entity into a flat draw list.
class RenderSystem extends System {
  RenderSystem({required this.device});

  final DrawTarget device;
  final List<DrawCommand> _commands = <DrawCommand>[];

  /// The frustum used for culling this frame. Leave null to draw everything.
  Frustum? frustum;

  /// Camera position used to build per-draw GPU lighting uniforms. Null = no
  /// GPU lighting (commands carry no [DrawCommand.lighting]).
  Vector3? cameraPosition;

  /// Where distances for [LevelOfDetail] are measured from (the camera);
  /// [cameraPosition] when null. With neither, every entity draws its own
  /// mesh.
  Vector3? lodFrom;

  /// Multiplies every [LevelOfDetail] distance check: above 1 switches to
  /// simpler levels sooner (faster), below 1 later (finer).
  double lodBias = 1;

  /// Entities and copies not drawn last frame for being past their last
  /// level of detail.
  int get lodHiddenCount => _lodHidden;
  int _lodHidden = 0;

  /// Ambient factor baked into [DrawCommand.lighting] when GPU lighting is on.
  double ambient = 0.25;

  /// Phong specular strength baked into [DrawCommand.lighting].
  double specular = 0.2;

  /// The number of draw commands issued last frame (for diagnostics/tests).
  int get drawCount => _commands.length;

  /// The number of entities skipped by frustum culling last frame.
  int get culledCount => _culled;

  int _culled = 0;

  static final Vector4 _white = Vector4(1, 1, 1, 1);

  /// [batch]'s copies sorted by level for their distances from [eye]; the
  /// per-level batches are refilled only when a copy changes level.
  List<(Mesh, InstancedMesh)> _splitByLevel(InstancedMesh batch, LevelOfDetail lod, Matrix4 model, Vector3 eye) {
    var split = _lodSplits[batch];
    if (split == null || !identical(split.lod, lod)) split = _lodSplits[batch] = _LodSplit(lod);
    final n = batch.count;
    var changed = split.batchVersion != batch.version;
    if (split.levels.length != n) {
      split.levels = Int8List(n);
      changed = true;
    }
    final d = batch.data, m = model.storage;
    for (int i = 0; i < n; i++) {
      final o = i * kInstanceFloats;
      final x = d[o + 12], y = d[o + 13], z = d[o + 14];
      final wx = m[0] * x + m[4] * y + m[8] * z + m[12] - eye.x;
      final wy = m[1] * x + m[5] * y + m[9] * z + m[13] - eye.y;
      final wz = m[2] * x + m[6] * y + m[10] * z + m[14] - eye.z;
      final level = lod.levelFor(math.sqrt(wx * wx + wy * wy + wz * wz) * lodBias, split.levels[i]);
      if (level != split.levels[i]) {
        split.levels[i] = level;
        changed = true;
      }
    }
    if (changed) {
      for (final p in split.parts) {
        p?.clear();
      }
      for (int i = 0; i < n; i++) {
        final l = split.levels[i];
        final part = l < 0 ? null : split.parts[l];
        if (part != null) part.addCopyOf(batch, i);
      }
      split.batchVersion = batch.version;
    }
    final out = <(Mesh, InstancedMesh)>[];
    var drawn = 0;
    for (int l = 0; l < split.parts.length; l++) {
      final p = split.parts[l];
      if (p == null || p.count == 0) continue;
      out.add((p.mesh, p));
      drawn += p.count;
    }
    _lodHidden += n - drawn;
    return out;
  }

  @override
  void update(World world, double dt) {
    _commands.clear();
    _culled = 0;
    _lodHidden = 0;
    final eye = lodFrom ?? cameraPosition;

    final f = frustum;

    // One lighting blob for the whole frame: every draw shares the world's
    // lights, so gathering them per entity only made garbage.
    LightingUniforms? lighting;
    if (cameraPosition != null) {
      final lightList = _gatherLights(world);
      if (lightList.isNotEmpty) {
        lighting = LightingUniforms(
          lights: lightList,
          cameraPosition: cameraPosition,
          ambient: ambient,
          specular: specular,
        );
      }
    }

    for (final entity in world.query<MeshRender>()) {
      final render = world.componentOf<MeshRender>(entity);
      if (render == null) continue;
      if (world.componentOf<Hidden>(entity) != null) continue;

      final model = modelMatrixOf(world, entity);

      // Frustum-cull only entities that carry a bounding volume; anything
      // without one is assumed visible (matches FrustumCullingSystem). The
      // volume is in the entity's own space, so it moves, turns and scales
      // with the entity.
      final volume = world.componentOf<BoundingVolume>(entity);
      if (volume != null && f != null) {
        final center = model.transformed3(volume.center);
        final radius = volume.radius * model.getMaxScaleOnAxis();
        if (!f.intersectsSphere(center, radius)) {
          _culled++;
          continue;
        }
      }

      final skin = world.componentOf<SkinnedMesh>(entity);
      final morph = world.componentOf<MorphMesh>(entity);
      // The level for its distance (deforming meshes keep their own).
      var mesh = render.mesh;
      final lod = world.componentOf<LevelOfDetail>(entity);
      if (lod != null && eye != null && skin == null && morph == null) {
        lod.current = lod.levelFor(model.getTranslation().distanceTo(eye) * lodBias, lod.current);
        final level = lod.meshOf(lod.current);
        if (level == null) {
          _lodHidden++;
          continue;
        }
        mesh = level;
      }
      _commands.add(DrawCommand(
        mesh: mesh,
        model: model,
        tint: render.tint ?? _white,
        vertexCount: mesh.vertexCount,
        lighting: lighting,
        surface: world.componentOf<Surface>(entity),
        skin: skin != null && skin.onGpu ? skin : null,
        morph: morph != null && morph.onGpu ? morph : null,
      ));
    }

    // Depth-tree models.
    for (final entity in world.query<BspModelRender>()) {
      final render = world.componentOf<BspModelRender>(entity);
      if (render == null || world.componentOf<Hidden>(entity) != null) continue;
      final data = bspMeshOf(render.model, teamColor: render.teamColor);
      _commands.add(DrawCommand(
        mesh: data.mesh,
        model: modelMatrixOf(world, entity),
        tint: render.tint ?? _white,
        vertexCount: data.mesh.vertexCount,
        lighting: lighting,
        surface: world.componentOf<Surface>(entity),
        bsp: data,
      ));
    }

    // Instanced batches: one command each, however many copies.
    for (final entity in world.query<InstancedMesh>()) {
      final batch = world.componentOf<InstancedMesh>(entity);
      if (batch == null || batch.count == 0) continue;
      if (world.componentOf<Hidden>(entity) != null) continue;
      final model = modelMatrixOf(world, entity);
      final tint = world.componentOf<MeshRender>(entity)?.tint ?? _white;
      final surface = world.componentOf<Surface>(entity);
      final lod = world.componentOf<LevelOfDetail>(entity);
      if (lod != null && eye != null) {
        // One batch (and draw) per level, copy by copy.
        for (final (mesh, part) in _splitByLevel(batch, lod, model, eye)) {
          _commands.add(DrawCommand(
            mesh: mesh,
            model: model,
            tint: tint,
            vertexCount: mesh.vertexCount,
            lighting: lighting,
            surface: surface,
            instances: part,
          ));
        }
        continue;
      }
      _commands.add(DrawCommand(
        mesh: batch.mesh,
        model: model,
        tint: tint,
        vertexCount: batch.mesh.vertexCount,
        lighting: lighting,
        surface: surface,
        instances: batch,
      ));
    }

    // Always hand the list over, even empty: a device that keeps the last
    // list would otherwise go on drawing what is no longer there.
    device.drawCommands(_commands);
  }

  /// Collect the world's lights from any [LightingComponent] on its entities.
  List<Light> _gatherLights(World world) {
    final lightList = <Light>[];
    for (final e in world.query<LightingComponent>()) {
      final lc = world.componentOf<LightingComponent>(e);
      if (lc != null) lightList.addAll(lc.lights);
    }
    return lightList;
  }

  /// Compose a model matrix from [Transform] or a RigidBody, whichever the
  /// entity carries. Falls back to identity when neither is present.
  ///
  /// When the entity also carries an [IsoGridPosition], the grid tile is
  /// composed into the position — mirroring how [IsoGridSystem] projects
  /// (`world = grid.x + transform.x`, `grid.z + transform.z`) — so a placed
  /// building's mesh renders at its tile instead of the world origin.
  static Matrix4 modelMatrixOf(World world, int entity) {
    final local = _localMatrix(world, entity);
    // A [Parent] chains this entity under another one's transform, so a
    // wheel follows its car. The depth cap guards against a parent cycle.
    var parent = world.componentOf<Parent>(entity);
    var out = local;
    for (int depth = 0; parent != null && depth < 32; depth++) {
      out = _localMatrix(world, parent.entity).multiplied(out);
      parent = world.componentOf<Parent>(parent.entity);
    }
    return out;
  }

  static Matrix4 _localMatrix(World world, int entity) {
    final grid = world.componentOf<IsoGridPosition>(entity);
    final gridOffset = (grid == null)
        ? Vector3.zero()
        : Vector3(grid.x.toDouble(), 0.0, grid.z.toDouble());

    final transform = world.componentOf<Transform>(entity);
    if (transform != null) {
      return Matrix4.compose(
        transform.position + gridOffset,
        transform.rotation,
        transform.scale,
      );
    }

    // Physics bodies expose position/size without a Transform component.
    final body = world.componentOf<RigidBody>(entity);
    if (body != null) {
      return Matrix4.compose(
        body.position + gridOffset,
        body.rotation,
        body.size,
      );
    }

    return Matrix4.identity();
  }
}
