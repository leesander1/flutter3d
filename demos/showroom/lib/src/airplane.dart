/// A four-seat, high-wing light airplane, modelled in code.
///
/// A generic single-engine trainer: 8.3 m long with an 11 m wing on top of
/// the cabin, braced by a strut each side, fixed tricycle gear in wheel
/// fairings and a two-blade propeller. Gloss white with a navy and red
/// cheat line.
///
/// Units are metres. The origin is on the ground under the wing; +z is
/// forward, +y up and +x the left wing.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

import 'package:flutter3d_engine/modeling.dart';

const double _noseZ = 2.86; // cowling face
const double _tailZ = -5.15; // end of the tail cone
const double _thrustY = 1.3; // propeller axis height

// The wing: leading edge, chord-line height, half span, dihedral.
const double _wingLE = 0.85, _wingY = 2.08, _span = 5.5;
final double _dihedral = 1.7 * math.pi / 180;

// Gear: main wheels either side, nose wheel ahead.
const double _mainX = 1.2, _mainZ = -0.3, _mainR = 0.24;
const double _noseWheelZ = 2.25, _noseR = 0.2;

final Vector4 _white = rgb(0.95, 0.95, 0.94);
final Vector4 _navy = rgb(0.06, 0.12, 0.3);
final Vector4 _red = rgb(0.72, 0.06, 0.07);
final Vector4 _tyre = rgb(0.04, 0.04, 0.045);

class Airplane extends Vehicle {
  Airplane(super.scene, {Vector4? paint}) : paint = paint ?? _white;

  final Vector4 paint;

  @override
  String get name => 'High-wing light airplane';

  @override
  String get blurb => 'Four seats · 180 hp · 11 m wingspan';

  @override
  Vector3 get focus => Vector3(0, 1.3, -0.9);

  @override
  double get viewDistance => 25;

  @override
  Vector3 get noseView => Vector3(0, 1.3, 2.4);

  @override
  Vector3 get tailView => Vector3(0, 2.0, -4.6);

  final Surface _paint = Surface(specular: 0.85, shininess: 100, reflectivity: 0.3);

  // Lights: steady red and green on the tips, white on the tail; flashing
  // white strobes and a red beacon.
  final Surface _navRed = Surface(specular: 0.6, shininess: 40, depthBias: -0.3);
  final Surface _navGreen = Surface(specular: 0.6, shininess: 40, depthBias: -0.3);
  final Surface _navWhite = Surface(specular: 0.6, shininess: 40, depthBias: -0.3);
  final Surface _strobe = Surface(specular: 0.6, shininess: 40, depthBias: -0.3);
  final Surface _beacon = Surface(specular: 0.6, shininess: 40, depthBias: -0.3);
  bool _lightsOn = true;
  double _clock = 0;

  late final Entity _prop;
  double _propAngle = 0;

  // ------------------------------------------------------------- fuselage

  final double Function(double) _bottom = keyed(<List<double>>[
    <double>[_noseZ, 1.05],
    <double>[2.6, 0.95],
    <double>[2.0, 0.87],
    <double>[1.5, 0.84],
    <double>[0.9, 0.82],
    <double>[-0.8, 0.84],
    <double>[-1.4, 0.98],
    <double>[-2.5, 1.24],
    <double>[-3.8, 1.46],
    <double>[-4.9, 1.57],
    <double>[_tailZ, 1.6],
  ]);

  // The top runs along the cowling, climbs the windshield to the wing and
  // slopes down behind it to the tail.
  final double Function(double) _top = keyed(<List<double>>[
    <double>[_noseZ, 1.55],
    <double>[2.6, 1.63],
    <double>[2.0, 1.66],
    <double>[1.6, 1.665],
    <double>[1.28, 1.84],
    <double>[0.95, 2.02],
    <double>[0.5, 2.04],
    <double>[-0.8, 2.03],
    <double>[-1.4, 1.98],
    <double>[-2.5, 1.88],
    <double>[-3.8, 1.79],
    <double>[-4.9, 1.745],
    <double>[_tailZ, 1.72],
  ]);

  final double Function(double) _halfWidth = keyed(<List<double>>[
    <double>[_noseZ, 0.36],
    <double>[2.6, 0.47],
    <double>[2.0, 0.55],
    <double>[1.2, 0.58],
    <double>[-0.6, 0.58],
    <double>[-1.4, 0.5],
    <double>[-2.5, 0.37],
    <double>[-3.8, 0.22],
    <double>[-4.9, 0.1],
    <double>[_tailZ, 0.05],
  ]);

  // How square the section is: boxy at the cabin, round at the ends.
  final double Function(double) _squareness = keyed(<List<double>>[
    <double>[_noseZ, 2.2],
    <double>[2.2, 2.8],
    <double>[0.0, 3.2],
    <double>[-1.4, 3.0],
    <double>[-3.0, 2.4],
    <double>[_tailZ, 2.2],
  ]);

  static const int _sectionPoints = 17;

  /// The +x half of the fuselage section at [z], bottom centre to top
  /// centre: a superellipse.
  List<Vector2> _section(double z) {
    final b = _bottom(z), t = _top(z), w = _halfWidth(z);
    final e = 2 / _squareness(z);
    final yc = (b + t) / 2, h = (t - b) / 2;
    return <Vector2>[
      for (int i = 0; i < _sectionPoints; i++)
        () {
          final a = -math.pi / 2 + math.pi * i / (_sectionPoints - 1);
          final c = math.cos(a), s = math.sin(a);
          final x = i == 0 || i == _sectionPoints - 1 ? 0.0 : w * math.pow(c.abs(), e);
          return Vector2(x.toDouble(), yc + h * s.sign * math.pow(s.abs(), e));
        }(),
    ];
  }

  double _xAt(double z, double y) {
    final s = _section(z);
    var best = 0.0;
    for (int i = 0; i < s.length - 1; i++) {
      final a = s[i], b = s[i + 1];
      if ((y - a.y) * (y - b.y) <= 0 && (b.y - a.y).abs() > 1e-9) {
        best = math.max(best, a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y));
      }
    }
    return best;
  }

  /// The fuselage side at (z, y) on [side] (+1 left), pushed out by
  /// [lift]: a point and its normal, for laying decals.
  (Vector3, Vector3) _onSide(double z, double y, double side, double lift) {
    const e = 0.01;
    final x = _xAt(z, y);
    final dxdz = (_xAt(z + e, y) - _xAt(z - e, y)) / (2 * e);
    final dxdy = (_xAt(z, y + e) - _xAt(z, y - e)) / (2 * e);
    final n = Vector3(1, -dxdy, -dxdz)..normalize();
    final p = Vector3(x, y, z) + n * lift;
    return (Vector3(p.x * side, p.y, p.z), Vector3(n.x * side, n.y, n.z));
  }

  // ----------------------------------------------------------------- wing

  /// Wing chord at span position [x]: constant inboard, tapering from the
  /// strut out to the tip (the trailing edge comes forward).
  static double _wingChord(double x) {
    final a = x.abs();
    return a <= 2.6 ? 1.6 : 1.6 - (a - 2.6) / (_span - 2.6) * 0.45;
  }

  /// A point on the wing's [upper] or lower surface at span [x] and chord
  /// fraction [f], with the dihedral.
  Vector3 _onWing(double x, double f, {bool upper = true}) {
    final c = _wingChord(x);
    final (half, cam) = naca(f);
    final y = _wingY + (cam + (upper ? half : -half)) * c + x.abs() * math.tan(_dihedral);
    return Vector3(x, y, _wingLE - f * c);
  }

  @override
  void buildBody() {
    final p = Parts(paint);
    _fuselage(p);
    _cabinDetail(p);
    _wing(p);
    _tail(p);
    _gear(p);
    addParts(p, _paint);
    _lights();
    _propeller();
  }

  void _fuselage(Parts p) {
    final stations = stationsBetween(_tailZ, _noseZ, 0.06, extra: <double>[0.93, 0.95, 0.97, 1.6, 1.625]);
    loftMirrored(
      stations,
      _section,
      (z, s, c) {
        // The windshield, from the cowling up to the wing and round onto
        // the sides. It is chosen by row round the section (s) and by
        // station, never by height, so its edges run along the mesh's own
        // lines instead of stepping from quad to quad; a row and a station
        // of black seal frame it.
        if (z > 0.95 && z < 1.625 && s > 0.56) {
          if (z < 0.97 || z > 1.6 || s < 0.62) return (p.gloss, rgb(0.02, 0.02, 0.025));
          return (p.glass, null);
        }
        return (p.paint, null);
      },
      capStart: (p.paint, null),
      capEnd: (p.paint, null),
    );

    // Cooling inlets either side of the spinner, and an exhaust stub.
    for (final side in <double>[1, -1]) {
      final inlet = <Vector2>[
        for (int k = 0; k < 12; k++)
          Vector2(side * 0.265 + math.cos(k * math.pi / 6) * 0.07, 1.36 + math.sin(k * math.pi / 6) * 0.06),
      ];
      decal(p.dark, inlet, (q) => (Vector3(q.x, q.y, _noseZ + 0.004), Vector3(0, 0, 1)), maxEdge: 0.03);
    }
    tube(p.chrome, Vector3(-0.2, 0.97, 2.25), Vector3(-0.21, 0.9, 2.0), 0.03, color: rgb(0.3, 0.3, 0.32));

    // The cheat line: navy over a thin red stripe, from the cowling back
    // along the tail cone, rising with it.
    double low(double z) => 1.16 + (2.8 - z) / 7.65 * 0.42;
    final zs = <double>[for (double z = 2.75; z > -4.85; z -= 0.1) z, -4.85];
    List<Vector2> line(double dy) => <Vector2>[for (final z in zs) Vector2(z, low(z) + dy)];
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q) => _onSide(q.x, q.y, side, 0.005);
      bandDecal(p.paintDecal, line(0), line(0.1), on, color: _navy);
      bandDecal(p.paintDecal, line(-0.055), line(-0.02), on, color: _red);
    }
  }

  void _cabinDetail(Parts p) {
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q, double lift) => _onSide(q.x, q.y, side, lift);
      double top(double z) => _top(z) - 0.07;
      // Door window and the rear side window.
      decal(
        p.glass,
        <Vector2>[Vector2(0.9, 1.52), Vector2(0.02, 1.52), Vector2(0.02, top(0.02)), Vector2(0.86, top(0.86))],
        (q) => on(q, 0.006),
        maxEdge: 0.06,
      );
      decal(
        p.glass,
        <Vector2>[Vector2(-0.08, 1.52), Vector2(-0.72, 1.55), Vector2(-0.8, top(-0.8)), Vector2(-0.08, top(-0.08))],
        (q) => on(q, 0.006),
        maxEdge: 0.06,
      );
      // The door's outline and its handle.
      for (final (a, b) in <(Vector2, Vector2)>[
        (Vector2(0.93, 0.92), Vector2(0.93, 2.0)),
        (Vector2(-0.04, 0.92), Vector2(-0.04, 2.0)),
        (Vector2(0.93, 0.92), Vector2(-0.04, 0.92)),
      ]) {
        final d = (b - a)..normalize();
        final n = Vector2(-d.y, d.x) * 0.006;
        final steps = ((b - a).length / 0.1).ceil();
        final mid = <Vector2>[for (int k = 0; k <= steps; k++) a + (b - a) * (k / steps)];
        bandDecal(p.dark, <Vector2>[for (final m in mid) m - n], <Vector2>[for (final m in mid) m + n], (q) => on(q, 0.008));
      }
      final (handle, _) = on(Vector2(0.15, 1.38), 0.02);
      p.chrome.roundedBox(handle, Vector3(0.03, 0.025, 0.14), 0.01, steps: 1);
    }

    // Seats and the instrument panel, seen through the glass.
    final seat = rgb(0.16, 0.15, 0.14);
    for (final (z, y) in <(double, double)>[(0.3, 1.05), (-0.5, 1.05)]) {
      for (final x in <double>[0.26, -0.26]) {
        p.plastic.box(Vector3(x, y + 0.1, z), Vector3(0.42, 0.12, 0.45), color: seat);
        p.plastic.box(Vector3(x, y + 0.45, z - 0.22), Vector3(0.42, 0.6, 0.1), color: seat);
      }
    }
    p.plastic.box(Vector3(0, 1.48, 0.92), Vector3(1.0, 0.22, 0.12), color: rgb(0.05, 0.05, 0.055));
    for (final x in <double>[0.25, -0.25]) {
      tube(p.plastic, Vector3(x, 1.38, 0.88), Vector3(x, 1.38, 0.72), 0.02);
      p.plastic.box(Vector3(x, 1.38, 0.71), Vector3(0.22, 0.04, 0.03));
    }

    // Antennas on the cabin roof behind the wing.
    beam(p.plastic, Vector3(0, 1.98, -1.5), Vector3(0, 2.22, -1.66), 0.07, 0.012, up: Vector3(1, 0, 0));
    tube(p.plastic, Vector3(0, 1.96, -2.3), Vector3(0, 2.4, -2.55), 0.006, segments: 6);
  }

  void _wing(Parts p) {
    liftingSurface(
      builders: <MeshBuilder>[p.paint, p.dark],
      span: _span,
      y: _wingY,
      leadingZ: (_) => _wingLE,
      chord: _wingChord,
      dihedral: _dihedral,
      chordStops: const <double>[0.74, 0.76],
      spanStops: const <double>[0.6, 0.62, 2.94, 2.96, 5.15, 5.17, 5.0, -0.6, -0.62, -2.94, -2.96, -5.15, -5.17, -5.0],
      pick: (f, s) {
        final a = s.abs();
        // Hinge lines for the flaps (inboard) and ailerons (outboard), and
        // the cuts between them.
        final hinge = f > 0.74 && f < 0.76 && ((a > 0.62 && a < 2.94) || (a > 2.96 && a < 5.15));
        final cut = f > 0.75 && ((a > 0.6 && a < 0.62) || (a > 2.94 && a < 2.96) || (a > 5.15 && a < 5.17));
        if (hinge || cut) return (p.dark, rgb(0.05, 0.05, 0.06));
        if (a > 5.0) return (p.paint, _navy);
        return (p.paint, null);
      },
    );

    // Struts from the lower fuselage to the wing, a pitot tube under the
    // left wing and fuel caps on top.
    for (final side in <double>[1, -1]) {
      final top = _onWing(side * 2.6, (_wingLE - 0.2) / _wingChord(2.6), upper: false);
      beam(p.paint, Vector3(side * 0.56, 1.05, 0.2), top + Vector3(0, 0.02, 0), 0.11, 0.035, round: 0.012);
      final cap = _onWing(side * 1.9, 0.3);
      p.dark.cylinder(cap, 0.045, 0.012, segments: 14, color: rgb(0.25, 0.25, 0.27));
    }
    final pitot = _onWing(3.0, 0.15, upper: false);
    beam(p.chrome, pitot, pitot + Vector3(0, -0.08, 0.05), 0.02, 0.01);
    tube(p.chrome, pitot + Vector3(0, -0.08, 0.04), pitot + Vector3(0, -0.08, 0.3), 0.012, segments: 8);
  }

  void _tail(Parts p) {
    // The tailplane, with its elevator hinge line.
    liftingSurface(
      builders: <MeshBuilder>[p.paint, p.dark],
      span: 1.75,
      y: 1.68,
      leadingZ: (_) => -4.1,
      chord: (x) => 1.0 - x.abs() / 1.75 * 0.28,
      thickness: 0.09,
      camber: 0,
      step: 0.12,
      tipRound: 0.08,
      chordStops: const <double>[0.64, 0.66],
      spanStops: const <double>[1.6, -1.6],
      pick: (f, s) {
        if (f > 0.64 && f < 0.66 && s.abs() > 0.08) return (p.dark, rgb(0.05, 0.05, 0.06));
        if (s.abs() > 1.6) return (p.paint, _navy);
        return (p.paint, null);
      },
    );

    // The fin (swept, with a dorsal fillet) and the rudder behind it, as
    // side-view outlines given thickness; their bottoms sit inside the
    // tail cone. Navy and red bands are thicker inserts, so they stand a
    // few millimetres proud instead of lying on the fin's surface.
    final fin = filletOutline(<Vector2>[
      Vector2(-3.4, 1.66),
      Vector2(-3.4, 1.77),
      Vector2(-4.1, 1.97),
      Vector2(-4.62, 2.72),
      Vector2(-4.8, 2.74),
      Vector2(-4.8, 1.66),
    ], 0.03, radii: <double>[0, 0, 0.25, 0.06, 0, 0]);
    final rudder = filletOutline(<Vector2>[
      Vector2(-4.815, 1.68),
      Vector2(-4.815, 2.74),
      Vector2(-5.03, 2.71),
      Vector2(-5.22, 1.78),
      Vector2(-5.2, 1.62),
    ], 0.03, radii: <double>[0, 0, 0.06, 0.05, 0]);
    sideExtrude(p.paint, fin, 0.1, bevel: 0.012);
    sideExtrude(p.paint, rudder, 0.07, bevel: 0.01);
    for (final (outline, width) in <(List<Vector2>, double)>[(fin, 0.1), (rudder, 0.07)]) {
      final navyBand = clipY(clipY(outline, 2.42), 2.3, above: true);
      final redBand = clipY(clipY(outline, 2.27), 2.23, above: true);
      if (navyBand.length >= 3) sideExtrude(p.paintDecal, navyBand, width + 0.008, color: _navy);
      if (redBand.length >= 3) sideExtrude(p.paintDecal, redBand, width + 0.008, color: _red);
    }
  }

  void _gear(Parts p) {
    final grey = rgb(0.5, 0.5, 0.52);
    // Main gear: flat spring-steel legs out to wheels in fairings.
    for (final side in <double>[1, -1]) {
      beam(
        p.paint,
        Vector3(side * 0.45, 0.88, _mainZ),
        Vector3(side * (_mainX - 0.1), _mainR + 0.22, _mainZ),
        0.12,
        0.035,
        up: Vector3(0, 0, 1),
        round: 0.01,
      );
      _wheel(p, Vector3(side * _mainX, _mainR, _mainZ), _mainR, 0.14);
      _fairing(p, Vector3(side * _mainX, 0, _mainZ), _mainR, length: 0.95, width: 0.17);
    }
    // Nose gear: an oleo strut down from the cowling.
    tube(p.chrome, Vector3(0, 1.0, _noseWheelZ + 0.05), Vector3(0, 0.5, _noseWheelZ), 0.035, color: grey);
    tube(p.chrome, Vector3(0, 0.62, _noseWheelZ), Vector3(0, _noseR + 0.12, _noseWheelZ), 0.05);
    beam(p.dark, Vector3(0, 0.75, _noseWheelZ + 0.1), Vector3(0, 0.6, _noseWheelZ + 0.12), 0.06, 0.02);
    _wheel(p, Vector3(0, _noseR, _noseWheelZ), _noseR, 0.12);
    _fairing(p, Vector3(0, 0, _noseWheelZ), _noseR, length: 0.8, width: 0.14);
  }

  /// A tyre and hub with its axle along x. Both go in the plastic mesh,
  /// which has no depth bias: they sit inside the fairing, and a biased
  /// material would show through it from far away.
  void _wheel(Parts p, Vector3 at, double r, double width) {
    p.plastic.cylinder(at, r, width, axis: Vector3(1, 0, 0), segments: 20, color: _tyre);
    p.plastic.cylinder(at, r * 0.45, width + 0.01, axis: Vector3(1, 0, 0), segments: 14, color: rgb(0.6, 0.6, 0.62));
  }

  /// A teardrop fairing over a wheel of radius [r] whose axle is above
  /// [at] (on the ground): the tyre's bottom shows beneath it.
  void _fairing(Parts p, Vector3 at, double r, {required double length, required double width}) {
    final front = length * 0.48, back = -length * 0.52;
    final stations = stationsBetween(back, front, 0.04, extra: <double>[back + 0.01, front - 0.01, front - 0.03]);
    double shape(double z) {
      // A blunt, full nose (so it covers the tyre's front) and a long
      // tail tapering to a point.
      final t = z >= 0 ? z / front : z / back;
      return z >= 0
          ? math.pow(math.max(0, 1 - t * t * t), 1 / 3).toDouble()
          : math.pow(math.max(0, 1 - t * t), 0.6).toDouble();
    }

    // Its bottom sits a few centimetres off the ground: only the tyre's
    // bottom shows below it.
    final half = (r + 0.14) / 2 + 0.11, centre = 0.04 + half;
    p.paint.push(Matrix4.translationValues(at.x, 0, at.z));
    ellipsoidLoft(
      stations,
      (z) => math.max(0.004, width * shape(z)),
      (z) => math.max(0.004, half * shape(z)),
      (z) => centre + (z < 0 ? (z / back) * 0.05 : 0),
      (z, s, c) => (p.paint, null),
    );
    p.paint.pop();
  }

  void _lights() {
    final red = MeshBuilder()..color = rgb(1, 0.08, 0.06);
    final green = MeshBuilder()..color = rgb(0.1, 1, 0.35);
    final white = MeshBuilder()..color = rgb(1, 1, 0.96);
    final strobe = MeshBuilder()..color = rgb(1, 1, 1);
    final beacon = MeshBuilder()..color = rgb(1, 0.05, 0.03);
    for (final side in <double>[1, -1]) {
      final tip = _onWing(side * (_span - 0.02), 0.08);
      (side > 0 ? red : green).roundedBox(tip + Vector3(0, -0.04, 0.02), Vector3(0.05, 0.05, 0.12), 0.02, steps: 1);
      strobe.roundedBox(tip + Vector3(0, -0.04, -0.12), Vector3(0.05, 0.04, 0.08), 0.015, steps: 1);
    }
    white.roundedBox(Vector3(0, 1.72, -5.23), Vector3(0.05, 0.05, 0.05), 0.02, steps: 1);
    beacon.cylinder(Vector3(0, 2.78, -4.72), 0.035, 0.07, segments: 12);
    // The landing light in the left wing's leading edge.
    final ll = _onWing(2.0, 0.0);
    headlampsBuilder.roundedBox(ll + Vector3(0, 0, 0.005), Vector3(0.22, 0.06, 0.03), 0.01, steps: 1);
    scene.add(headlampsBuilder.build(), parent: body, surface: headlamps);
    scene.add(red.build(), parent: body, surface: _navRed);
    scene.add(green.build(), parent: body, surface: _navGreen);
    scene.add(white.build(), parent: body, surface: _navWhite);
    scene.add(strobe.build(), parent: body, surface: _strobe);
    scene.add(beacon.build(), parent: body, surface: _beacon);
  }

  final MeshBuilder headlampsBuilder = MeshBuilder()..color = rgb(1, 0.98, 0.94);

  void _propeller() {
    _prop = scene.group(parent: body, position: Vector3(0, _thrustY, _noseZ));
    final b = MeshBuilder();
    // The spinner (its axis along z), and two blades with yellow tips.
    b.withTransform(Matrix4.rotationX(math.pi / 2), () {
      b.lathe(<Vector2>[
        Vector2(0.2, 0),
        Vector2(0.2, 0.05),
        Vector2(0.185, 0.14),
        Vector2(0.14, 0.26),
        Vector2(0.07, 0.34),
        Vector2(0.0, 0.38),
      ], segments: 28, color: _navy);
    });
    for (final dir in <double>[1, -1]) {
      b.withTransform(Matrix4.rotationZ(dir > 0 ? 0 : math.pi)..rotateY(0.38), () {
        b.roundedBox(Vector3(0, 0.5, 0.1), Vector3(0.11, 0.76, 0.03), 0.012, steps: 1, color: rgb(0.1, 0.1, 0.11));
        b.roundedBox(Vector3(0, 0.915, 0.1), Vector3(0.1, 0.07, 0.03), 0.012, steps: 1, color: rgb(1, 0.78, 0.05));
      });
    }
    scene.add(b.build(), parent: _prop, surface: Surface(specular: 0.6, shininess: 50, reflectivity: 0.2));
  }

  @override
  void tick(double dt) {
    _clock += dt;
    // Idling: about two turns a second.
    _propAngle = (_propAngle + dt * 13) % (2 * math.pi);
    scene.setRotation(_prop, Quaternion.axisAngle(Vector3(0, 0, 1), _propAngle));
    _flash();
  }

  void _flash() {
    if (!_lightsOn) {
      _strobe.emissive = 0;
      _beacon.emissive = 0.05;
      return;
    }
    // Strobes double-flash every 1.2 s; the beacon pulses once a second.
    final s = _clock % 1.2;
    _strobe.emissive = (s < 0.05 || (s > 0.15 && s < 0.2)) ? 1.0 : 0.05;
    final b = _clock % 1.0;
    _beacon.emissive = b < 0.18 ? 1.0 : 0.1;
  }

  @override
  void setLights({bool? headlights, bool? brake}) {
    super.setLights(headlights: headlights, brake: brake);
    if (headlights == null) return;
    _lightsOn = headlights;
    for (final s in <Surface>[_navRed, _navGreen, _navWhite]) {
      s.emissive = headlights ? 1.0 : 0.15;
    }
    _flash();
  }
}
