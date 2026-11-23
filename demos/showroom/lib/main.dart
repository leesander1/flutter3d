/// Showroom — vehicles modelled in code with the flutter3d engine, on a
/// turntable in a studio. Drag to orbit, scroll or pinch to zoom, and pick
/// a vehicle along the bottom.
///
/// It is also the bench for building models: hot reload rebuilds the
/// vehicles from their code, and the debug menu (the bug button) shows a
/// wireframe, a 1 m grid with axes, and the model's triangle count and
/// size.
library;

import 'package:flutter3d/material.dart';

import 'package:flutter3d/modeling.dart';

import 'src/garage.dart';
import 'src/studio.dart';

void main() => runApp(const ShowroomApp());

class ShowroomApp extends StatelessWidget {
  const ShowroomApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Showroom',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true).copyWith(scaffoldBackgroundColor: const Color(0xFF090909)),
    home: const Showroom(),
  );
}

/// One vehicle on its own turntable: its scene, the vehicle, its camera.
class _Stage {
  _Stage(GarageEntry entry) : scene = buildStudio() {
    vehicle = entry.make(scene)..build();
    stats = measureModel(scene, vehicle.root);
    // The studio's own meshes (the floor), hidden in the wireframe view.
    final mine = subtreeOf(scene.world, vehicle.root).toSet();
    studio = <Entity>[
      for (final e in scene.world.entities)
        if (!mine.contains(e) && scene.world.componentOf<MeshRender>(e) != null) e,
    ];
    guides = scene.add(guidesMesh(), surface: Surface(unlit: true, castsShadow: false));
    orbit = OrbitController(
      target: vehicle.focus,
      yaw: 0.75,
      pitch: 0.16,
      distance: vehicle.viewDistance,
      minPitch: 0.02,
      maxPitch: 1.2,
      minDistance: vehicle.viewDistance * 0.55,
      maxDistance: vehicle.viewDistance * 1.6,
      damping: 6,
    );
  }

  final Scene3D scene;
  late final Vehicle vehicle;
  late final ModelStats stats;

  /// The 1 m grid and the axes, shown from the debug menu.
  late final Entity guides;

  /// The studio's meshes (not the vehicle's).
  late final List<Entity> studio;
  late final OrbitController orbit;
  double _fit = 1;

  /// Stand further back on narrow (portrait) screens so the whole vehicle
  /// fits across: the camera's field of view is fixed vertically.
  void fitTo(double aspect) {
    final fit = (1.3 / aspect).clamp(1.0, 2.6);
    if ((fit - _fit).abs() < 0.01) return;
    final base = vehicle.viewDistance;
    orbit
      ..distance = orbit.distance / _fit * fit
      ..minDistance = base * 0.55 * fit
      ..maxDistance = base * 1.6 * fit;
    _fit = fit;
  }
}

class Showroom extends StatefulWidget {
  const Showroom({super.key});

  @override
  State<Showroom> createState() => _ShowroomState();
}

class _ShowroomState extends State<Showroom> {
  final Map<int, _Stage> _stages = <int, _Stage>{};
  int _index = 0;
  bool _lights = true;
  double _idle = 10; // seconds since the last drag

  // Debug menu: open, wireframe, grid and axes, stats.
  bool _debug = false, _wire = false, _guides = false, _stats = false;

  /// Bumped on hot reload so the views are rebuilt with fresh scenes.
  int _generation = 0;

  _Stage get _stage => _stages.putIfAbsent(_index, () => _apply(_Stage(kGarage[_index])));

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
    for (final e in s.studio) {
      s.scene.setVisible(e, !_wire);
    }
    s.scene.setVisible(s.guides, _guides);
    s.vehicle.setLights(headlights: _lights);
    return s;
  }

  /// Hot reload runs the models' code again: drop the built vehicles so
  /// the next frame builds them afresh.
  @override
  void reassemble() {
    super.reassemble();
    // Keep each camera where it was.
    for (final MapEntry(:key, value: s) in _stages.entries) {
      // (The distance without the portrait fit, which the new stage adds.)
      _poses[key] = (s.orbit.yaw, s.orbit.pitch, s.orbit.distance / s._fit);
    }
    _stages.clear();
    _generation++;
  }

  /// Camera poses carried across a hot reload.
  final Map<int, (double, double, double)> _poses = <int, (double, double, double)>{};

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
    _idle += dt;
    _stage.vehicle.tick(dt);
    // Drift round slowly when left alone.
    if (_idle > 2.5) _stage.orbit.yaw += dt * 0.2;
  }

  void _pick(int i) {
    if (i == _index) return;
    setState(() {
      _index = i;
      _stage.vehicle.setLights(headlights: _lights);
    });
  }

  void _toggleLights() {
    setState(() => _lights = !_lights);
    _stage.vehicle.setLights(headlights: _lights);
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    final v = stage.vehicle;
    return Scaffold(
      body: Stack(
        children: <Widget>[
          const Positioned.fill(child: CustomPaint(painter: _Backdrop())),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, box) {
                stage.fitTo(box.maxWidth / box.maxHeight);
                return Listener(
                  onPointerDown: (_) => _idle = 0,
                  onPointerMove: (_) => _idle = 0,
                  onPointerSignal: (_) => _idle = 0,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    child: Scene3DView(
                      // The wireframe is drawn by the canvas device.
                      key: ValueKey<String>('$_index-$_wire-$_generation'),
                      useGpu: !_wire,
                      scene: stage.scene,
                      orbit: stage.orbit,
                      onFrame: _frame,
                    ),
                  ),
                );
              },
            ),
          ),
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
                                v.name,
                                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: 0.2),
                              ),
                              const SizedBox(height: 4),
                              Text(v.blurb, style: const TextStyle(fontSize: 14, color: Color(0xFF9A9CA2))),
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
                        child: Text(
                          stage.stats.describe(),
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFFB8BAC0),
                            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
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
                    if (v.actions.isNotEmpty) ...<Widget>[
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: <Widget>[
                          for (final a in v.actions)
                            FilledButton.tonal(
                              onPressed: () => setState(a.run),
                              child: Text(a.label),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: <Widget>[
                        for (int i = 0; i < kGarage.length; i++)
                          ChoiceChip(label: Text(kGarage[i].label), selected: i == _index, onSelected: (_) => _pick(i)),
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
  }
}

class _Backdrop extends CustomPainter {
  const _Backdrop();

  @override
  void paint(Canvas canvas, Size size) => paintStudioBackdrop(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(_Backdrop old) => false;
}
