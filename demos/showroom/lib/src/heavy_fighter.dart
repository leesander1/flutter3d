/// A big twin-engine, twin-tail air-superiority fighter in the style of the
/// F-15 (generic: no maker's or air force markings), in a grey tiger-stripe
/// camouflage. Modelled in code.
///
/// 19.4 m long with a 13 m clipped-delta wing set high on the shoulders,
/// big raked box intakes either side of the cockpit, two upright tails and
/// all-moving tailplanes reaching back past the nozzles. Four missiles hang
/// on pylons under the wings.
///
/// Units are metres. The origin is on the ground under the wing; +z is
/// forward, +y up and +x the left wing.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';

import 'fighter_jet.dart' show FighterJet;

const double _noseZ = 9.7, _tailZ = -8.2;
const double _wingY = 2.42, _span = 6.5;
final double _sweep = math.tan(45 * math.pi / 180);
final double _anhedral = -1.0 * math.pi / 180;
const double _nozzleX = 0.66, _nozzleY = 1.98;

final Vector4 _light = rgb(0.6, 0.62, 0.65);
final Vector4 _mid = rgb(0.45, 0.47, 0.5);
final Vector4 _dark = rgb(0.29, 0.3, 0.33);
final Vector4 _black = rgb(0.03, 0.03, 0.035);

/// The tiger stripes: a field whose bands, cut crisply by [paintBands],
/// make jagged diagonal stripes of three greys. They run back and down
/// across the body ([wing] false) and slant across the wings, with a
/// wobble so no two stripes match. [x] is left, [y] up, [z] forward.
double tigerField(Vector3 p, {bool wing = false}) {
  final x = p.x, y = p.y, z = p.z;
  return wing
      ? z * 0.7 + x * 0.55 + 0.7 * math.sin(x * 0.9 + z * 0.45) + 0.28 * math.sin(z * 2.1 - x * 1.6)
      : z * 0.55 + (y - 2) * 1.1 + 0.7 * math.sin(z * 0.6 + x * 0.7) + 0.28 * math.sin(z * 1.9 + y * 2.6);
}

/// The camo's band edges (one 3.4-unit repeat of [tigerField]) and colours:
/// a dark stripe with mid-grey fringes, a thin mid-grey stripe, and light
/// grey between.
const double _camoPeriod = 3.4;
const List<double> _camoStops = <double>[0, 0.68, 0.82, 1.87, 2.24, 3.16];
final List<Vector4> _camoColors = <Vector4>[_dark, _mid, _light, _mid, _light, _mid];

/// [m] painted in tiger stripes.
Mesh tigerCamo(Mesh m, {bool wing = false}) => paintBands(
  m,
  field: (p) => tigerField(p, wing: wing),
  stops: _camoStops,
  colors: _camoColors,
  period: _camoPeriod,
);

/// Wing leading edge (z) and chord at span position [x]: a 45-degree
/// cropped delta, the tips cut square.
double _wingLE(double x) => 1.9 - math.max(0, x.abs() - 1.3) * _sweep;
double _wingChord(double x) => 6.0 - math.max(0, x.abs() - 1.3) / (_span - 1.3) * 4.3;
double _wingYAt(double x) => _wingY + x.abs() * math.tan(_anhedral);

class HeavyFighter extends Vehicle {
  HeavyFighter(super.scene, {bool gear = true}) : _gearDown = gear;

  @override
  String get name => 'Heavy fighter';

  @override
  String get blurb => 'Twin engines · twin tails · grey tiger camo';

  @override
  Vector3 get focus => Vector3(0, 2.2, -0.2);

  @override
  double get viewDistance => 36;

  @override
  Vector3 get noseView => Vector3(0, 2.5, 6.8);

  @override
  Vector3 get tailView => Vector3(0, 2.8, -6.8);

  final Surface _paint = Surface(specular: 0.25, shininess: 22, reflectivity: 0.08);
  final Surface _burner = Surface(unlit: true, castsShadow: false);
  final Surface _glow = Surface(emissive: 0.2, castsShadow: false);
  final Surface _beacon = Surface(unlit: true, castsShadow: false);
  final List<Entity> _burners = <Entity>[];
  late final Entity _gearGroup;
  bool _gearDown;
  bool _afterburner = false;
  double _clock = 0;

  @override
  List<VehicleAction> get actions => <VehicleAction>[
    (label: _afterburner ? 'Afterburner off' : 'Afterburner on', run: () => afterburner(!_afterburner)),
    (label: _gearDown ? 'Raise gear' : 'Lower gear', run: () => gearDown = !_gearDown),
  ];

  // The camouflaged skin, built apart from the rest and painted afterwards:
  // the body's and the flying surfaces' (whose stripes slant the other way).
  final MeshBuilder _camoBody = MeshBuilder()..color = _light;
  final MeshBuilder _camoWing = MeshBuilder()..color = _light;

  @override
  void buildBody() {
    scene.device.shadowExtent = 11;
    final p = Parts(_light);
    _fuselage(p);
    _intakes(p);
    _canopy(p);
    _wings(p);
    _tails(p);
    _engines(p);
    _missiles(p);
    addParts(p, _paint, trimBias: false);
    scene.add(tigerCamo(_camoBody.build()), parent: body, surface: _paint);
    scene.add(tigerCamo(_camoWing.build(), wing: true), parent: body, surface: _paint);
    final g = Parts(_light);
    _gear(g);
    _gearGroup = scene.group(parent: body);
    scene.add(g.chrome.build(), parent: _gearGroup, surface: Surface(specular: 0.9, shininess: 90, reflectivity: 0.5));
    scene.add(g.plastic.build(), parent: _gearGroup, surface: Surface(specular: 0.15, shininess: 16));
    scene.add(g.paint.build(), parent: _gearGroup, surface: _paint);
    gearDown = _gearDown;
    _lights();
  }

  // ------------------------------------------------------------- fuselage

  // A pointed radome and a narrow cockpit section, then (behind the
  // intakes) the wide, flat engine bay that runs back to the nozzles.
  final double Function(double) _bottom = keyed(<List<double>>[
    <double>[_noseZ, 2.14],
    <double>[8.6, 1.96],
    <double>[7.0, 1.76],
    <double>[5.0, 1.62],
    <double>[3.0, 1.5],
    <double>[0.0, 1.42],
    <double>[-4.0, 1.42],
    <double>[-6.5, 1.5],
    <double>[_tailZ, 1.56],
  ]);

  final double Function(double) _top = keyed(<List<double>>[
    <double>[_noseZ, 2.18],
    <double>[8.6, 2.42],
    <double>[7.0, 2.7],
    <double>[5.8, 2.86],
    <double>[4.0, 2.92],
    <double>[2.0, 2.86],
    <double>[0.0, 2.72],
    <double>[-4.0, 2.62],
    <double>[-6.5, 2.5],
    <double>[_tailZ, 2.42],
  ]);

  final double Function(double) _halfWidth = keyed(<List<double>>[
    <double>[_noseZ, 0.02],
    <double>[8.6, 0.32],
    <double>[7.0, 0.55],
    <double>[5.0, 0.7],
    <double>[3.5, 0.78],
    <double>[0.6, 0.95],
    <double>[-0.6, 1.5],
    <double>[-5.5, 1.48],
    <double>[_tailZ, 1.3],
  ]);

  final double Function(double) _squareness = keyed(<List<double>>[
    <double>[_noseZ, 2.0],
    <double>[7.0, 2.2],
    <double>[3.5, 2.6],
    <double>[0.0, 3.6],
    <double>[_tailZ, 3.8],
  ]);

  static const int _points = 31;

  List<Vector2> _section(double z) {
    final b = _bottom(z), t = _top(z), w = _halfWidth(z);
    final e = 2 / _squareness(z);
    final yc = (b + t) / 2, h = (t - b) / 2;
    return <Vector2>[
      for (int i = 0; i < _points; i++)
        () {
          final a = -math.pi / 2 + math.pi * i / (_points - 1);
          final c = math.cos(a), s = math.sin(a);
          final x = i == 0 || i == _points - 1 ? 0.0 : w * math.pow(c.abs(), e);
          return Vector2(x.toDouble(), yc + h * s.sign * math.pow(s.abs(), e));
        }(),
    ];
  }

  void _fuselage(Parts p) {
    final stations = stationsBetween(_tailZ, _noseZ, 0.08, extra: <double>[8.0, 7.96]);
    loftMirrored(stations, _section, (z, s, c) {
      // A darker radome, its seam just behind the tip.
      if (z > 8.0) return (p.paint, rgb(0.38, 0.4, 0.43));
      return (_camoBody, null);
    }, capStart: (p.dark, rgb(0.15, 0.15, 0.16)));
    tube(p.chrome, Vector3(0, 2.16, _noseZ - 0.05), Vector3(0, 2.16, _noseZ + 0.55), 0.016, segments: 8);
  }

  // The intakes: a box each side of the cockpit, its mouth raked forward at
  // the top (the variable ramp), from the mouth back into the engine bay.
  void _intakes(Parts p) {
    const front = 4.1, rake = 0.75, back = -0.6;
    const yTop = 2.55, yBottom = 1.32, half = 0.47;
    for (final side in <double>[1, -1]) {
      final cx = side * 1.33;
      final b = _camoBody;
      b.withTransform(Matrix4.translationValues(cx, 0, 0), () {
        loftMirrored(
          stationsBetween(back, front, 0.12, extra: <double>[front - rake, front - 0.02]),
          (z) {
            // The mouth: the floor slopes up to the top lip.
            final bottom = z > front - rake ? yBottom + (z - (front - rake)) / rake * (yTop - yBottom - 0.06) : yBottom;
            final w = half - math.max(0, -z) * 0.05;
            return <Vector2>[
              Vector2(0, bottom),
              Vector2(w - 0.06, bottom),
              Vector2(w, bottom + 0.06),
              Vector2(w, yTop - 0.06),
              Vector2(w - 0.06, yTop),
              Vector2(0, yTop),
            ];
          },
          (z, s, c) {
            // The raked mouth's slope reads as the dark opening.
            if (z > front - rake && s < 0.2) return (p.dark, _black);
            return (_camoBody, null);
          },
          capStart: (_camoBody, null),
          capEnd: (p.dark, _black),
        );
      });
    }
  }

  void _canopy(Parts p) {
    // A tall bubble over the cockpit, one frame bow near the front.
    const front = 6.75, back = 3.9;
    final stations = stationsBetween(back, front, 0.08, extra: <double>[6.0, 6.08, front - 0.02, back + 0.02]);
    double shape(double z) {
      final t = (z - (front + back) / 2) / ((front - back) / 2);
      return math.sqrt(math.max(0, 1 - math.pow(t.abs(), 2.2).toDouble()));
    }

    ellipsoidLoft(
      stations,
      (z) => math.max(0.004, 0.5 * shape(z)),
      (z) => math.max(0.004, 0.55 * shape(z)),
      (z) => 2.78,
      (z, s, c) => z > 6.0 && z < 6.08 ? (p.gloss, rgb(0.2, 0.21, 0.23)) : (p.glass, null),
    );
    // The pilot.
    p.plastic.sphere(Vector3(0, 3.12, 5.2), 0.15, segments: 16, rings: 10, color: rgb(0.85, 0.86, 0.84));
    p.plastic.sphere(Vector3(0, 3.11, 5.29), 0.12, segments: 14, rings: 8, color: rgb(0.08, 0.08, 0.1));
    p.plastic.box(Vector3(0, 3.02, 4.95), Vector3(0.4, 0.46, 0.12), color: rgb(0.15, 0.15, 0.16));
  }

  // ---------------------------------------------------------------- wings

  void _wings(Parts p) {
    liftingSurface(
      builders: <MeshBuilder>[_camoWing],
      span: _span,
      y: _wingY,
      leadingZ: _wingLE,
      chord: _wingChord,
      thickness: 0.045,
      camber: 0,
      dihedral: _anhedral,
      step: 0.1,
      tipRound: 0.04,
      pick: (f, s) => (_camoWing, null),
    );
  }

  void _tails(Parts p) {
    // All-moving tailplanes, reaching back past the nozzles: one each side,
    // hinged on the engine bay's edge outboard of the nozzles (a single
    // surface across the tail would run through the engines).
    for (final side in <double>[1, -1]) {
      final m = Matrix4.translationValues(side * 1.32, 0, 0)..scaleByVector3(Vector3(side, 1, 1));
      _camoWing.push(m);
      liftingSurface(
        builders: <MeshBuilder>[_camoWing],
        span: 2.95,
        y: 1.98,
        oneSided: true,
        leadingZ: (x) => -5.6 - x * 0.9,
        chord: (x) => 3.4 - x / 2.95 * 2.0,
        thickness: 0.04,
        camber: 0,
        step: 0.12,
        tipRound: 0.04,
        pick: (f, s) => (_camoWing, null),
      );
      _camoWing.pop();
    }
    // Twin tails, upright, on the engine bay's outer edges: a lifting
    // surface stood on end (its span becomes height).
    for (final side in <double>[1, -1]) {
      final x = side * 1.5;
      final m = Matrix4.translationValues(x, 2.5, 0)..rotateZ(math.pi / 2);
      _camoBody.push(m);
      p.paint.push(m);
      liftingSurface(
        builders: <MeshBuilder>[_camoBody, p.paint],
        span: 3.1,
        y: 0,
        oneSided: true,
        leadingZ: (h) => -4.7 - h * 0.78,
        chord: (h) => 3.0 - h / 3.1 * 1.5,
        thickness: 0.05,
        camber: 0,
        step: 0.16,
        tipRound: 0.05,
        // A dark band across the top of each fin.
        spanStops: const <double>[2.7],
        pick: (f, h) => h > 2.7 ? (p.paint, _dark) : (_camoBody, null),
      );
      _camoBody.pop();
      p.paint.pop();
    }
  }

  void _engines(Parts p) {
    // Two nozzles: dark metal petals round a dark throat, a dim glow deep
    // inside, and afterburner plumes shown when lit.
    final glow = MeshBuilder()..color = rgb(1, 0.5, 0.18);
    for (final side in <double>[1, -1]) {
      final at = Vector3(side * _nozzleX, _nozzleY, _tailZ);
      p.dark.withTransform(Matrix4.translationValues(at.x, at.y, at.z)..rotateX(-math.pi / 2), () {
        p.dark.lathe(
          <Vector2>[
            Vector2(0.56, -0.05),
            Vector2(0.56, 0.12),
            Vector2(0.52, 0.42),
            Vector2(0.48, 0.66),
            Vector2(0.45, 0.66),
            Vector2(0.42, 0.3),
            Vector2(0.37, 0.0),
          ],
          segments: 28,
          color: rgb(0.26, 0.25, 0.24),
        );
      });
      p.dark.cylinder(at + Vector3(0, 0, -0.06), 0.38, 0.04, axis: Vector3(0, 0, 1), segments: 24, color: _black);
      glow.cylinder(at + Vector3(0, 0, -0.1), 0.34, 0.02, axis: Vector3(0, 0, 1), segments: 24);
      final f = MeshBuilder();
      f.cylinder(
        Vector3(0, 0, -1.0),
        0.38,
        1.8,
        axis: Vector3(0, 0, -1),
        radiusTop: 0.07,
        segments: 20,
        color: rgb(1, 0.55, 0.15, 0.55),
      );
      f.cylinder(
        Vector3(0, 0, -0.65),
        0.22,
        1.1,
        axis: Vector3(0, 0, -1),
        radiusTop: 0.03,
        segments: 16,
        color: rgb(1, 0.92, 0.7, 0.85),
      );
      for (int k = 0; k < 3; k++) {
        f.sphere(Vector3(0, 0, -0.38 - k * 0.42), 0.11 - k * 0.025, segments: 12, rings: 6, color: rgb(1, 1, 0.9, 0.9));
      }
      final e = scene.group(parent: body, position: at + Vector3(0, 0, -0.6));
      scene.add(f.build(), parent: e, surface: _burner);
      _burners.add(e);
    }
    scene.add(glow.build(), parent: body, surface: _glow);
    afterburner(false);
  }

  void _missiles(Parts p) {
    // Two missiles on a pylon under each wing.
    final missile = FighterJet.missileMesh();
    for (final side in <double>[1, -1]) {
      final x = side * 3.0;
      final wy = _wingYAt(3.0) - 0.03;
      final z = _wingLE(3.0) - 1.6;
      p.paint.roundedBox(Vector3(x, wy - 0.22, z), Vector3(0.14, 0.38, 2.2), 0.04, steps: 1, color: _mid);
      for (final dx in <double>[0.28, -0.28]) {
        final e = scene.group(parent: body, position: Vector3(x + dx, wy - 0.5, z + 0.3));
        scene.add(missile, parent: e, surface: Surface(specular: 0.5, shininess: 50, reflectivity: 0.15));
        beam(
          p.paint,
          Vector3(x + dx * 0.5, wy - 0.38, z + 0.3),
          Vector3(x + dx * 0.9, wy - 0.44, z + 0.3),
          0.6,
          0.03,
          color: _mid,
        );
      }
    }
  }

  void _gear(Parts p) {
    final strut = rgb(0.75, 0.76, 0.78);
    tube(p.chrome, Vector3(0, 1.6, 6.9), Vector3(0, 0.32, 6.9), 0.055, color: strut);
    _wheel(p, Vector3(0, 0.32, 6.9), 0.32, 0.2);
    for (final side in <double>[1, -1]) {
      final wheel = Vector3(side * 1.45, 0.42, -0.9);
      tube(p.chrome, Vector3(side * 1.2, 1.46, -0.85), wheel + Vector3(-side * 0.12, 0, 0), 0.075, color: strut);
      _wheel(p, wheel, 0.42, 0.28);
      p.paint.box(Vector3(side * 0.95, 1.2, -0.95), Vector3(0.015, 0.4, 0.9), color: _mid);
    }
  }

  void _wheel(Parts p, Vector3 at, double r, double width) {
    p.plastic.cylinder(at, r, width, axis: Vector3(1, 0, 0), segments: 22, color: rgb(0.04, 0.04, 0.045));
    p.plastic.cylinder(at, r * 0.55, width + 0.01, axis: Vector3(1, 0, 0), segments: 16, color: rgb(0.55, 0.56, 0.58));
  }

  void _lights() {
    final red = MeshBuilder()..color = rgb(1, 0.08, 0.06);
    final green = MeshBuilder()..color = rgb(0.1, 1, 0.35);
    final tip = Vector3(_span + 0.03, _wingYAt(_span), _wingLE(_span) - 0.8);
    red.sphere(tip, 0.06, segments: 10, rings: 6);
    green.sphere(Vector3(-tip.x, tip.y, tip.z), 0.06, segments: 10, rings: 6);
    scene.add(red.build(), parent: body, surface: signals);
    scene.add(green.build(), parent: body, surface: signals);
    final b = MeshBuilder()..color = rgb(1, 0.05, 0.03);
    b.sphere(Vector3(1.5, 2.5 + 3.12, -4.7 - 3.1 * 0.78 - 0.6), 0.05, segments: 10, rings: 6);
    scene.add(b.build(), parent: body, surface: _beacon);
  }

  // ------------------------------------------------------------ in flight

  bool get gearDown => _gearDown;
  set gearDown(bool down) {
    _gearDown = down;
    _setShown(_gearGroup, down);
  }

  /// Light or put out the afterburners.
  void afterburner(bool on) {
    _afterburner = on;
    for (final e in _burners) {
      _setShown(e, on);
    }
    _glow.emissive = on ? 1.0 : 0.25;
  }

  void _setShown(Entity group, bool on) {
    for (final e in subtreeOf(scene.world, group)) {
      scene.setVisible(e, on);
    }
  }

  @override
  void tick(double dt) {
    _clock += dt;
    _beacon.emissive = (_clock % 1.2) < 0.15 ? 1.0 : 0.15;
  }
}
