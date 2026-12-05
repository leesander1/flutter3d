/// RTS Game 3D model library — every model is built from scratch, in code.
///
/// The modeller and its depth tree now live in the flutter3d engine
/// (`BspModelBuilder`, `BspModel`, `BspPart`, `BspFace`, `BspNode`); this
/// file keeps the hand-authored Greek model set built with them
/// ([RtsModels]): one model per building kind, per unit kind, and a
/// handful of scenery props (cypress, olive, pine, rocks, marble blocks,
/// ore). No external assets, no GPU bundle.
///
/// Model space: one tile is the unit square centered on the origin
/// (x, z in [-0.5, 0.5]), y is up, and a model's "front" faces +z.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart'
    show BspFace, BspPart, BspModel, BspModelBuilder, clipPart;

export 'package:flutter3d_engine/flutter3d.dart'
    show BspNode, buildBsp, clipPart, walkBackToFront;

// The engine's names, under the short ones the game has always used.
typedef Face = BspFace;
typedef Part = BspPart;
typedef Model = BspModel;
typedef MeshBuilder = BspModelBuilder;

// ---------------------------------------------------------------------------
// Palette
// ---------------------------------------------------------------------------

const int _plaster = 0xFFF4ECDD;
const int _lime = 0xFFE5D5B4;
const int _stone = 0xFFBDB6A6;
const int _stoneD = 0xFF8F897E;
const int _marble = 0xFFF6F4F0;
const int _marbleD = 0xFFDCD7CE;
const int _terra = 0xFFCC633A;
const int _terraD = 0xFFA94D2B;
const int _wood = 0xFF9A6A3A;
const int _woodD = 0xFF6A4627;
const int _woodL = 0xFFD9B27C;
const int _thatch = 0xFFDDBB62;
const int _door = 0xFF5A3A22;
const int _gold = 0xFFEDBC3A;
const int _bronze = 0xFFBE8F3D;
const int _canvas = 0xFFF5ECD6;
const int _skin = 0xFFE4B58D;
const int _hair = 0xFF4A3526;
const int _dark = 0xFF2A2D38;
const int _steel = 0xFFD3D7DC;
const int _paving = 0xFFD9CBAA;
const int _leafCypress = 0xFF2F6A45;
const int _leafOlive = 0xFF9DB48A;
const int _leafOak = 0xFF4F8C3F;
const int _leafPine = 0xFF3B7A4C;
const int _wheat = 0xFFE6C55A;
const int _crop = 0xFF9CBD4F;
const int _horse = 0xFF8C5A34;
const int _water = 0xFF4FA8D8;

/// Neighbor bits for connecting walls: +x, -x, +z, -z.
const int kWallPosX = 1;
const int kWallNegX = 2;
const int kWallPosZ = 4;
const int kWallNegZ = 8;

/// Cached, lazily built model set.
class RtsModels {
  RtsModels._();

  static final Map<int, Model> _cache = <int, Model>{};

  static Model _get(int key, void Function(MeshBuilder b) make) {
    return _cache.putIfAbsent(key, () {
      final b = MeshBuilder();
      make(b);
      return b.build();
    });
  }

  /// Number of distinct house designs ([building]'s `variant`).
  static const int kHouseVariants = 3;

  /// Model for a building kind. [variant] picks a house design. [wallMask] selects the connected variant for
  /// walls (which arms reach toward neighboring fortifications).
  static Model building(int kind, {int wallMask = 0, int variant = 0}) {
    switch (kind) {
      case 0:
        return _get(1000, _townCenter);
      case 1:
        switch (variant % kHouseVariants) {
          case 1:
            return _get(1201, _houseTall);
          case 2:
            return _get(1202, _houseCourt);
        }
        return _get(1001, _house);
      case 2:
        return _get(1002, _granary);
      case 3:
        return _get(1003, _farm);
      case 4:
        return _get(1004, _lumberCamp);
      case 5:
        return _get(1005, (b) => _quarry(b, false));
      case 6:
        return _get(1006, (b) => _quarry(b, true));
      case 7:
        return _get(1007, _mine);
      case 8:
        return _get(1008, _market);
      case 9:
        return _get(1009, _temple);
      case 10:
        return _get(1010, _academy);
      case 11:
        return _get(1011, _barracks);
      case 13:
        return _get(1013, _stable);
      case 14:
        return _get(1014, _armory);
      case 15:
        return _get(1015, _siegeWorkshop);
      case 16:
        return _get(1100 + (wallMask & 15), (b) => _wall(b, wallMask & 15));
      case 17:
        return _get(1017, _tower);
      case 18:
        return _get(1018, _gate);
      case 19:
        return _get(1019, _dock);
      default:
        return _get(1001, _house);
    }
  }

  /// Model for a unit kind.
  static Model unit(int kind) {
    switch (kind) {
      case 0:
        return _get(2000, _villager);
      case 1:
        return _get(2001, _hoplite);
      case 2:
        return _get(2002, _archer);
      case 3:
        return _get(2003, _cavalry);
      case 4:
        return _get(2004, _swordsman);
      case 5:
        return _get(2005, (b) => _catapult(b, true));
      case 6:
        return _get(2006, (b) => _ship(b, true));
      default:
        return _get(2000, _villager);
    }
  }

  /// Number of visible construction stages before a building is finished.
  static const int kBuildStages = 6;

  /// The partly built version of a building: its lower courses up to a
  /// height that rises with [stage] (0 = bare foundation with stacked
  /// materials … [kBuildStages] - 1 = full height, scaffold still up).
  static Model construction(int kind, int stage,
      {int wallMask = 0, int variant = 0}) {
    final s = stage < 0 ? 0 : (stage >= kBuildStages ? kBuildStages - 1 : stage);
    return _cache.putIfAbsent(
        5000 + kind * 1000 + (variant % kHouseVariants) * 200 + (wallMask & 15) * 8 + s,
        () => _site(building(kind, wallMask: wallMask, variant: variant), s,
            onWater: kind == 19));
  }

  static Model _site(Model full, int stage, {bool onWater = false}) {
    double x0 = 9, x1 = -9, z0 = 9, z1 = -9, top = 0;
    for (final p in full.parts) {
      if (p.minX < x0) x0 = p.minX;
      if (p.maxX > x1) x1 = p.maxX;
      if (p.minZ < z0) z0 = p.minZ;
      if (p.maxZ > z1) z1 = p.maxZ;
      // Ignore thin flag poles when judging the height of the structure.
      if (p.maxX - p.minX > 0.05 && p.maxZ - p.minZ > 0.05 && p.maxY > top) {
        top = p.maxY;
      }
    }
    final last = stage == kBuildStages - 1;
    final cut =
        stage == 0 ? 0.075 : top * (0.14 + 0.86 * stage / (kBuildStages - 1));
    final parts = <Part>[];
    for (final p in full.parts) {
      if (last) {
        parts.add(p);
        continue;
      }
      final c = clipPart(p, 0, 1, 0, cut, -1, cap: true);
      if (c != null) parts.add(c);
    }

    final b = MeshBuilder();
    x0 = math.max(x0 - 0.025, -0.485);
    x1 = math.min(x1 + 0.025, 0.485);
    z0 = math.max(z0 - 0.025, -0.485);
    z1 = math.min(z1 + 0.025, 0.485);
    final ph = stage == 0 ? 0.26 : math.min(cut + 0.16, top + 0.1);
    for (final x in <double>[x0, x1]) {
      for (final z in <double>[z0, z1]) {
        b.cbox(x, z, 0, ph, 0.012, 0.012, _woodD);
      }
    }
    if (x1 - x0 > 0.5) {
      b.cbox((x0 + x1) / 2, z1, 0, ph, 0.01, 0.01, _woodD);
      b.cbox((x0 + x1) / 2, z0, 0, ph, 0.01, 0.01, _woodD);
    }
    void rails(double y) {
      b.beam(x0, y, z1, x1, y, z1, 0.008, _wood);
      b.beam(x0, y, z0, x1, y, z0, 0.008, _wood);
      b.beam(x1, y, z0, x1, y, z1, 0.008, _wood);
      b.beam(x0, y, z0, x0, y, z1, 0.008, _wood);
    }

    if (stage == 0) {
      // Staked-out plot: rope line, cut blocks and planks ready to go.
      rails(0.2);
      if (!onWater) {
        b.box(0.08, cut, 0.06, 0.3, cut + 0.09, 0.22, _stone);
        b.box(0.12, cut + 0.09, 0.08, 0.26, cut + 0.17, 0.2, _lime);
        b.box(-0.34, cut, 0.02, -0.02, cut + 0.035, 0.1, _woodL);
        b.box(-0.32, cut + 0.035, 0.035, -0.04, cut + 0.07, 0.115, _wood);
        b.box(-0.3, cut, -0.26, -0.08, cut + 0.05, -0.12, _terra);
      }
    } else {
      for (double y = 0.3; y < ph - 0.04; y += 0.3) {
        rails(y);
      }
      rails(ph - 0.02);
      // Working deck along the front, cross braces and a ladder.
      final dy = math.max(0.12, cut - 0.02);
      b.box(x0, dy, z1 - 0.012, x1, dy + 0.012, z1 + 0.012, _woodL);
      b.beam(x0, 0.02, z1, (x0 + x1) / 2, math.min(ph, 0.5), z1, 0.006, _wood);
      b.beam(x1, 0.02, z0, x1, math.min(ph, 0.5), (z0 + z1) / 2, 0.006, _wood);
      final lx = x1 - 0.1;
      for (final dx in <double>[-0.035, 0.035]) {
        b.beam(lx + dx, 0, z1 + 0.012, lx + dx, dy + 0.06, z1 + 0.012, 0.006,
            _woodL);
      }
      for (double y = 0.05; y < dy; y += 0.07) {
        b.beam(lx - 0.035, y, z1 + 0.012, lx + 0.035, y, z1 + 0.012, 0.005,
            _woodL);
      }
    }
    parts.addAll(b.parts);
    return Model(parts);
  }

  static Model get cypress => _get(3000, _cypress);
  static Model get olive => _get(3001, _olive);
  static Model ruins(int variant) =>
      _get(3040 + variant % 3, (b) => _ruins(b, variant % 3));
  static Model get oak => _get(3002, (b) => _roundTree(b, _leafOak, 1.1));
  static Model get pine => _get(3003, _pine);
  static Model get bush => _get(3004, _bush);
  static Model get scaffold => _get(3005, _scaffold);

  /// A felled tree: stump, a couple of trunks and some brush.
  static Model get logs => _get(3006, _logs);
  static Model rocks(int variant) =>
      _get(3010 + variant % 3, (b) => _rocks(b, variant % 3, 0));
  static Model marbleBlocks(int variant) =>
      _get(3020 + variant % 3, (b) => _rocks(b, variant % 3, 1));
  static Model ore(int variant) =>
      _get(3030 + variant % 3, (b) => _rocks(b, variant % 3, 2));

  // -------------------------------------------------------------------------
  // Shared pieces
  // -------------------------------------------------------------------------

  static void _column(MeshBuilder b, double x, double z, double y0, double y1,
      [double r = 0.034]) {
    b.cyl(x, z, y0, y1 - 0.03, r, r * 0.86, 6, _marble);
    b.cbox(x, z, y1 - 0.03, y1, r * 1.25, r * 1.25, _marbleD);
  }

  static void _amphora(MeshBuilder b, double x, double z, [double s = 1]) {
    b.lathe(x, z, <double>[
      0.018 * s, 0, 0.04 * s, 0.05 * s, 0.035 * s, 0.09 * s, //
      0.015 * s, 0.115 * s, 0.022 * s, 0.135 * s,
    ], 6, _terra);
  }

  static void _flag(MeshBuilder b, double x, double z, double y0, double y1,
      {double len = 0.2}) {
    b.cbox(x, z, y0, y1, 0.009, 0.009, _woodD);
    b.poly(<double>[
      x + 0.009, y1 - 0.01, z, x + len, y1 - 0.035, z, //
      x + len, y1 - 0.125, z, x + 0.009, y1 - 0.14, z,
    ], 0, team: true);
  }

  static void _crate(MeshBuilder b, double x, double z, double s,
      [double y = 0]) {
    b.cbox(x, z, y, y + s * 2, s, s, _wood);
    b.cbox(x, z, y + s * 2, y + s * 2 + 0.008, s * 0.8, s * 0.8, _woodL);
  }

  static void _fence(MeshBuilder b, double x0, double z0, double x1, double z1,
      int posts) {
    for (int i = 0; i <= posts; i++) {
      final t = i / posts;
      b.cbox(x0 + (x1 - x0) * t, z0 + (z1 - z0) * t, 0, 0.13, 0.013, 0.013,
          _woodD);
    }
    b.beam(x0, 0.10, z0, x1, 0.10, z1, 0.007, _wood);
    b.beam(x0, 0.055, z0, x1, 0.055, z1, 0.007, _wood);
  }

  // -------------------------------------------------------------------------
  // Buildings
  // -------------------------------------------------------------------------

  static void _townCenter(MeshBuilder b) {
    // Stepped stone platform.
    b.cbox(0, 0, 0, 0.06, 0.47, 0.47, _stone);
    b.cbox(0, 0, 0.06, 0.12, 0.43, 0.43, _lime);
    // Assembly hall with a pedimented terracotta roof and a front portico.
    b.box(-0.36, 0.12, -0.34, 0.14, 0.62, 0.22, _plaster);
    b.box(-0.17, 0.12, 0.22, -0.05, 0.42, 0.235, _door);
    for (final x in <double>[-0.32, -0.11, 0.10]) {
      _column(b, x, 0.33, 0.12, 0.58);
    }
    b.box(-0.38, 0.58, 0.2, 0.16, 0.63, 0.39, _marble);
    b.box(-0.385, 0.63, -0.37, 0.165, 0.655, 0.395, 0, team: true);
    b.gable(-0.41, -0.39, 0.19, 0.41, 0.655, 0.22, _terra,
        endColor: _marble, alongX: false);
    b.frustum(-0.11, 0.41, 0.875, 0.94, 0.025, 0.025, 0, 0, _gold);
    // Side annex with a flat tiled roof.
    b.box(0.16, 0.12, 0.06, 0.42, 0.38, 0.38, _plaster);
    b.box(0.14, 0.38, 0.04, 0.44, 0.42, 0.40, _terraD);
    b.box(0.25, 0.12, 0.38, 0.33, 0.30, 0.39, _door);
    // Watch tower with a team-colored spire and banner.
    b.cbox(0.29, -0.16, 0.12, 1.0, 0.13, 0.13, _lime);
    b.cbox(0.29, -0.16, 1.0, 1.06, 0.165, 0.165, _stone);
    for (final dx in <double>[-0.14, 0.14]) {
      for (final dz in <double>[-0.14, 0.14]) {
        b.cbox(0.29 + dx, -0.16 + dz, 1.06, 1.12, 0.03, 0.03, _stone);
      }
    }
    b.frustum(0.29, -0.16, 1.06, 1.34, 0.115, 0.115, 0, 0, 0, team: true);
    b.box(0.25, 0.5, -0.03, 0.33, 0.92, -0.022, 0, team: true);
    b.box(0.42, 0.5, -0.2, 0.428, 0.92, -0.12, 0, team: true);
    b.box(0.26, 0.74, -0.03, 0.32, 0.84, -0.018, _dark);
    _flag(b, 0.29, -0.16, 1.34, 1.68, len: 0.22);
    _amphora(b, -0.4, 0.4);
    _amphora(b, 0.06, 0.42, 0.8);
  }

  static void _house(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.025, 0.44, 0.42, _paving);
    b.box(-0.34, 0.025, -0.28, 0.24, 0.42, 0.24, _plaster);
    b.box(-0.35, 0.025, -0.29, 0.25, 0.1, 0.25, _stone);
    b.gable(-0.39, -0.33, 0.29, 0.29, 0.42, 0.22, _terra, endColor: _plaster);
    // Door, shuttered windows, team-colored awning.
    b.box(-0.12, 0.025, 0.24, 0.0, 0.26, 0.252, _door);
    b.box(0.08, 0.2, 0.24, 0.17, 0.31, 0.25, _dark);
    b.box(0.24, 0.2, -0.12, 0.25, 0.31, -0.02, _dark);
    b.poly(<double>[
      -0.16, 0.31, 0.24, 0.04, 0.31, 0.24, 0.04, 0.26, 0.36, -0.16, 0.26, 0.36,
    ], 0, team: true);
    // Lean-to store with a flat roof, plus a chimney.
    b.box(0.24, 0.025, -0.02, 0.42, 0.26, 0.22, _lime);
    b.box(0.225, 0.26, -0.035, 0.435, 0.29, 0.235, _terraD);
    b.cbox(-0.2, -0.14, 0.5, 0.68, 0.035, 0.035, _stone);
    _amphora(b, 0.33, 0.33);
    _amphora(b, 0.4, 0.3, 0.75);
  }

  static void _granary(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.05, 0.44, 0.44, _stone);
    // Big silo with a thatched cone and a team band.
    b.cyl(-0.1, -0.06, 0.05, 0.56, 0.25, 0.23, 10, _lime);
    b.cyl(-0.1, -0.06, 0.4, 0.45, 0.245, 0.243, 10, 0, team: true);
    b.cyl(-0.1, -0.06, 0.56, 0.88, 0.3, 0, 10, _thatch);
    b.box(-0.16, 0.05, 0.17, -0.04, 0.27, 0.2, _door);
    // Small silo.
    b.cyl(0.26, 0.2, 0.05, 0.36, 0.14, 0.13, 8, _lime);
    b.cyl(0.26, 0.2, 0.36, 0.58, 0.18, 0, 8, _thatch);
    // Grain sacks.
    b.cbox(0.3, -0.28, 0.05, 0.14, 0.06, 0.05, _canvas);
    b.cbox(0.2, -0.32, 0.05, 0.12, 0.05, 0.05, _canvas);
    b.cbox(0.26, -0.3, 0.13, 0.2, 0.05, 0.04, _woodL);
  }

  static void _farm(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.02, 0.46, 0.46, 0xFFB98E55);
    // Thatched hut.
    b.box(-0.42, 0.02, -0.42, -0.1, 0.27, -0.16, _plaster);
    b.gable(-0.46, -0.46, -0.06, -0.12, 0.27, 0.17, _thatch, endColor: _plaster);
    b.box(-0.3, 0.02, -0.16, -0.21, 0.19, -0.15, _door);
    // Crop rows.
    for (int i = 0; i < 6; i++) {
      final z = -0.02 + i * 0.075;
      b.box(-0.42, 0.02, z, 0.42, i.isEven ? 0.085 : 0.06, z + 0.05,
          i.isEven ? _wheat : _crop,
          shadow: false);
    }
    // Haystack, scarecrow in team colors, fence.
    b.lathe(0.24, -0.27, <double>[0.13, 0.02, 0.11, 0.14, 0, 0.27], 7, _thatch);
    b.cbox(0.02, -0.12, 0.02, 0.3, 0.01, 0.01, _woodD);
    b.box(-0.06, 0.2, -0.13, 0.1, 0.22, -0.11, _woodD);
    b.cbox(0.02, -0.12, 0.14, 0.24, 0.035, 0.02, 0, team: true);
    b.cbox(0.02, -0.12, 0.3, 0.36, 0.028, 0.028, _thatch);
    _fence(b, -0.44, 0.45, 0.44, 0.45, 5);
  }

  static void _logs(MeshBuilder b) {
    b.cyl(-0.12, -0.1, 0, 0.07, 0.055, 0.05, 7, _woodD, capColor: _woodL);
    b.cylX(-0.05, 0.28, 0.035, 0.02, 0.035, 6, _wood, capColor: _woodL);
    b.cylX(0.0, 0.24, 0.035, 0.09, 0.032, 6, _woodD, capColor: _woodL);
    b.cylX(0.02, 0.22, 0.095, 0.055, 0.03, 6, _wood, capColor: _woodL);
    b.cbox(-0.2, 0.12, 0, 0.03, 0.06, 0.04, 0xFF6E8A42);
  }

  static void _lumberCamp(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.02, 0.45, 0.45, 0xFFA98C5C);
    // Open timber shed.
    for (final x in <double>[-0.4, -0.02]) {
      for (final z in <double>[-0.4, -0.06]) {
        b.cbox(x, z, 0.02, 0.36, 0.018, 0.018, _woodD);
      }
    }
    b.gable(-0.45, -0.45, 0.03, -0.01, 0.36, 0.15, 0xFF7C5A38, endColor: _wood);
    b.cbox(-0.21, -0.23, 0.02, 0.12, 0.1, 0.06, _wood);
    b.beam(-0.33, 0.14, -0.23, -0.09, 0.14, -0.23, 0.02, _woodL);
    // Stacked logs.
    for (int row = 0; row < 3; row++) {
      for (int i = 0; i < 3 - row; i++) {
        b.cylX(0.06, 0.44, 0.07 + row * 0.085, -0.3 + row * 0.05 + i * 0.1,
            0.05, 6, _wood,
            capColor: _woodL);
      }
    }
    // Chopping stump and a second pile of planks.
    b.cyl(-0.22, 0.26, 0.02, 0.1, 0.07, 0.065, 7, _woodD, capColor: _woodL);
    b.beam(-0.2, 0.1, 0.25, -0.1, 0.24, 0.29, 0.009, _woodD);
    b.box(0.08, 0.02, 0.16, 0.42, 0.06, 0.26, _woodL);
    b.box(0.1, 0.06, 0.18, 0.4, 0.1, 0.28, _wood);
    b.box(0.08, 0.02, 0.3, 0.42, 0.06, 0.4, _woodL);
    _flag(b, -0.4, 0.4, 0.02, 0.5, len: 0.16);
  }

  static void _quarry(MeshBuilder b, bool marble) {
    final rock = marble ? _marbleD : _stone;
    final rockD = marble ? 0xFFC4BEB4 : _stoneD;
    final cut = marble ? _marble : 0xFFD3CCBC;
    b.frustum(0, 0, 0, 0.07, 0.46, 0.46, 0.42, 0.42, rockD);
    // Stepped quarry face.
    b.box(-0.42, 0.07, -0.42, 0.26, 0.3, -0.1, rock);
    b.box(-0.42, 0.3, -0.42, 0.02, 0.5, -0.2, rock);
    b.box(-0.42, 0.5, -0.42, -0.2, 0.66, -0.28, rockD);
    // Cut blocks.
    b.box(-0.36, 0.07, 0.08, -0.14, 0.2, 0.26, cut);
    b.box(-0.3, 0.2, 0.1, -0.16, 0.31, 0.22, cut);
    b.box(-0.06, 0.07, 0.24, 0.12, 0.17, 0.4, cut);
    if (marble) {
      b.cylX(0.0, 0.3, 0.13, 0.08, 0.06, 8, _marble);
      b.cyl(0.33, 0.3, 0.07, 0.3, 0.055, 0.05, 8, _marble);
    } else {
      b.box(0.14, 0.07, 0.0, 0.3, 0.19, 0.14, cut);
    }
    // Timber crane.
    b.cbox(0.3, -0.24, 0.3, 0.8, 0.02, 0.02, _woodD);
    b.beam(0.3, 0.76, -0.24, 0.1, 0.66, 0.06, 0.015, _wood);
    b.beam(0.3, 0.5, -0.24, 0.2, 0.71, -0.09, 0.01, _wood);
    b.beam(0.1, 0.66, 0.06, 0.1, 0.36, 0.06, 0.005, _dark);
    b.cbox(0.1, 0.06, 0.26, 0.36, 0.05, 0.05, cut);
    _flag(b, 0.3, -0.24, 0.8, 1.02, len: 0.15);
  }

  static void _mine(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.02, 0.46, 0.46, 0xFF8E8172);
    // Rocky mound.
    b.lathe(-0.04, -0.1, <double>[
      0.4, 0.02, 0.34, 0.2, 0.24, 0.38, 0.1, 0.5, 0, 0.54,
    ], 7, 0xFF857B6E);
    // Timber-framed adit.
    b.box(-0.11, 0.02, 0.1, 0.11, 0.26, 0.31, 0xFF191514);
    b.box(-0.15, 0.02, 0.2, -0.1, 0.29, 0.33, _woodD);
    b.box(0.1, 0.02, 0.2, 0.15, 0.29, 0.33, _woodD);
    b.box(-0.17, 0.28, 0.19, 0.17, 0.34, 0.34, _wood);
    // Ore cart on rails.
    b.box(-0.02, 0.02, 0.33, 0.02, 0.035, 0.48, _woodD);
    b.box(0.22, 0.07, 0.3, 0.42, 0.17, 0.44, _woodD);
    b.cbox(0.32, 0.37, 0.17, 0.21, 0.08, 0.05, _gold);
    b.cylZ(0.29, 0.31, 0.25, 0.06, 0.04, 7, _dark);
    b.cylZ(0.43, 0.45, 0.39, 0.06, 0.04, 7, _dark);
    // Spoil heap with gold flecks.
    b.lathe(-0.32, 0.3, <double>[0.11, 0.02, 0.07, 0.1, 0, 0.15], 6, 0xFF6F665B);
    b.cbox(-0.3, 0.3, 0.1, 0.15, 0.025, 0.025, _gold);
    b.cbox(-0.36, 0.34, 0.06, 0.1, 0.02, 0.02, _gold);
    _flag(b, -0.04, -0.1, 0.52, 0.86, len: 0.17);
  }

  static void _stall(MeshBuilder b, int stripe) {
    // A market stall: counter, four posts, striped awning. Front = +z.
    for (final x in <double>[-0.2, 0.2]) {
      b.cbox(x, -0.13, 0, 0.4, 0.012, 0.012, _woodD);
      b.cbox(x, 0.13, 0, 0.32, 0.012, 0.012, _woodD);
    }
    b.box(-0.2, 0, -0.08, 0.2, 0.14, 0.1, _wood);
    b.box(-0.21, 0.14, -0.09, 0.21, 0.16, 0.11, _woodL);
    for (int i = 0; i < 4; i++) {
      final x0 = -0.24 + i * 0.12, x1 = x0 + 0.12;
      final team = i.isEven;
      b.poly(<double>[
        x0, 0.42, -0.16, x1, 0.42, -0.16, x1, 0.31, 0.19, x0, 0.31, 0.19,
      ], team ? 0 : stripe, team: team);
    }
    // Wares.
    b.cbox(-0.12, 0.01, 0.16, 0.2, 0.04, 0.04, 0xFFD9482F);
    b.cbox(0.0, 0.01, 0.16, 0.2, 0.04, 0.04, 0xFFE9A53A);
    b.cbox(0.12, 0.01, 0.16, 0.2, 0.04, 0.04, 0xFF7FAE46);
  }

  static void _market(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.03, 0.47, 0.47, _paving);
    b.xf(-0.18, 0.03, -0.2, () => _stall(b, _canvas));
    b.xf(0.24, 0.03, 0.12, () => _stall(b, _canvas), yaw: math.pi / 2);
    // Fountain / well in the square.
    b.cyl(-0.2, 0.24, 0.03, 0.11, 0.1, 0.1, 8, _stone);
    b.cyl(-0.2, 0.24, 0.11, 0.115, 0.08, 0.08, 8, _water);
    _crate(b, 0.3, -0.34, 0.05, 0.03);
    _crate(b, 0.4, -0.3, 0.04, 0.03);
    _amphora(b, 0.06, 0.38);
    _amphora(b, -0.02, 0.4, 0.8);
    _amphora(b, -0.4, -0.02, 0.9);
  }

  static void _temple(MeshBuilder b) {
    // Three-step marble stylobate.
    b.cbox(0, 0, 0, 0.05, 0.47, 0.48, _marbleD);
    b.cbox(0, 0, 0.05, 0.1, 0.43, 0.45, _marble);
    b.cbox(0, 0, 0.1, 0.15, 0.39, 0.42, _marble);
    // Cella with a bronze door.
    b.box(-0.2, 0.15, -0.26, 0.2, 0.62, 0.24, _marbleD);
    b.box(-0.07, 0.15, 0.24, 0.07, 0.46, 0.25, _bronze);
    // Peristyle.
    for (final x in <double>[-0.32, -0.107, 0.107, 0.32]) {
      _column(b, x, 0.35, 0.15, 0.62);
      _column(b, x, -0.35, 0.15, 0.62);
    }
    for (final z in <double>[-0.175, 0.0, 0.175]) {
      _column(b, -0.32, z, 0.15, 0.62);
      _column(b, 0.32, z, 0.15, 0.62);
    }
    // Entablature, team-colored frieze, pedimented roof, golden acroteria.
    b.cbox(0, 0, 0.62, 0.68, 0.37, 0.4, _marble);
    b.cbox(0, 0, 0.68, 0.715, 0.375, 0.405, 0, team: true);
    b.gable(-0.39, -0.42, 0.39, 0.42, 0.715, 0.2, _terra,
        endColor: _marble, alongX: false);
    b.frustum(0, 0.42, 0.9, 0.99, 0.03, 0.03, 0, 0, _gold);
    b.frustum(0, -0.42, 0.9, 0.99, 0.03, 0.03, 0, 0, _gold);
    b.cbox(-0.37, 0.4, 0.715, 0.77, 0.022, 0.022, _gold);
    b.cbox(0.37, 0.4, 0.715, 0.77, 0.022, 0.022, _gold);
  }

  static void _academy(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.06, 0.47, 0.47, _marbleD);
    b.cbox(0, 0, 0.06, 0.11, 0.42, 0.43, _marble);
    // Rotunda with a patina-blue dome.
    b.cyl(0, -0.08, 0.11, 0.5, 0.28, 0.28, 12, _marble);
    b.cyl(0, -0.08, 0.5, 0.55, 0.31, 0.31, 12, _marbleD);
    b.cyl(0, -0.08, 0.42, 0.46, 0.284, 0.284, 12, 0, team: true);
    b.lathe(0, -0.08, <double>[
      0.27, 0.55, 0.25, 0.66, 0.19, 0.76, 0.1, 0.83, 0, 0.855,
    ], 12, 0xFF4F97C4);
    b.cyl(0, -0.08, 0.85, 0.94, 0.02, 0, 6, _gold);
    // Porch.
    for (final x in <double>[-0.2, -0.068, 0.068, 0.2]) {
      _column(b, x, 0.36, 0.11, 0.44, 0.03);
    }
    b.box(-0.25, 0.44, 0.14, 0.25, 0.49, 0.41, _marble);
    b.gable(-0.27, 0.12, 0.27, 0.43, 0.49, 0.13, _terra,
        endColor: _marble, alongX: false);
    b.box(-0.06, 0.11, 0.19, 0.06, 0.36, 0.2, _door);
    // Sundial pedestal.
    b.cyl(0.36, 0.36, 0.06, 0.2, 0.035, 0.03, 6, _marble);
    b.cyl(0.36, 0.36, 0.2, 0.215, 0.055, 0.055, 8, _bronze);
  }

  /// Two-storey town house with a flat-roofed wing and roof terrace.
  static void _houseTall(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.025, 0.44, 0.42, _paving);
    b.box(-0.36, 0.025, -0.3, 0.08, 0.6, 0.2, _plaster);
    b.box(-0.37, 0.025, -0.31, 0.09, 0.1, 0.21, _stone);
    b.gable(-0.41, -0.35, 0.13, 0.25, 0.6, 0.2, _terra,
        endColor: _plaster, alongX: false);
    b.box(-0.2, 0.025, 0.2, -0.08, 0.26, 0.212, _door);
    b.box(-0.3, 0.4, 0.2, -0.22, 0.5, 0.21, _dark);
    b.box(-0.06, 0.4, 0.2, 0.02, 0.5, 0.21, _dark);
    b.box(-0.31, 0.38, 0.21, -0.21, 0.395, 0.225, 0, team: true);
    b.box(-0.07, 0.38, 0.21, 0.03, 0.395, 0.225, 0, team: true);
    b.box(-0.372, 0.4, -0.1, -0.36, 0.5, 0.0, _dark);
    // Wing with a parapet terrace and a canvas shade.
    b.box(0.08, 0.025, -0.24, 0.4, 0.32, 0.2, _lime);
    b.box(0.08, 0.32, -0.24, 0.4, 0.34, 0.2, _terraD);
    b.box(0.38, 0.34, -0.24, 0.4, 0.4, 0.2, _lime);
    b.box(0.08, 0.34, 0.18, 0.38, 0.4, 0.2, _lime);
    b.box(0.08, 0.34, -0.24, 0.38, 0.4, -0.22, _lime);
    b.box(0.2, 0.025, 0.2, 0.29, 0.22, 0.21, _door);
    for (final z in <double>[-0.2, 0.16]) {
      b.cbox(0.36, z, 0.4, 0.56, 0.008, 0.008, _woodD);
    }
    b.poly(<double>[
      0.1, 0.58, -0.21, 0.37, 0.56, -0.21, 0.37, 0.56, 0.17, 0.1, 0.58, 0.17,
    ], 0, team: true);
    _amphora(b, 0.3, 0.33);
    _amphora(b, -0.38, 0.34, 0.8);
    _crate(b, 0.36, 0.3, 0.035, 0.025);
  }

  /// L-shaped courtyard house (oikos) with a walled yard, well and olive pot.
  static void _houseCourt(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.025, 0.45, 0.45, _paving);
    // Back wing (ridge along x) and side wing (ridge along z).
    b.box(-0.4, 0.025, -0.4, 0.4, 0.36, -0.12, _plaster);
    b.box(-0.41, 0.025, -0.41, 0.41, 0.09, -0.11, _stone);
    b.gable(-0.44, -0.44, 0.44, -0.08, 0.36, 0.17, _terra, endColor: _plaster);
    b.box(-0.4, 0.025, -0.12, -0.14, 0.3, 0.38, _lime);
    b.gable(-0.44, -0.12, -0.1, 0.42, 0.3, 0.14, _terraD,
        endColor: _lime, alongX: false);
    b.box(-0.14, 0.025, 0.06, -0.128, 0.24, 0.18, _door);
    b.box(0.1, 0.025, -0.12, 0.22, 0.26, -0.108, _door);
    b.box(-0.02, 0.2, -0.12, 0.05, 0.29, -0.11, _dark);
    b.box(0.27, 0.2, -0.12, 0.34, 0.29, -0.11, _dark);
    b.poly(<double>[
      0.06, 0.31, -0.12, 0.26, 0.31, -0.12, 0.26, 0.26, 0.0, 0.06, 0.26, 0.0,
    ], 0, team: true);
    // Courtyard wall with a gateway.
    b.box(0.38, 0.025, -0.12, 0.42, 0.2, 0.42, _lime);
    b.box(-0.14, 0.025, 0.38, 0.12, 0.2, 0.42, _lime);
    b.box(0.26, 0.025, 0.38, 0.42, 0.2, 0.42, _lime);
    b.box(0.37, 0.2, -0.12, 0.43, 0.225, 0.43, _terraD);
    // Well and a potted olive.
    b.cyl(0.2, 0.2, 0.025, 0.1, 0.06, 0.06, 8, _stone, capColor: _water);
    b.cyl(0.02, 0.26, 0.025, 0.09, 0.03, 0.04, 6, _terra);
    b.lathe(0.02, 0.26, <double>[0.02, 0.09, 0.065, 0.14, 0.05, 0.21, 0, 0.25],
        6, _leafOlive);
    _amphora(b, 0.3, 0.02, 0.85);
  }

  /// Gnarled olive: twisted forked trunk under a broad silvery canopy.
  static void _olive(MeshBuilder b) {
    b.cyl(0, 0, 0, 0.07, 0.055, 0.04, 6, _woodD);
    b.beam(0, 0.05, 0, 0.03, 0.2, 0.02, 0.034, _woodD);
    b.beam(0.03, 0.18, 0.02, -0.1, 0.31, 0.05, 0.022, _woodD);
    b.beam(0.03, 0.18, 0.02, 0.13, 0.33, -0.05, 0.022, _woodD);
    b.lathe(-0.1, 0.05, <double>[
      0, 0.25, 0.13, 0.3, 0.16, 0.38, 0.1, 0.47, 0, 0.5,
    ], 6, _leafOlive);
    b.lathe(0.13, -0.05, <double>[
      0, 0.27, 0.14, 0.32, 0.17, 0.41, 0.11, 0.51, 0, 0.55,
    ], 6, 0xFF8FA67C);
    b.lathe(0.02, 0.1, <double>[
      0, 0.33, 0.1, 0.37, 0.12, 0.44, 0.07, 0.52, 0, 0.55,
    ], 6, 0xFFAABF98);
  }

  /// Weathered ruin: broken columns on a cracked slab with fallen drums.
  static void _ruins(MeshBuilder b, int v) {
    b.cbox(0, 0, 0, 0.035, 0.34, 0.26, _marbleD);
    b.cbox(-0.02, 0.01, 0.035, 0.06, 0.29, 0.21, 0xFFE4DED2);
    final hs = <double>[0.42 - v * 0.08, 0.2 + v * 0.07, 0.3];
    final xs = <double>[-0.2, 0.0, 0.2];
    for (int i = 0; i < 3; i++) {
      b.cyl(xs[i], -0.08, 0.06, 0.085, 0.05, 0.045, 7, _marbleD);
      b.cyl(xs[i], -0.08, 0.085, hs[i], 0.038, 0.034, 7, _marble);
    }
    if (v != 1) {
      b.box(-0.25, hs[0], -0.13, -0.15, hs[0] + 0.035, -0.03, _marbleD);
    }
    b.cylX(-0.05, 0.14, 0.095, 0.12, 0.036, 7, _marble, capColor: _marbleD);
    b.xf(0.26, 0, 0.2, () => b.cbox(0, 0, 0, 0.07, 0.06, 0.045, _marbleD),
        yaw: 0.5 + v);
    b.lathe(-0.3, 0.18, <double>[0.05, 0, 0.065, 0.045, 0, 0.1], 5, 0xFF8FA35A);
  }

  static void _barracks(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.025, 0.47, 0.47, 0xFFC9B48C);
    // Crenellated stone hall with a raised gatehouse.
    b.box(-0.42, 0.025, -0.42, 0.42, 0.38, -0.04, _stone);
    b.box(-0.43, 0.025, -0.43, 0.43, 0.1, -0.03, _stoneD);
    b.box(-0.44, 0.38, -0.44, 0.44, 0.415, -0.02, _stoneD);
    for (final x in <double>[-0.39, -0.23, 0.23, 0.39]) {
      b.cbox(x, -0.06, 0.415, 0.48, 0.04, 0.035, _stone);
      b.cbox(x, -0.4, 0.415, 0.48, 0.04, 0.035, _stone);
    }
    for (final z in <double>[-0.29, -0.17]) {
      b.cbox(-0.4, z, 0.415, 0.48, 0.035, 0.04, _stone);
      b.cbox(0.4, z, 0.415, 0.48, 0.035, 0.04, _stone);
    }
    b.box(-0.13, 0.415, -0.3, 0.13, 0.56, -0.04, _lime);
    b.gable(-0.16, -0.33, 0.16, -0.01, 0.56, 0.12, _terraD,
        endColor: _lime, alongX: false);
    b.box(-0.07, 0.025, -0.04, 0.07, 0.29, -0.028, _door);
    b.box(-0.09, 0.29, -0.04, 0.09, 0.32, -0.024, _stoneD);
    b.box(-0.05, 0.43, -0.04, 0.05, 0.53, -0.03, 0, team: true);
    for (final x in <double>[-0.28, 0.28]) {
      b.cylZ(-0.04, -0.02, x, 0.24, 0.065, 8, 0, team: true);
      b.cylZ(-0.02, -0.012, x, 0.24, 0.025, 6, _bronze);
    }
    // Drill yard: training dummy, spear rack, palisade.
    b.cbox(-0.24, 0.24, 0.025, 0.3, 0.012, 0.012, _woodD);
    b.box(-0.32, 0.22, 0.23, -0.16, 0.24, 0.25, _woodD);
    b.cbox(-0.24, 0.24, 0.14, 0.26, 0.04, 0.03, _thatch);
    b.cbox(-0.24, 0.24, 0.3, 0.36, 0.03, 0.03, _thatch);
    b.box(0.12, 0.16, 0.2, 0.34, 0.18, 0.22, _wood);
    b.cbox(0.13, 0.21, 0.025, 0.18, 0.01, 0.01, _woodD);
    b.cbox(0.33, 0.21, 0.025, 0.18, 0.01, 0.01, _woodD);
    for (final x in <double>[0.17, 0.23, 0.29]) {
      b.beam(x, 0.03, 0.26, x, 0.46, 0.2, 0.006, _woodL);
      b.cbox(x, 0.2, 0.46, 0.5, 0.01, 0.01, _steel);
    }
    _fence(b, -0.45, 0.45, 0.45, 0.45, 6);
    _fence(b, -0.45, 0.0, -0.45, 0.45, 3);
    _flag(b, 0.42, 0.42, 0.025, 0.72, len: 0.2);
  }

  static void _stable(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.02, 0.47, 0.47, 0xFFB79763);
    // Timber barn with open stalls and a thatched roof.
    b.box(-0.44, 0.02, -0.44, 0.22, 0.34, -0.08, _wood);
    for (final x in <double>[-0.36, -0.15, 0.06]) {
      b.box(x, 0.02, -0.08, x + 0.14, 0.26, -0.07, 0xFF33241A);
    }
    b.gable(-0.48, -0.48, 0.26, -0.03, 0.34, 0.2, _thatch, endColor: _wood);
    // Paddock with a horse, hay and a water trough.
    _fence(b, -0.44, 0.44, 0.44, 0.44, 6);
    _fence(b, 0.44, -0.2, 0.44, 0.44, 4);
    _fence(b, -0.44, -0.06, -0.44, 0.44, 3);
    b.xf(0.08, 0.02, 0.18, () => _horseBody(b, _horse),
        yaw: 1.1, scale: 0.85);
    b.box(-0.38, 0.02, 0.2, -0.22, 0.13, 0.36, _thatch);
    b.box(0.26, 0.02, -0.42, 0.42, 0.1, -0.3, _woodD);
    b.box(0.275, 0.1, -0.405, 0.405, 0.105, -0.315, _water, shadow: false);
    _flag(b, -0.44, -0.44, 0.34, 0.78, len: 0.18);
  }

  static void _armory(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.03, 0.47, 0.47, _stoneD);
    // Squat stone blockhouse with a parapet.
    b.box(-0.38, 0.03, -0.38, 0.26, 0.46, 0.18, _stone);
    b.box(-0.41, 0.46, -0.41, 0.29, 0.5, 0.21, _stoneD);
    for (final x in <double>[-0.38, -0.18, 0.06, 0.26]) {
      b.cbox(x, 0.18, 0.5, 0.57, 0.035, 0.035, _stone);
      b.cbox(x, -0.38, 0.5, 0.57, 0.035, 0.035, _stone);
    }
    for (final z in <double>[-0.2, -0.02]) {
      b.cbox(-0.38, z, 0.5, 0.57, 0.035, 0.035, _stone);
      b.cbox(0.26, z, 0.5, 0.57, 0.035, 0.035, _stone);
    }
    b.box(-0.13, 0.03, 0.18, 0.01, 0.3, 0.192, _door);
    b.poly(<double>[
      -0.18, 0.36, 0.18, 0.06, 0.36, 0.18, 0.06, 0.3, 0.31, -0.18, 0.3, 0.31,
    ], 0, team: true);
    // Shields on the walls.
    b.cylZ(0.18, 0.2, 0.16, 0.26, 0.065, 8, 0, team: true);
    b.cylZ(0.2, 0.208, 0.16, 0.26, 0.025, 6, _bronze);
    b.cylX(0.26, 0.28, 0.26, -0.1, 0.065, 8, 0, team: true);
    b.cylX(0.28, 0.288, 0.26, -0.1, 0.025, 6, _bronze);
    // Forge chimney with a glowing mouth, anvil, quench barrel.
    b.cbox(-0.2, -0.2, 0.5, 0.84, 0.075, 0.075, _stoneD);
    b.cbox(-0.2, -0.2, 0.84, 0.86, 0.05, 0.05, 0xFFFF8A2A, shadow: false);
    b.cbox(0.36, 0.3, 0.03, 0.12, 0.04, 0.04, _woodD);
    b.cbox(0.36, 0.3, 0.12, 0.17, 0.035, 0.07, _dark);
    b.cyl(0.38, 0.02, 0.03, 0.17, 0.05, 0.05, 8, _woodD, capColor: _water);
    b.beam(-0.32, 0.03, 0.26, -0.32, 0.4, 0.2, 0.007, _woodL);
    b.beam(-0.26, 0.03, 0.26, -0.26, 0.4, 0.2, 0.007, _woodL);
  }

  static void _catapult(MeshBuilder b, bool crew) {
    // Chassis.
    b.box(-0.13, 0.07, -0.26, -0.09, 0.12, 0.26, _wood);
    b.box(0.09, 0.07, -0.26, 0.13, 0.12, 0.26, _wood);
    b.box(-0.13, 0.07, -0.24, 0.13, 0.11, -0.18, _woodD);
    b.box(-0.13, 0.07, 0.18, 0.13, 0.11, 0.24, _woodD);
    for (final z in <double>[-0.18, 0.18]) {
      b.cylX(-0.17, -0.135, 0.075, z, 0.075, 8, _woodD, capColor: _wood);
      b.cylX(0.135, 0.17, 0.075, z, 0.075, 8, _woodD, capColor: _wood);
    }
    // Uprights + cross bar + throwing arm with a loaded sling.
    b.beam(-0.11, 0.1, 0.0, -0.11, 0.4, 0.08, 0.02, _wood);
    b.beam(0.11, 0.1, 0.0, 0.11, 0.4, 0.08, 0.02, _wood);
    b.beam(-0.11, 0.12, 0.2, -0.11, 0.36, 0.08, 0.012, _woodD);
    b.beam(0.11, 0.12, 0.2, 0.11, 0.36, 0.08, 0.012, _woodD);
    b.cylX(-0.13, 0.13, 0.4, 0.08, 0.022, 6, _woodD);
    b.beam(0, 0.12, 0.14, 0, 0.6, -0.26, 0.02, _woodL);
    b.cbox(0, -0.27, 0.57, 0.62, 0.05, 0.05, _woodD);
    b.cyl(0, -0.27, 0.62, 0.7, 0.04, 0.03, 6, _stone);
    if (crew) {
      b.box(-0.132, 0.2, 0.03, -0.126, 0.34, 0.13, 0, team: true);
      b.box(0.126, 0.2, 0.03, 0.132, 0.34, 0.13, 0, team: true);
    }
  }

  static void _siegeWorkshop(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.02, 0.47, 0.47, 0xFFA98C5C);
    // Open-fronted timber shed.
    b.box(-0.44, 0.02, -0.44, 0.44, 0.44, -0.4, _wood);
    b.box(-0.44, 0.02, -0.4, -0.4, 0.44, -0.1, _wood);
    for (final x in <double>[-0.42, 0.0, 0.42]) {
      b.cbox(x, -0.1, 0.02, 0.38, 0.02, 0.02, _woodD);
    }
    b.gable(-0.48, -0.48, 0.48, -0.06, 0.42, 0.16, 0xFF7C5A38, endColor: _wood);
    b.box(-0.3, 0.02, -0.36, -0.08, 0.14, -0.2, _woodD);
    b.box(-0.31, 0.14, -0.37, -0.07, 0.16, -0.19, _woodL);
    // A catapult under construction in the yard, timber, shot.
    b.xf(0.12, 0.02, 0.17, () => _catapult(b, false), yaw: 0.5, scale: 0.8);
    b.box(-0.42, 0.02, 0.14, -0.14, 0.06, 0.2, _woodL);
    b.box(-0.42, 0.02, 0.22, -0.14, 0.06, 0.28, _woodL);
    b.box(-0.4, 0.06, 0.17, -0.16, 0.1, 0.25, _wood);
    b.cyl(-0.3, 0.38, 0.02, 0.09, 0.04, 0.03, 6, _stone);
    b.cyl(-0.22, 0.4, 0.02, 0.08, 0.035, 0.025, 6, _stone);
    _flag(b, 0.44, -0.44, 0.44, 0.84, len: 0.18);
  }

  static void _wallArm(MeshBuilder b) {
    // One arm of wall reaching from the center toward +x.
    b.box(0.1, 0, -0.13, 0.5, 0.46, 0.13, 0xFFC8C0AE);
    for (final x in <double>[0.2, 0.42]) {
      b.box(x - 0.045, 0.46, 0.085, x + 0.045, 0.56, 0.13, _stone);
      b.box(x - 0.045, 0.46, -0.13, x + 0.045, 0.56, -0.085, _stone);
    }
  }

  static void _wall(MeshBuilder b, int mask) {
    final m = mask == 0 ? (kWallPosX | kWallNegX) : mask;
    if (m & kWallPosX != 0) _wallArm(b);
    if (m & kWallNegX != 0) b.xf(0, 0, 0, () => _wallArm(b), yaw: math.pi);
    if (m & kWallPosZ != 0) b.xf(0, 0, 0, () => _wallArm(b), yaw: -math.pi / 2);
    if (m & kWallNegZ != 0) b.xf(0, 0, 0, () => _wallArm(b), yaw: math.pi / 2);
    // Central pier.
    b.cbox(0, 0, 0, 0.58, 0.17, 0.17, _stone);
    b.cbox(0, 0, 0.58, 0.63, 0.2, 0.2, _stoneD);
    b.cbox(0, 0, 0.63, 0.67, 0.06, 0.06, 0, team: true);
  }

  static void _tower(MeshBuilder b) {
    b.cbox(0, 0, 0, 0.05, 0.34, 0.34, _stoneD);
    b.frustum(0, 0, 0.05, 0.92, 0.25, 0.25, 0.19, 0.19, _lime);
    b.frustum(0, 0, 0.74, 0.8, 0.207, 0.207, 0.203, 0.203, 0, team: true);
    b.box(-0.05, 0.05, 0.24, 0.05, 0.25, 0.256, _door);
    b.box(-0.012, 0.42, 0.21, 0.012, 0.56, 0.235, _dark);
    b.box(0.21, 0.42, -0.012, 0.235, 0.56, 0.012, _dark);
    // Overhanging fighting platform with merlons.
    b.cbox(0, 0, 0.92, 1.0, 0.26, 0.26, _stone);
    for (final d in <double>[-0.215, 0, 0.215]) {
      b.cbox(d, 0.215, 1.0, 1.09, 0.045, 0.045, _stone);
      b.cbox(d, -0.215, 1.0, 1.09, 0.045, 0.045, _stone);
    }
    b.cbox(0.215, 0, 1.0, 1.09, 0.045, 0.045, _stone);
    b.cbox(-0.215, 0, 1.0, 1.09, 0.045, 0.045, _stone);
    _flag(b, 0, 0, 1.0, 1.5, len: 0.2);
  }

  static void _gate(MeshBuilder b) {
    // Wall line along x; the passage runs along z.
    for (final x in <double>[-0.35, 0.35]) {
      b.cbox(x, 0, 0, 0.74, 0.15, 0.2, _stone);
      b.cbox(x, 0, 0.74, 0.8, 0.175, 0.225, _stoneD);
      for (final z in <double>[-0.17, 0.17]) {
        b.cbox(x - 0.1, z, 0.8, 0.88, 0.04, 0.04, _stone);
        b.cbox(x + 0.1, z, 0.8, 0.88, 0.04, 0.04, _stone);
      }
      b.box(x - 0.05, 0.3, 0.2, x + 0.05, 0.66, 0.208, 0, team: true);
      b.box(x - 0.05, 0.3, -0.208, x + 0.05, 0.66, -0.2, 0, team: true);
    }
    b.box(-0.2, 0.46, -0.15, 0.2, 0.68, 0.15, 0xFFC8C0AE);
    for (final x in <double>[-0.12, 0.12]) {
      b.box(x - 0.04, 0.68, 0.1, x + 0.04, 0.76, 0.15, _stone);
      b.box(x - 0.04, 0.68, -0.15, x + 0.04, 0.76, -0.1, _stone);
    }
    // Double doors with bronze bands.
    b.box(-0.2, 0, -0.03, 0.2, 0.46, 0.03, _woodD);
    b.box(-0.2, 0.12, -0.036, 0.2, 0.15, 0.036, _bronze);
    b.box(-0.2, 0.32, -0.036, 0.2, 0.35, 0.036, _bronze);
    b.box(-0.006, 0, -0.034, 0.006, 0.46, 0.034, _dark);
  }

  static void _dock(MeshBuilder b) {
    // Stone quay (landward, -z) with a storehouse.
    b.box(-0.47, 0, -0.5, 0.47, 0.13, -0.16, _stone);
    b.box(-0.42, 0.13, -0.47, -0.08, 0.38, -0.24, _plaster);
    b.gable(-0.46, -0.5, -0.04, -0.21, 0.38, 0.16, _terra, endColor: _plaster);
    b.box(-0.3, 0.13, -0.24, -0.2, 0.3, -0.232, _door);
    _crate(b, 0.14, -0.36, 0.055, 0.13);
    _crate(b, 0.27, -0.32, 0.045, 0.13);
    _crate(b, 0.2, -0.34, 0.04, 0.24);
    b.xf(0.4, 0.13, -0.24, () => _amphora(b, 0, 0));
    b.xf(0.4, 0.13, -0.4, () => _amphora(b, 0, 0, 0.85));
    // Timber pier on piles.
    b.box(-0.15, 0.1, -0.16, 0.15, 0.14, 0.46, _woodL);
    for (final z in <double>[-0.02, 0.22, 0.44]) {
      b.cyl(-0.15, z, 0, 0.22, 0.026, 0.026, 6, _woodD);
      b.cyl(0.15, z, 0, 0.22, 0.026, 0.026, 6, _woodD);
    }
    // Moored fishing boat.
    b.xf(0.33, 0, 0.16, () => _ship(b, false), yaw: 0.15, scale: 0.42);
    _flag(b, -0.15, 0.44, 0.22, 0.62, len: 0.17);
  }

  // -------------------------------------------------------------------------
  // Units
  // -------------------------------------------------------------------------

  /// A person, front = +z, about 0.5 tall. [head]: 0 bare (hair), 1 crested
  /// Corinthian helmet, 2 straw hat, 3 team hood, 4 plain helmet.
  /// [armor]: 0 none, else the cuirass color. [lh] / [rh] are the hand
  /// positions (x, y, z) of the left (-x) and right (+x) arms.
  static void _figure(MeshBuilder b,
      {int tunic = _canvas,
      bool teamTunic = false,
      int head = 0,
      bool sash = false,
      int armor = 0,
      bool greaves = false,
      bool cloak = false,
      List<double> lh = const <double>[-0.1, 0.2, 0.03],
      List<double> rh = const <double>[0.1, 0.2, 0.03]}) {
    for (final s in <double>[-1, 1]) {
      b.box(s * 0.036 - 0.019, 0, -0.024, s * 0.036 + 0.019, 0.016, 0.042,
          _door);
      b.cyl(s * 0.036, 0, 0.016, 0.1, 0.017, 0.021, 5,
          greaves ? _bronze : _skin);
      b.cyl(s * 0.036, 0, 0.1, 0.17, 0.021, 0.025, 5, _skin);
    }
    // Chiton: flared skirt, belt, torso.
    b.cylE(0, 0, 0.15, 0.255, 0.08, 0.062, 0.06, 0.046, 8, tunic,
        team: teamTunic);
    if (sash) {
      b.cylE(0, 0, 0.255, 0.285, 0.063, 0.049, 0.063, 0.049, 8, 0, team: true);
    } else {
      b.cylE(0, 0, 0.255, 0.285, 0.061, 0.047, 0.062, 0.047, 8, _door);
    }
    if (armor != 0) {
      b.cylE(0, 0, 0.285, 0.385, 0.066, 0.05, 0.08, 0.054, 8, armor);
    } else {
      b.cylE(0, 0, 0.285, 0.385, 0.062, 0.047, 0.076, 0.05, 8, tunic,
          team: teamTunic);
    }
    // Arms.
    b.beam(-0.088, 0.368, 0, lh[0], lh[1], lh[2], 0.016, _skin);
    b.beam(0.088, 0.368, 0, rh[0], rh[1], rh[2], 0.016, _skin);
    if (cloak) {
      b.poly(<double>[
        -0.075, 0.385, -0.056, 0.075, 0.385, -0.056, //
        0.095, 0.13, -0.085, -0.095, 0.13, -0.085,
      ], 0, team: true);
    }
    // Neck and head.
    b.cyl(0, 0, 0.385, 0.4, 0.022, 0.022, 5, _skin);
    switch (head) {
      case 1:
        // Corinthian helmet with a horsehair crest.
        b.lathe(0, 0, <double>[
          0.04, 0.398, 0.053, 0.425, 0.054, 0.46, 0.042, 0.492, 0, 0.51,
        ], 7, _bronze);
        b.box(-0.008, 0.405, 0.046, 0.008, 0.455, 0.056, _dark);
        b.box(-0.03, 0.44, 0.047, 0.03, 0.456, 0.055, _dark);
        b.box(-0.011, 0.44, -0.085, 0.011, 0.55, -0.045, 0, team: true);
        b.box(-0.011, 0.512, -0.045, 0.011, 0.585, 0.03, 0, team: true);
        b.box(-0.011, 0.512, 0.03, 0.011, 0.56, 0.062, 0, team: true);
      case 2:
        b.lathe(0, 0, <double>[
          0.028, 0.398, 0.046, 0.42, 0.048, 0.45, 0.044, 0.466,
        ], 7, _skin);
        b.cyl(0, 0, 0.466, 0.48, 0.105, 0.095, 9, _thatch);
        b.cyl(0, 0, 0.48, 0.535, 0.05, 0.03, 8, _thatch);
      case 3:
        b.lathe(0, 0, <double>[
          0.028, 0.398, 0.046, 0.42, 0.048, 0.44,
        ], 7, _skin);
        b.lathe(0, -0.004, <double>[
          0.054, 0.44, 0.052, 0.47, 0.034, 0.497, 0, 0.51,
        ], 7, 0xFFFFFFFF, team: true);
      case 4:
        b.lathe(0, 0, <double>[
          0.028, 0.398, 0.046, 0.42, 0.048, 0.444,
        ], 7, _skin);
        b.lathe(0, -0.002, <double>[
          0.056, 0.444, 0.053, 0.472, 0.034, 0.497, 0, 0.508,
        ], 7, _bronze);
        b.cbox(0, -0.002, 0.508, 0.545, 0.012, 0.03, 0, team: true);
      default:
        b.lathe(0, 0, <double>[
          0.028, 0.398, 0.046, 0.42, 0.048, 0.452,
        ], 7, _skin);
        b.lathe(0, -0.004, <double>[
          0.052, 0.452, 0.047, 0.48, 0.026, 0.498, 0, 0.504,
        ], 7, _hair);
    }
  }

  static void _villager(MeshBuilder b) {
    _figure(b,
        tunic: _canvas,
        head: 2,
        sash: true,
        lh: const <double>[-0.1, 0.22, 0.06],
        rh: const <double>[0.1, 0.25, 0.04]);
    // Hoe over the shoulder and a harvest basket.
    b.beam(0.105, 0.12, 0.08, 0.105, 0.58, -0.1, 0.007, _woodD);
    b.cbox(0.105, -0.11, 0.55, 0.59, 0.03, 0.012, _steel);
    b.cyl(-0.105, 0.085, 0.13, 0.22, 0.04, 0.052, 7, _wood, capColor: _wheat);
  }

  static void _hoplite(MeshBuilder b) {
    _figure(b,
        tunic: _canvas,
        head: 1,
        armor: _bronze,
        greaves: true,
        cloak: true,
        lh: const <double>[-0.1, 0.27, 0.05],
        rh: const <double>[0.105, 0.24, 0.04]);
    // Round aspis with a lambda blazon on the left arm.
    b.cylZ(0.062, 0.078, -0.1, 0.27, 0.118, 10, _bronze);
    b.cylZ(0.078, 0.088, -0.1, 0.27, 0.096, 10, 0, team: true);
    b.beam(-0.145, 0.215, 0.096, -0.1, 0.33, 0.096, 0.008, _marble);
    b.beam(-0.055, 0.215, 0.096, -0.1, 0.33, 0.096, 0.008, _marble);
    // Long dory spear in the right hand.
    b.cbox(0.108, 0.045, 0, 0.8, 0.007, 0.007, _woodD);
    b.frustum(0.108, 0.045, 0.8, 0.9, 0.017, 0.017, 0, 0, _steel);
  }

  static void _archer(MeshBuilder b) {
    _figure(b,
        tunic: 0xFF7D9A58,
        head: 3,
        sash: true,
        lh: const <double>[-0.11, 0.31, 0.11],
        rh: const <double>[0.09, 0.3, 0.07]);
    // Recurve bow held forward and a quiver on the back.
    b.beam(-0.115, 0.1, 0.09, -0.115, 0.31, 0.15, 0.007, _woodD);
    b.beam(-0.115, 0.31, 0.15, -0.115, 0.52, 0.09, 0.007, _woodD);
    b.beam(-0.115, 0.1, 0.09, -0.115, 0.52, 0.09, 0.003, _canvas);
    b.beam(0.02, 0.2, -0.075, 0.06, 0.43, -0.085, 0.02, _wood);
    b.cbox(0.064, -0.086, 0.43, 0.47, 0.014, 0.014, _canvas);
  }

  static void _swordsman(MeshBuilder b) {
    _figure(b,
        teamTunic: true,
        head: 4,
        armor: _steel,
        greaves: true,
        lh: const <double>[-0.1, 0.26, 0.05],
        rh: const <double>[0.115, 0.27, 0.06]);
    // Small round shield and a raised xiphos.
    b.cylZ(0.06, 0.076, -0.1, 0.26, 0.088, 9, 0, team: true);
    b.cylZ(0.076, 0.086, -0.1, 0.26, 0.03, 6, _bronze);
    b.beam(0.115, 0.27, 0.06, 0.115, 0.52, 0.17, 0.009, _steel);
    b.cbox(0.115, 0.06, 0.255, 0.275, 0.026, 0.012, _bronze);
  }

  static void _horseBody(MeshBuilder b, int coat) {
    for (final x in <double>[-0.042, 0.042]) {
      for (final z in <double>[-0.15, 0.135]) {
        b.cyl(x, z, 0, 0.03, 0.019, 0.017, 5, _dark);
        b.cyl(x, z, 0.03, 0.22, 0.014, 0.024, 5, coat);
      }
    }
    // Barrel, chest, neck, head, ears, mane and tail.
    b.cylZ(-0.2, 0.18, 0, 0.275, 0.074, 8, coat);
    b.beam(0, 0.31, 0.13, 0, 0.47, 0.235, 0.04, coat);
    b.beam(0, 0.475, 0.2, 0, 0.415, 0.345, 0.03, coat);
    b.box(-0.026, 0.5, 0.2, -0.01, 0.545, 0.22, coat);
    b.box(0.01, 0.5, 0.2, 0.026, 0.545, 0.22, coat);
    b.beam(0, 0.36, 0.085, 0, 0.525, 0.195, 0.014, _hair);
    b.beam(0, 0.31, -0.2, 0, 0.12, -0.265, 0.014, _hair);
  }

  static void _cavalry(MeshBuilder b) {
    _horseBody(b, _horse);
    // Saddle cloth.
    b.box(-0.08, 0.3, -0.1, 0.08, 0.356, 0.07, 0, team: true);
    b.xf(
        0,
        0.2,
        -0.02,
        () => _figure(b,
            tunic: _canvas,
            head: 1,
            armor: _bronze,
            cloak: true,
            lh: const <double>[-0.07, 0.25, 0.1],
            rh: const <double>[0.11, 0.26, 0.05]),
        scale: 0.86);
    b.beam(0.1, 0.3, -0.14, 0.1, 0.84, 0.14, 0.007, _woodD);
    b.frustum(0.1, 0.15, 0.84, 0.92, 0.015, 0.015, 0, 0, _steel);
  }

  /// A galley, bow toward +z. [war] adds the mast, sail, ram and oar banks.
  static void _ship(MeshBuilder b, bool war) {
    const zs = <double>[-0.46, -0.32, -0.1, 0.14, 0.34, 0.47];
    const ws = <double>[0.035, 0.11, 0.14, 0.13, 0.085, 0.012];
    const ds = <double>[0.22, 0.15, 0.125, 0.125, 0.155, 0.23];
    final faces = <List<Object>>[];
    for (int i = 0; i + 1 < zs.length; i++) {
      final z0 = zs[i], z1 = zs[i + 1];
      final w0 = ws[i], w1 = ws[i + 1];
      final d0 = ds[i], d1 = ds[i + 1];
      for (final s in <double>[-1, 1]) {
        // Lower strake (hull timber) and upper strake (team color).
        faces.add(<Object>[
          <double>[
            s * w0 * 0.45, 0.0, z0, s * w1 * 0.45, 0.0, z1, //
            s * w1 * 0.9, d1 * 0.6, z1, s * w0 * 0.9, d0 * 0.6, z0,
          ],
          0xFF8A5A30, 0, s, -0.4, 0.0,
        ]);
        faces.add(<Object>[
          <double>[
            s * w0 * 0.9, d0 * 0.6, z0, s * w1 * 0.9, d1 * 0.6, z1, //
            s * w1, d1, z1, s * w0, d0, z0,
          ],
          0, 1, s, -0.1, 0.0,
        ]);
      }
      faces.add(<Object>[
        <double>[-w0, d0, z0, w0, d0, z0, w1, d1, z1, -w1, d1, z1],
        0xFFCFA468, 0, 0.0, 1.0, 0.0,
      ]);
    }
    // Transom.
    faces.add(<Object>[
      <double>[
        -ws[0], ds[0], zs[0], ws[0], ds[0], zs[0], //
        ws[0] * 0.45, 0.0, zs[0], -ws[0] * 0.45, 0.0, zs[0],
      ],
      0xFF8A5A30, 0, 0.0, 0.0, -1.0,
    ]);
    b.shell(faces);
    // Curled sternpost.
    b.beam(0, 0.2, -0.45, 0, 0.4, -0.5, 0.015, _woodD);
    b.beam(0, 0.4, -0.5, 0, 0.45, -0.41, 0.013, _woodD);
    if (!war) {
      b.box(-0.08, 0.13, -0.05, 0.08, 0.15, 0.0, _woodD);
      return;
    }
    // Bronze ram, mast, yard, striped sail, oar banks.
    b.beam(0, 0.04, 0.44, 0, 0.03, 0.58, 0.02, _bronze);
    b.cbox(0, 0.03, 0.12, 0.66, 0.012, 0.012, _woodD);
    b.cylX(-0.21, 0.21, 0.61, 0.03, 0.01, 5, _woodD);
    b.poly(<double>[
      -0.2, 0.6, 0.04, 0.2, 0.6, 0.04, 0.195, 0.49, 0.07, -0.195, 0.49, 0.07,
    ], _canvas);
    b.poly(<double>[
      -0.195, 0.49, 0.07, 0.195, 0.49, 0.07, 0.19, 0.38, 0.085, -0.19, 0.38,
      0.085,
    ], 0, team: true);
    b.poly(<double>[
      -0.19, 0.38, 0.085, 0.19, 0.38, 0.085, 0.18, 0.25, 0.075, -0.18, 0.25,
      0.075,
    ], _canvas);
    for (final z in <double>[-0.22, -0.1, 0.02, 0.14, 0.26]) {
      b.beam(-0.12, 0.12, z, -0.3, 0.0, z - 0.04, 0.007, _woodL);
      b.beam(0.12, 0.12, z, 0.3, 0.0, z - 0.04, 0.007, _woodL);
    }
  }

  // -------------------------------------------------------------------------
  // Scenery
  // -------------------------------------------------------------------------

  static void _cypress(MeshBuilder b) {
    b.cyl(0, 0, 0, 0.14, 0.03, 0.025, 5, _woodD);
    b.lathe(0, 0, <double>[
      0, 0.1, 0.1, 0.14, 0.125, 0.3, 0.09, 0.62, 0, 0.98,
    ], 6, _leafCypress);
  }

  static void _roundTree(MeshBuilder b, int leaf, double s) {
    b.cyl(0, 0, 0, 0.26 * s, 0.035 * s, 0.025 * s, 5, _woodD);
    b.lathe(0, 0, <double>[
      0, 0.2 * s, 0.19 * s, 0.28 * s, 0.23 * s, 0.42 * s, //
      0.15 * s, 0.57 * s, 0, 0.63 * s,
    ], 7, leaf);
  }

  static void _pine(MeshBuilder b) {
    b.cyl(0, 0, 0, 0.16, 0.03, 0.025, 5, _woodD);
    b.lathe(0, 0, <double>[
      0, 0.14, 0.2, 0.15, 0.09, 0.4, 0.15, 0.41, 0.05, 0.62, //
      0.1, 0.63, 0, 0.86,
    ], 6, _leafPine);
  }

  static void _bush(MeshBuilder b) {
    b.lathe(0, 0, <double>[0.09, 0, 0.11, 0.07, 0.06, 0.14, 0, 0.16], 6,
        _leafOlive);
    b.lathe(0.12, 0.05, <double>[0.06, 0, 0.07, 0.05, 0, 0.11], 5, 0xFFB9A862);
  }

  static void _scaffold(MeshBuilder b) {
    for (final x in <double>[-0.42, 0.42]) {
      for (final z in <double>[-0.42, 0.42]) {
        b.cbox(x, z, 0, 0.78, 0.014, 0.014, _woodD);
      }
    }
    for (final y in <double>[0.38, 0.74]) {
      b.beam(-0.42, y, 0.42, 0.42, y, 0.42, 0.009, _wood);
      b.beam(-0.42, y, -0.42, 0.42, y, -0.42, 0.009, _wood);
      b.beam(0.42, y, -0.42, 0.42, y, 0.42, 0.009, _wood);
      b.beam(-0.42, y, -0.42, -0.42, y, 0.42, 0.009, _wood);
    }
    b.beam(-0.42, 0.02, 0.42, 0.42, 0.38, 0.42, 0.007, _wood);
    b.beam(0.42, 0.02, 0.42, 0.42, 0.38, -0.42, 0.007, _wood);
    b.box(-0.3, 0, 0.36, -0.05, 0.05, 0.46, _woodL);
  }

  /// Boulders. [kind]: 0 grey rock, 1 marble blocks, 2 gold-flecked ore.
  static void _rocks(MeshBuilder b, int variant, int kind) {
    final c0 = kind == 0 ? 0xFFD3C5A6 : (kind == 1 ? _marble : 0xFF7C6C5C);
    final c1 = kind == 0 ? 0xFFBBAB8C : (kind == 1 ? _marbleD : 0xFF65574B);
    final v = variant.toDouble();
    if (kind == 1) {
      b.xf(-0.12 + v * 0.03, 0, -0.08, () => b.cbox(0, 0, 0, 0.2, 0.16, 0.12, c0),
          yaw: 0.3 + v);
      b.xf(0.2, 0, 0.16 - v * 0.05, () => b.cbox(0, 0, 0, 0.13, 0.1, 0.1, c1),
          yaw: 1.1 + v * 0.7);
      b.xf(-0.05, 0.2, -0.08, () => b.cbox(0, 0, 0, 0.1, 0.08, 0.07, c0),
          yaw: 0.9 - v * 0.4);
      b.cylX(-0.3, -0.1, 0.05, 0.3, 0.05, 8, c0);
      return;
    }
    void boulder(double h, double hx, double hz, int c) {
      b.frustum(0, 0, 0, h * 0.55, hx, hz, hx * 0.92, hz * 0.86, c);
      b.frustum(0, 0, h * 0.55, h, hx * 0.92, hz * 0.86, hx * 0.5, hz * 0.42, c);
    }

    b.xf(-0.1 + v * 0.04, 0, -0.06, () => boulder(0.24 + v * 0.05, 0.2, 0.16, c0),
        yaw: 0.4 + v * 1.3);
    b.xf(0.2 - v * 0.03, 0, 0.14, () => boulder(0.14, 0.13, 0.11, c1),
        yaw: 1.2 + v * 0.8);
    b.xf(-0.26, 0, 0.24 - v * 0.06, () => boulder(0.08, 0.08, 0.07, c1),
        yaw: 2.0 + v);
    if (kind == 0) {
      // Dry scrub at the foot of the outcrop.
      b.lathe(0.3, -0.2, <double>[0.05, 0, 0.07, 0.05, 0, 0.1], 5, 0xFFB7A561);
      b.lathe(-0.32, -0.1, <double>[0.04, 0, 0.05, 0.04, 0, 0.08], 5, 0xFF8FA35A);
    }
    if (kind == 2) {
      b.cbox(-0.08 + v * 0.04, 0.0, 0.2, 0.27, 0.03, 0.03, _gold);
      b.cbox(0.2, 0.2, 0.1, 0.16, 0.025, 0.025, _gold);
      b.cbox(-0.02, -0.16, 0.12, 0.19, 0.025, 0.02, _gold);
      b.cbox(-0.26, 0.3 - v * 0.06, 0.05, 0.1, 0.02, 0.02, _gold);
    }
  }
}
