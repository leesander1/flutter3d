/// Flutter GPU scene device — the depth-buffered renderer behind
/// [Scene3DView] on native targets (macOS, iOS, Android, Windows, Linux
/// where Impeller and Flutter GPU are enabled).
///
/// The same passes as the WebGPU device (see gpu_scene_device_web.dart):
/// opaque geometry with depth writes, see-through geometry back to front,
/// stencil-guarded planar shadows, 4x multisampled where the backend allows.
/// The frame is presented as a `ui.Image` ([image]) that the view paints.
///
/// It needs Flutter GPU switched on in the app (`FLTEnableFlutterGPU` in the
/// macOS / iOS Info.plist, `--enable-flutter-gpu` elsewhere) and the engine's
/// shader bundle (`shaders/scene.ipsb`, built by `shaders/build_bundle.sh`).
/// Where either is missing [create] returns null and the view keeps using
/// the canvas device.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:vector_math/vector_math.dart' show Vector3, Vector4;

import 'canvas_render_device.dart';
import 'frustum.dart';
import 'gpu_scene_common.dart';
import 'image_texture.dart';
import 'instancing.dart';
import 'mesh.dart';
import 'post_effects.dart';
import 'render_system.dart';
import 'morph.dart' show MorphMesh;
import 'skinning.dart' show SkinnedMesh;
import 'surface.dart';

const String _bundle = 'packages/flutter3d_engine/shaders/scene.ipsb';
const int _vertexFloats = kSceneVertexFloats;

class _GpuMesh {
  _GpuMesh(this.view, this.vertexCount, this.seeThrough, this.center, this.radius);
  final gpu.BufferView view;
  final int vertexCount;
  final bool seeThrough;

  /// Local bounding sphere (for culling).
  final Vector3 center;
  final double radius;
}

class _Item {
  _Item(this.cmd, this.mesh, this.uniforms, this.key, this.mirrored, this.instances, this.count,
      [this.sphere]);
  final DrawCommand cmd;

  /// Where it draws, in world space (shadow casters, for cascade culling).
  final SceneSphere? sphere;
  final _GpuMesh mesh;
  final gpu.BufferView uniforms;
  final double key;
  final bool mirrored;

  /// Per-copy data and how many copies (one identity copy for a plain draw).
  final gpu.BufferView instances;
  final int count;

  /// A skinned draw's joint matrices and its joints and weights per vertex
  /// (null: the shared zero buffers, and the shader leaves it unbent).
  gpu.BufferView? skin, skinVerts;

  /// A morphed draw's target offsets per vertex (null: zeros).
  gpu.BufferView? morphVerts;
}

/// A morph's packed target offsets, for one set of targets.
class _GpuMorph {
  _GpuMorph(this.view, this.vertices, this.version);
  final gpu.BufferView view;
  final int vertices, version;
}

/// A skin's joints and weights per vertex, on the GPU.
class _GpuSkin {
  _GpuSkin(this.view, this.vertices);
  final gpu.BufferView view;
  final int vertices;
}

/// An [InstancedMesh]'s data on the GPU.
class _GpuInstances {
  _GpuInstances(this.buffer, this.capacity);
  final gpu.DeviceBuffer buffer;
  final int capacity;
  int version = -1;
}

class GpuSceneDevice {
  GpuSceneDevice._(this._context, this._vertex, this._fragment,
      this._shadowFragment, this._depthFragment, this._post)
      : _samples = _context.doesSupportOffscreenMSAA ? 4 : 1;

  final gpu.GpuContext _context;
  final gpu.Shader _vertex, _fragment, _shadowFragment, _depthFragment;
  final int _samples;

  /// The post-processing shaders by name (empty if the bundle lacks them).
  final Map<String, gpu.Shader> _post;

  static const gpu.VertexLayout _layout = gpu.VertexLayout(
    buffers: <gpu.VertexBuffer>[
      gpu.VertexBuffer(
        strideInBytes: _vertexFloats * 4,
        attributes: <gpu.VertexAttribute>[
          gpu.VertexAttribute(name: 'a_position', format: gpu.VertexFormat.float32x3),
          gpu.VertexAttribute(name: 'a_normal', format: gpu.VertexFormat.float32x3, offsetInBytes: 12),
          gpu.VertexAttribute(name: 'a_color', format: gpu.VertexFormat.float32x4, offsetInBytes: 24),
          gpu.VertexAttribute(name: 'a_uv', format: gpu.VertexFormat.float32x2, offsetInBytes: 40),
        ],
      ),
      // Per copy: a 4x4 transform and a tint (InstancedMesh).
      gpu.VertexBuffer(
        strideInBytes: kInstanceFloats * 4,
        stepMode: gpu.VertexStepMode.instance,
        attributes: <gpu.VertexAttribute>[
          gpu.VertexAttribute(name: 'i_m0', format: gpu.VertexFormat.float32x4),
          gpu.VertexAttribute(name: 'i_m1', format: gpu.VertexFormat.float32x4, offsetInBytes: 16),
          gpu.VertexAttribute(name: 'i_m2', format: gpu.VertexFormat.float32x4, offsetInBytes: 32),
          gpu.VertexAttribute(name: 'i_m3', format: gpu.VertexFormat.float32x4, offsetInBytes: 48),
          gpu.VertexAttribute(name: 'i_tint', format: gpu.VertexFormat.float32x4, offsetInBytes: 64),
        ],
      ),
      // Per vertex of a skinned draw: four joints and their weights.
      gpu.VertexBuffer(
        strideInBytes: kSceneSkinFloats * 4,
        attributes: <gpu.VertexAttribute>[
          gpu.VertexAttribute(name: 'a_joints', format: gpu.VertexFormat.float32x4),
          gpu.VertexAttribute(name: 'a_weights', format: gpu.VertexFormat.float32x4, offsetInBytes: 16),
        ],
      ),
      // Per vertex of a morphed draw: four targets' offsets as half floats.
      gpu.VertexBuffer(
        strideInBytes: kSceneMorphWords * 4,
        attributes: <gpu.VertexAttribute>[
          gpu.VertexAttribute(name: 'a_morph0', format: gpu.VertexFormat.uint32x4),
          gpu.VertexAttribute(name: 'a_morph1', format: gpu.VertexFormat.uint32x4, offsetInBytes: 16),
          gpu.VertexAttribute(name: 'a_morph2', format: gpu.VertexFormat.uint32x4, offsetInBytes: 32),
        ],
      ),
    ],
  );

  // GPU morphs: each MorphMesh's packed offsets, re-packed when its set of
  // targets changes; unmorphed draws read zeros.
  final Expando<_GpuMorph> _morphVerts = Expando<_GpuMorph>('sceneGpuMorph');
  gpu.BufferView? _zeroMorphVerts;

  gpu.BufferView _morphZeros(int vertices) {
    final bytes = vertices * kSceneMorphWords * 4;
    final z = _zeroMorphVerts;
    if (z != null && z.lengthInBytes >= bytes) return z;
    final size = (z == null ? 1024 * kSceneMorphWords * 4 : z.lengthInBytes * 2).clamp(bytes, 1 << 30);
    final b = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, size)..overwrite(ByteData(size));
    return _zeroMorphVerts = gpu.BufferView(b, offsetInBytes: 0, lengthInBytes: size);
  }

  gpu.BufferView _morphVertsOf(MorphMesh morph, int vertices) {
    var g = _morphVerts[morph];
    if (g == null || g.vertices != vertices || g.version != morph.targetsVersion) {
      final data = packSceneMorph(morph);
      final bytes = data.isEmpty ? 4 : data.lengthInBytes;
      final b = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, bytes);
      if (data.isNotEmpty) b.overwrite(ByteData.sublistView(data));
      g = _morphVerts[morph] =
          _GpuMorph(gpu.BufferView(b, offsetInBytes: 0, lengthInBytes: bytes), vertices, morph.targetsVersion);
    }
    return g.view;
  }

  // GPU skinning. Unskinned draws bind zeros (their draw block says not to
  // bend, so the values are never used, but every stage input needs a buffer).
  final Expando<_GpuSkin> _skinVerts = Expando<_GpuSkin>('sceneGpuSkin');
  gpu.BufferView? _zeroSkinVerts;
  late final gpu.BufferView _zeroSkin = () {
    final b = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, kSceneSkinBytes)
      ..overwrite(ByteData(kSceneSkinBytes));
    return gpu.BufferView(b, offsetInBytes: 0, lengthInBytes: kSceneSkinBytes);
  }();

  gpu.BufferView _zeros(int vertices) {
    final bytes = vertices * kSceneSkinFloats * 4;
    final z = _zeroSkinVerts;
    if (z != null && z.lengthInBytes >= bytes) return z;
    final size = (z == null ? 1024 * kSceneSkinFloats * 4 : z.lengthInBytes * 2).clamp(bytes, 1 << 30);
    final b = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, size)..overwrite(ByteData(size));
    return _zeroSkinVerts = gpu.BufferView(b, offsetInBytes: 0, lengthInBytes: size);
  }

  /// [cmd]'s skin's joints and weights (uploaded once per skin and mesh).
  gpu.BufferView _skinVertsOf(DrawCommand cmd, int vertices) {
    final skin = cmd.skin!;
    // Keyed by the weights list, so skins sharing one (several players
    // drawn from one mesh) share one upload.
    var g = _skinVerts[skin.weights];
    if (g == null || g.vertices != vertices) {
      final data = packSceneSkin(cmd.mesh, skin);
      final bytes = data.isEmpty ? 4 : data.lengthInBytes;
      final b = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, bytes);
      if (data.isNotEmpty) b.overwrite(ByteData.sublistView(data));
      g = _skinVerts[skin.weights] = _GpuSkin(gpu.BufferView(b, offsetInBytes: 0, lengthInBytes: bytes), vertices);
    }
    return g.view;
  }

  late final gpu.HostBuffer _host = _context.createHostBuffer(blockLengthInBytes: 4 << 20);

  /// [skin]'s joint matrices for this frame, padded to the block's size.
  /// Skins posed by one entity's pose on one skeleton (the layers of one
  /// character) have the same matrices, so they share one block.
  gpu.BufferView _skinMatrices(gpu.HostBuffer host, SkinnedMesh skin, Map<Object, gpu.BufferView> done) {
    final Object key = skin.poseFrom != null && skin.offset == null ? (skin.poseFrom!, skin.skeleton) : skin;
    return done[key] ??= () {
      final block = Float32List(kSceneSkinBytes ~/ 4);
      final m = skin.skinMatrices;
      if (m != null) block.setRange(0, m.length.clamp(0, block.length), m);
      return host.emplace(ByteData.sublistView(block));
    }();
  }

  final Expando<_GpuInstances> _instanceBuffers = Expando<_GpuInstances>('sceneGpuInstances');
  gpu.BufferView? _single;

  /// The per-copy buffer for [cmd] and the copy count, uploading an
  /// [InstancedMesh] again only when it changed.
  (gpu.BufferView, int) _instancesOf(DrawCommand cmd) {
    final batch = cmd.instances;
    if (batch == null) {
      var single = _single;
      if (single == null) {
        final buffer = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, kSingleInstance.lengthInBytes)
          ..overwrite(ByteData.sublistView(kSingleInstance));
        single = _single = gpu.BufferView(buffer, offsetInBytes: 0, lengthInBytes: kSingleInstance.lengthInBytes);
      }
      return (single, 1);
    }
    var buffers = _instanceBuffers[batch];
    final capacity = batch.data.length ~/ kInstanceFloats;
    if (buffers == null || buffers.capacity < batch.count) {
      buffers = _instanceBuffers[batch] = _GpuInstances(
          _context.createDeviceBuffer(gpu.StorageMode.hostVisible, capacity * kInstanceFloats * 4), capacity);
    }
    if (buffers.version != batch.version) {
      buffers.buffer.overwrite(ByteData.sublistView(batch.data, 0, batch.count * kInstanceFloats));
      buffers.version = batch.version;
    }
    return (
      gpu.BufferView(buffers.buffer, offsetInBytes: 0, lengthInBytes: batch.count * kInstanceFloats * 4),
      batch.count
    );
  }

  late final gpu.RenderPipeline _pipeline =
      _context.createRenderPipeline(_vertex, _fragment, vertexLayout: _layout);
  late final gpu.RenderPipeline _shadowPipeline =
      _context.createRenderPipeline(_vertex, _shadowFragment, vertexLayout: _layout);

  late final gpu.RenderPipeline _depthPipeline =
      _context.createRenderPipeline(_vertex, _depthFragment, vertexLayout: _layout);

  // Shadow map: depth as the light sees it, in a one-channel float texture.
  // With cascades, one map per cascade side by side in one atlas.
  gpu.Texture? _shadowColor, _shadowDepth;
  int _shadowSize = 0, _shadowCount = 0;
  final Float32List _lightFrameData = Float32List(kSceneFrameFloats);

  void _ensureShadowMap(int size, int count) {
    if (size == _shadowSize && count == _shadowCount && _shadowColor != null) return;
    _shadowSize = size;
    _shadowCount = count;
    _shadowColor = _context.createTexture(gpu.StorageMode.devicePrivate, size * count, size,
        format: gpu.PixelFormat.r32Float);
    _shadowDepth = _context.createTexture(gpu.StorageMode.deviceTransient, size * count, size,
        format: _context.defaultDepthStencilFormat);
  }

  gpu.GpuImageSurface? _surface;
  gpu.Texture? _color, _depth;
  int _width = 0, _height = 0;
  final Expando<_GpuMesh> _meshes = Expando<_GpuMesh>('sceneGpuMesh');
  final Float32List _frameData = Float32List(kSceneFrameFloats);
  bool _dead = false;

  /// Triangles submitted by the last [render] (shadow copies not counted).
  int trianglesDrawn = 0;

  /// Draws skipped by the last [render] for being off screen (shadow
  /// casters among them still go into the shadow map).
  int drawsCulled = 0;

  /// Copies of instanced batches skipped by the last [render] for being off
  /// screen (they still cast shadows).
  int copiesCulled = 0;

  final Expando<_GpuInstances> _visibleBuffers = Expando<_GpuInstances>('sceneGpuVisible');

  /// [v]'s packed copies on the GPU, uploaded when they change.
  gpu.BufferView _visibleBufferOf(SceneVisibleCopies v) {
    var b = _visibleBuffers[v];
    final capacity = v.data.length ~/ kInstanceFloats;
    if (b == null || b.capacity < v.count) {
      b = _visibleBuffers[v] =
          _GpuInstances(_context.createDeviceBuffer(gpu.StorageMode.hostVisible, capacity * kInstanceFloats * 4), capacity);
    }
    if (b.version != v.version) {
      b.buffer.overwrite(ByteData.sublistView(v.data, 0, v.count * kInstanceFloats));
      b.version = v.version;
    }
    return gpu.BufferView(b.buffer, offsetInBytes: 0, lengthInBytes: v.count * kInstanceFloats * 4);
  }

  /// Native targets may have Flutter GPU; [create] finds out.
  static bool get isSupported => true;

  /// The frame comes back as an [image]; no HTML canvas is involved.
  static bool get usesHtmlCanvas => false;

  /// Create the device, or null when Flutter GPU or the shader bundle is
  /// not available (tests, Impeller off, Flutter GPU not enabled).
  static Future<GpuSceneDevice?> create([Object? canvasElement]) async {
    try {
      final context = gpu.gpuContext;
      final library = await gpu.ShaderLibrary.fromAsset(_bundle);
      final vertex = library?['SceneVertexShader'];
      final fragment = library?['SceneFragmentShader'];
      final shadow = library?['SceneShadowFragmentShader'];
      final depth = library?['SceneDepthFragmentShader'];
      if (vertex == null || fragment == null || shadow == null || depth == null) {
        lastError = 'shader bundle $_bundle is missing the scene shaders';
        return null;
      }
      lastError = null;
      final post = <String, gpu.Shader>{};
      for (final name in <String>['Vertex', 'Bright', 'Down', 'Up', 'Ao', 'Blur', 'Final']) {
        final s = library?['Post$name${name == 'Vertex' ? 'Shader' : 'FragmentShader'}'];
        if (s != null) post[name] = s;
      }
      return GpuSceneDevice._(context, vertex, fragment, shadow, depth, post.length == 7 ? post : const <String, gpu.Shader>{});
    } catch (e) {
      lastError = '$e';
      return null;
    }
  }

  /// Why the last [create] (or a later frame) failed, for diagnostics.
  static String? lastError;

  bool get isAlive => !_dead;

  /// The last presented frame (null until the first [render]).
  ui.Image? get image => _dead ? null : _surface?.currentImage;

  void _resize(int width, int height) {
    if (width == _width && height == _height && _surface != null) return;
    _width = width;
    _height = height;
    final surface = _surface;
    if (surface == null) {
      _surface = _createSurface(width, height);
    } else {
      surface.resize(width, height);
    }
    _color = _samples > 1
        ? _context.createTexture(gpu.StorageMode.deviceTransient, width, height,
            sampleCount: _samples, format: _surface!.format)
        : null;
    _depth = _context.createTexture(gpu.StorageMode.deviceTransient, width, height,
        sampleCount: _samples, format: _context.defaultDepthStencilFormat);
  }

  /// The surface frames are drawn into, in a plain 8-bit colour format.
  ///
  /// The context's default colour format follows the display, and on an
  /// iPhone with a wide-colour (Display P3) screen it is a 10-bit format the
  /// image surface does not take ("Unsupported GpuSurface pixel format"),
  /// which left every view on the canvas device. So ask for the formats an
  /// image surface supports first, and the default only as a last resort.
  gpu.GpuImageSurface _createSurface(int width, int height) {
    Object? error;
    for (final f in <gpu.PixelFormat?>[gpu.PixelFormat.b8g8r8a8UNormInt, gpu.PixelFormat.r8g8b8a8UNormInt, null]) {
      try {
        return _context.createImageSurface(width, height, format: f);
      } catch (e) {
        error = e;
      }
    }
    throw error ?? StateError('no image surface format');
  }

  _GpuMesh _upload(Mesh mesh) {
    final v = packSceneVertices(mesh);
    final bytes = v.count == 0 ? 4 : v.data.lengthInBytes;
    final buffer = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, bytes);
    if (v.count > 0) buffer.overwrite(ByteData.sublistView(v.data));
    return _GpuMesh(
        gpu.BufferView(buffer, offsetInBytes: 0, lengthInBytes: bytes),
        v.count,
        v.seeThrough,
        v.center,
        v.radius);
  }

  final Expando<gpu.Texture> _textures = Expando<gpu.Texture>('sceneGpuTexture');

  static gpu.SamplerAddressMode _address(TextureWrap w) => switch (w) {
        TextureWrap.repeat => gpu.SamplerAddressMode.repeat,
        TextureWrap.clamp => gpu.SamplerAddressMode.clampToEdge,
        TextureWrap.mirror => gpu.SamplerAddressMode.mirror,
      };

  /// Trilinear, wrapping as [m] says (a missing map: clamp).
  static gpu.SamplerOptions _samplerFor(ImageTexture? m) => gpu.SamplerOptions(
        minFilter: gpu.MinMagFilter.linear,
        magFilter: gpu.MinMagFilter.linear,
        mipFilter: gpu.MipFilter.linear,
        widthAddressMode: _address(m?.wrapU ?? TextureWrap.clamp),
        heightAddressMode: _address(m?.wrapV ?? TextureWrap.clamp),
      );
  late final gpu.Texture _white = _uploadTexture(
      ImageTexture(1, 1, Uint8List.fromList(<int>[255, 255, 255, 255])));

  /// Upload [texture] with its mip chain.
  gpu.Texture _uploadTexture(ImageTexture texture) {
    // Flutter GPU allows fewer levels than a full chain for a texture that
    // is not square; keep to what it accepts.
    final all = buildMipChain(texture);
    final allowed = gpu.Texture.fullMipCount(texture.width, texture.height);
    final mips = all.length > allowed ? all.sublist(0, allowed) : all;
    final t = _context.createTexture(
      gpu.StorageMode.hostVisible,
      texture.width,
      texture.height,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      enableRenderTargetUsage: false,
      mipLevelCount: mips.length,
    );
    for (int i = 0; i < mips.length; i++) {
      t.overwrite(ByteData.sublistView(mips[i].pixels), mipLevel: i);
    }
    return t;
  }

  /// Draw [commands] at [width] x [height] device pixels; the result is
  /// [image]. The look (environment, fog, shadows) is read from [settings].
  void render(List<DrawCommand> commands, CanvasRenderDevice settings,
      int width, int height) {
    if (_dead || width <= 0 || height <= 0) return;
    try {
      _render(commands, settings, width, height);
    } catch (e) {
      lastError = '$e';
      // A backend that cannot do this (no Flutter GPU after all): stop, and
      // let the view fall back to the canvas device.
      _dead = true;
    }
  }

  void _render(List<DrawCommand> commands, CanvasRenderDevice settings,
      int width, int height) {
    _resize(width, height);
    final frame = _surface!.acquireNextFrame();
    // One bump allocator for the per-frame uniforms, reused frame after frame
    // (it cycles its blocks through the frames in flight). A frame that
    // outgrows a block makes Flutter GPU allocate another every frame
    // without reuse, which leaks until textures fail to upload, so the
    // blocks are large and skins share their joint blocks (below).
    final host = _host..reset();

    packSceneFrame(_frameData, commands, settings);
    final frameView = host.emplace(ByteData.sublistView(_frameData));
    final vp = settings.viewProjection.storage;
    final plane = settings.shadowPlaneY;

    final solid = <_Item>[], under = <_Item>[], over = <_Item>[];
    final passes = plane == null ? 0 : sceneShadowPasses(settings);
    final shadows = List<List<_Item>>.generate(passes, (_) => <_Item>[]);
    final scratch = Float32List(kSceneDrawFloats);
    trianglesDrawn = 0;
    // Shadow-map casters, on screen or not (an object just out of view can
    // still throw its shadow into it).
    final casters = <_Item>[];
    final view = Frustum.fromMatrix(settings.viewProjection);
    var culled = 0, copies = 0;
    final skins = <Object, gpu.BufferView>{};
    var most = 0;
    for (final cmd in commands) {
      final mesh = _meshes[cmd.mesh] ??= _upload(cmd.mesh);
      if (mesh.vertexCount == 0) continue;
      if (mesh.vertexCount > most) most = mesh.vertexCount;
      final s = cmd.surface ?? Surface.standard;
      final (instances, count) = _instancesOf(cmd);
      final sphere = sceneDrawSphere(cmd, mesh.center, mesh.radius);
      writeSceneDraw(scratch, 0, cmd, s);
      final mirrored = scratch[39] > 0.5;
      final uniforms = host.emplace(ByteData.sublistView(scratch));
      final skin = cmd.skin;
      final skinBlock = skin == null ? null : _skinMatrices(host, skin, skins);
      final skinVerts = skin == null ? null : _skinVertsOf(cmd, mesh.vertexCount);
      final morph = cmd.morph;
      final morphVerts = morph == null ? null : _morphVertsOf(morph, mesh.vertexCount);
      _Item tag(_Item it) => it
        ..skin = skinBlock
        ..skinVerts = skinVerts
        ..morphVerts = morphVerts;
      if (settings.shadowMaps && s.castsShadow && !s.shadowCatcher && !mesh.seeThrough && cmd.tint.w >= 0.999) {
        casters.add(tag(_Item(cmd, mesh, uniforms, 0, mirrored, instances, count, sphere)));
      }
      if (s.castsShadow && !s.shadowCatcher && !mesh.seeThrough) {
        for (int k = 0; k < passes; k++) {
          writeSceneDraw(scratch, 0, cmd, s, shadowPass: k);
          shadows[k].add(tag(_Item(cmd, mesh, host.emplace(ByteData.sublistView(scratch)), 0,
              mirrored, instances, count)));
        }
      }
      // Off screen: nothing more to draw.
      if (!view.intersectsSphere(sphere.center, sphere.radius)) {
        culled++;
        continue;
      }
      // An instanced batch draws only its copies on screen (its shadows,
      // above, keep them all).
      var (shown, shownCount) = (instances, count);
      final visible = sceneVisibleCopies(cmd, mesh.center, mesh.radius, view);
      if (visible != null) {
        copies += count - visible.count;
        if (visible.count == 0) {
          culled++;
          continue;
        }
        (shown, shownCount) = (_visibleBufferOf(visible), visible.count);
      }
      trianglesDrawn += shownCount * (mesh.vertexCount ~/ 3);
      if (mesh.seeThrough || cmd.tint.w < 0.999) {
        final c = cmd.model.transformed3(mesh.center);
        final depth = vp[3] * c.x + vp[7] * c.y + vp[11] * c.z + vp[15];
        (s.layer < 0 ? under : over)
            .add(tag(_Item(cmd, mesh, uniforms, s.layer * 1e6 - depth, mirrored, shown, shownCount)));
      } else {
        solid.add(tag(_Item(cmd, mesh, uniforms, 0, mirrored, shown, shownCount)));
      }
    }
    drawsCulled = culled;
    copiesCulled = copies;
    final zeros = _zeros(most), morphZeros = _morphZeros(most);
    void bindSkin(gpu.RenderPass p, _Item it) => p
      ..bindVertexBuffer(it.skinVerts ?? zeros, slot: 2)
      ..bindVertexBuffer(it.morphVerts ?? morphZeros, slot: 3)
      ..bindUniform(_vertex.getUniformSlot('SkinInfo'), it.skin ?? _zeroSkin);
    under.sort((a, b) => a.key.compareTo(b.key));
    over.sort((a, b) => a.key.compareTo(b.key));

    final commandBuffer = _context.createCommandBuffer();

    // --- Shadow map: the solid casters' depth as the light sees it.
    if (settings.shadowMaps) {
      final cascades = sceneCascadeCount(_frameData);
      final size = settings.shadowMapSize;
      _ensureShadowMap(size, cascades);
      // Its own command buffer: Metal allows one pass at a time on each.
      final shadowCommands = _context.createCommandBuffer();
      final shadowPass = shadowCommands.createRenderPass(
        gpu.RenderTarget.singleColor(
          gpu.ColorAttachment(texture: _shadowColor!, clearValue: _far),
          depthStencilAttachment: gpu.DepthStencilAttachment(
              texture: _shadowDepth!, depthClearValue: 1.0, stencilClearValue: 0),
        ),
      );
      shadowPass
        ..bindPipeline(_depthPipeline)
        ..setDepthWriteEnable(true)
        ..setDepthCompareOperation(gpu.CompareFunction.lessEqual)
        ..setCullMode(gpu.CullMode.none);
      for (int k = 0; k < cascades; k++) {
        // Each cascade: its own light frame, into its own part of the atlas.
        packSceneLightFrame(_frameData, _lightFrameData, k);
        final lightView = host.emplace(ByteData.sublistView(_lightFrameData));
        shadowPass.setViewport(gpu.Viewport(x: k * size, y: 0, width: size, height: size));
        for (final it in casters) {
          if (!sceneSphereInCascade(_frameData, k, it.sphere!)) continue;
          shadowPass
            ..bindVertexBuffer(it.mesh.view)
            ..bindVertexBuffer(it.instances, slot: 1)
            ..bindUniform(_vertex.getUniformSlot('FrameInfo'), lightView)
            ..bindUniform(_vertex.getUniformSlot('DrawInfo'), it.uniforms);
          bindSkin(shadowPass, it);
          shadowPass.draw(it.mesh.vertexCount, instanceCount: it.count);
        }
      }
      shadowCommands.submit();
    }
    final shadowTexture = settings.shadowMaps ? _shadowColor! : _white;

    // With post effects the scene is drawn in high dynamic range into its
    // own image, and the passes after it make the frame.
    final post = _post.isEmpty ? null : settings.postEffects;
    if (post != null) _ensurePostTargets(width, height);
    final color = post != null ? _hdrMsaa : _color;
    final resolved = post != null ? _hdr! : frame.colorTexture;
    final mainCommands = post != null ? _context.createCommandBuffer() : commandBuffer;
    final pass = mainCommands.createRenderPass(
      gpu.RenderTarget.singleColor(
        color == null
            ? gpu.ColorAttachment(texture: resolved)
            : gpu.ColorAttachment(
                texture: color,
                resolveTexture: resolved,
                storeAction: gpu.StoreAction.multisampleResolve),
        depthStencilAttachment: gpu.DepthStencilAttachment(
            texture: _depth!, depthClearValue: 1.0, stencilClearValue: 0),
      ),
    );

    // Premultiplied "over" blending for everything.
    pass
      ..setColorBlendEnable(true)
      ..setColorBlendEquation(gpu.ColorBlendEquation(
        sourceColorBlendFactor: gpu.BlendFactor.one,
        destinationColorBlendFactor: gpu.BlendFactor.oneMinusSourceAlpha,
        sourceAlphaBlendFactor: gpu.BlendFactor.one,
        destinationAlphaBlendFactor: gpu.BlendFactor.oneMinusSourceAlpha,
      ))
      ..setDepthCompareOperation(gpu.CompareFunction.lessEqual)
      ..setWindingOrder(gpu.WindingOrder.counterClockwise);

    void drawAll(List<_Item> items, gpu.RenderPipeline pipeline,
        gpu.Shader fragment, {required bool depthWrite, bool bothFaces = false}) {
      if (items.isEmpty) return;
      pass
        ..bindPipeline(pipeline)
        ..setDepthWriteEnable(depthWrite);
      for (final it in items) {
        final s = it.cmd.surface ?? Surface.standard;
        pass
          ..setCullMode(bothFaces || s.doubleSided || it.mirrored
              ? gpu.CullMode.none
              : gpu.CullMode.backFace)
          ..bindVertexBuffer(it.mesh.view)
          ..bindVertexBuffer(it.instances, slot: 1)
          ..bindUniform(_vertex.getUniformSlot('FrameInfo'), frameView)
          ..bindUniform(_vertex.getUniformSlot('DrawInfo'), it.uniforms)
          ..bindUniform(fragment.getUniformSlot('FrameInfo'), frameView);
        bindSkin(pass, it);
        if (identical(fragment, _fragment)) {
          pass.bindUniform(fragment.getUniformSlot('DrawInfo'), it.uniforms);
          // Each map with its own wrap modes (glTF samplers).
          void bindMap(String name, ImageTexture? m) => pass.bindTexture(
                fragment.getUniformSlot(name),
                m == null ? _white : (_textures[m] ??= _uploadTexture(m)),
                sampler: _samplerFor(m),
              );
          bindMap('tex', s.texture);
          bindMap('normalTex', s.normalMap);
          bindMap('roughTex', s.roughnessMap);
          bindMap('emissiveTex', s.emissiveMap);
          bindMap('occlusionTex', s.occlusionMap);
          pass.bindTexture(fragment.getUniformSlot('shadowTex'), shadowTexture);
        }
        pass.draw(it.mesh.vertexCount, instanceCount: it.count);
      }
    }

    drawAll(solid, _pipeline, _fragment, depthWrite: true);
    drawAll(under, _pipeline, _fragment, depthWrite: false);
    // Each pass has its own stencil bit, so a pixel takes each pass's shadow
    // once however many casters cover it.
    for (int k = 0; k < passes; k++) {
      pass
        ..setStencilReference(1 << k)
        ..setStencilConfig(gpu.StencilConfig(
          compareFunction: gpu.CompareFunction.notEqual,
          depthStencilPassOperation: gpu.StencilOperation.setToReferenceValue,
          readMask: 1 << k,
          writeMask: 1 << k,
        ));
      drawAll(shadows[k], _shadowPipeline, _shadowFragment,
          depthWrite: false, bothFaces: true);
    }
    if (passes > 0) pass.setStencilConfig(gpu.StencilConfig());
    drawAll(over, _pipeline, _fragment, depthWrite: false);

    if (post != null) {
      mainCommands.submit();
      _postProcess(post, settings, host, frameView, solid, bindSkin, frame.colorTexture, commandBuffer, width, height);
    }
    frame.present(commandBuffer);
    commandBuffer.submit();
  }

  // --- Post-processing (see post_effects.dart).

  gpu.Texture? _hdrMsaa, _hdr, _aoDepth, _aoDepthStencil, _aoA, _aoB;
  final List<gpu.Texture> _bloom = <gpu.Texture>[];
  int _postW = 0, _postH = 0;
  static const int _bloomLevels = 5;

  late final gpu.Texture _black = _uploadTexture(ImageTexture(1, 1, Uint8List.fromList(<int>[0, 0, 0, 255])));

  late final gpu.BufferView _quad = () {
    final tri = Float32List.fromList(<double>[-1, -1, 3, -1, -1, 3]);
    final b = _context.createDeviceBuffer(gpu.StorageMode.hostVisible, tri.lengthInBytes)
      ..overwrite(ByteData.sublistView(tri));
    return gpu.BufferView(b, offsetInBytes: 0, lengthInBytes: tri.lengthInBytes);
  }();

  static const gpu.VertexLayout _quadLayout = gpu.VertexLayout(buffers: <gpu.VertexBuffer>[
    gpu.VertexBuffer(strideInBytes: 8, attributes: <gpu.VertexAttribute>[
      gpu.VertexAttribute(name: 'a_pos', format: gpu.VertexFormat.float32x2),
    ]),
  ]);

  final Map<String, gpu.RenderPipeline> _postPipelines = <String, gpu.RenderPipeline>{};
  gpu.RenderPipeline _postPipeline(String name) =>
      _postPipelines[name] ??= _context.createRenderPipeline(_post['Vertex']!, _post[name]!, vertexLayout: _quadLayout);

  void _ensurePostTargets(int w, int h) {
    if (w == _postW && h == _postH && _hdr != null) return;
    _postW = w;
    _postH = h;
    const f = gpu.PixelFormat.r16g16b16a16Float;
    _hdrMsaa = _samples > 1
        ? _context.createTexture(gpu.StorageMode.deviceTransient, w, h, sampleCount: _samples, format: f)
        : null;
    _hdr = _context.createTexture(gpu.StorageMode.devicePrivate, w, h, format: f);
    _bloom.clear();
    for (int i = 0; i < _bloomLevels; i++) {
      final bw = (w >> (i + 1)).clamp(1, 1 << 16), bh = (h >> (i + 1)).clamp(1, 1 << 16);
      _bloom.add(_context.createTexture(gpu.StorageMode.devicePrivate, bw, bh, format: f));
    }
    _aoDepth = null; // made on first use
  }

  void _ensureAoTargets(int w, int h) {
    if (_aoDepth != null) return;
    _aoDepth = _context.createTexture(gpu.StorageMode.devicePrivate, w, h, format: gpu.PixelFormat.r32Float);
    _aoDepthStencil =
        _context.createTexture(gpu.StorageMode.deviceTransient, w, h, format: _context.defaultDepthStencilFormat);
    final hw = (w >> 1).clamp(1, 1 << 16), hh = (h >> 1).clamp(1, 1 << 16);
    // Half floats: filterable everywhere (32-bit floats are not on iOS).
    _aoA = _context.createTexture(gpu.StorageMode.devicePrivate, hw, hh, format: gpu.PixelFormat.r16g16b16a16Float);
    _aoB = _context.createTexture(gpu.StorageMode.devicePrivate, hw, hh, format: gpu.PixelFormat.r16g16b16a16Float);
  }

  // Depth (32-bit float) is read texel by texel.
  static final gpu.SamplerOptions _clampNearest = gpu.SamplerOptions(
    widthAddressMode: gpu.SamplerAddressMode.clampToEdge,
    heightAddressMode: gpu.SamplerAddressMode.clampToEdge,
  );

  static final gpu.SamplerOptions _clampLinear = gpu.SamplerOptions(
    minFilter: gpu.MinMagFilter.linear,
    magFilter: gpu.MinMagFilter.linear,
    widthAddressMode: gpu.SamplerAddressMode.clampToEdge,
    heightAddressMode: gpu.SamplerAddressMode.clampToEdge,
  );

  /// One full-screen pass of post shader [name] into [target], reading
  /// [inputs] (uniform name -> texture) with [texel] = 1 / source size.
  void _fullScreen(gpu.CommandBuffer commands, String name, gpu.Texture target, Map<String, gpu.Texture> inputs,
      gpu.HostBuffer host, Float32List info, {double texelW = 0, double texelH = 0, bool add = false}) {
    info[16] = texelW;
    info[17] = texelH;
    final pass = commands.createRenderPass(gpu.RenderTarget.singleColor(gpu.ColorAttachment(
      texture: target,
      loadAction: add ? gpu.LoadAction.load : gpu.LoadAction.clear,
    )));
    final shader = _post[name]!;
    pass
      ..bindPipeline(_postPipeline(name))
      ..setCullMode(gpu.CullMode.none)
      ..setColorBlendEnable(add);
    if (add) {
      pass.setColorBlendEquation(gpu.ColorBlendEquation(
        sourceColorBlendFactor: gpu.BlendFactor.one,
        destinationColorBlendFactor: gpu.BlendFactor.one,
        sourceAlphaBlendFactor: gpu.BlendFactor.one,
        destinationAlphaBlendFactor: gpu.BlendFactor.one,
      ));
    }
    pass
      ..bindVertexBuffer(_quad)
      ..bindUniform(shader.getUniformSlot('PostInfo'), host.emplace(ByteData.sublistView(Float32List.fromList(info))));
    inputs.forEach((uniform, texture) => pass.bindTexture(shader.getUniformSlot(uniform), texture,
        sampler: uniform == 'depthTex' ? _clampNearest : _clampLinear));
    pass.draw(3);
  }

  void _postProcess(PostEffects post, CanvasRenderDevice settings, gpu.HostBuffer host, gpu.BufferView frameView,
      List<_Item> solid, void Function(gpu.RenderPass, _Item) bindSkin, gpu.Texture output,
      gpu.CommandBuffer last, int w, int h) {
    final p = settings.projectionInfo;
    final info = Float32List(20)
      ..setAll(0, <double>[
        post.exposure, post.toneMapping.index.toDouble(), post.bloom, post.bloomThreshold,
        post.saturation, post.contrast, post.vignette, post.ambientOcclusion.clamp(0.0, 1.0),
        post.tint.x, post.tint.y, post.tint.z, post.ambientOcclusionRadius,
        p.x, p.y, p.z, p.w,
        0, 0, post.bloomKnee, 0,
      ]);

    // Ambient occlusion: the solid geometry's depth, then the occlusion at
    // half size, then smoothed.
    gpu.Texture aoTex = _white;
    if (post.ambientOcclusion > 0) {
      _ensureAoTargets(w, h);
      final depthCommands = _context.createCommandBuffer();
      final dp = depthCommands.createRenderPass(gpu.RenderTarget.singleColor(
        gpu.ColorAttachment(texture: _aoDepth!, clearValue: _far),
        depthStencilAttachment:
            gpu.DepthStencilAttachment(texture: _aoDepthStencil!, depthClearValue: 1.0, stencilClearValue: 0),
      ));
      dp
        ..bindPipeline(_depthPipeline)
        ..setDepthWriteEnable(true)
        ..setDepthCompareOperation(gpu.CompareFunction.lessEqual)
        ..setCullMode(gpu.CullMode.none);
      for (final it in solid) {
        dp
          ..bindVertexBuffer(it.mesh.view)
          ..bindVertexBuffer(it.instances, slot: 1)
          ..bindUniform(_vertex.getUniformSlot('FrameInfo'), frameView)
          ..bindUniform(_vertex.getUniformSlot('DrawInfo'), it.uniforms);
        bindSkin(dp, it);
        dp.draw(it.mesh.vertexCount, instanceCount: it.count);
      }
      depthCommands.submit();
      final aoCommands = _context.createCommandBuffer();
      _fullScreen(aoCommands, 'Ao', _aoA!, <String, gpu.Texture>{'depthTex': _aoDepth!}, host, info,
          texelW: 1 / w, texelH: 1 / h);
      aoCommands.submit();
      final blurCommands = _context.createCommandBuffer();
      _fullScreen(blurCommands, 'Blur', _aoB!, <String, gpu.Texture>{'src': _aoA!}, host, info,
          texelW: 1 / _aoA!.width, texelH: 1 / _aoA!.height);
      blurCommands.submit();
      aoTex = _aoB!;
    }

    // Bloom: the bright parts, down a chain of half sizes and back up.
    gpu.Texture bloomTex = _black;
    if (post.bloom > 0) {
      void step(String name, gpu.Texture to, gpu.Texture from, {bool add = false}) {
        final c = _context.createCommandBuffer();
        _fullScreen(c, name, to, <String, gpu.Texture>{'src': from}, host, info,
            texelW: 1 / from.width, texelH: 1 / from.height, add: add);
        c.submit();
      }

      step('Bright', _bloom[0], _hdr!);
      for (int i = 0; i + 1 < _bloom.length; i++) {
        step('Down', _bloom[i + 1], _bloom[i]);
      }
      for (int i = _bloom.length - 2; i >= 0; i--) {
        step('Up', _bloom[i], _bloom[i + 1], add: true);
      }
      bloomTex = _bloom[0];
    }

    _fullScreen(last, 'Final', output,
        <String, gpu.Texture>{'src': _hdr!, 'bloomTex': bloomTex, 'aoTex': aoTex}, host, info,
        texelW: 1 / w, texelH: 1 / h);
  }

  /// The shadow map's clear value: as far from the light as depth goes.
  static final _far = Vector4(1, 0, 0, 1);

  void dispose() {
    _dead = true;
    _shadowColor = null;
    _shadowDepth = null;
    _surface = null;
    _color = null;
    _depth = null;
  }
}
