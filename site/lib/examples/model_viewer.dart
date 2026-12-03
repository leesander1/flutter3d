// Models built in code: vehicles from the Showroom demo, each a Model class
// made of MeshBuilder shapes, with its own animation and actions. No asset
// files are loaded.
import 'package:flutter3d/bench.dart';
// ignore: implementation_imports
import 'package:showroom/src/garage.dart';

class ModelViewer {
  ModelViewer() {
    show(0);
  }

  /// Each model gets its own studio scene: key, fill and rim lights, a
  /// soft shadow and a floor that fades into the backdrop.
  late Scene3D scene;
  late OrbitController orbit;
  late Model model;
  int index = 0;

  /// Build the garage's model number [i] into a fresh studio.
  void show(int i) {
    index = i % kGarage.length;
    scene = buildStudio();
    model = kGarage[index].make(scene)..build();
    scene.device
      ..shadowCenter = model.focus
      ..shadowExtent = model.viewDistance * 0.4;
    orbit = OrbitController(
      target: model.focus,
      yaw: 0.75,
      pitch: 0.18,
      distance: model.viewDistance,
      minPitch: 0.02,
      maxPitch: 1.2,
      minDistance: model.viewDistance * 0.5,
      maxDistance: model.viewDistance * 1.6,
    );
  }

  /// "Next model", then whatever the model itself can do (fire a missile,
  /// raise the ladder). Labels can change, so read them again after a run.
  List<({String label, void Function() run})> get actions => <({String label, void Function() run})>[
        (label: 'Next model', run: () => show(index + 1)),
        ...model.actions,
      ];

  void tick(double dt) => model.tick(dt);
}
