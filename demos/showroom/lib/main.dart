/// Showroom — vehicles modelled in code with the flutter3d engine, on a
/// turntable in a studio. Drag to orbit, scroll or pinch to zoom, and pick
/// a vehicle along the bottom.
library;

import 'package:flutter3d/material.dart';

import 'src/garage.dart';
import 'src/studio.dart';
import 'src/vehicle.dart';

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

  _Stage get _stage => _stages.putIfAbsent(_index, () => _Stage(kGarage[_index]));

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
                      key: ValueKey<int>(_index),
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
              child: Row(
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
                    tooltip: _lights ? 'Lights off' : 'Lights on',
                    onPressed: _toggleLights,
                    icon: Icon(_lights ? Icons.light_mode : Icons.light_mode_outlined),
                  ),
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
