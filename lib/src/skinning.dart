/// Skinning — a skeleton's pose deforming a mesh.
///
/// A [SkinnedMesh] component binds a mesh to the joints of the entity's
/// skeleton: each vertex follows up to four joints by weight. Every tick
/// [SkinningSystem] reads the entity's [PoseComponent] (written by
/// [SkeletonAnimationSystem], or by your own code), works out where each
/// joint is, and swaps a deformed copy of the mesh into its `MeshRender`.
///
/// Skinning runs on the CPU, so it works with every render device; a mesh
/// is only rebuilt when its pose actually changed.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'animation.dart';
import 'ecs.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'morph.dart' show MorphMesh;

/// Most joints a skin may have to be bent on a GPU device (more are
/// deformed on the CPU). Bounded by the vertex stage's uniform space on
/// native backends (impellerc allows about 6 KB); keep the shaders' joint
/// arrays the same size.
const int kMaxGpuJoints = 80;

/// Binds a mesh to a skeleton.
class SkinnedMesh implements Component {
  SkinnedMesh({
    required this.mesh,
    required this.skeleton,
    required this.joints,
    required this.weights,
    this._inverseBind,
    this.offset,
    this.poseFrom,
  })  : assert(joints.length == mesh.vertexCount * 4),
        assert(weights.length == mesh.vertexCount * 4);

  /// The mesh in its rest (bind) pose.
  final Mesh mesh;
  final Skeleton skeleton;

  /// Four joint indices per vertex.
  final List<int> joints;

  /// Four weights per vertex, matching [joints]; each vertex's sum to 1.
  final List<double> weights;

  /// Applied after the joints (skeleton space to this entity's space), for a
  /// skeleton that hangs under other nodes, as in an imported model.
  final Matrix4? offset;

  /// Take the pose from this entity's [PoseComponent] instead of this
  /// entity's own, so several meshes can share one animated skeleton.
  final Entity? poseFrom;

  /// Weigh every vertex of [mesh] to the bones of [skeleton] nearest to it.
  ///
  /// A bone is the segment from a joint to its parent (in the rest pose). A
  /// vertex follows its nearest bone, blending with the next nearest where
  /// they are about equally close; [blend] is how wide that blend zone is as
  /// a share of the distance (0 = rigid pieces). Good enough for chains,
  /// limbs, flags and ropes built in code.
  factory SkinnedMesh.auto(Mesh mesh, Skeleton skeleton, {double blend = 0.5}) {
    final rest = restJointMatrices(skeleton);
    final at = <Vector3>[for (final m in rest) m.getTranslation()];
    final n = mesh.vertexCount;
    final joints = List<int>.filled(n * 4, 0);
    final weights = List<double>.filled(n * 4, 0);
    for (int v = 0; v < n; v++) {
      final p = mesh.positions[v];
      // Distance to each joint's bone (the joint's own point for a root).
      var best = -1, second = -1;
      var bestD = double.infinity, secondD = double.infinity;
      for (int j = 0; j < skeleton.jointCount; j++) {
        final parent = skeleton.joint(j).parentIndex;
        final d = parent < 0 ? p.distanceTo(at[j]) : _segmentDistance(p, at[parent], at[j]);
        // A bone moves with its parent joint, so it is the parent that the
        // vertex should follow.
        final owner = parent < 0 ? j : parent;
        if (d < bestD) {
          if (owner != best) {
            second = best;
            secondD = bestD;
          }
          best = owner;
          bestD = d;
        } else if (d < secondD && owner != best) {
          second = owner;
          secondD = d;
        }
      }
      var w = 1.0;
      if (second >= 0 && blend > 0 && secondD.isFinite) {
        // Equal distances share the vertex; a clearly nearer bone owns it.
        final ratio = bestD / math.max(secondD, 1e-9); // 0..1
        final t = ((ratio - (1 - blend)) / blend).clamp(0.0, 1.0);
        w = 1 - 0.5 * t;
      }
      joints[v * 4] = best;
      weights[v * 4] = w;
      if (w < 1 && second >= 0) {
        joints[v * 4 + 1] = second;
        weights[v * 4 + 1] = 1 - w;
      }
    }
    return SkinnedMesh(mesh: mesh, skeleton: skeleton, joints: joints, weights: weights);
  }

  // The pose the matrices were made from.
  int _poseHash = 0;
  Float32List? _matrices;
  List<Matrix4>? _inverseBind;

  /// The current skin matrix of each joint (16 floats each, column-major):
  /// rest shape to posed shape, in the mesh's space. Set by
  /// [SkinningSystem]; null before its first update.
  Float32List? get skinMatrices => _matrices;

  /// Bumped whenever [skinMatrices] change.
  int poseVersion = 0;

  /// Whether a GPU device bends this mesh this frame (the entity's
  /// `MeshRender` then holds the rest shape).
  bool onGpu = false;

  // The CPU-deformed mesh, and which pose and source it was made from.
  Mesh? _skinned;
  Mesh? _skinnedFrom;
  int _deformedVersion = -1;

  /// [source] (the rest shape, or its morphed blend) bent into the current
  /// pose on the CPU. Cached until the pose or the source changes.
  Mesh deformed(Mesh source) {
    final mats = _matrices;
    if (mats == null) return source;
    final done = _skinned;
    if (done != null && _deformedVersion == poseVersion && identical(_skinnedFrom, source)) return done;
    final sp = source.positionData, sn = source.normalDataOrComputed;
    final n = source.vertexCount;
    final outP = Float32List(n * 3), outN = Float32List(n * 3);
    for (int v = 0; v < n; v++) {
      final px = sp[v * 3], py = sp[v * 3 + 1], pz = sp[v * 3 + 2];
      final nx = sn[v * 3], ny = sn[v * 3 + 1], nz = sn[v * 3 + 2];
      var ox = 0.0, oy = 0.0, oz = 0.0, mx = 0.0, my = 0.0, mz = 0.0;
      for (int k = 0; k < 4; k++) {
        final w = weights[v * 4 + k];
        if (w <= 0) continue;
        final o = joints[v * 4 + k] * 16;
        ox += w * (mats[o] * px + mats[o + 4] * py + mats[o + 8] * pz + mats[o + 12]);
        oy += w * (mats[o + 1] * px + mats[o + 5] * py + mats[o + 9] * pz + mats[o + 13]);
        oz += w * (mats[o + 2] * px + mats[o + 6] * py + mats[o + 10] * pz + mats[o + 14]);
        mx += w * (mats[o] * nx + mats[o + 4] * ny + mats[o + 8] * nz);
        my += w * (mats[o + 1] * nx + mats[o + 5] * ny + mats[o + 9] * nz);
        mz += w * (mats[o + 2] * nx + mats[o + 6] * ny + mats[o + 10] * nz);
      }
      outP[v * 3] = ox;
      outP[v * 3 + 1] = oy;
      outP[v * 3 + 2] = oz;
      final len = math.sqrt(mx * mx + my * my + mz * mz);
      if (len > 1e-9) {
        outN[v * 3] = mx / len;
        outN[v * 3 + 1] = my / len;
        outN[v * 3 + 2] = mz / len;
      }
    }
    // Colours, UVs and indices don't change: share the source's arrays.
    final skinned = Mesh.flat(
        positions: outP, normals: outN, colors: source.colorData, indices: source.indexData, uvs: source.uvData);
    _skinned = skinned;
    _skinnedFrom = source;
    _deformedVersion = poseVersion;
    return skinned;
  }

  List<Matrix4> get _inverseBindMatrices => _inverseBind ??= <Matrix4>[
        for (final m in restJointMatrices(skeleton)) Matrix4.inverted(m),
      ];
}

double _segmentDistance(Vector3 p, Vector3 a, Vector3 b) {
  final ab = b - a;
  final len2 = ab.length2;
  if (len2 < 1e-12) return p.distanceTo(a);
  final t = ((p - a).dot(ab) / len2).clamp(0.0, 1.0);
  return p.distanceTo(a + ab * t);
}

/// Each joint's transform in the skeleton's own space, from local
/// [positions], [rotations] and (optionally) [scales]; parents may come
/// after their children.
List<Matrix4> jointMatrices(Skeleton skeleton, List<Vector3> positions, List<Quaternion> rotations,
    [List<Vector3>? scales]) {
  final n = skeleton.jointCount;
  final out = List<Matrix4?>.filled(n, null);
  final one = Vector3.all(1);
  Matrix4 at(int j, int depth) {
    final done = out[j];
    if (done != null) return done;
    final local = Matrix4.compose(positions[j], rotations[j], scales == null ? one : scales[j]);
    final parent = skeleton.joint(j).parentIndex;
    // The depth cap guards against a parent loop in bad data.
    final m = parent < 0 || depth > n ? local : at(parent, depth + 1).multiplied(local);
    return out[j] = m;
  }

  return <Matrix4>[for (int j = 0; j < n; j++) at(j, 0)];
}

/// [jointMatrices] for the skeleton's rest (bind) pose.
List<Matrix4> restJointMatrices(Skeleton skeleton) => jointMatrices(
    skeleton,
    <Vector3>[for (final j in skeleton.joints) j.bindPosition],
    <Quaternion>[for (final j in skeleton.joints) j.bindRotation],
    <Vector3>[for (final j in skeleton.joints) j.bindScale]);

/// Deforms every [SkinnedMesh] by its entity's [PoseComponent]. Run it after
/// whatever writes the pose.
class SkinningSystem extends System {
  /// Meshes rebuilt on the CPU by the last [update] (for diagnostics).
  int rebuilt = 0;

  /// Deform meshes here, on the CPU (every render device can draw them).
  /// When false, skins of at most [kMaxGpuJoints] joints are left in their
  /// rest shape and deformed by a GPU device's vertex shader instead; the
  /// draw carries the skin ([SkinnedMesh.onGpu]). `Scene3DView` turns this
  /// off while a GPU device draws the scene.
  bool deformOnCpu = true;

  @override
  void update(World world, double dt) {
    rebuilt = 0;
    for (final e in world.query<SkinnedMesh>()) {
      final skin = world.componentOf<SkinnedMesh>(e)!;
      final pose = world.componentOf<PoseComponent>(skin.poseFrom ?? e);
      final skeleton = skin.skeleton;
      final positions = pose?.positions ?? <Vector3>[for (final j in skeleton.joints) j.bindPosition];
      final rotations = pose?.rotations ?? <Quaternion>[for (final j in skeleton.joints) j.bindRotation];
      final scales = pose?.scales ?? <Vector3>[for (final j in skeleton.joints) j.bindScale];
      if (positions.length != skeleton.jointCount) continue;
      final gpu = !deformOnCpu && skeleton.jointCount <= kMaxGpuJoints;
      // A morphed mesh is skinned from its current blend of shapes (on the
      // GPU, from its base: the vertex shader blends, then bends). Bent on
      // the CPU, it is blended there first too.
      final morph = world.componentOf<MorphMesh>(e);
      if (morph != null && !gpu) morph.onGpu = false;
      final source = morph == null ? skin.mesh : (morph.onGpu ? morph.base : morph.current);

      var hash = 17;
      for (int j = 0; j < positions.length; j++) {
        final p = positions[j], q = rotations[j], sc = scales[j];
        hash = Object.hash(hash, p.x, p.y, p.z, q.x, q.y, q.z, q.w, Object.hash(sc.x, sc.y, sc.z));
      }
      if (skin._matrices == null || hash != skin._poseHash) {
        // Skin matrix per joint: where it is now, relative to where it was
        // when the mesh was bound.
        final now = jointMatrices(skeleton, positions, rotations, scales);
        final inverseBind = skin._inverseBindMatrices;
        final offset = skin.offset;
        final out = skin._matrices ??= Float32List(skeleton.jointCount * 16);
        for (int j = 0; j < now.length; j++) {
          final m = offset == null ? now[j].multiplied(inverseBind[j]) : offset.multiplied(now[j]).multiplied(inverseBind[j]);
          out.setRange(j * 16, j * 16 + 16, m.storage);
        }
        skin
          .._poseHash = hash
          ..poseVersion += 1;
      }

      skin.onGpu = gpu;
      final Mesh drawn;
      if (gpu) {
        drawn = source; // the vertex shader bends it
      } else {
        final before = skin._deformedVersion;
        drawn = skin.deformed(source);
        if (skin._deformedVersion != before) rebuilt++;
      }
      final render = world.componentOf<MeshRender>(e);
      if (render == null) {
        world.addComponent(e, MeshRender(drawn));
      } else if (!identical(render.mesh, drawn)) {
        render.mesh = drawn;
      }
    }
  }
}
