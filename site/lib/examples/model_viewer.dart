// Models built in code: vehicles from the Showroom demo, each a Model class
// made of MeshBuilder shapes, with its own animation and actions. No asset
// files are loaded.
import 'package:flutter3d_engine/bench.dart';
// ignore: implementation_imports
import 'package:showroom/src/garage.dart';

/// One model in its own studio, with the camera that orbits it.
class _Stage {
  _Stage(int i)
      : scene = buildStudio(),
        orbit = OrbitController() {
    model = kGarage[i].make(scene)..build();
    scene.device
      ..shadowCenter = model.focus
      ..shadowExtent = model.viewDistance * 0.4;
    orbit
      ..target = model.focus
      ..yaw = 0.75
      ..pitch = 0.18
      ..distance = model.viewDistance
      ..minPitch = 0.02
      ..maxPitch = 1.2
      ..minDistance = model.viewDistance * 0.5
      ..maxDistance = model.viewDistance * 1.6
      ..snap();
  }

  final Scene3D scene;
  final OrbitController orbit;
  late final Model model;
}

class ModelViewer {
  ModelViewer() {
    show(0);
  }

  /// Each model gets its own studio scene (key, fill and rim lights, a soft
  /// shadow and a floor that fades into the backdrop), built the first time
  /// it is shown and kept, so coming back to a model is instant. Show the
  /// current [scene] with [orbit]; one view can switch between them.
  final List<_Stage?> _stages = List<_Stage?>.filled(kGarage.length, null);
  late _Stage _stage;
  int index = 0;

  Scene3D get scene => _stage.scene;
  OrbitController get orbit => _stage.orbit;
  Model get model => _stage.model;

  /// Show the garage's model number [i], building its studio if needed.
  void show(int i) {
    index = i % kGarage.length;
    _stage = _stages[index] ??= _Stage(index);
    // Build the next one while this one is on screen, so "Next model" is
    // instant too.
    final next = (index + 1) % kGarage.length;
    if (_stages[next] == null) {
      Future<void>.delayed(const Duration(milliseconds: 600), () => _stages[next] ??= _Stage(next));
    }
  }

  /// "Next model", then whatever the model itself can do (fire a missile,
  /// raise the ladder). Labels can change, so read them again after a run.
  List<({String label, void Function() run})> get actions => <({String label, void Function() run})>[
        (label: 'Next model', run: () => show(index + 1)),
        ...model.actions,
      ];

  void tick(double dt) => model.tick(dt);
}
