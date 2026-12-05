/// The live examples: each is a small class in `lib/examples/`, run here
/// beside its own source.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:material_ui/material_ui.dart';

import '../examples/instancing.dart';
import '../examples/materials.dart';
import '../examples/model_viewer.dart';
import '../examples/particles.dart';
import '../examples/physics_crates.dart';
import '../examples/spinning_cube.dart';
import 'theme.dart';

typedef Action = ({String label, void Function() run});

/// A running example, seen through what every example class has.
class Live {
  Live({required this.scene, required this.orbit, required this.tick, List<Action> Function()? actions})
      : actions = actions ?? (() => const <Action>[]);

  final f3d.Scene3D Function() scene;
  final f3d.OrbitController Function() orbit;
  final void Function(double dt) tick;
  final List<Action> Function() actions;
}

class Example {
  const Example(this.id, this.title, this.blurb, this.file, this.make, {this.tags = const <String>[]});
  final String id, title, blurb;

  /// Its source file in `lib/examples/`.
  final String file;
  final Live Function() make;
  final List<String> tags;
}

final List<Example> kExamples = <Example>[
  Example('spinning-cube', 'Spinning cube', 'The smallest scene: a camera, a light and a mesh, turned every frame.',
      'spinning_cube.dart', () {
    final d = SpinningCube();
    return Live(scene: () => d.scene, orbit: () => d.orbit, tick: d.tick);
  }, tags: <String>['Scene3D', 'MeshBuilder']),
  Example('models', 'Models from code',
      'Vehicles from the Showroom demo. Every part is a MeshBuilder shape; each model animates and has its own actions.',
      'model_viewer.dart', () {
    final d = ModelViewer();
    return Live(scene: () => d.scene, orbit: () => d.orbit, tick: d.tick, actions: () => d.actions);
  }, tags: <String>['Model', 'Vehicle', 'actions']),
  Example('materials', 'Materials & lights',
      'Matte, glossy, mirror, glowing, textured and unlit surfaces under a moving point light and a spot light.',
      'materials.dart', () {
    final d = Materials();
    return Live(scene: () => d.scene, orbit: () => d.orbit, tick: d.tick);
  }, tags: <String>['Surface', 'Light', 'normal maps', 'bloom']),
  Example('physics', 'Physics', 'Crates and balls tumble, collide and pile up, stepped at a fixed rate.',
      'physics_crates.dart', () {
    final d = PhysicsCrates();
    return Live(scene: () => d.scene, orbit: () => d.orbit, tick: d.tick, actions: () => d.actions);
  }, tags: <String>['PhysicsSystem', 'RigidBody']),
  Example('particles', 'Particles', 'A campfire: flames, smoke drifting in the wind, and flickering firelight.',
      'particles.dart', () {
    final d = Campfire();
    return Live(scene: () => d.scene, orbit: () => d.orbit, tick: d.tick, actions: () => d.actions);
  }, tags: <String>['ParticleEmitter', 'point light']),
  Example('instancing', 'Instancing', '4,096 pillars in one draw call, each with its own height and tint every frame.',
      'instancing.dart', () {
    final d = Instancing();
    return Live(scene: () => d.scene, orbit: () => d.orbit, tick: d.tick);
  }, tags: <String>['InstancedMesh']),
];

Example? exampleById(String id) {
  for (final e in kExamples) {
    if (e.id == id) return e;
  }
  return null;
}

/// An example running in a 3D view, with its action buttons along the
/// bottom. Drag to orbit, scroll or pinch to zoom.
class LiveView extends StatefulWidget {
  const LiveView(this.example, {super.key, this.radius = 14, this.showHint = true});

  final Example example;
  final double radius;
  final bool showHint;

  @override
  State<LiveView> createState() => _LiveViewState();
}

class _LiveViewState extends State<LiveView> {
  /// Examples already running, by id: switching back to one is instant and
  /// finds it as it was left.
  static final Map<String, Live> _running = <String, Live>{};

  Live get _live => _running[widget.example.id] ??= widget.example.make();

  @override
  Widget build(BuildContext context) {
    final scene = _live.scene();
    final actions = _live.actions();
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.3),
            radius: 1.2,
            colors: <Color>[Color(0xFF1A2440), Color(0xFF080C18)],
          ),
        ),
        child: Stack(children: <Widget>[
          Positioned.fill(
            // One view for every example: it keeps its GPU device when the
            // scene changes, which is what makes switching quick.
            child: f3d.Scene3DView(
              scene: scene,
              orbit: _live.orbit(),
              onFrame: _live.tick,
            ),
          ),
          if (actions.isNotEmpty)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                for (final a in actions)
                  ActionChip(
                    label: Text(a.label, style: Type.sans(size: 13, weight: FontWeight.w600)),
                    backgroundColor: const Color(0xCC0E1424),
                    side: const BorderSide(color: Palette.line),
                    shape: const StadiumBorder(),
                    onPressed: () => setState(a.run),
                  ),
              ]),
            ),
          if (widget.showHint)
            Positioned(
              right: 14,
              top: 12,
              child: IgnorePointer(
                child: Text('drag to orbit · scroll to zoom', style: Type.sans(size: 11, color: Palette.faint)),
              ),
            ),
        ]),
      ),
    );
  }
}
