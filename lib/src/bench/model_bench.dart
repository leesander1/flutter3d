/// The model bench: a turntable studio for any [Model], with the tools for
/// building one.
///
/// Every app built on the engine can open its own models here, the same
/// classes its game uses: give [runBench] (or a [ModelBench] widget) a list
/// of [BenchEntry]s. On the bench:
///
/// - hot reload rebuilds the models from their code, keeping the camera;
/// - drag to orbit, pinch or scroll to zoom;
/// - the model's [Model.actions] are buttons, and a switch turns its lamps
///   on and off;
/// - the debug menu (the bug button) shows a wireframe, a 1 m grid with
///   axes, and the model's triangle count and size.
library;

import 'dart:math' as math;

import '../../material.dart';
import '../modeling/inspect.dart';
import '../modeling/model.dart';
import 'studio.dart';

/// A model the bench can show: a file-name [id] (for previews and
/// exports), a short [label] for the picker, and how to [make] it in a
/// scene (unbuilt: the bench calls [Model.build]).
typedef BenchEntry = ({String id, String label, Model Function(Scene3D scene) make});

/// Run a bench app showing [models].
void runBench(List<BenchEntry> models, {String title = 'Model bench'}) => runApp(
  MaterialApp(
    title: title,
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true).copyWith(scaffoldBackgroundColor: const Color(0xFF090909)),
    home: ModelBench(models: models),
  ),
);

/// One model on its own turntable: its scene, the model, its camera.
class _Stage {
  _Stage(BenchEntry entry, Scene3D Function() studio) : scene = studio() {
    model = entry.make(scene)..build();
    stats = measureModel(scene, model.root);
    // The studio's own meshes (the floor), hidden in the wireframe view.
    final mine = subtreeOf(scene.world, model.root).toSet();
    studioParts = <Entity>[
      for (final e in scene.world.entities)
        if (!mine.contains(e) && scene.world.componentOf<MeshRender>(e) != null) e,
    ];
    guides = scene.add(guidesMesh(), surface: Surface(unlit: true, castsShadow: false));
    orbit = OrbitController(
      target: model.focus,
      yaw: 0.75,
      pitch: 0.16,
      distance: model.viewDistance,
      minPitch: 0.02,
      maxPitch: 1.2,
      minDistance: model.viewDistance * 0.55,
      maxDistance: model.viewDistance * 1.6,
      damping: 6,
    );
  }

  final Scene3D scene;
  late final Model model;
  late final ModelStats stats;

  /// The 1 m grid and the axes, shown from the debug menu.
  late final Entity guides;

  /// The studio's meshes (not the model's).
  late final List<Entity> studioParts;
  late final OrbitController orbit;
  double fit = 1;

  /// Stand further back on narrow (portrait) screens so the whole model
  /// fits across: the camera's field of view is fixed vertically.
  void fitTo(double aspect) {
    final f = (1.3 / aspect).clamp(1.0, 2.6);
    if ((f - fit).abs() < 0.01) return;
    final base = model.viewDistance;
    orbit
      ..distance = orbit.distance / fit * f
      ..minDistance = base * 0.55 * f
      ..maxDistance = base * 1.6 * f;
    fit = f;
  }
}

/// The bench screen: pick a model along the bottom; see it on a turntable.
class ModelBench extends StatefulWidget {
  const ModelBench({super.key, required this.models, this.studio = buildStudio, this.backdrop = paintStudioBackdrop});

  final List<BenchEntry> models;

  /// Builds the scene each model stands in (lights, floor).
  final Scene3D Function() studio;

  /// Paints behind the 3D view.
  final void Function(Canvas canvas, Rect rect) backdrop;

  @override
  State<ModelBench> createState() => _ModelBenchState();
}

class _ModelBenchState extends State<ModelBench> {
  /// For screenshots and screen recordings: `--dart-define=BENCH_CLEAN=true`
  /// hides the controls (double-tap then steps to the next model and a
  /// long press runs its first action), `--dart-define=BENCH_MODEL=<id>`
  /// opens on that model, and `--dart-define=BENCH_ACTIONS=<label>,...`
  /// runs the actions with those labels once each model is built.
  static const bool _clean = bool.fromEnvironment('BENCH_CLEAN');
  static const String _startId = String.fromEnvironment('BENCH_MODEL');
  static const String _startActions = String.fromEnvironment('BENCH_ACTIONS');

  final Map<int, _Stage> _stages = <int, _Stage>{};
  late int _index = math.max(0, widget.models.indexWhere((e) => e.id == _startId));
  bool _lights = true;
  double _idle = 10; // seconds since the last drag

  // Debug menu: open, wireframe, grid and axes, stats.
  bool _debug = false, _wire = false, _guides = false, _stats = false;

  /// Bumped on hot reload so the views are rebuilt with fresh scenes.
  int _generation = 0;

  /// Camera poses carried across a hot reload.
  final Map<int, (double, double, double)> _poses = <int, (double, double, double)>{};

  /// The shown model's stage, once built.
  _Stage? get _stage => _stages[_index];

  /// Build the shown model's stage just after the next frame, so the screen
  /// (and a spinner) appears first instead of a blank wait while a big
  /// model is built.
  bool _building = false;

  /// Models whose build threw, with the error.
  final Map<int, String> _failed = <int, String>{};
  void _buildSoon() {
    if (_building) return;
    _building = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // One more frame, so the spinner is actually on screen.
      Future<void>.delayed(const Duration(milliseconds: 16), () {
        _building = false;
        if (!mounted || _stages.containsKey(_index)) return;
        final _Stage stage;
        try {
          stage = _apply(_Stage(widget.models[_index], widget.studio));
        } catch (e, st) {
          // Show what went wrong instead of spinning for ever.
          FlutterError.reportError(FlutterErrorDetails(exception: e, stack: st, library: 'model bench'));
          setState(() => _failed[_index] = '$e');
          return;
        }
        final wanted = _startActions.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
        for (final a in stage.model.actions) {
          if (wanted.contains(a.label)) a.run();
        }
        setState(() => _stages[_index] = stage);
      });
    });
  }

  _Stage _apply(_Stage s) {
    final pose = _poses.remove(_index);
    if (pose != null) {
      s.orbit
        ..yaw = pose.$1
        ..pitch = pose.$2
        ..distance = pose.$3
        ..snap();
    }
    s.scene.device.wireframe = _wire;
    for (final e in s.studioParts) {
      s.scene.setVisible(e, !_wire);
    }
    s.scene.setVisible(s.guides, _guides);
    s.model.setLights(headlights: _lights);
    return s;
  }

  /// Hot reload runs the models' code again: drop the built models so the
  /// next frame builds them afresh.
  @override
  void reassemble() {
    super.reassemble();
    _failed.clear();
    for (final MapEntry(:key, value: s) in _stages.entries) {
      // (The distance without the portrait fit, which the new stage adds.)
      _poses[key] = (s.orbit.yaw, s.orbit.pitch, s.orbit.distance / s.fit);
    }
    _stages.clear();
    _generation++;
  }

  void _setDebug({bool? wire, bool? guides, bool? stats}) {
    setState(() {
      _wire = wire ?? _wire;
      _guides = guides ?? _guides;
      _stats = stats ?? _stats;
      for (final s in _stages.values) {
        _apply(s);
      }
    });
  }

  void _frame(double dt) {
    final stage = _stage;
    if (stage == null) return;
    _idle += dt;
    stage.model.tick(dt);
    // Drift round slowly when left alone.
    if (_idle > 2.5) stage.orbit.yaw += dt * 0.2;
  }

  void _pick(int i) {
    if (i == _index) return;
    setState(() {
      _index = i;
      _stage?.model.setLights(headlights: _lights);
    });
  }

  void _toggleLights() {
    setState(() => _lights = !_lights);
    _stage?.model.setLights(headlights: _lights);
  }

  /// Which renderer drew the last frame, and why not the GPU if not.
  String _renderer(Scene3D scene) {
    if (scene.drawnOnGpu) return 'Renderer: GPU';
    if (_wire) return 'Renderer: canvas (wireframe)';
    final why = GpuSceneDevice.lastError;
    return 'Renderer: canvas${why == null ? '' : ' (GPU: $why)'}';
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    final models = widget.models;
    if (stage == null) {
      if (!_failed.containsKey(_index)) _buildSoon();
      return Scaffold(
        body: Stack(
          children: <Widget>[
            Positioned.fill(child: CustomPaint(painter: _Backdrop(widget.backdrop))),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (!_failed.containsKey(_index))
                    const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
                  const SizedBox(height: 14),
                  Text(
                    _failed.containsKey(_index)
                        ? "Couldn't build ${models[_index].label}: ${_failed[_index]}"
                        : 'Building ${models[_index].label}…',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, color: Color(0xFF9A9CA2)),
                  ),
                  if (_failed.containsKey(_index))
                    TextButton(
                      onPressed: () => setState(() => _index = (_index + 1) % models.length),
                      child: const Text('Next model'),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final m = stage.model;
    final screen = Scaffold(
      body: Stack(
        children: <Widget>[
          Positioned.fill(child: CustomPaint(painter: _Backdrop(widget.backdrop))),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, box) {
                stage.fitTo(box.maxWidth / box.maxHeight);
                return Listener(
                  onPointerDown: (_) => _idle = 0,
                  onPointerMove: (_) => _idle = 0,
                  onPointerSignal: (_) => _idle = 0,
                  // One view at a time (no cross-fade): each holds a GPU
                  // device with full-screen buffers, and two at once can run
                  // a phone short of memory.
                  child: Scene3DView(
                    // The wireframe is drawn by the canvas device.
                    key: ValueKey<String>('$_index-$_wire-$_generation'),
                    useGpu: !_wire,
                    scene: stage.scene,
                    orbit: stage.orbit,
                    onFrame: _frame,
                  ),
                );
              },
            ),
          ),
          if (!_clean)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            child: Column(
                              key: ValueKey<int>(_index),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  m.name,
                                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: 0.2),
                                ),
                                if (m.blurb.isNotEmpty) ...<Widget>[
                                  const SizedBox(height: 4),
                                  Text(m.blurb, style: const TextStyle(fontSize: 14, color: Color(0xFF9A9CA2))),
                                ],
                              ],
                            ),
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: _debug ? 'Close debug menu' : 'Debug menu',
                          isSelected: _debug,
                          onPressed: () => setState(() => _debug = !_debug),
                          icon: const Icon(Icons.bug_report_outlined),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: _lights ? 'Lights off' : 'Lights on',
                          onPressed: _toggleLights,
                          icon: Icon(_lights ? Icons.light_mode : Icons.light_mode_outlined),
                        ),
                      ],
                    ),
                    if (_debug) ...<Widget>[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          FilterChip(
                            label: const Text('Wireframe'),
                            selected: _wire,
                            onSelected: (on) => _setDebug(wire: on),
                          ),
                          FilterChip(
                            label: const Text('Grid & axes'),
                            selected: _guides,
                            onSelected: (on) => _setDebug(guides: on),
                          ),
                          FilterChip(
                            label: const Text('Stats'),
                            selected: _stats,
                            onSelected: (on) => _setDebug(stats: on),
                          ),
                        ],
                      ),
                      if (_stats)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          // Refreshed every second: the renderer can change
                          // after the first frames.
                          child: StreamBuilder<int>(
                            stream: Stream<int>.periodic(const Duration(seconds: 1), (i) => i),
                            builder: (context, _) => Text(
                              '${stage.stats.describe()}\n${_renderer(stage.scene)}',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFFB8BAC0),
                                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                      if (_guides)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Text(
                            '1 m grid · axes: x red (left), y green (up), z blue (forward)',
                            style: TextStyle(fontSize: 12, color: Color(0xFF8A8C92)),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          if (!_clean)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // The model's own actions (fire a missile...).
                      if (m.actions.isNotEmpty) ...<Widget>[
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: <Widget>[
                            for (final a in m.actions)
                              FilledButton.tonal(onPressed: () => setState(a.run), child: Text(a.label)),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (models.length > 1)
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: <Widget>[
                            for (int i = 0; i < models.length; i++)
                              ChoiceChip(
                                label: Text(models[i].label),
                                selected: i == _index,
                                onSelected: (_) => _pick(i),
                              ),
                          ],
                        ),
                      const SizedBox(height: 10),
                      const Text(
                        'Drag to orbit · scroll or pinch to zoom',
                        style: TextStyle(fontSize: 12, color: Color(0xFF6E7076)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (!_clean) return screen;
    return GestureDetector(
      onDoubleTap: () => _pick((_index + 1) % models.length),
      onLongPress: () {
        final actions = stage.model.actions;
        if (actions.isNotEmpty) setState(actions.first.run);
      },
      child: screen,
    );
  }
}

class _Backdrop extends CustomPainter {
  const _Backdrop(this.paintBackdrop);

  final void Function(Canvas canvas, Rect rect) paintBackdrop;

  @override
  void paint(Canvas canvas, Size size) => paintBackdrop(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(_Backdrop old) => old.paintBackdrop != paintBackdrop;
}
