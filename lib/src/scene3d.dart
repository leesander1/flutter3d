/// Scene3D — a ready-to-draw 3D scene and the widget that shows it.
///
/// [Scene3D] bundles an ECS [World], a [Camera], a light list and a
/// [CanvasRenderDevice]; [Scene3DView] puts it in the widget tree, ticks it
/// every frame and (optionally) lets the user orbit it. Because the device
/// draws on a Flutter canvas the view layers with ordinary widgets, scrolls,
/// clips and animates like any other, on every platform.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' hide Matrix4, Transform;
import 'package:vector_math/vector_math.dart'
    show Matrix4, Quaternion, Vector3, Vector4;

import 'camera.dart';
import 'canvas_render_device.dart';
import 'canvas_style.dart';
import 'ecs.dart';
import 'gltf_loader.dart';
import 'gpu_scene_device.dart';
import 'lighting.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'morph.dart';
import 'motion.dart';
import 'node_animation.dart';
import 'particles.dart';
import 'orbit_camera.dart';
import 'picking.dart';
import 'render_system.dart';
import 'animation.dart';
import 'skinning.dart';
import 'surface.dart';
import 'transform.dart';

/// A world, a camera, lights and a canvas device, wired together.
class Scene3D {
  Scene3D({Camera? camera, List<Light>? lights, double ambient = 0.35})
      : camera = camera ?? Camera(far: 500) {
    renderer = RenderSystem(device: _recorder)..ambient = ambient;
    this.lights = lights ?? <Light>[];
    _lightEntity = world.spawn();
    world.addComponent(_lightEntity, LightingComponent(this.lights));
  }

  final World world = World();
  final Camera camera;
  /// The canvas device. It also holds the scene's look (environment colors,
  /// fog, shadow settings), which the GPU device reads too.
  final CanvasRenderDevice device = CanvasRenderDevice();
  late final RenderSystem renderer;
  final _CommandRecorder _recorder = _CommandRecorder();

  /// Tweens and sequences ([MotionSystem.moveTo] and friends), ticked by
  /// [update].
  final MotionSystem motion = MotionSystem();

  /// Plays node clips (whole nodes moving, morph weights), blends morph
  /// targets, plays skeleton clips into poses, and deforms skinned meshes
  /// by them; all ticked by [update] in that order.
  final NodeAnimationSystem nodeAnimation = NodeAnimationSystem();
  final MorphSystem morph = MorphSystem();
  final SkeletonAnimationSystem animation = SkeletonAnimationSystem();
  final SkinningSystem skinning = SkinningSystem();

  /// Simulates any [ParticleEmitter] in the world, ticked by [update].
  final ParticleSystem particles = ParticleSystem();

  /// Advance the scene's own animation by [dt] seconds: motions, node and
  /// morph animation, skeletal animation and skinning, then particles
  /// (which face the camera as it is now). `Scene3DView` calls this every
  /// frame after `onFrame`.
  void update(double dt) {
    motion.update(world, dt);
    nodeAnimation.update(world, dt);
    morph.update(world, dt);
    animation.update(world, dt);
    skinning.update(world, dt);
    final (right, up) = camera.axes();
    particles
      ..cameraRight = right
      ..cameraUp = up;
    particles.update(world, dt);
  }

  /// The scene's lights. Add, remove or replace entries at any time.
  late final List<Light> lights;
  late final Entity _lightEntity;

  /// Add a mesh. Returns the entity so it can be moved or parented later.
  Entity add(
    Mesh mesh, {
    Vector3? position,
    Quaternion? rotation,
    Vector3? scale,
    Entity? parent,
    Surface? surface,
    Vector4? tint,
  }) {
    final e = group(
        position: position, rotation: rotation, scale: scale, parent: parent);
    world.addComponent(e, MeshRender(mesh, tint: tint));
    if (surface != null) world.addComponent(e, surface);
    return e;
  }

  /// Add an empty transform to parent other entities under.
  Entity group({
    Vector3? position,
    Quaternion? rotation,
    Vector3? scale,
    Entity? parent,
  }) {
    final e = world.spawn();
    world.addComponent(
        e, Transform(position: position, rotation: rotation, scale: scale));
    if (parent != null) world.addComponent(e, Parent(parent));
    return e;
  }

  /// Add a loaded glTF model. Returns one entity per model node (same order
  /// as [GltfModel.nodes]); see [spawnGltf] for animation.
  List<Entity> addGltf(GltfModel model, {Entity? parent}) =>
      spawnGltf(model, parent: parent).nodes;

  /// Add a loaded glTF model and get a handle that plays its animations.
  /// Each node becomes an entity (its meshes are children of it); each skin
  /// gets a skeleton entity with an [AnimatorComponent], and its skinned
  /// meshes follow that skeleton's pose. Nodes with morph targets carry
  /// [MorphWeights]; animated nodes and weights are driven by one
  /// [NodeAnimator].
  GltfInstance spawnGltf(GltfModel model, {Entity? parent}) {
    final entities = <Entity>[];
    for (final node in model.nodes) {
      final e = group(
        position: node.position,
        rotation: node.rotation,
        scale: node.scale,
        parent: node.parent < 0 ? parent : entities[node.parent],
      );
      if (node.morphWeights.isNotEmpty) world.addComponent(e, MorphWeights(node.morphWeights));
      entities.add(e);
    }
    final skeletons = <Entity>[];
    for (final skin in model.skins) {
      final e = group(parent: skin.rootParent < 0 ? parent : entities[skin.rootParent]);
      world.addComponent(e, AnimatorComponent(skin.skeleton));
      skeletons.add(e);
    }
    for (int i = 0; i < model.nodes.length; i++) {
      final node = model.nodes[i];
      final skinIndex = node.skin;
      for (final p in node.primitives) {
        final joints = p.joints, weights = p.weights;
        MorphMesh? morphOf() => p.morphTargets.isEmpty
            ? null
            : MorphMesh(base: p.mesh, targets: p.morphTargets, weightsFrom: entities[i]);
        if (skinIndex == null || skinIndex >= model.skins.length || joints == null || weights == null) {
          final e = add(p.mesh, parent: entities[i], surface: p.surface);
          if (morphOf() case final m?) world.addComponent(e, m);
          continue;
        }
        final skin = model.skins[skinIndex];
        // The joints live in the skeleton's parent space; the mesh is drawn
        // in its node's space: bridge the two.
        final rootGlobal = skin.rootParent < 0 ? Matrix4.identity() : model.globals[skin.rootParent];
        final offset = Matrix4.inverted(model.globals[i]).multiplied(rootGlobal);
        final e = group(parent: entities[i]);
        world.addComponent(
            e,
            SkinnedMesh(
              mesh: p.mesh,
              skeleton: skin.skeleton,
              joints: joints,
              weights: weights,
              inverseBind: skin.inverseBind,
              offset: offset,
              poseFrom: skeletons[skinIndex],
            ));
        if (morphOf() case final m?) world.addComponent(e, m);
        world.addComponent(e, p.surface);
      }
    }
    Entity? nodeAnimator;
    if (model.animations.any((a) => !a.nodes.isEmpty)) {
      nodeAnimator = world.spawn();
      world.addComponent(
          nodeAnimator,
          NodeAnimator(entities, <NodeRest>[
            for (final n in model.nodes) NodeRest(n.position, n.rotation, n.scale, n.morphWeights),
          ]));
    }
    return GltfInstance._(this, model, entities, skeletons, nodeAnimator);
  }

  Transform transformOf(Entity e) => world.componentOf<Transform>(e)!;

  void setPosition(Entity e, Vector3 p) => transformOf(e).position = p;

  void setRotation(Entity e, Quaternion q) => transformOf(e).rotation = q;

  void setScale(Entity e, Vector3 s) => transformOf(e).scale = s;

  /// Show or hide an entity's own mesh.
  void setVisible(Entity e, bool visible) {
    if (visible) {
      world.removeComponent<Hidden>(e);
    } else {
      world.addComponent(e, const Hidden());
    }
  }

  /// Edge smoothing: when above 0, the frame is drawn into an offscreen
  /// image with at least this many pixels per logical pixel and scaled back
  /// down. A canvas has no multisampling for triangle batches on every
  /// renderer (CanvasKit on the web draws them aliased), so 2 gives clean
  /// edges on a 1x display; a display already at or above this density is
  /// drawn directly at no extra cost.
  double minPixelScale = 0;

  ui.Image? _frame;

  /// Whether the last frame was drawn by a GPU device ([renderGpu]) rather
  /// than the canvas device ([render]).
  bool get drawnOnGpu => _drawnOnGpu;
  bool _drawnOnGpu = false;

  /// Resolve the draw list for the current camera and draw it in [viewport].
  /// [devicePixelRatio] is the display's density (used with [minPixelScale]).
  void render(Canvas canvas, Rect viewport, {double devicePixelRatio = 1}) {
    _drawnOnGpu = false;
    // The canvas device bends skins and blends morphs itself; have the
    // systems do it from the next update (cheaper than per draw).
    skinning.deformOnCpu = true;
    morph.blendOnCpu = true;
    if (viewport.isEmpty) return;
    _resolve(viewport.width / viewport.height);
    device.drawCommands(_recorder.commands);
    if (minPixelScale <= devicePixelRatio) {
      device.paint(canvas, viewport);
      return;
    }
    final scale = minPixelScale;
    final w = (viewport.width * scale).ceil(), h = (viewport.height * scale).ceil();
    final recorder = ui.PictureRecorder();
    final off = Canvas(recorder)..scale(scale);
    device.paint(off, Offset.zero & viewport.size);
    final picture = recorder.endRecording();
    _frame?.dispose();
    final image = _frame = picture.toImageSync(w, h);
    picture.dispose();
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      viewport,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  /// Draw the scene into a [width] x [height] image with a depth buffer on
  /// the CPU: every pixel shows the nearest surface, as on the GPU devices,
  /// so details that [render]'s triangle sort can get wrong (windows and
  /// stripes on a curved body, thin fins) come out right. For stills:
  /// previews, icons and tests. [background] paints behind the scene; see
  /// [CanvasRenderDevice.renderImage].
  Future<ui.Image> renderImage(int width, int height,
      {int supersample = 2, void Function(Canvas canvas, Rect rect)? background}) {
    _drawnOnGpu = false;
    skinning.deformOnCpu = true;
    morph.blendOnCpu = true;
    _resolve(width / height);
    device.drawCommands(_recorder.commands);
    return device.renderImage(width, height, supersample: supersample, background: background);
  }

  void _resolve(double aspect) {
    device.viewProjection = camera.viewProjection(aspect);
    final p11 = 1 / math.tan(camera.fovDegrees * math.pi / 360);
    device.projectionInfo.setValues(p11 / aspect, p11, camera.near, camera.far);
    device.cameraPosition = camera.position;
    renderer.cameraPosition = camera.position;
    _recorder.commands.clear();
    renderer.update(world, 0);
  }

  /// Draw the scene with a GPU device (depth-buffered) at [width] x [height]
  /// device pixels.
  void renderGpu(GpuSceneDevice gpu, int width, int height) {
    if (width <= 0 || height <= 0) return;
    _resolve(width / height);
    gpu.render(_recorder.commands, device, width, height);
    _drawnOnGpu = gpu.isAlive;
    // From the next update, skins are bent and morphs blended by the GPU's
    // vertex shader.
    skinning.deformOnCpu = false;
    morph.blendOnCpu = false;
  }

  /// The nearest entity under [point] (in [viewport] pixels), or null.
  PickHit? pick(Offset point, Rect viewport, {bool Function(Entity e)? where}) {
    if (viewport.isEmpty) return null;
    final ray = screenRay(
        camera,
        (point.dx - viewport.left) / viewport.width,
        (point.dy - viewport.top) / viewport.height,
        viewport.width / viewport.height);
    return pickEntity(world, ray, where: where);
  }

  /// Where a world point lands in [viewport] (null behind the camera). Valid
  /// after a [render] with the same viewport.
  Offset? project(Vector3 world, Rect viewport) =>
      device.project(world, viewport);
}

/// Shows a [Scene3D] and repaints it every frame.
class Scene3DView extends StatefulWidget {
  const Scene3DView({
    super.key,
    required this.scene,
    this.onFrame,
    this.orbit,
    this.interactive = true,
    this.animate = true,
    this.foreground,
    this.onPick,
    this.useGpu = true,
    this.canvasFallback = true,
  });

  /// Draw with the depth-buffered GPU device where the platform has one
  /// (WebGPU on the web); otherwise, or when false, with the canvas device.
  final bool useGpu;

  /// Where no GPU device is drawing (none on this platform, Flutter GPU not
  /// switched on, or not started yet), draw the scene with the canvas
  /// device (true) or not at all (false: the app draws its own fallback;
  /// [Scene3D.drawnOnGpu] says which happened). [foreground] is painted
  /// either way.
  final bool canvasFallback;

  /// Called when the view is tapped, with what was under the tap (null for
  /// empty space).
  final void Function(PickHit? hit)? onPick;

  final Scene3D scene;

  /// Called before each frame with the seconds since the last one; move
  /// things here.
  final void Function(double dt)? onFrame;

  /// When set, drives the scene's camera (and takes drags and scroll-zoom
  /// when [interactive]).
  final OrbitController? orbit;
  final bool interactive;

  /// False draws one frame and stops the ticker (a static render).
  final bool animate;

  /// Painted over the 3D frame with the same canvas (labels, gizmos).
  final void Function(Canvas canvas, Size size, Scene3D scene)? foreground;

  @override
  State<Scene3DView> createState() => _Scene3DViewState();
}

class _Scene3DViewState extends State<Scene3DView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  Duration _last = Duration.zero;

  /// The pinch's scale at the last update (zoom applies the change).
  double _pinch = 1;

  GpuSceneDevice? _gpu;
  bool _gpuTried = false;

  /// GPU devices that have failed in this view: after a failure the view
  /// draws with the canvas device and tries a fresh GPU device a little
  /// later (a phone short of memory for a moment, say while another view
  /// is still on screen), up to a few times.
  int _gpuFailures = 0;
  static const int _gpuRetries = 3;
  Size _size = Size.zero;
  double _dpr = 1;

  bool get _wantsGpu => widget.useGpu && GpuSceneDevice.isSupported;

  /// Web: the GPU draws into an HTML canvas this view hosts. Native: it
  /// hands back an image that the painter draws.
  bool get _hostsCanvas => _wantsGpu && GpuSceneDevice.usesHtmlCanvas;

  Future<void> _startGpu([Object? canvas]) async {
    if (_gpuTried) return;
    _gpuTried = true;
    final gpu = await GpuSceneDevice.create(canvas);
    if (!mounted) {
      gpu?.dispose();
      return;
    }
    setState(() => _gpu = gpu);
  }

  void _drawGpu() {
    final gpu = _gpu;
    if (gpu == null || _size.isEmpty) return;
    if (!gpu.isAlive) {
      // The device gave up (lost, short of memory, or the backend cannot do
      // it): draw with the canvas device for now, and try a fresh GPU
      // device shortly.
      gpu.dispose();
      setState(() => _gpu = null);
      if (++_gpuFailures <= _gpuRetries) {
        Future<void>.delayed(Duration(milliseconds: 400 * _gpuFailures), () {
          if (!mounted || _gpu != null) return;
          _gpuTried = false;
          _startGpu();
        });
      }
      return;
    }
    widget.scene.renderGpu(
        gpu, (_size.width * _dpr).round(), (_size.height * _dpr).round());
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.orbit?.snap();
    widget.orbit?.update(widget.scene.camera, 0);
    if (_wantsGpu && !GpuSceneDevice.usesHtmlCanvas) _startGpu();
    if (widget.animate) _ticker.start();
  }

  @override
  void didUpdateWidget(Scene3DView old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!widget.animate && _ticker.isActive) {
      _ticker.stop();
    }
    // A new scene or orbit keeps this view and its GPU device (the device
    // caches by mesh and texture, so it can draw any scene): just put the
    // new camera where its orbit says.
    if (!identical(old.scene, widget.scene) || !identical(old.orbit, widget.orbit)) {
      widget.orbit?.snap();
      widget.orbit?.update(widget.scene.camera, 0);
      if (!widget.animate) WidgetsBinding.instance.addPostFrameCallback((_) => _drawGpu());
    }
    _frame.value++;
  }

  void _onTick(Duration now) {
    var dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (dt > 0.1) dt = 0.1; // a stalled tab must not launch the animation
    widget.onFrame?.call(dt);
    widget.orbit?.update(widget.scene.camera, dt);
    widget.scene.update(dt);
    _drawGpu();
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    _gpu?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    _dpr = dpr;
    final gpu = _gpu;
    final gpuLive = gpu != null;
    Widget child = RepaintBoundary(
      child: CustomPaint(
        painter: _ScenePainter(
            widget.scene, _frame, widget.foreground, dpr, !gpuLive, gpu, widget.canvasFallback),
        size: Size.infinite,
      ),
    );
    if (_wantsGpu && !_hostsCanvas) {
      // Native: only the size is needed; the painter draws the GPU image.
      final painted = child;
      child = LayoutBuilder(builder: (context, box) {
        _size = box.biggest;
        return painted;
      });
    }
    if (_hostsCanvas) {
      // The GPU frame is an HTML canvas in the widget tree; widgets painted
      // before this view show through it, and the foreground paints on top.
      // Capture the painter now: `child` is reassigned below to wrappers
      // that contain this builder.
      final painted = child;
      child = LayoutBuilder(builder: (context, box) {
        _size = box.biggest;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            IgnorePointer(
              child: HtmlElementView.fromTagName(
                tagName: 'canvas',
                isVisible: true,
                onElementCreated: (Object element) {
                  styleSceneCanvas(element);
                  _startGpu(element);
                },
              ),
            ),
            painted,
          ],
        );
      });
      if (!widget.animate) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _drawGpu());
      }
    }
    final onPick = widget.onPick;
    if (onPick != null) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null) return;
          onPick(widget.scene.pick(d.localPosition, Offset.zero & box.size));
        },
        child: child,
      );
    }
    final orbit = widget.orbit;
    if (orbit != null && widget.interactive) {
      child = Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) {
            orbit.zoom(event.scrollDelta.dy > 0 ? 1.08 : 1 / 1.08);
          }
        },
        // One finger (or a mouse drag) orbits; two fingers, or a trackpad
        // pinch, zoom.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: (_) => _pinch = 1,
          onScaleUpdate: (d) {
            if (d.pointerCount >= 2 || d.scale != 1) {
              if (d.scale > 0) orbit.zoom(_pinch / d.scale);
              _pinch = d.scale;
            } else {
              orbit.drag(d.focalPointDelta.dx, d.focalPointDelta.dy);
            }
          },
          child: child,
        ),
      );
    }
    return child;
  }
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, Listenable repaint, this.foreground, this.dpr,
      this.drawScene, this.gpu, this.canvasFallback)
      : super(repaint: repaint);

  /// Draw with the canvas device when no GPU frame is ready.
  final bool canvasFallback;

  /// The live GPU device, if any; on native its image is painted here.
  final GpuSceneDevice? gpu;

  final double dpr;

  /// False when a GPU device is drawing the scene underneath.
  final bool drawScene;

  final Scene3D scene;
  final void Function(Canvas canvas, Size size, Scene3D scene)? foreground;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = gpu?.image;
    if (drawScene || (gpu != null && !GpuSceneDevice.usesHtmlCanvas && frame == null)) {
      // No GPU, or its first frame is not ready yet.
      if (canvasFallback) {
        scene.render(canvas, Offset.zero & size, devicePixelRatio: dpr);
      } else {
        scene._drawnOnGpu = false; // the app draws its own fallback
      }
    } else if (frame is ui.Image) {
      canvas.drawImageRect(
        frame,
        Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    foreground?.call(canvas, size, scene);
  }

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old.scene != scene ||
      old.foreground != foreground ||
      old.dpr != dpr ||
      old.drawScene != drawScene ||
      old.gpu != gpu ||
      old.canvasFallback != canvasFallback;
}

class _CommandRecorder implements DrawTarget {
  final List<DrawCommand> commands = <DrawCommand>[];

  @override
  void drawCommands(List<DrawCommand> list) {
    commands
      ..clear()
      ..addAll(list);
  }

  @override
  int get lastDrawCount => commands.length;
}

/// A glTF model placed in a [Scene3D] by [Scene3D.spawnGltf].
class GltfInstance {
  GltfInstance._(this._scene, this.model, this.nodes, this.skeletons, this.nodeAnimator);

  final Scene3D _scene;
  final GltfModel model;

  /// One entity per [GltfModel.nodes].
  final List<Entity> nodes;

  /// One entity per [GltfModel.skins], each with an [AnimatorComponent].
  final List<Entity> skeletons;

  /// The entity with the [NodeAnimator] for node and morph-weight tracks,
  /// or null when no animation has any.
  final Entity? nodeAnimator;

  /// The model's animation names.
  List<String> get animations => <String>[for (final a in model.animations) a.name];

  /// Play the animation called [name] on every skin, node and morph
  /// weight it moves. With [blend] false (the default) whatever was playing
  /// stops first; true adds it on top at [weight]. Returns false if there
  /// is no such animation.
  bool play(String name, {bool loop = true, double speed = 1, double weight = 1, bool blend = false}) {
    final anim = model.animations.where((a) => a.name == name).firstOrNull;
    if (anim == null) return false;
    for (final MapEntry(key: skin, value: clip) in anim.clips.entries) {
      final animator = _scene.world.componentOf<AnimatorComponent>(skeletons[skin]);
      if (animator == null) continue;
      if (!blend) animator.stop();
      animator.play(clip, loop: loop, speed: speed, weight: weight);
    }
    final nodes = nodeAnimator == null ? null : _scene.world.componentOf<NodeAnimator>(nodeAnimator!);
    if (nodes != null) {
      if (anim.nodes.isEmpty) {
        if (!blend) nodes.stop();
      } else {
        nodes.play(anim.nodes, loop: loop, speed: speed, weight: weight, blend: blend);
      }
    }
    return true;
  }

  /// Stop every animation (skins, nodes and morph weights go back to rest).
  void stop() {
    for (final e in skeletons) {
      _scene.world.componentOf<AnimatorComponent>(e)?.stop();
    }
    if (nodeAnimator != null) _scene.world.componentOf<NodeAnimator>(nodeAnimator!)?.stop();
  }
}
