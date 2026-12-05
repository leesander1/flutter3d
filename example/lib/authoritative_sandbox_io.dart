/// Authoritative-server runner (native io targets).
///
/// Hosts an in-process [f3d.AuthoritativeServer] that owns a deterministic
/// [f3d.GameSimulation] and ticks it on a fixed-rate timer. A local
/// [f3d.ServerClient] replica reconciles to each authoritative `SNAPSHOT`, so
/// the screen renders the *server-confirmed* game state — the real
/// reconnection / host-migration story from docs/PROTOCOL.md, running live.
library;

import 'package:material_ui/material_ui.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

/// Tiles per side of the square grid.
const int kGridSize = 7;

/// Gold needed to win the sandbox economy.
const int kGoalGold = 200;

/// Gold a scripted drop (`SPAWN_BODY`) costs to fire on the authoritative
/// server. Running out of gold ends the sandbox (lose condition).
const int kDropCost = 15;

/// A headless `DrawTarget` that records each frame's draw list so the Canvas
/// painter can render exactly what the client sim submitted.
class _Recorder implements f3d.DrawTarget {
  final List<f3d.DrawCommand> commands = <f3d.DrawCommand>[];
  int _lastDrawCount = 0;

  void clear() => commands.clear();

  @override
  void drawCommands(List<f3d.DrawCommand> cmds) {
    commands
      ..clear()
      ..addAll(cmds);
    _lastDrawCount = cmds.length;
  }

  @override
  int get lastDrawCount => _lastDrawCount;
}

/// A live authoritative-server runner: start a server, join a client replica,
/// and play the build-&-economy loop reconciled to server snapshots.
class AuthoritativeSandboxScreen extends StatefulWidget {
  const AuthoritativeSandboxScreen({super.key});

  @override
  State<AuthoritativeSandboxScreen> createState() =>
      _AuthoritativeSandboxScreenState();
}

class _AuthoritativeSandboxScreenState
    extends State<AuthoritativeSandboxScreen> {
  final f3d.AssetLibrary _assets = f3d.AssetLibrary();
  final _Recorder _recorder = _Recorder();

  f3d.GameSimulation? _clientSim;
  f3d.AuthoritativeServer? _server;
  f3d.ServerClient? _client;
  f3d.RenderSystem? _renderSystem;

  String _status = 'starting…';
  int _mines = 0;
  int _drops = 0;
  bool _won = false;
  bool _lost = false;
  int _port = 0;

  @override
  void initState() {
    super.initState();
    _assets
      ..addMesh('cube', f3d.cuboidMesh())
      ..addMesh('building_0', f3d.cuboidMesh());
    _startServerAndJoin();
  }

  Future<void> _startServerAndJoin() async {
    // The authoritative sim owns the deterministic world: economy + physics
    // both run on the server so spawned drops fall and buildings mint there.
    // The server ticks it on a fixed-rate timer and broadcasts full snapshots.
    final serverSim = f3d.GameSimulation(assets: _assets);
    serverSim.world.systems.add(f3d.PhysicsSystem());
    final server = f3d.AuthoritativeServer(simulation: serverSim);
    _port = await server.start();
    _server = server;

    // The client replica renders. Register the SAME deterministic systems on
    // its world so prediction + rollback/loadSimulation stay in lockstep:
    // entities are rebuilt, but registered systems are not removed by
    // loadSimulation.
    final clientSim = f3d.GameSimulation(assets: _assets);
    clientSim.world.systems.add(f3d.PhysicsSystem());
    clientSim.world.systems.add(f3d.LightingSystem(ambient: 0.35));
    _clientSim = clientSim;
    _renderSystem = f3d.RenderSystem(device: _recorder);

    final client = f3d.ServerClient(simulation: clientSim);
    _client = client;
    client.onReady.listen((_) {
      if (!mounted) return;
      setState(() {
        _status = 'joined as player ${client.playerId} · server-confirmed';
      });
    });
    await client.connect('ws://127.0.0.1:$_port');
  }

  void _placeBuilding(double sx, double sy) {
    final client = _client;
    if (client == null || _won || _lost) return;
    final tile = _projection.screenToTile(sx, sy);
    if (tile == null) return;
    // Route through the authoritative path: sendInput predicts on the local
    // replica AND relays to the server; the next SNAPSHOT confirms.
    client.sendInput(
      type: 'PLACE_BUILDING',
      data: <String, dynamic>{'x': tile.x, 'z': tile.z, 'buildingType': 0},
    );
    _mines++;
  }

  /// Drop a falling body via an authoritative `SPAWN_BODY` INPUT. Costs gold
  /// ([kDropCost]) on the server; running out of gold ends the sandbox.
  void _dropBody() {
    final client = _client;
    if (client == null || _won || _lost) return;
    client.sendInput(
      type: 'SPAWN_BODY',
      data: <String, dynamic>{
        'meshAsset': 'cube',
        'position': <double>[0, 6.0 + _drops * 0.5, 0],
        'size': <double>[0.6, 0.6, 0.6],
        'cost': kDropCost,
      },
    );
    _drops++;
  }

  /// Evaluate the resource/goal loop from the server-confirmed replica state:
  /// reach [kGoalGold] to win, or exhaust gold to 0 to lose.
  void _evaluateGoal() {
    final sim = _clientSim;
    if (sim == null || _won || _lost) return;
    if (sim.economy.playerInventory.totalGold >= kGoalGold) {
      _won = true;
    } else if (sim.economy.playerInventory.totalGold == 0) {
      _lost = true;
    }
  }

  f3d.IsoProjectionMatrix get _projection => f3d.IsoProjectionMatrix(
        tileWidth: 40.0,
        tileHeight: 20.0,
        originX: 0.0,
        originY: 0.0,
      );

  void _stepAndRender() {
    final sim = _clientSim;
    final render = _renderSystem;
    if (sim == null || render == null) return;
    // Run the client world's deterministic systems for this frame: physics,
    // lighting, and the economy. The authoritative SNAPSHOT arriving between
    // frames rewinds any divergence back to server truth.
    sim.world.tick(1.0 / 20.0);
    _evaluateGoal();
    render.update(sim.world, 1.0 / 20.0);
  }

  @override
  Widget build(BuildContext context) {
    _stepAndRender();
    final sim = _clientSim;
    final client = _client;

    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              onTapDown: (details) =>
                  _placeBuilding(details.localPosition.dx, details.localPosition.dy),
              child: CustomPaint(
                painter: _RunnerPainter(
                  projection: _projection,
                  gridSize: kGridSize,
                  commands: _recorder.commands,
                ),
              ),
            ),
          ),
          Align(
            alignment: const Alignment(0, 0.95),
            child: f3d.UiLayer(
              root: f3d.UiPanel(
                color: const Color(0xCC223344),
                padding: const EdgeInsets.all(12),
                children: <f3d.UiNode>[
                  f3d.UiText('flutter3d · authoritative server runner'),
                  f3d.UiText(_status),
                  if (sim != null && client != null) ...<f3d.UiNode>[
                    f3d.UiText(
                        'gold \$${sim.economy.playerInventory.totalGold} '
                        '/ $kGoalGold (server-confirmed)'),
                    f3d.UiText('mines placed: $_mines'),
                    if (_won)
                      f3d.UiText('YOU WIN — reached \$$kGoalGold!',
                        style: const TextStyle(color: Colors.green, fontSize: 18))
                    else if (_lost)
                      f3d.UiText('GAME OVER — out of gold.',
                        style: const TextStyle(color: Colors.red, fontSize: 18))
                    else
                      f3d.UiButton('Drop a body (\$$kDropCost)', onPressed: _dropBody),
                    f3d.UiText('tap a tile to place a mine'),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _client?.close();
    _server?.shutdown();
    super.dispose();
  }
}

/// Renders the authoritative world: iso grid + the draw commands the client
/// sim submitted this frame.
class _RunnerPainter extends CustomPainter {
  _RunnerPainter({
    required this.projection,
    required this.gridSize,
    required this.commands,
  });

  final f3d.IsoProjectionMatrix projection;
  final int gridSize;
  final List<f3d.DrawCommand> commands;

  List<Offset> _tileCorners(int x, int z) {
    final tl = projection.projectTile2(x, z);
    final tr = projection.projectTile2(x + 1, z);
    final br = projection.projectTile2(x + 1, z + 1);
    final bl = projection.projectTile2(x, z + 1);
    return <Offset>[
      Offset(tl.x, tl.y),
      Offset(tr.x, tr.y),
      Offset(br.x, br.y),
      Offset(bl.x, bl.y),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (int x = 0; x < gridSize; x++) {
      for (int z = 0; z < gridSize; z++) {
        final paint = Paint()
          ..color = const Color(0xFF2B3A50)
          ..style = PaintingStyle.fill;
        final pts = _tileCorners(x, z);
        final path = Path()
          ..moveTo(pts[0].dx, pts[0].dy)
          ..lineTo(pts[1].dx, pts[1].dy)
          ..lineTo(pts[2].dx, pts[2].dy)
          ..lineTo(pts[3].dx, pts[3].dy)
          ..close();
        canvas.drawPath(path, paint);
      }
    }

    final bodyPaint = Paint()..color = const Color(0xFFE8D44D);
    for (final cmd in commands) {
      final t = cmd.model.getTranslation();
      final screen = Offset(
        t.x * 40.0,
        t.z * 20.0 - t.y * 20.0,
      );
      canvas.drawCircle(screen, 10, bodyPaint);
    }
  }

  @override
  bool shouldRepaint(_RunnerPainter oldDelegate) => true;
}
