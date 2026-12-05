/// RTS Game game screen — hosts the deterministic simulation + isometric renderer.
///
/// M4: replaces the M0 scaffold with a real rts_game world. The screen seeds a
/// tile grid + players, steps a [RtsSimulation] through the engine's fixed
/// tick, and paints terrain/buildings/units via [RtsRenderer]. Tap-to-select
/// resolves screen coords back to a tile via [f3d.IsoProjectionMatrix.screenToTile].
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'ai.dart';
import 'commands.dart';
import 'content.dart';
import 'fog.dart';
import 'fx.dart';
import 'gpu_scene.dart';
import 'lobby.dart';
import 'lockstep.dart';
import 'net.dart';
import 'perf.dart';
import 'renderer.dart';
import 'sim.dart';
import 'simulation.dart';
import 'sound.dart';
import 'ui.dart';

/// Iso grid size (tiles per side): a 64x64 region, 4096 tiles.
const int kGridSize = 64;

/// The human player's id (always 0 in solo/AI skirmish seeds).
const int kHumanPlayerId = 0;

/// Town-center tile of the human city (west) and the rival AI town (east).
const (int, int) kHumanTown = (14, 48);
const (int, int) kAiTown = (49, 47);

/// A seeded rts_game skirmish world for [mode]: human player 0 plus one AI seat
/// in AI skirmish mode.
RtsSimulation buildSimulation(RtsMode mode) {
  final sim = RtsSimulation(
    aiSeats: mode == RtsMode.ai
        ? <RtsAI>[
            // The rival gathers for ~4 minutes and marches with at least six
            // soldiers, giving the player time to build up and defend.
            RtsAI(
              playerId: 1,
              seed: 12345,
              attackAfterTick: 20 * 60 * 4,
              minWave: 6,
              // It plays under fog of war too, and has to scout you out.
              fogGridSize: kGridSize,
            ),
          ]
        : <RtsAI>[],
    ticksPerSecond: 20,
  );

  // Seed the tile grid with a generated Greek landscape (see _seedTerrain).
  for (int x = 0; x < kGridSize; x++) {
    for (int z = 0; z < kGridSize; z++) {
      final e = sim.world.spawn();
      sim.world.addComponent(
        e,
        RtsTile(x: x, z: z, terrain: _seedTerrain(x, z)),
      );
    }
  }

  // Players.
  rtsAddPlayer(sim.world, 0, 0xFF4466AA); // human (blue)
  rtsAddPlayer(sim.world, 1, 0xFFAA4433); // AI (red)

  // The human city-state in the west: a town center ringed by houses,
  // civic and military buildings, farms on the farmland toward the coast,
  // raw-material producers by the forest and the outcrop east of town, and a
  // dock on the nearest shore. One house is still going up.
  final (tc, tz) = kHumanTown;
  void b(int kind, int dx, int dz, {int left = 0}) => _spawnBuilding(
    sim.world,
    0,
    kind,
    tc + dx,
    tz + dz,
    buildTicksLeft: left,
  );
  b(BuildingKind.townCenter, 0, 0);
  b(BuildingKind.house, 1, 0);
  b(BuildingKind.house, -1, 0);
  b(BuildingKind.house, 0, 1);
  b(BuildingKind.house, 0, -1);
  b(BuildingKind.house, 2, -1, left: 12 * GameContent.buildTimeScale);
  b(BuildingKind.house, -2, 1);
  b(BuildingKind.granary, -3, 0);
  b(BuildingKind.temple, 3, -1);
  b(BuildingKind.market, 3, 1);
  b(BuildingKind.barracks, -3, 2);
  b(BuildingKind.academy, 3, 3);
  b(BuildingKind.stable, -3, 3);
  b(BuildingKind.tower, 1, 5);
  b(BuildingKind.lumberCamp, -1, -2);
  b(BuildingKind.quarry, 7, -2);
  b(BuildingKind.mine, 7, -1);
  b(BuildingKind.mine, 7, 0);
  b(BuildingKind.farm, -2, 4);
  b(BuildingKind.farm, -1, 4);
  b(BuildingKind.farm, 0, 4);
  final dock = _shoreSite(sim.world, tc + 4, tz + 6);
  if (dock != null) {
    _spawnBuilding(sim.world, 0, BuildingKind.dock, dock.$1, dock.$2);
  }

  // Units around the town: villagers to work the farms, camp, quarry and
  // mines, and to build, plus a hoplite escort.
  _spawnUnit(sim.world, 0, UnitKind.villager, tc, tz + 2);
  _spawnUnit(sim.world, 0, UnitKind.villager, tc + 3, tz);
  _spawnUnit(sim.world, 0, UnitKind.villager, tc - 1, tz + 3);
  _spawnUnit(sim.world, 0, UnitKind.villager, tc - 2, tz - 1);
  _spawnUnit(sim.world, 0, UnitKind.villager, tc + 5, tz - 1);
  _spawnUnit(sim.world, 0, UnitKind.villager, tc + 1, tz + 3);
  _spawnUnit(sim.world, 0, UnitKind.hoplite, tc + 2, tz + 2);
  _spawnUnit(sim.world, 0, UnitKind.hoplite, tc + 2, tz + 4);
  _spawnUnit(sim.world, 0, UnitKind.archer, tc + 1, tz + 4);

  // The rival AI town in the east, across the contested middle of the map:
  // a town center, houses, barracks, and a small guard.
  final (ax, az) = kAiTown;
  _spawnBuilding(sim.world, 1, BuildingKind.townCenter, ax, az);
  _spawnBuilding(sim.world, 1, BuildingKind.house, ax + 1, az);
  _spawnBuilding(sim.world, 1, BuildingKind.house, ax, az + 1);
  _spawnBuilding(sim.world, 1, BuildingKind.barracks, ax + 1, az + 1);
  _spawnBuilding(sim.world, 1, BuildingKind.farm, ax - 1, az + 3);
  for (final (dx, dz) in <(int, int)>[(0, 2), (-1, 2), (1, -1), (-2, 0)]) {
    _spawnUnit(sim.world, 1, UnitKind.villager, ax + dx, az + dz);
  }
  _spawnUnit(sim.world, 1, UnitKind.hoplite, ax - 1, az);
  _spawnUnit(sim.world, 1, UnitKind.hoplite, ax - 1, az + 1);
  _spawnUnit(sim.world, 1, UnitKind.archer, ax, az - 1);

  return sim;
}

/// The free legal dock site nearest (x, z), or null.
(int, int)? _shoreSite(f3d.World world, int x, int z) {
  (int, int)? best;
  var bestD = 1 << 30;
  for (int dx = -8; dx <= 8; dx++) {
    for (int dz = -8; dz <= 8; dz++) {
      final t = rtsTileAt(world, x + dx, z + dz);
      if (t == null || t.occupant != null) continue;
      if (t.terrain != TerrainType.coast) continue;
      if (!rtsDockSiteOk(world, t.x, t.z)) continue;
      final d = dx * dx + dz * dz;
      if (d < bestD) {
        bestD = d;
        best = (t.x, t.z);
      }
    }
  }
  return best;
}

/// Spawn a [RtsBuilding] entity owned by [player] at tile (x, z), with the
/// requested [kind] and construction progress ([buildTicksLeft], 0 = done).
void _spawnBuilding(
  f3d.World world,
  int player,
  int kind,
  int x,
  int z, {
  int buildTicksLeft = 0,
}) {
  final def = GameContent.building(kind)!;
  final e = world.spawn();
  world.addComponent(
    e,
    RtsBuilding(
      owner: player,
      kind: kind,
      hp: def.hp,
      maxHp: def.hp,
      defense: def.defense,
      buildTicksLeft: buildTicksLeft,
      x: x,
      z: z,
    ),
  );
  // Claim the tile, exactly as a player-placed building does, so the seeded
  // city can be demolished and can't be built over.
  rtsTileAt(world, x, z)?.occupant = e;
}

/// Spawn a [RtsUnit] entity owned by [player] at tile (x, z).
void _spawnUnit(f3d.World world, int player, int kind, int x, int z) {
  final def = GameContent.unit(kind)!;
  final e = world.spawn();
  world.addComponent(
    e,
    RtsUnit(
      owner: player,
      kind: kind,
      hp: def.hp,
      speed: def.speed,
      attack: def.attack,
      attackCooldown: 0,
      tileX: x,
      tileZ: z,
    ),
  );
  // Seeded units are citizens too: count them against the population cap.
  final owner = _player(world, player);
  if (owner != null) owner.population += 1;
}

RtsPlayer? _player(f3d.World world, int id) {
  for (final e in world.query<RtsPlayer>()) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == id) return p;
  }
  return null;
}

// --- Map generation --------------------------------------------------------

/// Tile hash for map generation. 32-bit xorshift only, so native and web
/// (JavaScript doubles) generate the identical map.
int _mapHash(int x, int z, int s) {
  int h =
      ((x + 31) * 7919 + (z + 17) * 104729 + (s + 5) * 1299709) & 0xFFFFFFFF;
  if (h == 0) h = 0x9E3779B9;
  for (int i = 0; i < 3; i++) {
    h ^= (h << 13) & 0xFFFFFFFF;
    h ^= h >> 17;
    h ^= (h << 5) & 0xFFFFFFFF;
    h &= 0xFFFFFFFF;
  }
  return h & 0x7fffffff;
}

/// Smooth value noise in 0..1 with cells [cell] tiles wide.
double _noise(int x, int z, double cell, int seed) {
  final fx = x / cell, fz = z / cell;
  final x0 = fx.floor(), z0 = fz.floor();
  double r(int a, int b) => (_mapHash(a, b, seed) % 10007) / 10007.0;
  double sm(double t) => t * t * (3 - 2 * t);
  final tx = sm(fx - x0), tz = sm(fz - z0);
  final a = r(x0, z0) + (r(x0 + 1, z0) - r(x0, z0)) * tx;
  final c = r(x0, z0 + 1) + (r(x0 + 1, z0 + 1) - r(x0, z0 + 1)) * tx;
  return a + (c - a) * tz;
}

/// Row where the southern sea starts in column [x] (winding coastline with a
/// few bays and headlands).
int _shoreRow(int x) =>
    kGridSize -
    7 +
    (2.8 * math.sin(x * 0.19) + 1.6 * math.sin(x * 0.47 + 1.3)).round();

/// True inside the ellipse at (cx, cz) with radii (rx, rz), its rim
/// roughened by noise so it reads as a natural shore.
bool _lake(int x, int z, double cx, double cz, double rx, double rz, int seed) {
  final lx = (x - cx) / rx, lz = (z - cz) / rz;
  return lx * lx + lz * lz + (_noise(x, z, 3, seed) - 0.5) * 0.6 < 1;
}

/// Deterministic Greek landscape for the seeded map, laid out relative to
/// [kGridSize]:
///   * a winding sea along the south edge, with both towns near its shore,
///   * a large lake in the north-center and a smaller one in the west,
///   * patches of forest from value noise, thick along the north and edges,
///   * rock / ore / marble outcrops, a guaranteed quarry-and-mine outcrop
///     east of each town, and a rich contested belt in the middle,
///   * farmland between each town and the sea,
///   * open grass around each town so the city has room to grow.
TerrainType _seedTerrain(int x, int z) {
  const g = kGridSize;
  // Sea.
  if (z >= _shoreRow(x)) return TerrainType.coast;
  // Lakes.
  if (_lake(x, z, g * 0.5, g * 0.2, g * 0.115, g * 0.08, 9) ||
      _lake(x, z, g * 0.18, g * 0.36, g * 0.05, g * 0.038, 10)) {
    return TerrainType.coast;
  }

  for (final (tx, tz) in <(int, int)>[kHumanTown, kAiTown]) {
    final dx = x - tx, dz = z - tz;
    // Guaranteed outcrop for the quarry and mines, 7 tiles east of town.
    if (dx >= 7 && dx <= 8 && dz >= -3 && dz <= 1) {
      return dx == 8 && dz == -1
          ? TerrainType.marble
          : (dz <= -2 ? TerrainType.rock : TerrainType.ore);
    }
    // Forest edge behind the lumber camp.
    if (dx >= -3 && dx <= 0 && dz >= -5 && dz <= -3) return TerrainType.forest;
    // Farmland toward the sea.
    if (dx >= -3 && dx <= 1 && dz >= 4 && dz <= 5) return TerrainType.farmland;
    // Open ground around the town.
    if (dx * dx + dz * dz <= 42) return TerrainType.grass;
  }

  // Wooded edges of the map (north and the east/west borders).
  if (x <= 1 || x >= g - 2 || z <= 1) return TerrainType.forest;
  final f =
      _noise(x, z, 7, 1) + (z < g * 0.35 ? 0.12 : 0) - (z > g * 0.65 ? 0.1 : 0);
  if (f > 0.64) return TerrainType.forest;

  // Outcrops: denser in the contested middle belt between the towns.
  final mid = (x - g ~/ 2).abs() <= 3 && z >= g * 0.3 && z <= g * 0.72;
  final o = _noise(x, z, 4, 2) + (mid ? 0.2 : 0);
  if (o > 0.8) {
    final k = _mapHash(x, z, 3) % 10;
    if (mid && k < 3) return TerrainType.marble;
    if (k < 5) return TerrainType.ore;
    return TerrainType.rock;
  }
  if (z >= _shoreRow(x) - 2 && _noise(x, z, 4, 4) > 0.6) {
    return TerrainType.farmland;
  }
  return TerrainType.grass;
}

class RtsGameScreen extends StatefulWidget {
  const RtsGameScreen({
    super.key,
    required this.mode,
    this.lobby,
    this.client,
    this.match,
    this.fogOfWar = true,
  });

  /// Draw the models with the GPU where the platform has one (Metal,
  /// Vulkan, WebGPU); the canvas draws everything when false or when no GPU
  /// device starts.
  static bool useGpu = true;

  /// When set (live PvP over the relay), the match steps the sim and carries
  /// this device's orders; the screen plays as [RtsMatch.me].
  final RtsMatch? match;

  final RtsMode mode;

  /// Hide what your units and buildings haven't discovered (on by default).
  final bool fogOfWar;

  /// When set (PvP host), the authoritative [RtsLobby] drives stepping and
  /// input. The host's view renders the lobby's authoritative sim directly.
  final RtsLobby? lobby;

  /// When set (PvP replica), a [RtsLobbyClient] reconciles the local view to
  /// host snapshots. The local sim never steps on its own.
  final RtsLobbyClient? client;

  @override
  State<RtsGameScreen> createState() => _RtsGameScreenState();

  /// How many times the screen's widgets have been built (for tests: the
  /// world repaints every frame without rebuilding them).
  /// How long an event ("House complete") stays in the on-screen log, in
  /// milliseconds of wall time.
  static int eventLogMs = 5000;

  @visibleForTesting
  static int debugBuilds = 0;
}

class _RtsGameScreenState extends State<RtsGameScreen> {
  late RtsSimulation _sim;
  RtsSession? _session;
  RtsLobby? _lobby;
  RtsLobbyClient? _client;
  /// The models on the GPU (see gpu_scene.dart).
  late final RtsGpuScene _gpu = RtsGpuScene(projection: _projection, gridSize: kGridSize);

  late f3d.IsoProjectionMatrix _projection;
  late RtsRenderer _renderer;
  late RtsActionBus _bus;
  late f3d.Engine _engine;

  /// The player this device plays as (0 except for a PvP guest).
  int _me = kHumanPlayerId;
  RtsPlayer? get _human => _player(_sim.world, _me);
  int? _buildKind; // building kind queued for the next tap, or null
  int? _selectedUnit; // the human's picked-up unit (next tap moves it)
  int? _inspected; // an enemy unit tapped with nothing in hand (shown only)
  final Set<int> _group = <int>{}; // the selected army (taps march it)
  bool _destroyMode = false; // next tap demolishes the human's building
  bool _buildMenuOpen = false;
  bool _researchMenuOpen = false;
  bool _tradeMenuOpen = false;
  bool _specializeMenuOpen = false;
  int? _winner; // winning player id, or null while the match is running
  final List<String> _events = <String>[]; // newest-first game-feel event log
  final List<int> _eventAt = <int>[]; // when each was logged (ms of [_clock])

  void _logEvent(String text) {
    _events.insert(0, text);
    _eventAt.insert(0, _clock.elapsedMilliseconds);
    if (_events.length > 20) {
      _events.removeLast();
      _eventAt.removeLast();
    }
  }

  /// Events still young enough to show, newest first.
  List<String> _shownEvents() {
    final now = _clock.elapsedMilliseconds;
    var n = 0;
    while (n < _eventAt.length &&
        now - _eventAt[n] < RtsGameScreen.eventLogMs) {
      n++;
    }
    return _events.sublist(0, n);
  }

  final Set<int> _completeBuildings =
      <int>{}; // building entities already logged
  final Set<int> _exhaustedLogged = <int>{}; // harvesters reported as run dry
  int _loggedTier = -1; // last research tier surfaced to the log

  // Camera controls (M50): orbit rotation + zoom around the map.
  double _cameraRotation = 0.0; // yaw in radians
  double _zoom = 1.6; // tile scale multiplier
  double _lastScale = 1, _lastTwist = 0;
  final FocusNode _keys = FocusNode(debugLabel: 'rts_game-camera');

  /// Keyboard camera: arrows/WASD pan, Q/E orbit, +/- zoom.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    const step = 60.0;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.keyA) {
      _renderer.pan(step, 0);
    } else if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.keyD) {
      _renderer.pan(-step, 0);
    } else if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.keyW) {
      _renderer.pan(0, step);
    } else if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.keyS) {
      _renderer.pan(0, -step);
    } else if (k == LogicalKeyboardKey.keyQ) {
      _rotateCamera(-0.25);
    } else if (k == LogicalKeyboardKey.keyE) {
      _rotateCamera(0.25);
    } else if (k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.numpadAdd) {
      _zoomCamera(1.1);
    } else if (k == LogicalKeyboardKey.minus ||
        k == LogicalKeyboardKey.numpadSubtract) {
      _zoomCamera(0.9);
    } else {
      return KeyEventResult.ignored;
    }
    setState(() {});
    return KeyEventResult.handled;
  }

  final Stopwatch _clock = Stopwatch()..start(); // drives water animation

  /// Apply the current camera rotation + zoom to the shared projection so
  /// both rendering and tap-to-tile stay consistent.
  void _applyCamera() {
    _projection
      ..rotation = _cameraRotation
      ..tileWidth = 40.0 * _zoom
      ..tileHeight = 20.0 * _zoom;
  }

  /// Rotate the camera by [deltaRad] (drag horizontal / orbit).
  void _rotateCamera(double deltaRad) {
    _cameraRotation += deltaRad;
    _applyCamera();
  }

  /// Zoom by [factor] (>1 = zoom in), clamped to a sane range.
  void _zoomCamera(double factor) {
    _zoom = (_zoom * factor).clamp(0.28, 4.0);
    _applyCamera();
  }

  @override
  void initState() {
    super.initState();
    // Live PvP over a lobby: the authoritative sim lives on the lobby (host)
    // or is reconciled by the lobby client (replica). Use that sim so the
    // view renders confirmed state, not a fresh local build.
    if (widget.match != null) {
      _sim = widget.match!.sim;
      _me = widget.match!.me;
    } else if (widget.lobby != null) {
      _sim = widget.lobby!.simulation;
    } else if (widget.client != null) {
      _sim = widget.client!.simulation;
    } else {
      _sim = buildSimulation(widget.mode);
      if (widget.mode == RtsMode.pvp) {
        _session = RtsSession(
          mode: widget.mode,
          simulation: _sim,
          transport: f3d.MockSocket(),
        );
      }
    }
    _projection = f3d.IsoProjectionMatrix(
      tileWidth: 40.0,
      tileHeight: 20.0,
      originX: 0.0,
      originY: 0.0,
    );
    _renderer = RtsRenderer(projection: _projection, gridSize: kGridSize)
      // Open on your own city rather than the middle of the map.
      ..focusX = (_me == kHumanPlayerId ? kHumanTown : kAiTown).$1 + 1.5
      ..focusZ = (_me == kHumanPlayerId ? kHumanTown : kAiTown).$2 + 1.5;
    _renderer.ordersOwner = _me;
    // Fog of war: you see what your units and buildings see.
    if (widget.fogOfWar) {
      _renderer.fog = RtsFog(viewer: _me, gridSize: kGridSize);
    }
    _applyCamera();
    _bus = RtsActionBus(sim: _sim, humanPlayerId: _me);
    // The town you start with is not news: only log what happens from here.
    for (final e in _sim.world.query<RtsBuilding>()) {
      final b = _sim.world.componentOf<RtsBuilding>(e);
      if (b != null && b.isComplete) _completeBuildings.add(e);
    }
    _loggedTier = _human?.researchTier ?? -1;
    _lobby = widget.lobby;
    _client = widget.client;
    // Lobby wiring overrides the plain session step:
    //   host    -> step the authoritative lobby (the host view IS authority)
    //   replica -> never step locally; reconcile to host snapshots only.
    final VoidCallback? step;
    if (widget.match != null) {
      step = widget.match!.step;
      widget.match!.notice.addListener(_onMatchNotice);
    } else if (_lobby != null) {
      step = _lobby!.step;
    } else if (_client != null) {
      step = () {};
    } else {
      step = _session?.step;
    }
    // Wrap the authoritative step so we detect the end of the match each
    // tick and surface a victory overlay (M12).
    // Solo and skirmish step the local sim directly, but still through the
    // wrapper: it is what notices victory and fills the event log.
    _engine = f3d.Engine(simulation: _sim, onStep: _wrapStep(step ?? _sim.step))
      ..start(
        onRender: () {
          if (!mounted) return;
          // The world repaints every frame; the widgets around it are rebuilt
          // only when something they show has changed.
          _frame.value++;
          final stamp = _uiStamp();
          if (stamp != _shownStamp) setState(() {});
        },
      );
  }

  void _onMatchNotice() {
    final text = widget.match?.notice.value;
    if (text == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 6)),
    );
  }

  /// Repaints the world canvas without rebuilding any widget.
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  int _shownStamp = 0;

  /// A fingerprint of everything the HUD, the event log and the panels show.
  /// While a unit, an army or a building is selected (or a menu is open) the
  /// panels follow the sim tick by tick; otherwise only the player's own
  /// numbers matter.
  int _uiStamp() {
    final p = _human;
    final (all, idle) = _villagerCounts();
    final sel = _renderer.selection;
    final watching =
        _selectedUnit != null ||
        _inspected != null ||
        _group.isNotEmpty ||
        _buildMenuOpen ||
        _researchMenuOpen ||
        _tradeMenuOpen ||
        _specializeMenuOpen ||
        (sel != null &&
            rtsTileAt(_sim.world, sel.x, sel.z)?.occupant != null);
    return Object.hashAll(<Object?>[
      p?.food,
      p?.wood,
      p?.stone,
      p?.marble,
      p?.gold,
      p?.population,
      p?.populationCap,
      p?.researchTier,
      p?.specialization,
      p?.kills,
      p?.income,
      p?.alive,
      all,
      idle,
      _events.length,
      _shownEvents().length,
      _winner,
      if (watching) _sim.currentTick,
    ]);
  }

  void _handleTap(double sx, double sy) {
    if (_winner != null) return; // the match has ended
    // A tap on the map while a side menu is open just closes the menu.
    if (_anyMenuOpen) {
      _closeMenus();
      return;
    }
    // A tap on the minimap jumps the camera there.
    final mini = _renderer.minimapPoint(Offset(sx, sy), _renderer.viewSize);
    if (mini != null) {
      setState(() {
        _renderer
          ..focusX = mini.$1
          ..focusZ = mini.$2;
      });
      return;
    }
    final tile = _renderer.tileAt(sx, sy);
    if (tile == null) return;
    RtsSound.instance.play(Sfx.click);

    if (_buildKind != null &&
        !(_renderer.fog?.isExplored(tile.x, tile.z) ?? true)) {
      // You can't build where you have never been.
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Explore that land first'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    if (_buildKind != null &&
        GameContent.villagerWork &&
        !rtsHasSourceNear(_sim.world, _buildKind!, tile.x, tile.z)) {
      // A camp or quarry needs something to harvest within reach.
      final name = GameContent.building(_buildKind!)?.name ?? 'It';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'No ${_harvestNoun(_buildKind!)} within '
            '${GameContent.gatherReach} tiles — put the $name closer',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    if (_buildKind != null) {
      _submitAction(<String, dynamic>{
        'type': Cmd.placeBuilding,
        'kind': _buildKind!,
        'x': tile.x,
        'z': tile.z,
      });
      _buildKind = null;
    } else if (_destroyMode) {
      _submitAction(<String, dynamic>{
        'type': Cmd.destroy,
        'x': tile.x,
        'z': tile.z,
      });
      _destroyMode = false;
    } else {
      final held = _selectedUnit;
      _group.removeWhere((e) => _sim.world.componentOf<RtsUnit>(e) == null);
      // A tap on a figure picks that figure (it stands up out of its tile, so
      // the ground under the finger is often the tile behind it).
      final picked = _renderer.unitAt(sx, sy);
      final pickedU = picked == null
          ? null
          : _sim.world.componentOf<RtsUnit>(picked);
      final int? unit;
      if (pickedU != null && pickedU.owner == _me) {
        // Tapping the held unit again cycles through the others on its tile.
        unit = picked == held
            ? _ownUnitAt(pickedU.tileX ?? 0, pickedU.tileZ ?? 0, after: held)
            : picked;
      } else if (pickedU != null) {
        unit = null;
      } else {
        unit = _ownUnitAt(tile.x, tile.z, after: held);
      }
      final enemy = _enemyAt(pickedU != null ? picked : null, tile.x, tile.z);
      final soldiers = <int>[
        if (_group.isNotEmpty) ..._group,
        if (_group.isEmpty &&
            held != null &&
            _sim.world.componentOf<RtsUnit>(held) != null)
          held,
      ];
      _inspected = null;
      if (enemy != null && soldiers.isNotEmpty) {
        // Units in hand + a tap on an enemy: go and fight it.
        for (final a in soldiers) {
          _submitAction(<String, dynamic>{
            'type': Cmd.attack,
            'attackerId': a,
            'targetId': enemy,
          });
        }
        _selectedUnit = null;
        RtsSound.instance.play(Sfx.clash);
      } else if (unit != null) {
        // Tapping one of your units picks it up (tap again to cycle a stack).
        _selectedUnit = unit;
        _group.clear();
      } else if (_group.isNotEmpty) {
        // The selected army marches there in formation and stays selected.
        _marchGroup(tile.x, tile.z);
      } else if (held != null && _workSite(held, tile.x, tile.z)) {
        // A picked-up villager tapped onto one of your buildings that needs
        // hands goes to build or work it.
        _submitAction(<String, dynamic>{
          'type': Cmd.work,
          'unitId': held,
          'x': tile.x,
          'z': tile.z,
        });
        _selectedUnit = null;
      } else if (held != null &&
          _sim.world.componentOf<RtsUnit>(held) != null) {
        // With a unit picked up, tapping anywhere else sends it there; it
        // fights whatever enemy it ends up next to.
        _submitAction(<String, dynamic>{
          'type': Cmd.moveUnit,
          'unitId': held,
          'x': tile.x,
          'z': tile.z,
        });
        _selectedUnit = null;
      } else {
        _selectedUnit = null;
        // Nothing in hand: a tap on an enemy just says whose it is.
        if (pickedU != null && pickedU.owner != _me) {
          _inspected = picked;
        }
      }
      _renderer.selection = tile;
    }
    if (mounted) setState(() {});
  }

  /// The enemy to attack for a tap: the enemy figure tapped ([unit]), else an
  /// enemy unit or building on tile (x, z), else null.
  int? _enemyAt(int? unit, int x, int z) {
    if (unit != null) return unit;
    for (final e in _sim.world.query<RtsUnit>()) {
      final u = _sim.world.componentOf<RtsUnit>(e);
      if (u != null &&
          u.owner != _me &&
          u.tileX == x &&
          u.tileZ == z &&
          (_renderer.fog?.isVisible(x, z) ?? true)) {
        return e;
      }
    }
    final b = rtsTileAt(_sim.world, x, z)?.occupant;
    final bc = b == null ? null : _sim.world.componentOf<RtsBuilding>(b);
    if (bc != null &&
        bc.owner != _me &&
        (_renderer.fog?.isExplored(x, z) ?? true)) {
      return b;
    }
    return null;
  }

  /// Whether villager [unit] can be put to work on your building at (x, z).
  bool _workSite(int unit, int x, int z) {
    final u = _sim.world.componentOf<RtsUnit>(unit);
    if (u == null || u.kind != UnitKind.villager) return false;
    final e = rtsTileAt(_sim.world, x, z)?.occupant;
    final b = e == null ? null : _sim.world.componentOf<RtsBuilding>(e);
    if (b == null || b.owner != _me) return false;
    if (b.isComplete && b.exhausted) return false;
    return !b.isComplete || (GameContent.building(b.kind)?.workers ?? 0) > 0;
  }

  /// Your villagers, and how many of them have no work.
  (int, int) _villagerCounts() {
    var all = 0, idle = 0;
    for (final e in _sim.world.query<RtsUnit>()) {
      final u = _sim.world.componentOf<RtsUnit>(e);
      if (u == null || u.owner != _me) continue;
      if (u.kind != UnitKind.villager) continue;
      all++;
      if (u.job == null) idle++;
    }
    return (all, idle);
  }

  /// Select every soldier you own on land (or clear the selection).
  void _toggleArmy() {
    setState(() {
      if (_group.isNotEmpty) {
        _group.clear();
        return;
      }
      _selectedUnit = null;
      for (final e in _sim.world.query<RtsUnit>()) {
        final u = _sim.world.componentOf<RtsUnit>(e);
        if (u != null &&
            u.owner == _me &&
            u.kind != UnitKind.villager &&
            !u.waterOnlyDef) {
          _group.add(e);
        }
      }
    });
  }

  /// Send the selected army to (x, z): each soldier takes its own tile in a
  /// tight block around the target (nearest soldiers to the nearest spots),
  /// so they arrive side by side instead of piling onto one tile.
  void _marchGroup(int x, int z) {
    final units = <(int, RtsUnit)>[
      for (final e in _group)
        if (_sim.world.componentOf<RtsUnit>(e) case final u?) (e, u),
    ];
    int far((int, RtsUnit) a) =>
        ((a.$2.tileX ?? 0) - x).abs() + ((a.$2.tileZ ?? 0) - z).abs();
    units.sort((a, b) => far(a).compareTo(far(b)));
    final spots = <(int, int)>[];
    for (int r = 0; spots.length < units.length && r < 8; r++) {
      for (int dx = -r; dx <= r; dx++) {
        for (int dz = -r; dz <= r; dz++) {
          if (math.max(dx.abs(), dz.abs()) != r) continue;
          final t = rtsTileAt(_sim.world, x + dx, z + dz);
          if (t == null || t.terrain == TerrainType.coast) continue;
          spots.add((x + dx, z + dz));
        }
      }
    }
    for (int i = 0; i < units.length && i < spots.length; i++) {
      _submitAction(<String, dynamic>{
        'type': Cmd.moveUnit,
        'unitId': units[i].$1,
        'x': spots[i].$1,
        'z': spots[i].$2,
      });
    }
  }

  /// Route a build action through the lobby (host queues it on the server;
  /// replica sends it to the host) or apply it locally via the action bus.
  void _submitAction(Map<String, dynamic> msg) {
    if (_winner != null) return; // the match has ended
    if (widget.match != null) {
      widget.match!.submit(msg);
    } else if (_lobby != null) {
      // Host view IS authority: queue the input on the lobby's server, which
      // applies it to the authoritative sim on the next `_lobby.step()`. Do
      // NOT also apply via the bus, or the building would be placed twice.
      _lobby!.submitInput(msg);
    } else if (_client != null) {
      // Replica: never step locally; send INPUT to the host and reconcile to
      // the authoritative SNAPSHOT it broadcasts back.
      _client!.sendInput(msg);
    } else {
      switch (msg['type']) {
        case Cmd.research:
          _bus.research(msg['tier'] as int);
        case Cmd.trade:
          _bus.trade(
            RtsResource.values[msg['from'] as int],
            RtsResource.values[msg['to'] as int],
            msg['amount'] as int,
          );
        case Cmd.specialize:
          _bus.specialize(msg['spec'] as int);
        case Cmd.destroy:
          _bus.destroyBuilding(msg['x'] as int, msg['z'] as int);
        case Cmd.work:
          _bus.work(msg['unitId'] as int, msg['x'] as int, msg['z'] as int);
        case Cmd.attack:
          _bus.attack(msg['attackerId'] as int, msg['targetId'] as int);
        case Cmd.moveUnit:
          _bus.moveUnit(msg['unitId'] as int, msg['x'] as int, msg['z'] as int);
        case Cmd.trainUnit:
          _bus.trainUnit(msg['kind'] as int, msg['x'] as int, msg['z'] as int);
        default:
          _bus.placeBuilding(
            msg['kind'] as int,
            msg['x'] as int,
            msg['z'] as int,
          );
      }
    }
  }

  /// Wrap [step] so, after advancing a tick, we check for a winner and stop
  /// accepting new actions once the match has ended.
  VoidCallback _wrapStep(VoidCallback step) {
    final players = _playerCount();
    final sw = Stopwatch();
    return () {
      sw
        ..reset()
        ..start();
      step();
      _collectEvents();
      RtsPerf.sim(sw.elapsedMicroseconds / 1000.0);
      final winner = rtsCheckVictory(_sim.world, players);
      if (winner != null && winner != _winner) {
        _winner = winner;
        _renderer.fog?.off = true; // the match is over: show the whole map
        RtsSound.instance.play(winner == _me ? Sfx.victory : Sfx.defeat);
        if (mounted) setState(() {});
      }
    };
  }

  /// Surface game-feel events (building complete, research tier reached) into
  /// [_events] so the log gives the human immediate feedback. Only the human
  /// player's assets are reported.
  void _collectEvents() {
    var changed = false;
    for (final e in _sim.world.query<RtsBuilding>()) {
      final b = _sim.world.componentOf<RtsBuilding>(e);
      if (b != null &&
          b.owner == _me &&
          b.isComplete &&
          !_completeBuildings.contains(e)) {
        _completeBuildings.add(e);
        final def = GameContent.building(b.kind);
        _logEvent('${def?.name ?? 'Building'} complete');
        changed = true;
      }
      if (b != null &&
          b.owner == _me &&
          b.isComplete &&
          b.exhausted &&
          _exhaustedLogged.add(e)) {
        _logEvent(
          '${GameContent.building(b.kind)?.name ?? 'Building'}: '
          'no ${_harvestNoun(b.kind)} left nearby',
        );
        changed = true;
      }
    }
    final p = _player(_sim.world, _me);
    if (p != null && p.researchTier > _loggedTier) {
      _loggedTier = p.researchTier;
      RtsSound.instance.play(Sfx.research);
      _logEvent('Research Tier ${p.researchTier} reached');
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  /// Number of seated players (for victory checks: at least 2 in PvP).
  int _playerCount() {
    var count = 0;
    for (final e in _sim.world.query<RtsPlayer>()) {
      final p = _sim.world.componentOf<RtsPlayer>(e);
      if (p != null) count++;
    }
    return count < 2 ? 2 : count;
  }

  /// The human's unit standing on tile (x, z), or null. When several share
  /// the tile, returns the one after [after] so repeated taps cycle the stack.
  int? _ownUnitAt(int x, int z, {int? after}) {
    final found = <int>[];
    for (final e in _sim.world.query<RtsUnit>()) {
      final u = _sim.world.componentOf<RtsUnit>(e);
      if (u != null && u.owner == _me && u.tileX == x && u.tileZ == z) {
        found.add(e);
      }
    }
    if (found.isEmpty) return null;
    final i = after == null ? -1 : found.indexOf(after);
    return found[(i + 1) % found.length];
  }

  /// The human's completed building on the selected tile, or null.
  RtsBuilding? _selectedBuilding() {
    final sel = _renderer.selection;
    if (sel == null) return null;
    for (final e in _sim.world.query<RtsBuilding>()) {
      final b = _sim.world.componentOf<RtsBuilding>(e);
      if (b != null &&
          b.owner == _me &&
          b.isComplete &&
          b.x == sel.x &&
          b.z == sel.z) {
        return b;
      }
    }
    return null;
  }

  static String _costLabel(Map<RtsResource, int> cost) =>
      cost.entries.map((e) => '${e.key.name} ${e.value}').join(', ');

  /// Context panel for the current selection: orders for a picked-up unit,
  /// or the units a selected building can train.
  Widget? _selectionPanel() {
    final p = _human;
    if (p == null || _winner != null) return null;
    final children = <Widget>[];
    final held = _selectedUnit;
    final unit = held == null ? null : _sim.world.componentOf<RtsUnit>(held);
    _group.removeWhere((e) => _sim.world.componentOf<RtsUnit>(e) == null);
    if (_group.isNotEmpty) {
      children.add(
        Text(
          'Army of ${_group.length} selected — tap a tile to march there',
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
      );
    } else if (unit != null) {
      final name = GameContent.unit(unit.kind)?.name ?? 'Unit';
      final hint = unit.kind == UnitKind.villager && GameContent.villagerWork
          ? 'tap a building to build or work it, or a tile to send it there'
          : 'tap a tile to send it there';
      children.add(
        Text(
          '$name selected — $hint',
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
      );
    } else if (_enemyLabel() case final label?) {
      children.add(
        Text(
          label,
          style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 13),
        ),
      );
    } else {
      final sel = _renderer.selection;
      final be = sel == null
          ? null
          : rtsTileAt(_sim.world, sel.x, sel.z)?.occupant;
      final site = be == null
          ? null
          : _sim.world.componentOf<RtsBuilding>(be);
      final crew = site != null && site.owner == _me
          ? _crewLabel(be!, site)
          : null;
      final b = _selectedBuilding();
      final trainable = <UnitDef>[
        if (b != null)
          for (final d in GameContent.units)
            if (d.trainedAt == b.kind) d,
      ];
      if (trainable.isEmpty && crew == null) return null;
      children.add(
        Text(
          [
            GameContent.building(site!.kind)?.name ?? 'Building',
            ?crew,
          ].join(' · '),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      for (final d in trainable) {
        final locked = p.researchTier < d.requiresResearch;
        final full = p.population >= p.populationCap;
        final ok = !locked && !full && p.canAfford(d.cost);
        final why = locked
            ? 'needs research tier ${d.requiresResearch}'
            : (full ? 'population full' : _costLabel(d.cost));
        children.add(const SizedBox(width: 10));
        children.add(
          FilledButton.tonal(
            key: ValueKey<String>('train-${d.kind}'),
            onPressed: ok
                ? () {
                    _submitAction(<String, dynamic>{
                      'type': Cmd.trainUnit,
                      'kind': d.kind,
                      'x': site.x,
                      'z': site.z,
                    });
                    setState(() {});
                  }
                : null,
            child: Text('Train ${d.name} · $why'),
          ),
        );
      }
    }
    return Align(
      alignment: const Alignment(0, 0.8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: const BoxDecoration(
          color: Color(0xE611161E),
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }

  /// "Enemy Hoplite (player 2) — …" for an enemy unit you tapped, or an
  /// enemy building on the selected tile; null otherwise.
  String? _enemyLabel() {
    const how = 'pick up your soldiers (or the shield), then tap it to attack';
    final iu = _inspected == null
        ? null
        : _sim.world.componentOf<RtsUnit>(_inspected!);
    if (iu != null && iu.owner != _me) {
      final name = GameContent.unit(iu.kind)?.name ?? 'unit';
      return 'Enemy $name (player ${iu.owner + 1}) — $how';
    }
    final sel = _renderer.selection;
    final be = sel == null
        ? null
        : rtsTileAt(_sim.world, sel.x, sel.z)?.occupant;
    final b = be == null ? null : _sim.world.componentOf<RtsBuilding>(be);
    if (b != null && b.owner != _me) {
      final name = GameContent.building(b.kind)?.name ?? 'building';
      return 'Enemy $name (player ${b.owner + 1}) — $how';
    }
    return null;
  }

  static String _harvestVerb(int kind) => switch (GameContent.sourceOf(kind)) {
    TerrainType.forest => 'cut',
    TerrainType.ore => 'mine',
    _ => 'quarry',
  };

  /// What a [kind] producer harvests, for messages ("trees", "ore", ...).
  static String _harvestNoun(int kind) => switch (GameContent.sourceOf(kind)) {
    TerrainType.forest => 'trees',
    TerrainType.rock => 'rock',
    TerrainType.marble => 'marble',
    _ => 'ore',
  };

  /// "2/3 workers" for a producer, "going up · 1 builder" for a site, or null
  /// when villagers have nothing to do at building entity [e].
  String? _crewLabel(int e, RtsBuilding b) {
    if (!GameContent.villagerWork) return null;
    var n = 0;
    for (final o in _sim.world.query<RtsUnit>()) {
      final u = _sim.world.componentOf<RtsUnit>(o);
      if (u != null && u.job == e) n++;
    }
    if (!b.isComplete) {
      return n == 0
          ? 'waiting for a villager to build it'
          : 'going up · $n builder${n == 1 ? '' : 's'}';
    }
    final slots = GameContent.building(b.kind)?.workers ?? 0;
    if (slots == 0) return null;
    if (b.exhausted) return 'nothing left to ${_harvestVerb(b.kind)} nearby';
    return n == 0 ? 'idle — needs villagers' : '$n/$slots workers';
  }

  void _openBuildMenu() {
    setState(() {
      _buildMenuOpen = true;
      _researchMenuOpen = false;
      _tradeMenuOpen = false;
      _specializeMenuOpen = false;
    });
  }

  void _openResearchMenu() {
    setState(() {
      _researchMenuOpen = true;
      _buildMenuOpen = false;
      _tradeMenuOpen = false;
      _specializeMenuOpen = false;
    });
  }

  bool get _anyMenuOpen =>
      _buildMenuOpen || _researchMenuOpen || _tradeMenuOpen || _specializeMenuOpen;

  /// Close whichever side menu is open (its close button, or a map tap).
  void _closeMenus() {
    setState(() {
      _buildMenuOpen = false;
      _researchMenuOpen = false;
      _tradeMenuOpen = false;
      _specializeMenuOpen = false;
    });
  }

  void _openSpecializeMenu() {
    setState(() {
      _specializeMenuOpen = true;
      _buildMenuOpen = false;
      _researchMenuOpen = false;
      _tradeMenuOpen = false;
    });
  }

  void _researchSelected(int tier) {
    _submitAction(<String, dynamic>{'type': Cmd.research, 'tier': tier});
    setState(() {
      _researchMenuOpen = false;
    });
  }

  void _openTradeMenu() {
    setState(() {
      _tradeMenuOpen = true;
      _buildMenuOpen = false;
      _researchMenuOpen = false;
      _specializeMenuOpen = false;
    });
  }

  void _tradeSelected(RtsResource from, RtsResource to, int amount) {
    _submitAction(<String, dynamic>{
      'type': Cmd.trade,
      'from': from.index,
      'to': to.index,
      'amount': amount,
    });
    setState(() {
      _tradeMenuOpen = false;
    });
  }

  /// Whether the human owns a completed Market (enables the trade menu).
  bool _hasMarket() {
    for (final e in _sim.world.query<RtsBuilding>()) {
      final b = _sim.world.componentOf<RtsBuilding>(e);
      if (b != null &&
          b.owner == _me &&
          b.kind == BuildingKind.market &&
          b.isComplete) {
        return true;
      }
    }
    return false;
  }

  /// Whether the human owns a completed Academy (enables the specialize menu).
  bool _hasAcademy() {
    for (final e in _sim.world.query<RtsBuilding>()) {
      final b = _sim.world.componentOf<RtsBuilding>(e);
      if (b != null &&
          b.owner == _me &&
          b.kind == BuildingKind.academy &&
          b.isComplete) {
        return true;
      }
    }
    return false;
  }

  void _specializeSelected(int spec) {
    _submitAction(<String, dynamic>{'type': Cmd.specialize, 'spec': spec});
    setState(() {
      _specializeMenuOpen = false;
    });
  }

  void _enterDestroyMode() {
    setState(() {
      _destroyMode = true;
      _buildMenuOpen = false;
      _researchMenuOpen = false;
      _buildKind = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tap a tile to demolish'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _placeSelected(int kind) {
    setState(() {
      _buildKind = kind;
      _buildMenuOpen = false;
    });
    // Tell the user to tap a tile.
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tap a tile to place'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _shownStamp = _uiStamp();
    RtsGameScreen.debugBuilds++;
    _group.removeWhere((e) => _sim.world.componentOf<RtsUnit>(e) == null);
    _renderer.pixelRatio = MediaQuery.devicePixelRatioOf(context);
    _renderer.selectedUnits = <int>{
      ..._group,
      if (_selectedUnit case final u?) u,
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureHud());
    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: Focus(
              focusNode: _keys,
              autofocus: true,
              onKeyEvent: _onKey,
              child: GestureDetector(
                // On release, so starting a drag to pan doesn't also tap.
                onTapUp: (details) => _handleTap(
                  details.localPosition.dx,
                  details.localPosition.dy,
                ),
                // One finger / mouse drag pans; two fingers pinch to zoom and
                // twist to orbit. The buttons and Q/E also orbit.
                onScaleStart: (_) {
                  _lastScale = 1;
                  _lastTwist = 0;
                },
                onScaleUpdate: (details) {
                  if (details.pointerCount < 2) {
                    _renderer.pan(
                      details.focalPointDelta.dx,
                      details.focalPointDelta.dy,
                    );
                  } else {
                    if (details.scale > 0) {
                      _zoomCamera(details.scale / _lastScale);
                      _lastScale = details.scale;
                    }
                    _rotateCamera(details.rotation - _lastTwist);
                    _lastTwist = details.rotation;
                  }
                  if (mounted) setState(() {});
                },
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      _zoomCamera(event.scrollDelta.dy < 0 ? 1.1 : 0.9);
                      if (mounted) setState(() {});
                    }
                  },
                  // Its own layer: the world repaints every frame, the HUD
                  // drawn over it does not. The canvas draws the ground;
                  // the GPU scene over it draws the models (and the canvas
                  // draws them itself where there is no GPU).
                  child: RepaintBoundary(
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        CustomPaint(
                          size: Size.infinite,
                          painter: _RtsPainter(
                            renderer: _renderer,
                            world: _sim.world,
                            clock: _clock,
                            frame: _frame,
                            gpu: _gpu,
                          ),
                        ),
                        if (RtsGameScreen.useGpu)
                          IgnorePointer(
                            child: f3d.Scene3DView(
                              scene: _gpu.scene,
                              interactive: false,
                              // No GPU: the canvas renderer draws the models.
                              canvasFallback: false,
                              onFrame: (_) {
                                final size = _renderer.viewSize;
                                if (size.isEmpty) return;
                                _renderer
                                  ..gpuModels = _gpu.active
                                  ..time = _clock.elapsedMilliseconds / 1000.0
                                  ..prepare(size, _sim.world);
                                _gpu.sync(_renderer.lastModels, size);
                              },
                              foreground: (canvas, size, scene) {
                                if (!_gpu.active) return;
                                _renderer.paintOverlays(canvas, size, _sim.world);
                                _renderer.paintMinimap(canvas, _sim.world, canvasSize: size);
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Everything drawn over the world stays inside the safe area,
          // clear of an iPhone's status bar, notch and home indicator.
          Positioned.fill(
            child: SafeArea(
              child: Stack(
                children: <Widget>[
                  if (_human != null)
                    Builder(
                      builder: (_) {
                        final (all, idle) = _villagerCounts();
                        return RtsHud(
                          panelKey: _hudKey,
                          player: _human!,
                          villagers: all,
                          idleVillagers: idle,
                        );
                      },
                    ),
                  if (_human != null) RtsEventLog(events: _shownEvents()),
                  if (_selectionPanel() case final Widget panel) panel,
                  LayoutBuilder(
                    builder: (context, box) {
                      // On a narrow screen a menu (or the button column) would land on
                      // the resource panel: drop it below the panel instead.
                      final menu =
                          _buildMenuOpen ||
                          _researchMenuOpen ||
                          _tradeMenuOpen ||
                          _specializeMenuOpen;
                      final width = menu ? 260.0 : 64.0;
                      final clash =
                          box.maxWidth - 16 - width < _hudSize.width + 16 + 8;
                      final top = clash && _hudSize.height > 0
                          ? 16 + _hudSize.height + 8
                          : 16.0;
                      return Align(
                        alignment: const Alignment(1, -1),
                        child: Padding(
                          // The bottom keeps clear of the camera buttons.
                          padding: EdgeInsets.fromLTRB(16, top, 16, 80),
                          child: _buildMenuOpen
                              ? RtsBuildMenu(
                                  player: _human!,
                                  onPlace: _placeSelected,
                                  onClose: _closeMenus,
                                )
                              : (_researchMenuOpen
                                    ? RtsResearchMenu(
                                        player: _human!,
                                        onResearch: _researchSelected,
                                        onClose: _closeMenus,
                                      )
                                    : (_tradeMenuOpen
                                          ? RtsTradeMenu(
                                              player: _human!,
                                              hasMarket: _hasMarket(),
                                              onTrade: _tradeSelected,
                                              onClose: _closeMenus,
                                            )
                                          : (_specializeMenuOpen
                                                ? RtsSpecializeMenu(
                                                    player: _human!,
                                                    hasAcademy: _hasAcademy(),
                                                    onSpecialize:
                                                        _specializeSelected,
                                                    onClose: _closeMenus,
                                                  )
                                                : SingleChildScrollView(
                                                    child: _actionButtons(),
                                                  )))),
                        ),
                      );
                    },
                  ),
                  // Camera controls (M50): orbit + zoom.
                  Padding(
                    // Beside the minimap (bottom left), not over it: centred
                    // in the room to its right, shrunk if that is narrow.
                    padding: EdgeInsets.only(
                      left: RtsRenderer.minimapSide(MediaQuery.sizeOf(context)) + 32,
                      right: 16,
                      bottom: 16,
                    ),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            onPressed: () {
                              _rotateCamera(-0.25);
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(Icons.rotate_left),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC11161E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: () {
                              _rotateCamera(0.25);
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(Icons.rotate_right),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC11161E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: () {
                              _zoomCamera(1.1);
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(Icons.zoom_in),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC11161E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: () {
                              _zoomCamera(0.9);
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(Icons.zoom_out),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC11161E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            key: const ValueKey<String>('mute'),
                            tooltip: RtsSound.instance.muted
                                ? 'Sound on'
                                : 'Mute',
                            onPressed: () => setState(
                              () => RtsSound.instance.muted =
                                  !RtsSound.instance.muted,
                            ),
                            icon: Icon(
                              RtsSound.instance.muted
                                  ? Icons.volume_off
                                  : Icons.volume_up,
                            ),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC11161E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_winner != null) _victoryOverlay(),
        ],
      ),
    );
  }

  /// Size of the resource panel as last laid out (zero before the first
  /// frame); the right-hand menus move below it when they would overlap.
  Size _hudSize = Size.zero;
  final GlobalKey _hudKey = GlobalKey();

  void _measureHud() {
    if (!mounted) return;
    final box = _hudKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final s = box.size;
    if ((s.width - _hudSize.width).abs() > 0.5 ||
        (s.height - _hudSize.height).abs() > 0.5) {
      setState(() => _hudSize = s);
    }
  }

  Widget _victoryOverlay() {
    final winner = _winner!;
    final isHuman = winner == _me;
    final text = isHuman ? 'Victory!' : 'Defeat';
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0x88000000),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
            decoration: const BoxDecoration(
              color: Color(0xEE1B2430),
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 32,
                    color: isHuman
                        ? const Color(0xFF7BD389)
                        : const Color(0xFFE07A7A),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Player $winner wins',
                  style: const TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _actionButtons() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          key: const ValueKey<String>('army'),
          tooltip: 'Select army',
          onPressed: _toggleArmy,
          isSelected: _group.isNotEmpty,
          icon: const Icon(Icons.shield, size: 32),
          style: IconButton.styleFrom(
            backgroundColor: _group.isNotEmpty
                ? const Color(0xCC8A6A1E)
                : const Color(0xCC11161E),
            foregroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        IconButton(
          onPressed: _openBuildMenu,
          icon: const Icon(Icons.house, size: 32),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xCC11161E),
            foregroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        IconButton(
          onPressed: _enterDestroyMode,
          icon: const Icon(Icons.delete_forever, size: 32),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xCC11161E),
            foregroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        IconButton(
          onPressed: _openResearchMenu,
          icon: const Icon(Icons.science, size: 32),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xCC11161E),
            foregroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        IconButton(
          onPressed: _openTradeMenu,
          icon: const Icon(Icons.swap_horiz, size: 32),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xCC11161E),
            foregroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        IconButton(
          onPressed: _openSpecializeMenu,
          icon: const Icon(Icons.school, size: 32),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xCC11161E),
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _engine.stop();
    widget.match?.notice.removeListener(_onMatchNotice);
    widget.match?.close();
    _frame.dispose();
    _keys.dispose();
    super.dispose();
  }
}

class _RtsPainter extends CustomPainter {
  _RtsPainter({
    required this.renderer,
    required this.world,
    required this.clock,
    required Listenable frame,
    required this.gpu,
  }) : super(repaint: frame);

  /// The GPU scene: while it is drawing, the models, overlays and minimap
  /// are its (see [RtsRenderer.gpuModels]).
  final RtsGpuScene gpu;

  /// Animation clock for water glints, read when the frame is painted.
  final Stopwatch clock;

  final RtsRenderer renderer;
  final f3d.World world;

  @override
  void paint(Canvas canvas, Size size) {
    renderer
      ..time = clock.elapsedMilliseconds / 1000.0
      ..gpuModels = RtsGameScreen.useGpu && gpu.active;
    renderer.paint(canvas, size, world);
    _playCues(renderer, renderer.fx.takeCues());
    if (!renderer.gpuModels) renderer.paintMinimap(canvas, world, canvasSize: size);
    RtsPerf.lap('minimap');
    RtsPerf.end();
  }

  @override
  bool shouldRepaint(_RtsPainter old) => true;
}

/// Play the frame's effect cues. Your own construction and training are
/// heard; the AI's building noise is not (it would drown the battle out).
/// Combat and destruction are heard from both sides.
void _playCues(RtsRenderer renderer, List<FxCue> cues) {
  for (final c in cues) {
    switch (c.name) {
      case Sfx.place || Sfx.hammer || Sfx.complete || Sfx.train:
        if (c.owner != (renderer.ordersOwner ?? kHumanPlayerId)) continue;
      default:
        break;
    }
    RtsSound.instance.play(c.name);
  }
}
