/// Morph targets (blend shapes): a mesh that blends between shapes by
/// weight, as faces, muscles and squash-and-stretch are animated.
///
/// A [MorphMesh] holds a base mesh and, per target, how far each vertex
/// (and optionally its normal) moves at full weight. Its weights come from
/// a [MorphWeights] component on the same entity, or on [MorphMesh.weightsFrom]
/// (glTF puts the weights on the node, shared by all its primitives).
/// [MorphSystem] rebuilds the blended mesh only when the weights change and
/// puts it into the entity's `MeshRender`; on a skinned entity the
/// [SkinningSystem](skinning.dart) skins the blended mesh instead.
///
/// On the GPU devices the vertex shader blends up to [kMaxGpuMorphTargets]
/// targets at a time (the ones with weight); with more in play at once, and
/// on the canvas device, the blend runs on the CPU.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'ecs.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'skinning.dart' show SkinnedMesh;

/// Most morph targets the GPU devices blend at once (more with weight at
/// the same time fall back to the CPU blend for that frame).
const int kMaxGpuMorphTargets = 4;

/// One morph target: per-vertex offsets at full weight (x, y, z per vertex).
class MorphTarget {
  MorphTarget({this.positions, this.normals, this.name});

  /// Position offsets, three per vertex, or null for none.
  final Float32List? positions;

  /// Normal offsets, three per vertex, or null for none.
  final Float32List? normals;

  final String? name;
}

/// The current weight of each morph target (0 = base shape, 1 = target).
class MorphWeights implements Component {
  MorphWeights(List<double> initial) : values = List<double>.of(initial);

  /// One weight per target. Change them freely; [MorphSystem] notices.
  final List<double> values;
}

/// A mesh with morph targets.
class MorphMesh implements Component {
  MorphMesh({required this.base, required this.targets, this.weightsFrom});

  /// The mesh with every weight at 0.
  final Mesh base;
  final List<MorphTarget> targets;

  /// The entity whose [MorphWeights] drive this mesh (default: its own).
  final Entity? weightsFrom;

  /// The blended mesh at the latest weights [MorphSystem] saw (the base
  /// until it has run). Blended on demand while the GPU does the blending.
  Mesh get current {
    final w = _stale;
    if (w != null) {
      _current = blend(w);
      _stale = null;
    }
    return _current ?? base;
  }

  Mesh? _current;
  List<double>? _stale;
  int _hash = 0;
  bool _seen = false;

  /// Whether a GPU device blends this mesh this frame: the entity draws
  /// [base], and the vertex shader adds [gpuTargets] at [gpuWeights].
  bool onGpu = false;

  /// The targets the vertex shader blends (up to [kMaxGpuMorphTargets]),
  /// and their weights in the same order (unused slots weigh 0).
  List<int> gpuTargets = const <int>[];
  final Float32List gpuWeights = Float32List(kMaxGpuMorphTargets);

  /// Bumped whenever [gpuTargets] changes (the device re-uploads them).
  int targetsVersion = 0;

  /// Blend [base] and [targets] by [weights].
  Mesh blend(List<double> weights) {
    final n = base.vertexCount;
    final positions = Float32List.fromList(base.positionData);
    final explicit = base.normalData;
    final normals = explicit == null ? null : Float32List.fromList(explicit);
    var moved = false, normalsMoved = false;
    for (int t = 0; t < targets.length && t < weights.length; t++) {
      final w = weights[t];
      if (w == 0) continue;
      final dp = targets[t].positions;
      if (dp != null && dp.length >= n * 3) {
        moved = true;
        for (int i = 0; i < n * 3; i++) {
          positions[i] += w * dp[i];
        }
      }
      final dn = targets[t].normals;
      if (normals != null && dn != null && dn.length >= n * 3) {
        normalsMoved = true;
        for (int i = 0; i < n * 3; i++) {
          normals[i] += w * dn[i];
        }
      }
    }
    if (normals != null && normalsMoved) {
      for (int v = 0; v < n; v++) {
        final x = normals[v * 3], y = normals[v * 3 + 1], z = normals[v * 3 + 2];
        final len = math.sqrt(x * x + y * y + z * z);
        if (len > 1e-9) {
          normals[v * 3] = x / len;
          normals[v * 3 + 1] = y / len;
          normals[v * 3 + 2] = z / len;
        }
      }
    }
    return Mesh.flat(
      positions: positions,
      colors: base.colorData,
      indices: base.indexData,
      // Moved vertices without normal offsets need fresh normals.
      normals: normals != null && (normalsMoved || !moved) ? normals : null,
      uvs: base.uvData,
    );
  }
}

/// Blends every [MorphMesh] by its weights. Run it after whatever writes the
/// weights (a `NodeAnimationSystem`, or your code) and before skinning.
class MorphSystem extends System {
  /// Meshes rebuilt on the CPU by the last [update] (for diagnostics and
  /// tests).
  int rebuilt = 0;

  /// Blend on the CPU (true: every device can draw the result). When false
  /// the entity keeps the base mesh and a GPU device's vertex shader blends
  /// it ([MorphMesh.onGpu]), as long as at most [kMaxGpuMorphTargets]
  /// targets have weight. `Scene3DView` turns this off while a GPU device
  /// draws the scene.
  bool blendOnCpu = true;

  @override
  void update(World world, double dt) {
    rebuilt = 0;
    for (final e in world.query<MorphMesh>()) {
      final morph = world.componentOf<MorphMesh>(e)!;
      final weights = world.componentOf<MorphWeights>(morph.weightsFrom ?? e)?.values ?? const <double>[];
      final hash = Object.hashAll(weights);
      final changed = !morph._seen || hash != morph._hash;
      morph
        .._seen = true
        .._hash = hash;

      // The targets with weight, heaviest first.
      final live = <int>[
        for (int t = 0; t < morph.targets.length && t < weights.length; t++)
          if (weights[t] != 0) t,
      ];
      final gpu = !blendOnCpu && live.length <= kMaxGpuMorphTargets;
      morph.onGpu = gpu;
      if (gpu) {
        // Keep the uploaded set while it still covers every live target.
        if (!live.every(morph.gpuTargets.contains)) {
          morph
            ..gpuTargets = List<int>.unmodifiable(live)
            ..targetsVersion += 1;
        }
        for (int k = 0; k < kMaxGpuMorphTargets; k++) {
          morph.gpuWeights[k] = k < morph.gpuTargets.length ? weights[morph.gpuTargets[k]] : 0;
        }
        // The CPU blend, should anything ask for it (picking, the canvas).
        if (changed) morph._stale = List<double>.of(weights);
      } else if (changed || morph._stale != null) {
        morph
          .._current = morph.blend(weights)
          .._stale = null;
        rebuilt++;
      }
      // A skinned mesh is drawn by the skinning system.
      if (world.componentOf<SkinnedMesh>(e) != null) continue;
      final drawn = gpu ? morph.base : morph.current;
      final render = world.componentOf<MeshRender>(e);
      if (render == null) {
        world.addComponent(e, MeshRender(drawn));
      } else if (!identical(render.mesh, drawn)) {
        render.mesh = drawn;
      }
    }
  }
}
