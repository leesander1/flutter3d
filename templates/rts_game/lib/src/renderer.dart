/// RTS Game isometric renderer — a software 3D pipeline on a Flutter Canvas
/// (web + native, no GPU bundle needed).
///
/// Reads the deterministic [f3d.World] components directly ([RtsTile],
/// [RtsBuilding], [RtsUnit]) and draws a lit diorama of the city:
///
///  * blended, sun-lit terrain on a thick earth slab, with sandy shores,
///    animated water glints, ploughed farmland and scenery props,
///  * the from-scratch low-poly models in `models.dart` for every building
///    and unit, flat-shaded by a warm sun + cool sky light, back-face culled
///    and painter-sorted through the shared iso projection (so camera
///    rotation and zoom "just work"),
///  * projected ground shadows, construction scaffolding, health bars,
///    selection highlight, move orders and a minimap.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';
import 'fog.dart';
import 'fx.dart';
import 'models.dart';
import 'perf.dart';
import 'sim.dart';

/// Terrain color table (indexed by [TerrainType]).
const Map<TerrainType, Color> kTerrainColors = <TerrainType, Color>{
  TerrainType.grass: Color(0xFF8DB255),
  TerrainType.coast: Color(0xFF3D8FC4),
  TerrainType.forest: Color(0xFF6E9A4A),
  TerrainType.rock: Color(0xFFB9AE94),
  TerrainType.farmland: Color(0xFFC9A160),
  TerrainType.marble: Color(0xFFDDD8CC),
  TerrainType.ore: Color(0xFF9A8870),
};

/// Team colors by player id (human blue, AI red, then spares).
const List<Color> kTeamColors = <Color>[
  Color(0xFF2F6FD6),
  Color(0xFFD23F2E),
  Color(0xFFE0A81F),
  Color(0xFF8A4FC4),
];

/// Building roof color for the human player (blue) vs AI (red-ish).
const Color kHumanRoof = Color(0xFFC8D8E8);
const Color kAiRoof = Color(0xFFE8C0B8);

const int _sand = 0xFFE3D2A0;
const int _shallow = 0xFF7CCBD0;

/// One placed model in the frame (the engine's [f3d.IsoModelInstance] plus
/// what the game needs to sort and hide it).
class _Inst extends f3d.IsoModelInstance {
  _Inst(super.model, super.x, super.z,
      {super.yaw, super.scale, super.team, this.bias = 0, super.outline});

  /// Added to the depth sort key (draw a little in front or behind).
  final double bias;

  /// Owner when this is a unit (enemy units hide outside your sight).
  int unitOwner = -1;

  /// The unit's entity id, or -1 for anything else.
  int entity = -1;
}

/// Draws the rts_game world as an isometric Canvas scene.
class RtsRenderer {
  /// People (villagers, soldiers, riders) relative to their modelled size;
  /// ships and catapults keep theirs.
  static const double personScale = 0.8;

  RtsRenderer({
    required this.projection,
    required this.gridSize,
  });

  final f3d.IsoProjectionMatrix projection;
  final int gridSize;

  /// The tile (x, z) currently selected (drawn highlighted), or null.
  ({int x, int z})? selection;

  /// Fog of war to draw through (null = everything visible).
  RtsFog? fog;

  /// Fog colour of never-seen land, and the shade explored land dims toward.
  static const int _fogHidden = 0xFF141E2A;
  static const int _fogDim = 0xFF1B2533;

  /// 0..1 fog over tile (x, z).
  double _fogAt(int x, int z) => fog?.amount(x, z) ?? 0;
  bool _hidden(int x, int z) => fog != null && !fog!.isExplored(x, z);
  bool _seen(int x, int z) => fog == null || fog!.isVisible(x, z);

  /// Unit entities to ring as selected.
  Set<int> selectedUnits = <int>{};

  /// Only draw move orders for this player's units (null = everyone's).
  int? ordersOwner;

  /// Animation clock in seconds (water glints). Optional; 0 is a still frame.
  double time = 0;

  /// Frame-to-frame visual effects (unit walking, particles, sound cues).
  final RtsFx fx = RtsFx();

  /// True while a GPU scene (see `gpu_scene.dart`) draws the models: [paint]
  /// then draws only the ground and what lies on it, and [paintOverlays]
  /// draws what goes over the models.
  bool gpuModels = false;

  /// The models placed by the last [paint] (buildings, units, scenery).
  List<f3d.IsoModelInstance> get lastModels => _lastModels;
  List<f3d.IsoModelInstance> _lastModels = const <f3d.IsoModelInstance>[];

  // Warm sun, cool sky and a soft fill (the engine's iso lighting).
  static final f3d.IsoLighting _light = f3d.IsoLighting();

  /// Draws, caches and shadows the models (in the engine).
  late final f3d.IsoModelPainter _models = f3d.IsoModelPainter(projection, lighting: _light);

  // Per-frame projection terms: sx = ox + ax*x + az*z, sy = oy + bx*x + bz*z - th*y.
  double _ox = 0, _oy = 0, _ax = 0, _az = 0, _bx = 0, _bz = 0, _th = 0;
  // Depth along the view direction: kx*x + kz*z + y (larger = nearer).
  double _kx = 1, _kz = 1;

  // Per-frame world scan.
  List<TerrainType> _terrain = <TerrainType>[];
  f3d.World? _terrainWorld;
  int _terrainVersion = -1;
  int _buildVersion = -1;
  final Map<int, RtsBuilding> _buildingAt = <int, RtsBuilding>{};
  final Map<RtsBuilding, int> _buildingEnt = <RtsBuilding, int>{};
  final Set<int> _unitTiles = <int>{};

  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _edgePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round;

  /// Center the iso grid on [size] by mutating the shared projection's
  /// origin (render + tap-to-tile both use the same matrix, so they stay in
  /// sync). The map's center tile stays at the canvas center for any camera
  /// rotation, so orbiting pivots around the middle of the city. Idempotent.
  void centerOn(Size size) {
    final g = gridSize.toDouble();
    final fx = focusX ?? g / 2, fz = focusZ ?? g / 2;
    final c = math.cos(projection.rotation), s = math.sin(projection.rotation);
    final hw = projection.tileWidth / 2.0, hh = projection.tileHeight / 2.0;
    final ox = size.width / 2.0 - (hw * (c - s) * fx + hw * (-s - c) * fz);
    final oy = size.height / 2.0 - (hh * (c + s) * fx + hh * (c - s) * fz);
    _viewSize = size;
    if ((projection.originX - ox).abs() < 0.01 &&
        (projection.originY - oy).abs() < 0.01) {
      return;
    }
    projection
      ..originX = ox
      ..originY = oy;
  }

  /// World point (x, z) the camera looks at; null = the map center.
  double? focusX, focusZ;
  Size _viewSize = Size.zero;

  /// Canvas size of the last painted frame.
  Size get viewSize => _viewSize;

  /// Slide the map by a screen-space drag of (dx, dy) pixels.
  void pan(double dx, double dy) {
    final g = gridSize.toDouble();
    final c = math.cos(projection.rotation), s = math.sin(projection.rotation);
    final hw = projection.tileWidth / 2.0, hh = projection.tileHeight / 2.0;
    final ax = hw * (c - s), az = hw * (-s - c);
    final bx = hh * (c + s), bz = hh * (c - s);
    final det = ax * bz - az * bx;
    if (det.abs() < 1e-9) return;
    final wx = (bz * dx - az * dy) / det, wz = (-bx * dx + ax * dy) / det;
    focusX = ((focusX ?? g / 2) - wx).clamp(0.0, g);
    focusZ = ((focusZ ?? g / 2) - wz).clamp(0.0, g);
  }

  /// Unclamped world (x, z) under screen point (sx, sy) on the ground plane.
  (double, double) worldAt(double sx, double sy) {
    final c = math.cos(projection.rotation), s = math.sin(projection.rotation);
    final dx = (sx - projection.originX) / (projection.tileWidth / 2.0);
    final dy = (sy - projection.originY) / (projection.tileHeight / 2.0);
    final rx = (dx + dy) / 2.0, rz = (dy - dx) / 2.0;
    return (rx * c + rz * s, -rx * s + rz * c);
  }

  /// Side of the minimap in pixels for a canvas of [size].
  static double minimapSide(Size size) =>
      (math.min(size.width, size.height) * 0.24).clamp(96.0, 168.0);

  /// Where the docked minimap sits on a canvas of [size].
  Rect minimapRect(Size size) {
    final side = minimapSide(size);
    return Rect.fromLTWH(16.0, size.height - side - 16.0, side, side);
  }

  /// The map point under a tap at [p] on the docked minimap, or null.
  (double, double)? minimapPoint(Offset p, Size size) {
    final r = minimapRect(size);
    if (!r.contains(p)) return null;
    final g = gridSize.toDouble();
    return ((p.dx - r.left) / r.width * g, (p.dy - r.top) / r.height * g);
  }

  /// The tile drawn under screen point (sx, sy), or null off the map. Tiles
  /// are drawn as the unit square from (x, z) to (x+1, z+1), so this floors;
  /// the engine's own `screenToTile` rounds to the nearest grid corner, which
  /// lands half a tile off from what the player sees.
  ({int x, int z})? tileAt(double sx, double sy) {
    final c = math.cos(projection.rotation), s = math.sin(projection.rotation);
    final dx = (sx - projection.originX) / (projection.tileWidth / 2.0);
    final dy = (sy - projection.originY) / (projection.tileHeight / 2.0);
    final rx = (dx + dy) / 2.0, rz = (dy - dx) / 2.0;
    final x = (rx * c + rz * s).floor(), z = (-rx * s + rz * c).floor();
    if (x < 0 || z < 0 || x >= gridSize || z >= gridSize) return null;
    return (x: x, z: z);
  }

  void _setupFrame() {
    final f = f3d.IsoFrame.of(projection);
    _ox = f.ox;
    _oy = f.oy;
    _ax = f.ax;
    _az = f.az;
    _bx = f.bx;
    _bz = f.bz;
    _th = f.th;
    _kx = f.kx;
    _kz = f.kz;
  }

  double _sx(double x, double z) => _ox + _ax * x + _az * z;
  double _sy(double x, double y, double z) => _oy + _bx * x + _bz * z - _th * y;
  Offset _pt(double x, double y, double z) => Offset(_sx(x, z), _sy(x, y, z));

  static int _hash(int x, int z, [int s = 0]) {
    int h = ((x + 11) * 73856093) ^ ((z + 7) * 19349663) ^ ((s + 3) * 83492791);
    h = (h ^ (h >> 13)) & 0x7fffffff;
    h = (h * 1103515245 + 12345) & 0x7fffffff;
    return h ^ (h >> 16);
  }

  /// 0..1 pseudo-random from tile coords.
  static double _rnd(int x, int z, int s) => (_hash(x, z, s) % 10007) / 10007.0;

  void _scan(f3d.World world) {
    final g = gridSize;
    // Terrain only changes when tiles are added or removed, so the
    // 4096-tile walk runs only then (not when a unit is trained or dies).
    // ...or when a resource tile is used up and turns to grass.
    final tiles = world.versionOf<RtsTile>() * 65536 + rtsTerrainEpoch(world);
    _buildVersion = world.versionOf<RtsBuilding>();
    if (_terrain.length != g * g ||
        !identical(world, _terrainWorld) ||
        tiles != _terrainVersion) {
      if (_terrain.length != g * g) {
        _terrain = List<TerrainType>.filled(g * g, TerrainType.grass);
      } else {
        _terrain.fillRange(0, g * g, TerrainType.grass);
      }
      for (final e in world.query<RtsTile>()) {
        final t = world.componentOf<RtsTile>(e);
        if (t != null && t.x >= 0 && t.z >= 0 && t.x < g && t.z < g) {
          _terrain[t.x * g + t.z] = t.terrain;
        }
      }
      _terrainWorld = world;
      _terrainVersion = tiles;
    }
    _buildingAt.clear();
    _buildingEnt.clear();
    _unitTiles.clear();
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.x >= 0 && b.z >= 0 && b.x < g && b.z < g) {
        // Through fog, enemy buildings show only while in sight...
        if (fog != null && b.owner != fog!.viewer && !fog!.isVisible(b.x, b.z)) {
          continue;
        }
        _buildingAt[b.x * g + b.z] = b;
        _buildingEnt[b] = e;
      }
    }
    // ...and as last seen where you have looked before.
    final f = fog;
    if (f != null) {
      for (final MapEntry(:key, :value) in f.remembered.entries) {
        if (!f.isVisible(value.x, value.z)) _buildingAt.putIfAbsent(key, () => value);
      }
    }
  }

  /// Size of an outcrop with [left] of its stock remaining: full size until
  /// worked, then down in quarter steps to half size.
  static double _worked(double left) =>
      left >= 1 ? 1 : 0.5 + 0.125 * (left * 4).ceil();

  TerrainType _t(int x, int z) {
    if (x < 0 || z < 0 || x >= gridSize || z >= gridSize) {
      return TerrainType.coast;
    }
    return _terrain[x * gridSize + z];
  }

  bool _inGrid(int x, int z) =>
      x >= 0 && z >= 0 && x < gridSize && z < gridSize;

  bool _water(int x, int z) => _inGrid(x, z) && _t(x, z) == TerrainType.coast;

  // Set by [prepare], used up by the [paint] after it.
  bool _prepared = false;
  List<_Inst> _insts = const <_Inst>[];

  /// Work out a frame without drawing it: the camera, fog, what is where
  /// and the models to draw ([lastModels]). [paint] does this itself unless
  /// it was done already this frame (a GPU scene needs the models before
  /// the canvas paints).
  void prepare(Size size, f3d.World world) {
    RtsPerf.start();
    centerOn(size);
    _setupFrame();
    fog?.update(world);
    RtsPerf.lap('fog');
    _viewBox(size);
    _scan(world);
    fx.begin(world, time);
    RtsPerf.lap('scan');
    _insts = _cull(_collect(world), size);
    _lastModels = _insts;
    RtsPerf.lap('collect');
    _prepared = true;
  }

  /// Paint one frame. [world] is the live simulation world.
  void paint(Canvas canvas, Size size, f3d.World world) {
    if (!_prepared || size != _viewSize) prepare(size, world);
    _prepared = false;
    _setupFrame();

    _paintBackdrop(canvas, size);
    _paintSlab(canvas);
    _paintGround(canvas);
    RtsPerf.lap('ground');
    _paintGlints(canvas);
    _paintSelection(canvas, fill: true);
    RtsPerf.lap('detail');

    final insts = _insts;
    if (!gpuModels) {
      _models
        ..useSprites = useSprites
        ..beginFrame();
      _paintShadows(canvas, insts);
      RtsPerf.lap('shadows');
    }
    _paintOrders(canvas, world);
    _paintUnitRings(canvas);
    if (gpuModels) return; // the GPU scene and [paintOverlays] do the rest
    canvas.save();
    canvas.translate(_ox, _oy);
    for (final it in insts) {
      _models.draw(canvas, it);
    }
    canvas.restore();
    RtsPerf.lap('models');
    paintOverlays(canvas, size, world);
  }

  /// What is drawn over the models: effects, the selection outline and
  /// health bars (part of [paint] unless [gpuModels]).
  void paintOverlays(Canvas canvas, Size size, f3d.World world) {
    fx.paint(canvas, _pt, projection.tileWidth,
        hidden: fog == null ? null : (x, z) => !_seen(x.floor(), z.floor()));
    _paintSelection(canvas, fill: false);
    _paintBars(canvas, world);
    RtsPerf.lap('fx+bars');
  }

  // ---------------------------------------------------------------------
  // Backdrop + terrain
  // ---------------------------------------------------------------------

  void _paintBackdrop(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(size.width / 2, size.height * 0.48),
          math.max(size.width, size.height) * 0.75,
          const <Color>[Color(0xFF2E5A78), Color(0xFF17304A), Color(0xFF0D1826)],
          const <double>[0.0, 0.6, 1.0],
        ),
    );
  }

  Path _quadPath(Offset a, Offset b, Offset c, Offset d) => Path()
    ..moveTo(a.dx, a.dy)
    ..lineTo(b.dx, b.dy)
    ..lineTo(c.dx, c.dy)
    ..lineTo(d.dx, d.dy)
    ..close();

  /// The earth slab the map sits on: soft drop shadow + the two visible
  /// cliff sides (soil over rock for land, deep blue for sea).
  void _paintSlab(Canvas canvas) {
    final g = gridSize.toDouble();
    const depth = 0.55;
    final shadow = _quadPath(_pt(0, -depth, 0), _pt(g, -depth, 0),
        _pt(g, -depth, g), _pt(0, -depth, g));
    // Under fog the map's footprint is a secret, so no drop shadow.
    if (fog == null) {
      canvas.drawPath(
      shadow.shift(Offset(0, _th * 0.5)),
      Paint()
        ..color = const Color(0x99050A12)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, _th * 0.6),
    );
    }

    void side(double x0, double z0, double x1, double z1, double nx, double nz,
        TerrainType t) {
      final water = t == TerrainType.coast;
      final top = water ? 0xFF2F7DB3 : 0xFF9C7A50;
      final mid = water ? 0xFF245F8F : 0xFF7D6347;
      final low = water ? 0xFF1B4870 : 0xFF5E5148;
      final bands = <double>[0, -0.12, -0.3, -depth];
      final cols = <int>[top, mid, low];
      final fa = fog == null
          ? 0.0
          : _fogAt(math.min(x0, x1).floor().clamp(0, gridSize - 1),
              math.min(z0, z1).floor().clamp(0, gridSize - 1));
      if (fa >= 1) return; // a never-seen edge has no visible cliff
      for (int i = 0; i < 3; i++) {
        final c = _fogShade(_lit(cols[i], nx, 0, nz), fa);
        final p = _quadPath(_pt(x0, bands[i], z0), _pt(x1, bands[i], z1),
            _pt(x1, bands[i + 1], z1), _pt(x0, bands[i + 1], z0));
        _fillPaint.color = Color(c);
        canvas.drawPath(p, _fillPaint);
        _edgePaint
          ..color = Color(c)
          ..strokeWidth = 0.8;
        canvas.drawPath(p, _edgePaint);
      }
    }

    for (int i = 0; i < gridSize; i++) {
      final a = i.toDouble(), b = a + 1;
      if (_kx > 0) side(g, a, g, b, 1, 0, _t(gridSize - 1, i));
      if (_kx < 0) side(0, a, 0, b, -1, 0, _t(0, i));
      if (_kz > 0) side(a, g, b, g, 0, 1, _t(i, gridSize - 1));
      if (_kz < 0) side(a, 0, b, 0, 0, -1, _t(i, 0));
    }
  }

  int _tileColor(int x, int z) {
    final t = _t(x, z);
    final base = (kTerrainColors[t] ?? const Color(0xFF8DB255)).toARGB32();
    final j = _rnd(x, z, 1) - 0.5;
    if (t == TerrainType.coast) {
      return _mix(base, j > 0 ? 0xFF58A6D6 : 0xFF2C78AE, j.abs() * 0.5);
    }
    // Patchy ground: drift toward dry straw or deeper green.
    return _mix(base, j > 0 ? 0xFFC2B26A : 0xFF5E9440, j.abs() * 0.42);
  }

  /// Terrain as one smooth-shaded mesh: every tile corner blends the land
  /// tiles around it, shores fade to sand, and shallows lighten the sea.
  // The ground mesh, recorded once per camera pose, view box and fog state.
  ui.Picture? _groundPic;
  List<Object?> _groundKey = const <Object?>[];

  void _paintGround(Canvas canvas) {
    final key = <Object?>[
      _ox, _oy, _ax, _az, _bx, _bz, _vx0, _vx1, _vz0, _vz1,
      fog, fog?.version, _terrainVersion, _terrainWorld,
      // Furrows are hidden under buildings, so they follow those too.
      _buildVersion, _buildingAt.length,
    ];
    var same = _groundPic != null && key.length == _groundKey.length;
    for (int i = 0; same && i < key.length; i++) {
      if (key[i] != _groundKey[i]) same = false;
    }
    if (!same) {
      _groundPic?.dispose();
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      _recordGround(c);
      _recordGroundDetail(c);
      _groundPic = rec.endRecording();
      _groundKey = key;
    }
    canvas.drawPicture(_groundPic!);
  }

  void _recordGround(Canvas canvas) {
    final g = gridSize;
    final n = g + 1;
    final land = Int32List(n * n);
    final sea = Int32List(n * n);
    for (int i = _vx0; i <= _vx1 + 1; i++) {
      for (int j = _vz0; j <= _vz1 + 1; j++) {
        int r = 0, gr = 0, b = 0, cnt = 0;
        bool anyWater = false, anyLand = false;
        for (int dx = -1; dx <= 0; dx++) {
          for (int dz = -1; dz <= 0; dz++) {
            final x = i + dx, z = j + dz;
            if (!_inGrid(x, z)) continue;
            if (_t(x, z) == TerrainType.coast) {
              anyWater = true;
              continue;
            }
            anyLand = true;
            final c = _tileColor(x, z);
            r += (c >> 16) & 255;
            gr += (c >> 8) & 255;
            b += c & 255;
            cnt++;
          }
        }
        int lc = cnt == 0
            ? _sand
            : (0xFF000000 | ((r ~/ cnt) << 16) | ((gr ~/ cnt) << 8) | (b ~/ cnt));
        if (anyWater && anyLand) lc = _mix(lc, _sand, 0.85);
        var sc = anyLand ? _shallow : _mix(0xFF2F82BA, 0xFF3F97CC, _rnd(i, j, 5));
        if (fog != null) {
          // Fog shading per corner, averaged over the four tiles it touches,
          // so fog edges fade smoothly instead of stepping tile by tile.
          final fa = (_fogAt(i - 1, j - 1) + _fogAt(i, j - 1) +
                  _fogAt(i - 1, j) + _fogAt(i, j)) /
              4;
          lc = _fogGround(lc, fa);
          sc = _fogGround(sc, fa);
        }
        land[i * n + j] = lc;
        sea[i * n + j] = sc;
      }
    }

    f3d.paintIsoGroundMesh(canvas, f3d.IsoFrame.of(projection),
        x0: _vx0, x1: _vx1, z0: _vz0, z1: _vz1, colors: (x, z, out) {
      final water = _t(x, z) == TerrainType.coast;
      final src = water ? sea : land;
      final c00 = src[x * n + z], c10 = src[(x + 1) * n + z];
      final c11 = src[(x + 1) * n + z + 1], c01 = src[x * n + z + 1];
      final own = _tileColor(x, z);
      final ownF = fog == null ? own : _fogGround(own, _fogAt(x, z));
      final cc0 = water
          ? _mix(ownF, _mix(_mix(c00, c11, 0.5), _mix(c10, c01, 0.5), 0.5), 0.35)
          : _mix(ownF, _mix(_mix(c00, c11, 0.5), _mix(c10, c01, 0.5), 0.5), 0.3);
      out
        ..[0] = c00
        ..[1] = c10
        ..[2] = c11
        ..[3] = c01
        // Under fog keep the tile's own alpha.
        ..[4] = fog == null ? cc0 : (cc0 & 0x00FFFFFF) | (ownF & 0xFF000000);
    });

    // Crisp anti-aliased rim around the top of the slab (not through fog,
    // where it would give away the map's outline).
    if (fog != null) return;
    final gd = g.toDouble();
    canvas.drawPath(
      _quadPath(_pt(0, 0, 0), _pt(gd, 0, 0), _pt(gd, 0, gd), _pt(0, 0, gd)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0x66FFF6D8),
    );
  }

  /// [c] under fog amount [f]: up to 0.45 dims toward dusk, beyond that it
  /// sinks into the hidden-fog colour.
  /// Like [_fogShade] for the ground mesh, but never-seen land fades out to
  /// transparent so the backdrop shows through and the map's shape stays
  /// unknown.
  static int _fogGround(int c, double f) {
    final dim = _fogShade(c, math.min(f, 0.45));
    if (f <= 0.45) return dim;
    final a = ((1 - (f - 0.45) / 0.55) * 255).round().clamp(0, 255);
    return (dim & 0x00FFFFFF) | (a << 24);
  }

  static int _fogShade(int c, double f) {
    if (f <= 0) return c;
    final dim = _mix(c, _fogDim, math.min(f, 0.45) / 0.45 * 0.5);
    if (f <= 0.45) return dim;
    return _mix(dim, _fogHidden, (f - 0.45) / 0.55);
  }

  /// The ground detail that never moves (grid, surf, furrows, dirt): drawn
  /// into the cached ground picture. Only the glints ([_paintGlints]) are
  /// drawn fresh each frame.
  void _recordGroundDetail(Canvas canvas) {
    final g = gridSize;
    final tw = projection.tileWidth;

    // Faint placement grid on land.
    final grid = Paint()
      ..strokeWidth = 1
      ..color = const Color(0x12302010);
    // (Not under fog, where its lines would trace the unexplored map.)
    for (int i = 1; i < (fog == null ? g : 0); i++) {
      final d = i.toDouble(), e = g.toDouble();
      canvas.drawLine(_pt(d, 0, 0), _pt(d, 0, e), grid);
      canvas.drawLine(_pt(0, 0, d), _pt(e, 0, d), grid);
    }

    final foam = Paint()
      ..strokeWidth = math.max(1.2, tw * 0.05)
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xB0FFFFFF);
    final furrow = Paint()..style = PaintingStyle.fill;

    for (int x = _vx0; x <= _vx1; x++) {
      for (int z = _vz0; z <= _vz1; z++) {
        if (_hidden(x, z)) continue;
        final t = _t(x, z);
        final x0 = x.toDouble(), z0 = z.toDouble();
        if (t == TerrainType.coast) {
          // Surf where sea meets land.
          const o = 0.06;
          if (_inGrid(x - 1, z) && !_water(x - 1, z)) {
            canvas.drawLine(_pt(x0 + o, 0, z0 + 0.08), _pt(x0 + o, 0, z0 + 0.92), foam);
          }
          if (_inGrid(x + 1, z) && !_water(x + 1, z)) {
            canvas.drawLine(_pt(x0 + 1 - o, 0, z0 + 0.08), _pt(x0 + 1 - o, 0, z0 + 0.92), foam);
          }
          if (_inGrid(x, z - 1) && !_water(x, z - 1)) {
            canvas.drawLine(_pt(x0 + 0.08, 0, z0 + o), _pt(x0 + 0.92, 0, z0 + o), foam);
          }
          if (_inGrid(x, z + 1) && !_water(x, z + 1)) {
            canvas.drawLine(_pt(x0 + 0.08, 0, z0 + 1 - o), _pt(x0 + 0.92, 0, z0 + 1 - o), foam);
          }
        } else if (t == TerrainType.farmland &&
            !_buildingAt.containsKey(x * g + z)) {
          // Ploughed furrows with young crops.
          for (int k = 0; k < 5; k++) {
            final za = z0 + 0.08 + k * 0.18;
            furrow.color =
                Color(k.isEven ? 0xFF9F7A45 : 0xFF9DB04E).withAlpha(0xD0);
            canvas.drawPath(
              _quadPath(_pt(x0 + 0.06, 0, za), _pt(x0 + 0.94, 0, za),
                  _pt(x0 + 0.94, 0, za + 0.08), _pt(x0 + 0.06, 0, za + 0.08)),
              furrow,
            );
          }
        } else if (t == TerrainType.grass || t == TerrainType.forest) {
          // Worn dirt patches so the plain doesn't read as flat color.
          if (_hash(x, z, 40) % 5 == 0) {
            final c = _pt(x0 + 0.3 + _rnd(x, z, 41) * 0.4, 0,
                z0 + 0.3 + _rnd(x, z, 42) * 0.4);
            canvas.drawOval(
              Rect.fromCenter(center: c, width: tw * 0.5, height: tw * 0.22),
              Paint()..color = const Color(0x38C9AE78),
            );
          }
        }
      }
    }
  }

  /// Glints drifting across the visible water.
  void _paintGlints(Canvas canvas) {
    final tw = projection.tileWidth;
    final glint = Paint()
      ..strokeWidth = math.max(1.0, tw * 0.028)
      ..strokeCap = StrokeCap.round;
    for (int x = _vx0; x <= _vx1; x++) {
      for (int z = _vz0; z <= _vz1; z++) {
        if (_t(x, z) != TerrainType.coast || _hidden(x, z)) continue;
        final x0 = x.toDouble(), z0 = z.toDouble();
        for (int k = 0; k < 2; k++) {
          final phase = _rnd(x, z, 20 + k);
          final drift = (time * 0.12 + phase) % 1.0;
          final u = 0.1 + drift * 0.55;
          final v = 0.2 + _rnd(x, z, 30 + k) * 0.6;
          final a = math.sin(drift * math.pi);
          glint.color = Color.fromARGB((a * 120).round(), 255, 255, 255);
          canvas.drawLine(_pt(x0 + u, 0, z0 + v),
              _pt(x0 + u + 0.26, 0, z0 + v), glint);
        }
      }
    }
  }

  void _paintSelection(Canvas canvas, {required bool fill}) {
    final sel = selection;
    if (sel == null || !_inGrid(sel.x, sel.z)) return;
    final x = sel.x.toDouble(), z = sel.z.toDouble();
    final p = _quadPath(
        _pt(x, 0, z), _pt(x + 1, 0, z), _pt(x + 1, 0, z + 1), _pt(x, 0, z + 1));
    if (fill) {
      canvas.drawPath(p, Paint()..color = const Color(0x55FFF2A0));
    }
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = fill ? 2.5 : 1.5
        ..color = fill ? const Color(0xFFFFE680) : const Color(0x90FFE680),
    );
  }

  // ---------------------------------------------------------------------
  // Scene assembly
  // ---------------------------------------------------------------------

  static int _teamColor(int owner) =>
      kTeamColors[owner.abs() % kTeamColors.length].toARGB32();

  bool _fortAt(int x, int z) {
    if (!_inGrid(x, z)) return false;
    final b = _buildingAt[x * gridSize + z];
    if (b == null) return false;
    return b.kind == BuildingKind.wall ||
        b.kind == BuildingKind.gate ||
        b.kind == BuildingKind.tower;
  }

  List<_Inst> _collect(f3d.World world) {
    final g = gridSize;
    final out = <_Inst>[];
    final garrisoned = <int>{};
    final units = <(int, RtsUnit)>[];
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) {
        garrisoned.addAll(b.garrison);
        continue;
      }
    }
    for (final e in rtsActors(world)) {
      if (garrisoned.contains(e)) continue;
      final u = world.componentOf<RtsUnit>(e);
      if (u != null) {
        units.add((e, u));
        _unitTiles.add((u.tileX ?? 0) * g + (u.tileZ ?? 0));
      }
    }

    // Scenery on free tiles.
    final tw = projection.tileWidth;
    final lod = tw >= 30 ? 2 : (tw >= 20 ? 1 : 0);
    for (int x = _vx0; x <= _vx1; x++) {
      for (int z = _vz0; z <= _vz1; z++) {
        final key = x * g + z;
        if (_buildingAt.containsKey(key)) continue;
        final busy = _unitTiles.contains(key);
        final cx = x + 0.5, cz = z + 0.5;
        final h = _hash(x, z, 60);
        final terrain = _t(x, z);
        // How much of a resource tile is left (1 = untouched), so felled
        // stands thin out and worked outcrops shrink.
        var left = 1.0;
        if (terrain.index >= TerrainType.forest.index &&
            terrain != TerrainType.farmland) {
          final tile = rtsTileAt(world, x, z);
          final full = GameContent.stockOf(terrain);
          if (tile != null && full > 0) left = tile.stock / full;
        }
        switch (terrain) {
          case TerrainType.forest:
            // Level of detail: a full stand of trees up close, one per tile
            // at mid zoom, one per two tiles when the whole map is in view.
            final stand = lod == 2
                ? 2 + h % 2
                : (lod == 1 || (x + z).isEven ? 1 : 0);
            // Trees come down as the stand is cut; the last one goes only
            // when the tile is used up.
            final count = left >= 1 ? stand : (stand * left).ceil();
            if (left < 1 && lod >= 1) {
              // Felled trunks waiting to be hauled off.
              out.add(_Inst(RtsModels.logs, x + 0.3 + _rnd(x, z, 66) * 0.4,
                  z + 0.3 + _rnd(x, z, 67) * 0.4,
                  yaw: (_hash(x, z, 68) % 8) * 0.785, scale: 1.4, outline: false));
            }
            for (int k = 0; k < count; k++) {
              if (busy && k == 0) continue;
              final px = x + 0.2 + _rnd(x, z, 61 + k * 3) * 0.6;
              final pz = z + 0.2 + _rnd(x, z, 62 + k * 3) * 0.6;
              final pick = _hash(x, z, 63 + k * 3) % 10;
              final m = pick < 4
                  ? RtsModels.cypress
                  : (pick < 7
                      ? RtsModels.olive
                      : (pick < 9 ? RtsModels.oak : RtsModels.pine));
              out.add(_Inst(m, px, pz,
                  yaw: (_hash(x, z, 64 + k) % 8) * 0.785,
                  // A lone tree stands in for the stand, so it's a bit bigger.
                  scale: 0.75 + (_hash(x, z, 65 + k) % 5) * 0.1 +
                      (lod == 2 ? 0 : 0.3),
                  outline: false));
            }
          // Outcrops shrink as they are dug out (in steps, so the sprite
          // cache isn't flooded with a size per stone taken).
          case TerrainType.rock:
            if (!busy) {
              out.add(_Inst(RtsModels.rocks(h), cx, cz,
                  yaw: (h % 4) * 1.5708,
                  scale: (0.9 + (h % 5) * 0.06) * _worked(left)));
            }
          case TerrainType.marble:
            if (!busy) {
              out.add(_Inst(RtsModels.marbleBlocks(h), cx, cz,
                  yaw: (h % 4) * 1.5708, scale: _worked(left)));
            }
          case TerrainType.ore:
            if (!busy) {
              out.add(_Inst(RtsModels.ore(h), cx, cz,
                  yaw: (h % 4) * 1.5708,
                  scale: (0.9 + (h % 5) * 0.05) * _worked(left)));
            }
          case TerrainType.grass:
            // Bushes, lone trees and ruins are too small to read zoomed out.
            if (busy || lod < 2) break;
            if (h % 7 == 0) {
              out.add(_Inst(RtsModels.bush,
                  x + 0.25 + _rnd(x, z, 70) * 0.5, z + 0.25 + _rnd(x, z, 71) * 0.5,
                  yaw: (_hash(x, z, 72) % 8) * 0.785,
                  scale: 0.8 + (_hash(x, z, 73) % 5) * 0.12,
                  outline: false));
            } else if (h % 23 == 5) {
              out.add(_Inst(RtsModels.ruins(h ~/ 23), cx, cz,
                  yaw: (h % 4) * 1.5708, scale: 0.9));
            } else if (h % 17 == 3) {
              out.add(_Inst(
                  h % 2 == 0 ? RtsModels.olive : RtsModels.cypress,
                  x + 0.3 + _rnd(x, z, 70) * 0.4, z + 0.3 + _rnd(x, z, 71) * 0.4,
                  yaw: (_hash(x, z, 72) % 8) * 0.785,
                  scale: 0.8 + (_hash(x, z, 73) % 4) * 0.1,
                  outline: false));
            }
          default:
            break;
        }
      }
    }

    // Buildings.
    for (final b in _buildingAt.values) {
      final cx = b.x + 0.5, cz = b.z + 0.5;
      final p = buildProgress(b);
      int mask = 0;
      double yaw = 0;
      // Houses pick one of several designs from their tile, so a street of
      // them doesn't look stamped out.
      final variant = b.kind == BuildingKind.house ? _hash(b.x, b.z, 81) % 97 : 0;
      if (b.kind == BuildingKind.wall || b.kind == BuildingKind.gate) {
        if (_fortAt(b.x + 1, b.z)) mask |= kWallPosX;
        if (_fortAt(b.x - 1, b.z)) mask |= kWallNegX;
        if (_fortAt(b.x, b.z + 1)) mask |= kWallPosZ;
        if (_fortAt(b.x, b.z - 1)) mask |= kWallNegZ;
        if (b.kind == BuildingKind.gate &&
            mask & (kWallPosZ | kWallNegZ) != 0 &&
            mask & (kWallPosX | kWallNegX) == 0) {
          yaw = math.pi / 2;
        }
      } else if (b.kind == BuildingKind.house) {
        yaw = _hash(b.x, b.z, 80) % 2 == 0 ? 0 : math.pi / 2;
      } else if (b.kind == BuildingKind.dock) {
        // Quay toward the nearest land, pier out to sea.
        if (_inGrid(b.x, b.z + 1) && !_water(b.x, b.z + 1)) {
          yaw = math.pi;
        } else if (_inGrid(b.x + 1, b.z) && !_water(b.x + 1, b.z)) {
          yaw = -math.pi / 2;
        } else if (_inGrid(b.x - 1, b.z) && !_water(b.x - 1, b.z)) {
          yaw = math.pi / 2;
        }
      }
      out.add(_Inst(
        p >= 1.0
            ? RtsModels.building(b.kind, wallMask: mask, variant: variant)
            : RtsModels.construction(
                b.kind, (p * RtsModels.kBuildStages).floor(),
                wallMask: mask, variant: variant),
        cx,
        cz,
        yaw: yaw,
        team: _teamColor(b.owner),
      )..pop = fx.buildingPop(_buildingEnt[b] ?? -1));
    }

    // Units: several on one tile fan out around its center.
    final perTile = <int, int>{};
    for (final (e, u) in units) {
      final tx = u.tileX ?? 0, tz = u.tileZ ?? 0;
      final key = tx * g + tz;
      final idx = perTile[key] ?? 0;
      perTile[key] = idx + 1;
      double ox = 0, oz = 0;
      if (idx > 0) {
        final a = idx * 2.4;
        ox = math.cos(a) * 0.26;
        oz = math.sin(a) * 0.26;
      }
      final pose = fx.pose(e, tx + 0.5 + ox, tz + 0.5 + oz);
      final big = u.kind == UnitKind.trireme || u.kind == UnitKind.catapult;
      out.add(_Inst(
        RtsModels.unit(u.kind),
        pose.x,
        pose.z,
        yaw: pose.yaw,
        scale: big ? 0.95 : 0.92 * personScale,
        team: _teamColor(u.owner),
        bias: 0.35,
      )
        ..lift = pose.lift
        ..flash = pose.flash
        ..unitOwner = u.owner
        ..entity = e);
    }

    final f = fog;
    if (f != null) {
      out.removeWhere((it) {
        final tx = it.x.floor(), tz = it.z.floor();
        final lv = f.level(tx, tz);
        if (lv == FogLevel.hidden) return true;
        if (it.unitOwner >= 0 && it.unitOwner != f.viewer) {
          return lv != FogLevel.visible;
        }
        it.dim = lv == FogLevel.explored;
        return false;
      });
    }
    _shownUnits.clear();
    for (final it in out) {
      it.depth = _kx * it.x + _kz * it.z + it.bias;
      if (it.entity >= 0) _shownUnits.add(it);
    }
    out.sort((a, b) => a.depth.compareTo(b.depth));
    return out;
  }

  /// Units drawn in the last frame (what a tap can pick).
  final List<_Inst> _shownUnits = <_Inst>[];

  /// The unit drawn under screen point (sx, sy), or null. Units stand up out
  /// of their tile, so a tap on a figure's body lands on the ground behind
  /// it; this tests the figure itself (a finger-sized capsule from its feet
  /// to its head) and prefers the one nearest the camera.
  int? unitAt(double sx, double sy, {int? owner}) {
    if (_shownUnits.isEmpty) return null;
    _setupFrame();
    final tap = Offset(sx, sy);
    final reach = math.max(16.0, projection.tileWidth * 0.22);
    _Inst? best;
    for (final it in _shownUnits) {
      if (owner != null && it.unitOwner != owner) continue;
      final feet = _pt(it.x, it.lift, it.z);
      final head = _pt(it.x, it.lift + 0.5 * it.scale, it.z);
      // Distance from the tap to the feet-head segment.
      final seg = head - feet;
      final len2 = seg.distanceSquared;
      var t = len2 == 0
          ? 0.0
          : ((tap - feet).dx * seg.dx + (tap - feet).dy * seg.dy) / len2;
      t = t.clamp(0.0, 1.0);
      final d = (tap - (feet + seg * t)).distance;
      if (d > reach) continue;
      if (best == null || it.depth > best.depth) best = it;
    }
    return best?.entity;
  }

  // Tiles (inclusive) that can show on screen this frame.
  int _vx0 = 0, _vx1 = 0, _vz0 = 0, _vz1 = 0;

  /// Work out which tiles can appear on a canvas of [size]: the ground under
  /// the four screen corners, widened for tall models that poke in from just
  /// off screen. Per-tile work (ground, details, scenery) is limited to it.
  void _viewBox(Size size) {
    var x0 = double.infinity, x1 = -double.infinity;
    var z0 = double.infinity, z1 = -double.infinity;
    for (final (sx, sy) in <(double, double)>[
      (0, 0), (size.width, 0), (0, size.height), (size.width, size.height),
    ]) {
      final (wx, wz) = worldAt(sx, sy);
      x0 = math.min(x0, wx);
      x1 = math.max(x1, wx);
      z0 = math.min(z0, wz);
      z1 = math.max(z1, wz);
    }
    const pad = 4;
    final g = gridSize;
    _vx0 = (x0.floor() - pad).clamp(0, g - 1);
    _vx1 = (x1.ceil() + pad).clamp(0, g - 1);
    _vz0 = (z0.floor() - pad).clamp(0, g - 1);
    _vz1 = (z1.ceil() + pad).clamp(0, g - 1);
  }

  /// Drop instances whose footprint is well off screen (big maps).
  List<_Inst> _cull(List<_Inst> all, Size size) {
    final mx = projection.tileWidth * 1.5, my = projection.tileHeight * 6;
    final view = Rect.fromLTRB(-mx, -my * 0.4, size.width + mx, size.height + my);
    return all.where((it) {
      final sx = _ox + _ax * it.x + _az * it.z;
      final sy = _oy + _bx * it.x + _bz * it.z;
      return view.contains(Offset(sx, sy));
    }).toList();
  }

  // ---------------------------------------------------------------------
  // Model drawing
  // ---------------------------------------------------------------------

  static int _mix(int a, int b, double t) => f3d.isoMix(a, b, t);

  /// Flat-shade [argb] for a surface with world normal (nx, ny, nz).
  static int _lit(int argb, double nx, double ny, double nz) =>
      _light.shade(argb, nx, ny, nz);

  /// How many models are cached as sprites (for tests).
  int get spriteCount => _models.spriteCount;

  /// Whether to rasterize models into sprites (tests can turn it off).
  static bool useSprites = true;

  /// Device pixels per logical pixel, so sprites stay sharp.
  double get pixelRatio => _models.pixelRatio;
  set pixelRatio(double v) => _models.pixelRatio = v;

  /// Ground shadows of [insts], kept inside the map.
  void _paintShadows(Canvas canvas, List<_Inst> insts) {
    final g = gridSize.toDouble();
    final clip = _quadPath(_pt(0, 0, 0), _pt(g, 0, 0), _pt(g, 0, g), _pt(0, 0, g));
    _models.paintShadows(canvas, insts, clip: clip);
  }

  // ---------------------------------------------------------------------
  // Overlays
  // ---------------------------------------------------------------------

  /// Moving units draw a dashed path to a destination ring.
  void _paintOrders(Canvas canvas, f3d.World world) {
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u == null || u.destX == null || u.destZ == null) continue;
      if (ordersOwner != null && u.owner != ordersOwner) continue;
      final color = Color(_teamColor(u.owner));
      final a = _pt((u.tileX ?? 0) + 0.5, 0, (u.tileZ ?? 0) + 0.5);
      final b = _pt(u.destX! + 0.5, 0, u.destZ! + 0.5);
      final len = (b - a).distance;
      if (len < 1) continue;
      final paint = Paint()
        ..color = color.withAlpha(0xB0)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      final dir = (b - a) / len;
      for (double d = 0; d < len; d += 9) {
        canvas.drawLine(a + dir * d, a + dir * math.min(d + 4.5, len), paint);
      }
      final r = projection.tileWidth * 0.2;
      canvas.drawOval(
        Rect.fromCenter(center: b, width: r * 2, height: r),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color,
      );
    }
  }

  /// A glowing ring on the ground under each selected unit.
  void _paintUnitRings(Canvas canvas) {
    if (selectedUnits.isEmpty) return;
    final r = projection.tileWidth * 0.24;
    final fill = Paint()..color = const Color(0x40FFE680);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFFFFE680);
    for (final e in selectedUnits) {
      final at = fx.unitAt(e);
      if (at == null) continue;
      final c = _pt(at.$1, 0, at.$2);
      final oval = Rect.fromCenter(center: c, width: r * 2, height: r);
      canvas.drawOval(oval, fill);
      canvas.drawOval(oval, line);
    }
  }

  void _bar(Canvas canvas, Offset c, double frac) {
    final w = math.max(16.0, projection.tileWidth * 0.5);
    final r = Rect.fromCenter(center: c, width: w, height: 4);
    canvas.drawRRect(RRect.fromRectAndRadius(r.inflate(1), const Radius.circular(2)),
        Paint()..color = const Color(0xCC10141C));
    final col = frac > 0.5
        ? const Color(0xFF6CCB5F)
        : (frac > 0.25 ? const Color(0xFFE8B93A) : const Color(0xFFE0483A));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(r.left, r.top, w * frac.clamp(0.0, 1.0), 4),
          const Radius.circular(1.5)),
      Paint()..color = col,
    );
  }

  /// Health bars over damaged buildings and units.
  void _paintBars(Canvas canvas, f3d.World world) {
    for (final b in _buildingAt.values) {
      if (!b.isComplete || b.maxHp <= 0 || b.hp >= b.maxHp) continue;
      if (!_seen(b.x, b.z)) continue;
      _bar(canvas, _pt(b.x + 0.5, 1.25, b.z + 0.5), b.hp / b.maxHp);
    }
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u == null) continue;
      final max = GameContent.unit(u.kind)?.hp ?? 0;
      if (max <= 0 || u.hp >= max) continue;
      if (!_seen(u.tileX ?? 0, u.tileZ ?? 0)) continue;
      final (vx, vz) =
          fx.unitAt(e) ?? ((u.tileX ?? 0) + 0.5, (u.tileZ ?? 0) + 0.5);
      _bar(canvas, _pt(vx, 0.95, vz), u.hp / max);
    }
  }

  ui.Picture? _miniPic;
  Rect? _miniRect;
  int _miniFog = -1, _miniTerrain = -1;
  Object? _miniWorld, _miniFogOf;

  /// Paint a minimap. With [canvasSize] it docks in the bottom-left corner;
  /// otherwise it sits near the top-left.
  void paintMinimap(Canvas canvas, f3d.World world,
      {double size = 96.0, Size? canvasSize}) {
    final g = gridSize;
    if (_terrain.length != g * g) _scan(world);
    if (canvasSize != null) size = minimapSide(canvasSize);
    final rect = canvasSize == null
        ? Rect.fromLTWH(size + 16.0, 16.0, size, size)
        : minimapRect(canvasSize);
    final frame = RRect.fromRectAndRadius(rect.inflate(4), const Radius.circular(6));
    canvas.drawRRect(frame, Paint()..color = const Color(0xE611161E));
    final cell = size / g;
    final p = Paint();
    // The terrain layer is one coloured quad per tile, sent as a single
    // triangle mesh and kept as a picture until the fog or the map changes.
    // Thousands of separate rectangles cost several milliseconds a frame in
    // the browser.
    final fogVersion = fog?.version ?? -1;
    final stale = _miniPic == null ||
        _miniRect != rect ||
        _miniFog != fogVersion ||
        _miniTerrain != _terrainVersion ||
        !identical(_miniWorld, world) ||
        !identical(_miniFogOf, fog);
    if (stale) {
      _miniPic?.dispose();
      final pos = Float32List(g * g * 12);
      final col = Int32List(g * g * 6);
      int pi = 0, ci = 0;
      for (int x = 0; x < g; x++) {
        for (int z = 0; z < g; z++) {
          final c = _fogShade(_tileColor(x, z), _fogAt(x, z));
          final x0 = rect.left + x * cell, z0 = rect.top + z * cell;
          final x1 = x0 + cell, z1 = z0 + cell;
          pos
            ..[pi++] = x0
            ..[pi++] = z0
            ..[pi++] = x1
            ..[pi++] = z0
            ..[pi++] = x1
            ..[pi++] = z1
            ..[pi++] = x0
            ..[pi++] = z0
            ..[pi++] = x1
            ..[pi++] = z1
            ..[pi++] = x0
            ..[pi++] = z1;
          for (int k = 0; k < 6; k++) {
            col[ci++] = c;
          }
        }
      }
      final rec = ui.PictureRecorder();
      Canvas(rec).drawVertices(
          ui.Vertices.raw(ui.VertexMode.triangles, pos, colors: col),
          BlendMode.dst,
          Paint());
      _miniPic = rec.endRecording();
      _miniRect = rect;
      _miniFog = fogVersion;
      _miniTerrain = _terrainVersion;
      _miniWorld = world;
      _miniFogOf = fog;
    }
    canvas.drawPicture(_miniPic!);
    for (final b in _buildingAt.values) {
      p.color = Color(_teamColor(b.owner));
      canvas.drawRect(
        Rect.fromLTWH(rect.left + b.x * cell, rect.top + b.z * cell, cell, cell),
        p,
      );
    }
    for (final e in rtsActors(world)) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) continue;
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && _inGrid(u.tileX ?? 0, u.tileZ ?? 0)) {
        if (!_seen(u.tileX ?? 0, u.tileZ ?? 0)) continue;
        p.color = Color(_mix(_teamColor(u.owner), 0xFFFFFFFF, 0.45));
        canvas.drawCircle(
          Offset(rect.left + ((u.tileX ?? 0) + 0.5) * cell,
              rect.top + ((u.tileZ ?? 0) + 0.5) * cell),
          math.max(1.5, cell * 0.35),
          p,
        );
      }
    }
    // The part of the map on screen.
    if (canvasSize != null) {
      Offset mm(double sx, double sy) {
        final (wx, wz) = worldAt(sx, sy);
        return Offset(rect.left + wx * cell, rect.top + wz * cell);
      }

      final w = canvasSize.width, h = canvasSize.height;
      final view = Path()
        ..moveTo(mm(0, 0).dx, mm(0, 0).dy)
        ..lineTo(mm(w, 0).dx, mm(w, 0).dy)
        ..lineTo(mm(w, h).dx, mm(w, h).dy)
        ..lineTo(mm(0, h).dx, mm(0, h).dy)
        ..close();
      canvas.save();
      canvas.clipRect(rect);
      canvas.drawPath(
          view,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = const Color(0xDDFFFFFF));
      canvas.restore();
    }
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFFD8B56A),
    );
  }

  /// 0..1 build completion (1 = finished) from the construction cooldown.
  /// Public so tests can assert the visual growth curve directly.
  double buildProgress(RtsBuilding b) {
    if (b.isComplete) return 1.0;
    final def = GameContent.building(b.kind);
    if (def == null || def.buildTicks <= 0) return 0.0;
    final total = GameContent.buildTicksFor(def);
    final remaining = b.buildTicksLeft < 0 ? 0 : b.buildTicksLeft;
    final t = remaining / total;
    return (1.0 - t).clamp(0.0, 1.0);
  }
}
