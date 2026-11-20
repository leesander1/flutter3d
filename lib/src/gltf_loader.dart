/// glTF 2.0 import — load `.glb` (or `.gltf` with embedded buffers) models.
///
/// Reads the node tree, triangle meshes (positions, normals, UVs, vertex
/// colors, indices) and the factors of each material (base color, metallic,
/// roughness, emissive, alpha mode, double-sided). Pure Dart: no IO beyond
/// the bytes you pass in, so it works on every target.
///
/// Base-color images embedded in the file are handed back as encoded bytes
/// ([GltfPrimitive.baseColorImage]); `decodeGltfTextures` (texture_tools.dart)
/// decodes them onto the surfaces.
///
/// Skins become [GltfSkin]s (a [Skeleton] plus inverse bind matrices).
/// Animations become [AnimationClip]s for skin joints (translation,
/// rotation and scale) and a [NodeClip] for everything else: whole nodes
/// moving, turning and scaling, and morph-target weights. Morph targets
/// themselves come with each primitive ([GltfPrimitive.morphTargets]).
/// `Scene3D.spawnGltf` wires all of it up so `play('Walk')` works.
///
/// A `.gltf` whose buffers or images are separate files: pass [resolve],
/// which gets each file's relative URI and returns its bytes (the loader
/// itself never touches the file system), e.g.
///
///     final model = loadGltf(text, resolve: (uri) => File('$dir/$uri').readAsBytesSync());
///
/// Cameras come back as [GltfModel.cameras]. Not read: Draco
/// compression.
///
///     final model = loadGlb(bytes);
///     scene.addGltf(model);
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'animation.dart';
import 'camera.dart';
import 'image_texture.dart' show TextureWrap;
import 'meshopt.dart';
import 'mesh.dart';
import 'morph.dart';
import 'node_animation.dart';
import 'surface.dart';

/// Returns the bytes of the external file at a glTF-relative [uri] (already
/// percent-decoded), or null when it is not available.
typedef GltfResolver = Uint8List? Function(String uri);

/// Thrown when the bytes are not a glTF this loader can read.
class GltfFormatException implements Exception {
  GltfFormatException(this.message);
  final String message;
  @override
  String toString() => 'GltfFormatException: $message';
}

/// One drawable piece of a node: a mesh and how its surface looks.
class GltfPrimitive {
  GltfPrimitive(this.mesh, this.surface, this.materialName,
      {this.joints,
      this.weights,
      this.morphTargets = const <MorphTarget>[],
      this.baseColorImage,
      this.normalImage,
      this.metallicRoughnessImage,
      this.emissiveImage,
      this.occlusionImage,
      this.imageWraps = const <(TextureWrap, TextureWrap)>[]});

  /// Each image's sampler wrap modes (u, v), in the order base color,
  /// normal, metallic-roughness, emissive, occlusion (empty: repeat).
  final List<(TextureWrap, TextureWrap)> imageWraps;

  /// The encoded (PNG / JPEG) base-color image of this primitive's material,
  /// or null. `decodeGltfTextures` turns it into [Surface.texture].
  final Uint8List? baseColorImage;

  /// The material's other embedded maps (encoded), or null each; see
  /// [Surface.normalMap], [Surface.roughnessMap], [Surface.emissiveMap].
  final Uint8List? normalImage, metallicRoughnessImage, emissiveImage;

  /// The material's encoded ambient-occlusion image (red channel), or
  /// null; see [Surface.occlusionMap]. Often the same image as
  /// [metallicRoughnessImage] (glTF's "ORM" packing).
  final Uint8List? occlusionImage;

  final Mesh mesh;
  final Surface surface;
  final String? materialName;

  /// Four joint indices (into the node's [GltfSkin.skeleton]) and four
  /// weights per vertex, when the mesh is skinned.
  final List<int>? joints;
  final List<double>? weights;

  /// Morph targets (blend shapes) of this primitive, in the mesh's order.
  final List<MorphTarget> morphTargets;
}

/// A node of the model's tree.
class GltfNode {
  GltfNode({
    required this.name,
    required this.parent,
    required this.position,
    required this.rotation,
    required this.scale,
    required this.primitives,
    this.skin,
    this.morphWeights = const <double>[],
  });

  /// Default morph-target weights of this node's mesh (empty for none).
  final List<double> morphWeights;

  final String? name;

  /// Index into [GltfModel.skins] when this node's mesh is skinned.
  final int? skin;

  /// Index of the parent in [GltfModel.nodes], or -1 for a root.
  final int parent;
  final Vector3 position;
  final Quaternion rotation;
  final Vector3 scale;
  final List<GltfPrimitive> primitives;
}

/// A skin: the joints a skinned mesh follows.
class GltfSkin {
  GltfSkin({
    required this.name,
    required this.joints,
    required this.skeleton,
    required this.inverseBind,
    required this.rootParent,
  });

  final String? name;

  /// The joint nodes, as indices into [GltfModel.nodes], in skeleton order.
  final List<int> joints;

  /// Joint hierarchy and rest pose (each joint's node transform).
  final Skeleton skeleton;
  final List<Matrix4> inverseBind;

  /// The node the skeleton's root hangs from (index into [GltfModel.nodes]),
  /// or -1 when the root joint is a scene root.
  final int rootParent;
}

/// An animation: one clip per skin whose joints it moves, plus the node
/// and morph-weight tracks of everything else it moves.
class GltfAnimation {
  GltfAnimation(this.name, this.clips, {NodeClip? nodes})
      : nodes = nodes ?? NodeClip(name: name, duration: 0);

  final String name;

  /// Clip by index into [GltfModel.skins].
  final Map<int, AnimationClip> clips;

  /// Tracks for nodes that are not skin joints, and morph weights, keyed by
  /// index into [GltfModel.nodes].
  final NodeClip nodes;
}

/// A loaded model: its nodes, parents before children.
/// A camera from a glTF file. It looks down its node's -z axis with +y up.
class GltfCamera {
  GltfCamera({
    required this.node,
    this.name,
    this.orthographic = false,
    this.yfov = 0.8,
    this.aspectRatio,
    this.znear = 0.1,
    this.zfar,
    this.xmag = 1,
    this.ymag = 1,
  });

  /// The node it sits on (index into [GltfModel.nodes]).
  final int node;
  final String? name;

  /// Orthographic (uses [xmag] / [ymag]) rather than perspective ([yfov]).
  final bool orthographic;

  /// Vertical field of view, radians (perspective).
  final double yfov;

  /// Width over height the file asks for, or null for the viewport's.
  final double? aspectRatio;
  final double znear;

  /// Far plane, or null for an infinite one.
  final double? zfar;

  /// Half the view's width and height (orthographic).
  final double xmag, ymag;

  /// An engine [Camera] where this one is in [model] (placed by its node's
  /// global transform, before any node animation). The engine's camera is
  /// perspective with +y up, so an orthographic camera comes back as a
  /// narrow perspective one far back along its axis, and a rolled camera
  /// loses its roll. A null [zfar] becomes 1000 times [znear].
  Camera cameraAt(GltfModel model, {Matrix4? placement}) {
    final g = placement == null ? model.globals[node] : placement.multiplied(model.globals[node]);
    final at = g.getTranslation();
    final forward = (g.transform3(Vector3(0, 0, -1)) - at)..normalize();
    final far = zfar ?? znear * 1000;
    if (!orthographic) {
      return Camera(position: at, lookAt: at + forward, fovDegrees: yfov * 180 / math.pi, near: znear, far: far);
    }
    // A 1-degree lens far enough back to frame ymag.
    const fov = 1.0;
    final back = ymag / math.tan(fov * math.pi / 360);
    final eye = at - forward * back;
    return Camera(position: eye, lookAt: at, fovDegrees: fov, near: back + znear, far: back + far);
  }
}

class GltfModel {
  GltfModel(this.nodes,
      {this.skins = const <GltfSkin>[],
      this.animations = const <GltfAnimation>[],
      this.cameras = const <GltfCamera>[]});

  final List<GltfNode> nodes;
  final List<GltfSkin> skins;
  final List<GltfAnimation> animations;

  /// The file's cameras, each on a node ([GltfCamera.cameraAt] makes an
  /// engine [Camera] from one).
  final List<GltfCamera> cameras;

  /// Each node's transform in model space (parents applied).
  late final List<Matrix4> globals = () {
    final out = <Matrix4>[];
    for (final n in nodes) {
      final local = Matrix4.compose(n.position, n.rotation, n.scale);
      out.add(n.parent < 0 ? local : out[n.parent].multiplied(local));
    }
    return out;
  }();

  int get triangleCount {
    var n = 0;
    for (final node in nodes) {
      for (final p in node.primitives) {
        n += (p.mesh.indices?.length ?? p.mesh.vertexCount) ~/ 3;
      }
    }
    return n;
  }
}

const int _glbMagic = 0x46546C67, _chunkJson = 0x4E4F534A, _chunkBin = 0x004E4942;

/// Load a binary `.glb`.
GltfModel loadGlb(Uint8List bytes, {GltfResolver? resolve}) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 20 || data.getUint32(0, Endian.little) != _glbMagic) {
    throw GltfFormatException('not a GLB file (bad magic)');
  }
  final version = data.getUint32(4, Endian.little);
  if (version != 2) throw GltfFormatException('glTF version $version is not supported');
  Map<String, dynamic>? json;
  Uint8List? bin;
  var o = 12;
  while (o + 8 <= bytes.length) {
    final len = data.getUint32(o, Endian.little);
    final type = data.getUint32(o + 4, Endian.little);
    final start = o + 8;
    if (start + len > bytes.length) throw GltfFormatException('truncated chunk');
    if (type == _chunkJson) {
      json = jsonDecode(utf8.decode(Uint8List.sublistView(bytes, start, start + len))) as Map<String, dynamic>;
    } else if (type == _chunkBin) {
      bin ??= Uint8List.sublistView(bytes, start, start + len);
    }
    o = start + len;
  }
  if (json == null) throw GltfFormatException('GLB has no JSON chunk');
  return _build(json, bin, resolve);
}

/// Load `.gltf` JSON text. Buffers and images may be embedded (base64 data
/// URIs) or separate files fetched through [resolve].
GltfModel loadGltf(String text, {GltfResolver? resolve}) =>
    _build(jsonDecode(text) as Map<String, dynamic>, null, resolve);

/// The bytes behind a glTF [uri]: an embedded data URI, or an external file
/// through [resolve] (null when it can't be had).
Uint8List? _uriBytes(String uri, GltfResolver? resolve) {
  if (uri.startsWith('data:')) return base64Decode(uri.substring(uri.indexOf(',') + 1));
  if (resolve == null) return null;
  String path;
  try {
    path = Uri.decodeFull(uri);
  } on ArgumentError {
    path = uri;
  }
  return resolve(path);
}

List<T> _list<T>(Object? v) => v == null ? <T>[] : (v as List<dynamic>).cast<T>();

GltfModel _build(Map<String, dynamic> json, Uint8List? bin, GltfResolver? resolve) {
  final required = _list<String>(json['extensionsRequired']);
  if (required.contains('KHR_draco_mesh_compression')) {
    throw GltfFormatException('Draco-compressed meshes are not supported: re-export without Draco '
        '(meshopt compression, e.g. gltfpack -cc, loads), or decompress the file with a glTF tool first');
  }
  // --- Buffers.
  final buffers = <Uint8List>[];
  final bufferDefs = _list<Map<String, dynamic>>(json['buffers']);
  bool isFallback(Map<String, dynamic> d) {
    final ext = d['extensions'] as Map<String, dynamic>?;
    final m = (ext?['KHR_meshopt_compression'] ?? ext?['EXT_meshopt_compression']) as Map<String, dynamic>?;
    return m?['fallback'] == true;
  }

  for (int i = 0; i < bufferDefs.length; i++) {
    final uri = bufferDefs[i]['uri'] as String?;
    if (uri == null) {
      // Only buffer 0 can be a .glb's binary chunk; a buffer with no data
      // otherwise is a placeholder for meshopt-compressed views.
      if (i == 0 && bin != null && !isFallback(bufferDefs[i])) {
        buffers.add(bin);
      } else {
        buffers.add(Uint8List(0));
      }
    } else if (isFallback(bufferDefs[i])) {
      buffers.add(Uint8List(0)); // never read: every view on it is compressed
    } else {
      final bytes = _uriBytes(uri, resolve);
      if (bytes == null) {
        throw GltfFormatException(resolve == null
            ? 'buffer "$uri" is a separate file: pass resolve to load it (or export as .glb)'
            : 'buffer "$uri" could not be resolved');
      }
      buffers.add(bytes);
    }
  }
  final views = _list<Map<String, dynamic>>(json['bufferViews']);
  final accessors = _list<Map<String, dynamic>>(json['accessors']);

  // Each buffer view's bytes and where they start: a meshopt-compressed
  // view is decompressed once into its own array.
  final viewCache = <int, (Uint8List, int)>{};
  (Uint8List, int) viewBytes(int viewIndex) => viewCache[viewIndex] ??= () {
        final view = views[viewIndex];
        final ext = view['extensions'] as Map<String, dynamic>?;
        final m = (ext?['KHR_meshopt_compression'] ?? ext?['EXT_meshopt_compression']) as Map<String, dynamic>?;
        if (m == null) {
          final bi = view['buffer'] as int;
          if (bi >= buffers.length) throw GltfFormatException('buffer view $viewIndex uses a missing buffer');
          final buffer = buffers[bi];
          if (buffer.isEmpty && (view['byteLength'] as int? ?? 0) > 0) {
            throw GltfFormatException('buffer view $viewIndex points at a buffer with no data');
          }
          return (buffer, view['byteOffset'] as int? ?? 0);
        }
        final bi = m['buffer'] as int;
        if (bi >= buffers.length) throw GltfFormatException('buffer view $viewIndex uses a missing buffer');
        final start = m['byteOffset'] as int? ?? 0;
        final length = m['byteLength'] as int;
        final source = buffers[bi];
        if (start + length > source.length) throw GltfFormatException('buffer view $viewIndex runs past its buffer');
        try {
          return (
            decodeMeshopt(Uint8List.sublistView(source, start, start + length),
                count: m['count'] as int,
                stride: m['byteStride'] as int,
                mode: m['mode'] as String,
                filter: m['filter'] as String? ?? 'NONE'),
            0
          );
        } on MeshoptFormatException catch (e) {
          throw GltfFormatException('buffer view $viewIndex: ${e.message}');
        }
      }();

  // Read accessor [index] as doubles, [width] components per element.
  // [count] elements of [width] components of [type], from buffer view
  // [viewIndex] at [offset] bytes in, as doubles.
  List<double> readView(int viewIndex, int offset, int count, int width, int type, bool normalized, int index) {
    final out = List<double>.filled(count * width, 0);
    if (viewIndex >= views.length) throw GltfFormatException('accessor $index uses a missing buffer view');
    final view = views[viewIndex];
    final (buffer, start) = viewBytes(viewIndex);
    final data = ByteData.sublistView(buffer);
    final base = start + offset;
    final size = switch (type) { 5120 || 5121 => 1, 5122 || 5123 => 2, 5125 || 5126 => 4, _ => 0 };
    if (size == 0) throw GltfFormatException('component type $type is not supported');
    final stride = view['byteStride'] as int? ?? size * width;
    if (count > 0 && base + (count - 1) * stride + size * width > buffer.length) {
      throw GltfFormatException('accessor $index runs past its buffer');
    }
    for (int i = 0; i < count; i++) {
      for (int c = 0; c < width; c++) {
        final at = base + i * stride + c * size;
        double v;
        switch (type) {
          case 5120:
            v = data.getInt8(at).toDouble();
            if (normalized) v = v < -127 ? -1 : v / 127;
          case 5121:
            v = data.getUint8(at).toDouble();
            if (normalized) v /= 255;
          case 5122:
            v = data.getInt16(at, Endian.little).toDouble();
            if (normalized) v = v < -32767 ? -1 : v / 32767;
          case 5123:
            v = data.getUint16(at, Endian.little).toDouble();
            if (normalized) v /= 65535;
          case 5125:
            v = data.getUint32(at, Endian.little).toDouble();
          default:
            v = data.getFloat32(at, Endian.little);
        }
        out[i * width + c] = v;
      }
    }
    return out;
  }

  // Read accessor [index] as doubles, [width] components per element,
  // applying sparse substitutions (common for morph targets).
  final readCache = <int, (List<double>, int)>{};
  (List<double>, int) read(int index) => readCache[index] ??= () {
        if (index < 0 || index >= accessors.length) throw GltfFormatException('accessor $index is missing');
        final a = accessors[index];
        final width = switch (a['type'] as String) {
          'SCALAR' => 1,
          'VEC2' => 2,
          'VEC3' => 3,
          'VEC4' => 4,
          'MAT4' => 16,
          final t => throw GltfFormatException('accessor type $t is not supported'),
        };
        final count = a['count'] as int;
        final type = a['componentType'] as int;
        final normalized = a['normalized'] as bool? ?? false;
        final viewIndex = a['bufferView'] as int?;
        final out = viewIndex == null
            ? List<double>.filled(count * width, 0) // all zeros unless sparse
            : readView(viewIndex, a['byteOffset'] as int? ?? 0, count, width, type, normalized, index);
        final sparse = a['sparse'] as Map<String, dynamic>?;
        if (sparse != null) {
          final n = sparse['count'] as int;
          final si = sparse['indices'] as Map<String, dynamic>;
          final sv = sparse['values'] as Map<String, dynamic>;
          final idx = readView(si['bufferView'] as int, si['byteOffset'] as int? ?? 0, n, 1,
              si['componentType'] as int, false, index);
          final vals = readView(sv['bufferView'] as int, sv['byteOffset'] as int? ?? 0, n, width, type, normalized, index);
          for (int k = 0; k < n; k++) {
            final at = idx[k].toInt();
            if (at < 0 || at >= count) throw GltfFormatException('accessor $index has a sparse index out of range');
            for (int c = 0; c < width; c++) {
              out[at * width + c] = vals[k * width + c];
            }
          }
        }
        return (out, width);
      }();

  // --- Images: encoded bytes, from a buffer view or a data URI.
  final imageDefs = _list<Map<String, dynamic>>(json['images']);
  final textureDefs = _list<Map<String, dynamic>>(json['textures']);
  final textureSamplers = _list<Map<String, dynamic>>(json['samplers']);
  final imageCache = <int, Uint8List?>{};
  Uint8List? imageAt(int index) => imageCache.putIfAbsent(index, () {
        if (index < 0 || index >= imageDefs.length) return null;
        final d = imageDefs[index];
        final viewIndex = d['bufferView'] as int?;
        if (viewIndex != null && viewIndex < views.length) {
          final (buffer, start) = viewBytes(viewIndex);
          return Uint8List.sublistView(buffer, start, start + (views[viewIndex]['byteLength'] as int));
        }
        final uri = d['uri'] as String?;
        return uri == null ? null : _uriBytes(uri, resolve);
      });

  // --- Materials.
  final materials = _list<Map<String, dynamic>>(json['materials']);
  (Vector4, Surface, String?, List<Uint8List?>, List<(TextureWrap, TextureWrap)>) material(int? index) {
    if (index == null || index >= materials.length) {
      return (Vector4(1, 1, 1, 1), Surface(), null, const <Uint8List?>[null, null, null, null, null],
          const <(TextureWrap, TextureWrap)>[]);
    }
    final m = materials[index];
    final pbr = m['pbrMetallicRoughness'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final c = _list<num>(pbr['baseColorFactor']);
    final color = c.length == 4
        ? Vector4(c[0].toDouble(), c[1].toDouble(), c[2].toDouble(), c[3].toDouble())
        : Vector4(1, 1, 1, 1);
    final metallic = (pbr['metallicFactor'] as num? ?? 1).toDouble();
    final roughness = (pbr['roughnessFactor'] as num? ?? 1).toDouble();
    final smooth = (1 - roughness).clamp(0.0, 1.0);
    final e = _list<num>(m['emissiveFactor']);
    final emissive = e.length == 3 ? e.fold<double>(0, (a, b) => a > b ? a : b.toDouble()) : 0.0;
    if ((m['alphaMode'] as String? ?? 'OPAQUE') == 'OPAQUE') color.w = 1;
    final surface = Surface(
      specular: 0.12 + 0.78 * smooth,
      shininess: 8 + 120 * smooth * smooth,
      reflectivity: smooth * (0.12 + 0.75 * metallic),
      emissive: emissive.clamp(0.0, 1.0),
      doubleSided: m['doubleSided'] as bool? ?? false,
      depthBias: color.w < 1 ? -0.02 : 0,
    );
    Uint8List? imageOf(Object? ref) {
      final tex = (ref as Map<String, dynamic>?)?['index'] as int?;
      if (tex == null || tex >= textureDefs.length) return null;
      final source = textureDefs[tex]['source'] as int?;
      return source == null ? null : imageAt(source);
    }

    final normalRef = m['normalTexture'] as Map<String, dynamic>?;
    if (normalRef != null) {
      surface.normalScale = (normalRef['scale'] as num? ?? 1).toDouble();
    }
    final occlusionRef = m['occlusionTexture'] as Map<String, dynamic>?;
    if (occlusionRef != null) {
      surface.occlusionStrength = (occlusionRef['strength'] as num? ?? 1).toDouble();
    }
    final refs = <Object?>[
      pbr['baseColorTexture'], normalRef, pbr['metallicRoughnessTexture'], m['emissiveTexture'], occlusionRef,
    ];
    final images = <Uint8List?>[for (final r in refs) imageOf(r)];
    // Each map's sampler wrap modes (repeat when it names none).
    TextureWrap wrapOf(Object? mode) => switch (mode) {
          33071 => TextureWrap.clamp,
          33648 => TextureWrap.mirror,
          _ => TextureWrap.repeat,
        };
    final wraps = <(TextureWrap, TextureWrap)>[
      for (final r in refs)
        () {
          final tex = (r as Map<String, dynamic>?)?['index'] as int?;
          final si = tex == null || tex >= textureDefs.length ? null : textureDefs[tex]['sampler'] as int?;
          final sampler = si == null || si >= textureSamplers.length ? null : textureSamplers[si];
          return (wrapOf(sampler?['wrapS']), wrapOf(sampler?['wrapT']));
        }(),
    ];
    // KHR_texture_transform, per map: the base color's is the surface's;
    // any other map whose transform differs keeps its own.
    UvTransform? transformOf(Object? ref) {
      final x = ((ref as Map<String, dynamic>?)?['extensions'] as Map<String, dynamic>?)?['KHR_texture_transform']
          as Map<String, dynamic>?;
      if (x == null) return null;
      final offset = _list<num>(x['offset']), scale = _list<num>(x['scale']);
      return UvTransform(
        offsetU: offset.length == 2 ? offset[0].toDouble() : 0,
        offsetV: offset.length == 2 ? offset[1].toDouble() : 0,
        scaleU: scale.length == 2 ? scale[0].toDouble() : 1,
        scaleV: scale.length == 2 ? scale[1].toDouble() : 1,
        rotation: (x['rotation'] as num? ?? 0).toDouble(),
      );
    }

    final baseUv = transformOf(refs[0]);
    if (baseUv != null) {
      surface
        ..uvOffsetU = baseUv.offsetU
        ..uvOffsetV = baseUv.offsetV
        ..uvScaleU = baseUv.scaleU
        ..uvScaleV = baseUv.scaleV
        ..uvRotation = baseUv.rotation;
    }
    UvTransform? own(Object? ref) {
      if (ref == null) return null;
      final t = transformOf(ref) ?? UvTransform();
      final same = t.offsetU == surface.uvOffsetU &&
          t.offsetV == surface.uvOffsetV &&
          t.scaleU == surface.uvScaleU &&
          t.scaleV == surface.uvScaleV &&
          t.rotation == surface.uvRotation;
      return same ? null : t;
    }

    surface
      ..normalUv = own(refs[1])
      ..roughnessUv = own(refs[2])
      ..emissiveUv = own(refs[3])
      ..occlusionUv = own(refs[4]);
    if (images[3] != null) {
      // glTF multiplies the emissive image by the factor; the scalar glow
      // would light the whole base color instead.
      surface
        ..emissiveMapStrength = emissive > 0 ? emissive : 1
        ..emissive = 0;
    }
    return (color, surface, m['name'] as String?, images, wraps);
  }

  // --- Meshes.
  final meshDefs = _list<Map<String, dynamic>>(json['meshes']);
  final meshCache = <int, List<GltfPrimitive>>{};
  List<GltfPrimitive> meshAt(int index) => meshCache[index] ??= () {
        final out = <GltfPrimitive>[];
        for (final prim in _list<Map<String, dynamic>>(meshDefs[index]['primitives'])) {
          if ((prim['mode'] as int? ?? 4) != 4) continue; // triangles only
          final attrs = prim['attributes'] as Map<String, dynamic>;
          final posIndex = attrs['POSITION'] as int?;
          if (posIndex == null) continue;
          final (pos, _) = read(posIndex);
          final n = pos.length ~/ 3;
          final (color, surface, name, images, wraps) = material(prim['material'] as int?);
          List<Vector3>? normals;
          if (attrs['NORMAL'] != null) {
            final (nr, _) = read(attrs['NORMAL'] as int);
            normals = <Vector3>[for (int i = 0; i < n; i++) Vector3(nr[i * 3], nr[i * 3 + 1], nr[i * 3 + 2])];
          }
          List<Vector2>? uvs;
          if (attrs['TEXCOORD_0'] != null) {
            final (uv, _) = read(attrs['TEXCOORD_0'] as int);
            uvs = <Vector2>[for (int i = 0; i < n; i++) Vector2(uv[i * 2], uv[i * 2 + 1])];
          }
          List<Vector4> colors;
          if (attrs['COLOR_0'] != null) {
            final (vc, w) = read(attrs['COLOR_0'] as int);
            colors = <Vector4>[
              for (int i = 0; i < n; i++)
                Vector4(vc[i * w] * color.x, vc[i * w + 1] * color.y, vc[i * w + 2] * color.z,
                    (w == 4 ? vc[i * w + 3] : 1) * color.w),
            ];
          } else {
            colors = List<Vector4>.filled(n, color);
          }
          List<int>? indices;
          if (prim['indices'] != null) {
            final (ix, _) = read(prim['indices'] as int);
            indices = <int>[for (final v in ix) v.toInt()];
            if (indices.any((i) => i < 0 || i >= n)) {
              throw GltfFormatException('mesh $index has an index outside its vertices');
            }
          }
          // Skinning: four joints and weights per vertex.
          List<int>? joints;
          List<double>? weights;
          if (attrs['JOINTS_0'] != null && attrs['WEIGHTS_0'] != null) {
            final (jv, jw) = read(attrs['JOINTS_0'] as int);
            final (wv, ww) = read(attrs['WEIGHTS_0'] as int);
            if (jw == 4 && ww == 4 && jv.length == n * 4 && wv.length == n * 4) {
              joints = <int>[for (final v in jv) v.toInt()];
              weights = List<double>.of(wv);
              for (int v = 0; v < n; v++) {
                final sum = weights[v * 4] + weights[v * 4 + 1] + weights[v * 4 + 2] + weights[v * 4 + 3];
                if (sum > 1e-9) {
                  for (int k = 0; k < 4; k++) {
                    weights[v * 4 + k] /= sum;
                  }
                } else {
                  weights[v * 4] = 1;
                }
              }
            }
          }
          // Morph targets: position (and normal) offsets per vertex.
          final targetNames = _list<String>(
              (meshDefs[index]['extras'] as Map<String, dynamic>?)?['targetNames']);
          final morphTargets = <MorphTarget>[];
          final targetDefs = _list<Map<String, dynamic>>(prim['targets']);
          for (int t = 0; t < targetDefs.length; t++) {
            Float32List? offsets(String key) {
              final acc = targetDefs[t][key] as int?;
              if (acc == null) return null;
              final (v, w) = read(acc);
              return w == 3 && v.length == n * 3 ? Float32List.fromList(v) : null;
            }

            morphTargets.add(MorphTarget(
              positions: offsets('POSITION'),
              normals: offsets('NORMAL'),
              name: t < targetNames.length ? targetNames[t] : null,
            ));
          }
          out.add(GltfPrimitive(
            Mesh(
              positions: <Vector3>[for (int i = 0; i < n; i++) Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2])],
              colors: colors,
              indices: indices,
              normals: normals,
              uvs: uvs,
            ),
            surface,
            name,
            joints: joints,
            weights: weights,
            morphTargets: morphTargets,
            baseColorImage: images[0],
            normalImage: images[1],
            metallicRoughnessImage: images[2],
            emissiveImage: images[3],
            occlusionImage: images[4],
            imageWraps: wraps,
          ));
        }
        return out;
      }();

  // --- Nodes, walked from the scene's roots so parents come first.
  final nodeDefs = _list<Map<String, dynamic>>(json['nodes']);
  final scenes = _list<Map<String, dynamic>>(json['scenes']);
  final roots = scenes.isEmpty
      ? <int>[for (int i = 0; i < nodeDefs.length; i++) i]
      : _list<int>(scenes[(json['scene'] as int? ?? 0).clamp(0, scenes.length - 1)]['nodes']);
  final out = <GltfNode>[];
  final seen = <int>{};
  final order = <int, int>{}; // glTF node index -> index in out
  void visit(int index, int parent) {
    if (index < 0 || index >= nodeDefs.length || !seen.add(index)) return;
    final d = nodeDefs[index];
    var position = Vector3.zero(), scale = Vector3.all(1);
    var rotation = Quaternion.identity();
    final matrix = _list<num>(d['matrix']);
    if (matrix.length == 16) {
      Matrix4.fromList(<double>[for (final v in matrix) v.toDouble()]).decompose(position, rotation, scale);
    } else {
      final t = _list<num>(d['translation']), r = _list<num>(d['rotation']), s = _list<num>(d['scale']);
      if (t.length == 3) position = Vector3(t[0].toDouble(), t[1].toDouble(), t[2].toDouble());
      if (r.length == 4) rotation = Quaternion(r[0].toDouble(), r[1].toDouble(), r[2].toDouble(), r[3].toDouble());
      if (s.length == 3) scale = Vector3(s[0].toDouble(), s[1].toDouble(), s[2].toDouble());
    }
    final meshIndex = d['mesh'] as int?;
    final primitives =
        meshIndex == null || meshIndex >= meshDefs.length ? <GltfPrimitive>[] : meshAt(meshIndex);
    // Default morph weights: the node's own, else the mesh's, else zeros.
    final targetCount = primitives.isEmpty ? 0 : primitives.first.morphTargets.length;
    var morphWeights = <double>[for (final w in _list<num>(d['weights'])) w.toDouble()];
    if (morphWeights.isEmpty && meshIndex != null && meshIndex < meshDefs.length) {
      morphWeights = <double>[for (final w in _list<num>(meshDefs[meshIndex]['weights'])) w.toDouble()];
    }
    if (morphWeights.length != targetCount) morphWeights = List<double>.filled(targetCount, 0);
    out.add(GltfNode(
      name: d['name'] as String?,
      parent: parent,
      position: position,
      rotation: rotation,
      scale: scale,
      primitives: primitives,
      skin: d['skin'] as int?,
      morphWeights: morphWeights,
    ));
    final self = out.length - 1;
    order[index] = self;
    for (final child in _list<int>(d['children'])) {
      visit(child, self);
    }
  }

  for (final r in roots) {
    visit(r, -1);
  }

  // --- Skins.
  final skins = <GltfSkin>[];
  for (final def in _list<Map<String, dynamic>>(json['skins'])) {
    final jointNodes = <int>[for (final j in _list<int>(def['joints'])) order[j] ?? -1];
    if (jointNodes.contains(-1)) {
      throw GltfFormatException('a skin uses a joint that is not in the scene');
    }
    final at = <int, int>{for (int k = 0; k < jointNodes.length; k++) jointNodes[k]: k};
    final joints = <Joint>[];
    var rootParent = -1;
    for (int k = 0; k < jointNodes.length; k++) {
      final node = out[jointNodes[k]];
      // The nearest ancestor that is also a joint of this skin.
      var p = node.parent, parentJoint = -1;
      while (p >= 0) {
        final j = at[p];
        if (j != null) {
          parentJoint = j;
          break;
        }
        p = out[p].parent;
      }
      if (parentJoint < 0 && rootParent < 0) rootParent = node.parent;
      joints.add(Joint(name: node.name ?? 'joint$k', parentIndex: parentJoint)
        ..bindPosition = node.position.clone()
        ..bindRotation = node.rotation.clone()
        ..bindScale = node.scale.clone());
    }
    final ibmIndex = def['inverseBindMatrices'] as int?;
    final inverseBind = <Matrix4>[];
    if (ibmIndex != null) {
      final (m, w) = read(ibmIndex);
      for (int k = 0; k < jointNodes.length; k++) {
        inverseBind.add(w == 16 && m.length >= (k + 1) * 16
            ? Matrix4.fromList(m.sublist(k * 16, k * 16 + 16))
            : Matrix4.identity());
      }
    } else {
      inverseBind.addAll(List<Matrix4>.generate(jointNodes.length, (_) => Matrix4.identity()));
    }
    skins.add(GltfSkin(
      name: def['name'] as String?,
      joints: jointNodes,
      skeleton: Skeleton(joints),
      inverseBind: inverseBind,
      rootParent: rootParent,
    ));
  }

  // --- Animations: skin joints become AnimationClips (one per skin);
  // other nodes and morph weights become the animation's NodeClip.
  final jointNodes = <int>{for (final sk in skins) ...sk.joints};
  final animations = <GltfAnimation>[];
  final animDefs = _list<Map<String, dynamic>>(json['animations']);
  for (int a = 0; a < animDefs.length; a++) {
    final def = animDefs[a];
    final name = def['name'] as String? ?? 'animation$a';
    final samplers = _list<Map<String, dynamic>>(def['samplers']);
    // Per node, per path: keyed values.
    final moves = <int, Map<String, KeyedVectors>>{};
    var duration = 0.0;
    for (final ch in _list<Map<String, dynamic>>(def['channels'])) {
      final target = ch['target'] as Map<String, dynamic>? ?? const <String, dynamic>{};
      final node = order[target['node'] as int? ?? -1];
      final path = target['path'] as String?;
      final si = ch['sampler'] as int?;
      if (node == null || path == null || si == null || si >= samplers.length) continue;
      final width = switch (path) {
        'translation' || 'scale' => 3,
        'rotation' => 4,
        'weights' => out[node].morphWeights.length,
        _ => 0,
      };
      if (width == 0) continue;
      final sampler = samplers[si];
      final (times, _) = read(sampler['input'] as int);
      var (values, _) = read(sampler['output'] as int);
      final mode = sampler['interpolation'] as String? ?? 'LINEAR';
      if (mode == 'CUBICSPLINE') {
        // In-tangent, value, out-tangent per key: keep the values.
        if (values.length < times.length * width * 3) continue;
        values = <double>[
          for (int k = 0; k < times.length; k++) ...values.sublist((k * 3 + 1) * width, (k * 3 + 2) * width),
        ];
      }
      if (times.isEmpty || values.length < times.length * width) continue;
      if (path == 'rotation') {
        // Keep each key on the same side as the one before (shortest turn).
        // (A copy: accessor data is cached and may be shared.)
        values = List<double>.of(values);
        for (int k = 1; k < times.length; k++) {
          var dot = 0.0;
          for (int c = 0; c < 4; c++) {
            dot += values[(k - 1) * 4 + c] * values[k * 4 + c];
          }
          if (dot < 0) {
            for (int c = 0; c < 4; c++) {
              values[k * 4 + c] = -values[k * 4 + c];
            }
          }
        }
      }
      duration = times.last > duration ? times.last : duration;
      (moves[node] ??= <String, KeyedVectors>{})[path] =
          KeyedVectors(List<double>.of(times), List<double>.of(values), width, step: mode == 'STEP');
    }

    // Skin joints.
    final clips = <int, AnimationClip>{};
    for (int sk = 0; sk < skins.length; sk++) {
      final skin = skins[sk];
      if (!skin.joints.any((j) => moves[j]?.keys.any((p) => p != 'weights') ?? false)) continue;
      final tracks = <JointTrack>[];
      for (int k = 0; k < skin.joints.length; k++) {
        final joint = skin.skeleton.joint(k);
        final m = moves[skin.joints[k]];
        final tr = m?['translation'], ro = m?['rotation'], sc = m?['scale'];
        if (tr == null && ro == null && sc == null) {
          tracks.add(JointTrack(<JointKeyframe>[
            JointKeyframe(
                time: 0,
                position: joint.bindPosition.clone(),
                rotation: joint.bindRotation.clone(),
                scale: joint.bindScale.clone()),
          ]));
          continue;
        }
        final times = <double>{...?tr?.times, ...?ro?.times, ...?sc?.times}.toList()..sort();
        final v3 = List<double>.filled(3, 0), v4 = List<double>.filled(4, 0);
        Vector3 vec(KeyedVectors? k, double t, Vector3 rest) {
          if (k == null) return rest.clone();
          k.sample(t, v3);
          return Vector3(v3[0], v3[1], v3[2]);
        }

        tracks.add(JointTrack(<JointKeyframe>[
          for (final t in times)
            JointKeyframe(
              time: t,
              position: vec(tr, t, joint.bindPosition),
              rotation: ro == null
                  ? joint.bindRotation.clone()
                  : (() {
                      ro.sample(t, v4);
                      return Quaternion(v4[0], v4[1], v4[2], v4[3]);
                    })(),
              scale: vec(sc, t, joint.bindScale),
            ),
        ]));
      }
      clips[sk] = AnimationClip(name: name, tracks: tracks, duration: duration, looping: true);
    }

    // Everything else: whole nodes, and morph weights on any node.
    final nodeTracks = <int, NodeTrack>{};
    final weightTracks = <int, KeyedVectors>{};
    moves.forEach((node, m) {
      final w = m['weights'];
      if (w != null) weightTracks[node] = w;
      if (jointNodes.contains(node)) return;
      if (m['translation'] == null && m['rotation'] == null && m['scale'] == null) return;
      nodeTracks[node] = NodeTrack(translation: m['translation'], rotation: m['rotation'], scale: m['scale']);
    });
    final nodeClip = NodeClip(name: name, duration: duration, tracks: nodeTracks, weights: weightTracks);
    if (clips.isNotEmpty || !nodeClip.isEmpty) {
      animations.add(GltfAnimation(name, clips, nodes: nodeClip));
    }
  }
  // --- Cameras, on the nodes that carry them.
  final cameraDefs = _list<Map<String, dynamic>>(json['cameras']);
  final cameras = <GltfCamera>[];
  for (final entry in order.entries) {
    final ci = nodeDefs[entry.key]['camera'] as int?;
    if (ci == null || ci >= cameraDefs.length) continue;
    final c = cameraDefs[ci];
    final persp = c['perspective'] as Map<String, dynamic>?;
    final ortho = c['orthographic'] as Map<String, dynamic>?;
    double? num_(Map<String, dynamic>? m, String k) => (m?[k] as num?)?.toDouble();
    cameras.add(GltfCamera(
      node: entry.value,
      name: c['name'] as String?,
      orthographic: (c['type'] as String?) == 'orthographic',
      yfov: num_(persp, 'yfov') ?? 0.8,
      aspectRatio: num_(persp, 'aspectRatio'),
      znear: num_(persp ?? ortho, 'znear') ?? 0.1,
      zfar: num_(persp ?? ortho, 'zfar'),
      xmag: num_(ortho, 'xmag') ?? 1,
      ymag: num_(ortho, 'ymag') ?? 1,
    ));
  }
  cameras.sort((a, b) => a.node.compareTo(b.node));

  return GltfModel(out, skins: skins, animations: animations, cameras: cameras);
}
