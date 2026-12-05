/// flutter3d example — a small 3D build-and-economy sandbox.
///
/// One `Scene3DView` shows a tiled field. It demonstrates, in one file:
///
///  * a scene drawn by the engine (GPU scene device where available, canvas
///    device otherwise) with an orbit camera,
///  * picking: tap a tile to build a mine on it,
///  * the deterministic economy: mines cost gold and mint it each tick
///    window; reach [kGoalGold] to win, run out to lose,
///  * physics: "Drop a crate" spawns a rigid body that falls and settles,
///  * motion: a new mine pops up with a tween,
///  * a HUD made of ordinary Flutter widgets over the 3D view.
///
/// The second screen ([AuthoritativeRunnerScreen]) runs the same game layer
/// through an authoritative server and a client replica.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'authoritative_sandbox.dart';

/// Tiles along each side of the field.
const int kGridSize = 12;

/// Gold needed to win.
const int kGoalGold = 200;

/// Gold a crate costs.
const int kDropCost = 5;

void main() => runApp(const SandboxApp());

class SandboxApp extends StatelessWidget {
  const SandboxApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'flutter3d sandbox',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true),
        home: const SandboxScreen(),
      );
}

/// The authoritative-server runner (native hosts a real server and a client
/// replica; web shows a native-only note).
class AuthoritativeRunnerScreen extends StatelessWidget {
  const AuthoritativeRunnerScreen({super.key});

  @override
  Widget build(BuildContext context) => const AuthoritativeSandboxScreen();
}

/// The economy, reporting each placement so the scene can dress the mine.
class _Economy extends f3d.EconomySystem {
  void Function(int entity)? placed;

  @override
  void onPlacement(int entityId, int x, int z, int buildingType) => placed?.call(entityId);
}

class SandboxScreen extends StatefulWidget {
  const SandboxScreen({super.key});

  @override
  State<SandboxScreen> createState() => _SandboxScreenState();
}

class _SandboxScreenState extends State<SandboxScreen> {
  // A named asset registry baked from a JSON authoring manifest; the game
  // layer looks meshes up in it by name.
  static final f3d.AssetLibrary _assets =
      f3d.buildAssetLibrary('{"assets": {"cube": {"type": "mesh", "builder": "cuboid"}}}')!;

  late final f3d.Scene3D _scene;
  final f3d.OrbitController _orbit = f3d.OrbitController(
    target: f3d.Vector3((kGridSize - 1) / 2, 0, (kGridSize - 1) / 2),
    yaw: 0.7,
    pitch: 0.7,
    distance: 19,
    minPitch: 0.15,
    maxPitch: 1.4,
    minDistance: 8,
    maxDistance: 40,
  );
  final _Economy _economy = _Economy()..playerInventory.totalGold = 100;

  late final f3d.Entity _ground;
  late final f3d.Mesh _mineMesh, _crateMesh;
  final math.Random _random = math.Random(4);

  int _mines = 0, _crates = 0;
  bool _won = false, _lost = false;
  double _owed = 0; // simulation time not yet ticked

  @override
  void initState() {
    super.initState();
    _scene = f3d.Scene3D(
      camera: f3d.Camera(fovDegrees: 36, near: 0.3, far: 200),
      ambient: 0.4,
      lights: <f3d.Light>[
        f3d.Light.directional(direction: f3d.Vector3(0.5, 0.8, 0.3), intensity: 0.75),
        f3d.Light.directional(
            direction: f3d.Vector3(-0.6, 0.3, -0.5), color: f3d.Vector4(0.6, 0.72, 1, 1), intensity: 0.3),
      ],
    );
    _scene.device
      ..shadowPlaneY = 0.0
      ..shadowDirection = f3d.Vector3(-0.5, -0.8, -0.3)
      ..shadowOpacity = 0.4
      ..fogColor = f3d.Vector3(0.05, 0.07, 0.1)
      ..fogStart = 28
      ..fogEnd = 70;
    _scene.minPixelScale = 2;
    // Physics runs on the scene's world at a fixed 20 ticks a second.
    _scene.world.systems.add(f3d.PhysicsSystem());

    _ground = _scene.add(_fieldMesh(), surface: f3d.Surface(specular: 0.05, layer: -1, castsShadow: false));
    _mineMesh = _buildMine();
    _crateMesh = (f3d.MeshBuilder(color: f3d.Vector4(0.85, 0.6, 0.3, 1))
          // RigidBody size is the full extent and scales the mesh, so the
          // mesh itself is a unit cube.
          ..roundedBox(f3d.Vector3.zero(), f3d.Vector3.all(1), 0.08))
        .build();
    _economy.placed = _dressMine;
  }

  /// A checkerboard of tiles, one quad each, centred on whole numbers so
  /// tile (x, z) covers x - 0.5 .. x + 0.5.
  f3d.Mesh _fieldMesh() {
    final b = f3d.MeshBuilder();
    for (int z = 0; z < kGridSize; z++) {
      for (int x = 0; x < kGridSize; x++) {
        final c = (x + z).isEven ? f3d.Vector4(0.24, 0.42, 0.27, 1) : f3d.Vector4(0.21, 0.37, 0.25, 1);
        b.quad(f3d.Vector3(x - 0.5, 0, z + 0.5), f3d.Vector3(x + 0.5, 0, z + 0.5), f3d.Vector3(x + 0.5, 0, z - 0.5),
            f3d.Vector3(x - 0.5, 0, z - 0.5),
            color: c);
      }
    }
    return b.build();
  }

  /// A little mine: a stone base, a timber frame and a heap of gold.
  f3d.Mesh _buildMine() {
    final b = f3d.MeshBuilder();
    b.roundedBox(f3d.Vector3(0, 0.12, 0), f3d.Vector3(0.82, 0.24, 0.82), 0.05, color: f3d.Vector4(0.5, 0.5, 0.52, 1));
    for (final x in <double>[-0.28, 0.28]) {
      b.box(f3d.Vector3(x, 0.55, 0), f3d.Vector3(0.08, 0.62, 0.08), color: f3d.Vector4(0.45, 0.3, 0.18, 1));
    }
    b.wedge(f3d.Vector3(0, 0.95, 0), f3d.Vector3(0.8, 0.22, 0.5),
        insetFront: 0.2, insetBack: 0.2, color: f3d.Vector4(0.6, 0.25, 0.2, 1));
    b.sphere(f3d.Vector3(0, 0.34, 0.18), 0.16, segments: 10, rings: 6, color: f3d.Vector4(1, 0.82, 0.2, 1));
    return b.build();
  }

  /// Swap the placeholder mesh the game layer gave a new mine for the real
  /// model, and pop it up with a tween.
  void _dressMine(int entity) {
    final world = _scene.world;
    world.componentOf<f3d.MeshRender>(entity)?.mesh = _mineMesh;
    world.addComponent(entity, f3d.Surface(specular: 0.4, shininess: 30));
    _scene.setScale(entity, f3d.Vector3(1, 0.01, 1));
    _scene.motion.scaleTo(world, entity, f3d.Vector3.all(1), 0.5, ease: f3d.Ease.outBack);
  }

  void _onPick(f3d.PickHit? hit) {
    if (hit == null || hit.entity != _ground || _won || _lost) return;
    final x = (hit.point.x + 0.5).floor(), z = (hit.point.z + 0.5).floor();
    if (x < 0 || z < 0 || x >= kGridSize || z >= kGridSize) return;
    // Cost check, occupancy check and spawn all happen in the economy, so
    // the same call is safe inside a lockstep command handler.
    final placed = _economy.placeBuilding(
      _scene.world,
      x: x,
      z: z,
      buildingType: 0,
      building: f3d.BuildingComponent(
        type: 0,
        productionRateTicks: 10,
        cost: f3d.buildingCost(buildingType: 0, x: x, z: z),
      ),
      assets: _assets,
    );
    if (placed) setState(() => _mines++);
  }

  void _dropCrate() {
    if (_won || _lost || _economy.playerInventory.totalGold < kDropCost) return;
    _economy.playerInventory.totalGold -= kDropCost;
    final world = _scene.world;
    final e = world.spawn();
    final size = 0.5 + _random.nextDouble() * 0.5;
    world.addComponent(
        e,
        f3d.RigidBody(
          position: f3d.Vector3(
              2 + _random.nextDouble() * (kGridSize - 5), 7 + _random.nextDouble() * 3, 2 + _random.nextDouble() * (kGridSize - 5)),
          size: f3d.Vector3.all(size),
          // A random tumble: crates land on edges and corners, tip over and
          // pile up (the solver handles rotation and friction).
          rotation: f3d.Quaternion.axisAngle(
              f3d.Vector3(_random.nextDouble() - 0.5, _random.nextDouble() - 0.5, _random.nextDouble() - 0.5)..normalize(),
              _random.nextDouble() * math.pi),
          angularVelocity: f3d.Vector3(_random.nextDouble() - 0.5, _random.nextDouble() - 0.5, _random.nextDouble() - 0.5) * 2,
        )..restitution = 0.25);
    world.addComponent(e, f3d.MeshRender(_crateMesh));
    world.addComponent(e, f3d.Surface(specular: 0.3, shininess: 20));
    setState(() => _crates++);
  }

  void _frame(double dt) {
    // Fixed-step simulation, however fast frames arrive.
    const step = 1 / 20;
    _owed = math.min(_owed + dt, step * 5);
    var ticked = false;
    while (_owed >= step) {
      _owed -= step;
      _scene.world.tick(step);
      _economy.update(_scene.world, step);
      ticked = true;
    }
    if (!ticked) return;
    final gold = _economy.playerInventory.totalGold;
    final won = gold >= kGoalGold, lost = !won && gold < kDropCost && _mines == 0;
    if (won != _won || lost != _lost || mounted) {
      setState(() {
        _won = _won || won;
        _lost = _lost || lost;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final gold = _economy.playerInventory.totalGold;
    return Scaffold(
      backgroundColor: const Color(0xFF0D1219),
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: f3d.Scene3DView(scene: _scene, orbit: _orbit, onFrame: _frame, onPick: _onPick),
          ),
          Positioned(
            left: 16,
            top: 16,
            child: SafeArea(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xCC0D1219),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF263040)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text('Gold  $gold / $kGoalGold', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('Mines $_mines   Crates $_crates', style: const TextStyle(color: Colors.white70)),
                    if (_won) const Text('You win!', style: TextStyle(color: Color(0xFF7CE38B), fontWeight: FontWeight.w700)),
                    if (_lost) const Text('Out of gold', style: TextStyle(color: Color(0xFFFF7B72), fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FilledButton(onPressed: _dropCrate, child: const Text('Drop a crate ($kDropCost)')),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () => Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => const AuthoritativeRunnerScreen())),
                          child: const Text('Server runner'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Positioned(
            left: 16,
            bottom: 16,
            child: SafeArea(
              child: Text('Tap a tile to build a mine · drag to orbit · scroll to zoom',
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }
}
