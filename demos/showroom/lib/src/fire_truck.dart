/// A fire engine (a pumper), modelled in code.
///
/// A generic custom-cab pumper: 8.9 m long, 2.5 m wide and 3.2 m tall on a
/// 5.4 m wheelbase, with dual rear wheels. Red with a white cab roof,
/// roll-up compartment doors, a pump panel and deck gun behind the cab,
/// hose in the bed, an extension ladder on top and warning lights that
/// flash.
///
/// Units are metres. The origin is on the ground midway between the axles;
/// +z is forward, +y up and +x the left side. The truck is built from
/// side-view outlines given width (it is boxy), with every part that sits on
/// a panel standing a few millimetres proud of it.
library;

import 'dart:math' as math;

import 'package:flutter3d/flutter3d.dart';

import 'loft.dart';
import 'shapes.dart';
import 'vehicle.dart';

const double _frontAxle = 2.7, _rearAxle = -2.7;
const double _r = 0.52, _tyreWidth = 0.3;
const double _half = 1.25; // half width of the cab and body
const double _cabFront = 3.7, _cabRear = 1.0, _cabRoof = 3.02;
const double _bodyFront = 0.4, _bodyRear = -4.6, _bodyTop = 2.6;
const double _archR = 0.6; // wheel arch radius

final Vector4 _red = rgb(0.62, 0.03, 0.035);
final Vector4 _white = rgb(0.94, 0.94, 0.93);
final Vector4 _gold = rgb(0.95, 0.72, 0.18);
final Vector4 _yellow = rgb(1, 0.82, 0.05);
final Vector4 _black = rgb(0.03, 0.03, 0.035);
final Vector4 _steel = rgb(0.7, 0.71, 0.73);

class FireTruck extends Vehicle {
  FireTruck(super.scene, {Vector4? paint}) : paint = paint ?? _red;

  final Vector4 paint;

  @override
  String get name => 'Fire engine';

  @override
  String get blurb => 'Custom-cab pumper · 1,500 gpm pump · 500 gal tank';

  @override
  Vector3 get focus => Vector3(0, 1.5, 0);

  @override
  double get viewDistance => 23;

  @override
  Vector3 get noseView => Vector3(0, 1.5, 3.6);

  @override
  Vector3 get tailView => Vector3(0, 1.5, -4.4);

  final Surface _paint = Surface(specular: 0.9, shininess: 110, reflectivity: 0.35);

  // Warning lights in two banks that alternate, and white strobes.
  final Surface _flashA = Surface(specular: 0.7, shininess: 60, depthBias: -0.3);
  final Surface _flashB = Surface(specular: 0.7, shininess: 60, depthBias: -0.3);
  final Surface _strobe = Surface(specular: 0.7, shininess: 60, depthBias: -0.3);
  final MeshBuilder _lightsA = MeshBuilder()..color = rgb(1, 0.06, 0.05);
  final MeshBuilder _lightsB = MeshBuilder()..color = rgb(1, 0.06, 0.05);
  final MeshBuilder _lightsW = MeshBuilder()..color = rgb(1, 1, 1);
  bool _lightsOn = true;
  double _clock = 0;

  @override
  void buildBody() {
    final p = Parts(paint);
    _cab(p);
    _cabFrontDetail(p);
    _pumpHouse(p);
    _body(p);
    _compartments(p);
    _top(p);
    _rear(p);
    _chassis(p);
    addParts(p, _paint);
    scene.add(_lightsA.build(), parent: body, surface: _flashA);
    scene.add(_lightsB.build(), parent: body, surface: _flashB);
    scene.add(_lightsW.build(), parent: body, surface: _strobe);
    addWheels(
      _truckWheel(),
      radius: _r,
      track: 1.05,
      frontZ: _frontAxle,
      rearZ: _rearAxle,
      rearInner: 0.74,
    );
  }

  /// The arch over a wheel at [z], as points from its back foot over the
  /// top to its front foot, at height [floor].
  List<Vector2> _arch(double z, double floor) {
    final a0 = math.asin(((floor - _r) / _archR).clamp(-1.0, 1.0));
    return <Vector2>[
      for (int k = 0; k <= 16; k++)
        () {
          final a = math.pi - a0 - (math.pi - 2 * a0) * k / 16;
          return Vector2(z + _archR * math.cos(a), _r + _archR * math.sin(a));
        }(),
    ];
  }

  // ------------------------------------------------------------------ cab

  void _cab(Parts p) {
    // Red below the window line, white above: two side-view outlines
    // given the cab's width, meeting at y = 2.0.
    const sill = 0.62, split = 2.0;
    final lower = filletOutline(<Vector2>[
      Vector2(_cabRear, sill),
      ..._arch(_frontAxle, sill),
      Vector2(_cabFront, sill),
      Vector2(_cabFront + 0.02, split),
      Vector2(_cabRear, split),
    ], 0.0, radii: <double>[0, for (int k = 0; k < 17; k++) 0, 0.08, 0, 0]);
    sideExtrude(p.paint, lower, _half * 2, bevel: 0.02);
    final upper = filletOutline(<Vector2>[
      Vector2(_cabRear, split),
      Vector2(_cabFront + 0.02, split),
      Vector2(_cabFront - 0.08, _cabRoof - 0.1),
      Vector2(_cabFront - 0.2, _cabRoof),
      Vector2(_cabRear, _cabRoof),
    ], 0.0, radii: <double>[0, 0, 0.1, 0.12, 0.06]);
    sideExtrude(p.paint, upper, _half * 2, bevel: 0.02, color: _white);

    // The windshield on the raked front face: a black frame, the glass in
    // front of it and a centre post.
    final rake = math.atan2(0.1, _cabRoof - 0.1 - split);
    Matrix4 onFace(double y) {
      final z = _cabFront + 0.02 - (y - split) * math.tan(rake);
      return Matrix4.translationValues(0, y, z)..rotateX(-rake);
    }

    p.dark.withTransform(onFace(2.47), () => p.dark.box(Vector3(0, 0, 0.004), Vector3(2.3, 0.8, 0.01)));
    p.glass.withTransform(onFace(2.47), () => p.glass.box(Vector3(0, 0, 0.012), Vector3(2.2, 0.7, 0.01)));
    p.dark.withTransform(onFace(2.47), () => p.dark.box(Vector3(0, 0, 0.02), Vector3(0.06, 0.7, 0.01)));

    for (final side in <double>[1, -1]) {
      final x = side * _half;
      // Side glass in a black frame: the front door's and the crew door's.
      for (final (z0, z1) in <(double, double)>[(2.25, 3.45), (1.18, 1.97)]) {
        p.dark.box(Vector3(x + side * 0.004, 2.42, (z0 + z1) / 2), Vector3(0.012, 0.8, z1 - z0 + 0.08));
        p.glass.box(Vector3(x + side * 0.011, 2.42, (z0 + z1) / 2), Vector3(0.01, 0.72, z1 - z0));
      }
      // Door gaps: the front door (above the wheel) and the crew door.
      void gap(double z0, double y0, double z1, double y1) {
        final c = Vector3(x + side * 0.003, (y0 + y1) / 2, (z0 + z1) / 2);
        p.dark.box(c, Vector3(0.008, (y1 - y0).abs() + 0.008, (z1 - z0).abs() + 0.008));
      }

      for (final (z0, z1, y0) in <(double, double, double)>[(2.15, 3.55, 1.2), (1.08, 2.05, 0.7)]) {
        gap(z0, y0, z0, 2.92);
        gap(z1, y0, z1, 2.92);
        gap(z0, 2.92, z1, 2.92);
        gap(z0, y0, z1, y0);
        // A chrome grab handle beside each door and a door handle.
        p.chrome.box(Vector3(x + side * 0.03, 1.9, z1 + 0.08), Vector3(0.03, 0.6, 0.03));
        p.chrome.box(Vector3(x + side * 0.012, 1.75, z0 + 0.18), Vector3(0.02, 0.04, 0.16));
      }
      // Steps below the crew door.
      for (final y in <double>[0.42, 0.68]) {
        p.chrome.box(Vector3(x - side * 0.05, y, 1.57), Vector3(0.24, 0.04, 0.9), color: _steel);
      }
      // A gold reflective stripe along the cab below the windows.
      p.paintDecal.box(Vector3(x + side * 0.004, 1.55, (_cabRear + _cabFront) / 2), Vector3(0.008, 0.1, _cabFront - _cabRear - 0.04), color: _gold);
      // A black fender flare over the front wheel.
      _flare(p.dark, _frontAxle, sill, side, _black);
      // West-coast mirrors on arms by the windshield.
      tube(p.chrome, Vector3(x, 2.3, 3.5), Vector3(x + side * 0.28, 2.3, 3.62), 0.018);
      tube(p.chrome, Vector3(x, 1.9, 3.5), Vector3(x + side * 0.28, 2.0, 3.62), 0.018);
      p.dark.roundedBox(Vector3(x + side * 0.31, 2.15, 3.62), Vector3(0.06, 0.48, 0.24), 0.02, steps: 1);
      // Warning lights on the cab's sides, near the front corner.
      (side > 0 ? _lightsA : _lightsB).box(Vector3(x + side * 0.012, 2.75, 3.6), Vector3(0.02, 0.1, 0.16));
    }

    // The light bar across the roof's front, red lenses in two banks and
    // white in the middle, with a black base.
    p.dark.box(Vector3(0, _cabRoof + 0.025, 3.3), Vector3(2.1, 0.05, 0.3));
    for (int k = 0; k < 8; k++) {
      final x = -0.91 + k * 0.26;
      final b = k == 3 || k == 4 ? _lightsW : (k.isEven ? _lightsA : _lightsB);
      b.roundedBox(Vector3(x, _cabRoof + 0.11, 3.3), Vector3(0.24, 0.12, 0.26), 0.03, steps: 1);
    }
    // Air conditioner housing and antennas on the roof.
    p.paint.roundedBox(Vector3(0, _cabRoof + 0.08, 1.55), Vector3(1.2, 0.16, 0.8), 0.05, steps: 1, color: _white);
    for (final x in <double>[0.6, -0.6]) {
      tube(p.dark, Vector3(x, _cabRoof, 2.4), Vector3(x, _cabRoof + 0.5, 2.35), 0.006, segments: 6);
    }
  }

  /// A fender flare round the arch over the axle at [z] on [side]: a
  /// curved band a little out from the side.
  void _flare(MeshBuilder b, double z, double floor, double side, Vector4 color) {
    final inner = _arch(z, floor);
    final c = Vector2(z, _r);
    final ring = <Vector2>[
      for (final q in inner) c + (q - c) * ((_archR + 0.07) / _archR),
      for (final q in inner.reversed) q,
    ];
    sideExtrude(b, ring, 0.05, x: side * (_half - 0.005), color: color, bevel: 0.006);
  }

  void _cabFrontDetail(Parts p) {
    const z = _cabFront + 0.01;
    // A chrome grille between the headlamps, with black bars across it.
    p.chrome.box(Vector3(0, 1.35, z + 0.01), Vector3(1.0, 0.66, 0.02));
    for (int k = 0; k < 7; k++) {
      p.dark.box(Vector3(0, 1.08 + k * 0.09, z + 0.024), Vector3(0.92, 0.03, 0.01));
    }
    for (final side in <double>[1, -1]) {
      // Twin rectangular headlamps in chrome bezels, a turn signal below
      // and a red warning light above.
      p.chrome.box(Vector3(side * 0.86, 1.35, z + 0.01), Vector3(0.55, 0.24, 0.02));
      for (final x in <double>[0.74, 0.98]) {
        p.head.box(Vector3(side * x, 1.35, z + 0.024), Vector3(0.2, 0.15, 0.012));
      }
      p.amber.box(Vector3(side * 0.86, 1.12, z + 0.015), Vector3(0.3, 0.08, 0.012));
      (side > 0 ? _lightsA : _lightsB).roundedBox(Vector3(side * 0.9, 1.75, z + 0.03), Vector3(0.28, 0.14, 0.05), 0.02, steps: 1);
    }
    // The front bumper, with air horns and the siren speaker on it.
    p.chrome.roundedBox(Vector3(0, 0.72, _cabFront + 0.16), Vector3(2.5, 0.34, 0.3), 0.04, steps: 1);
    p.dark.box(Vector3(0, 0.72, _cabFront + 0.32), Vector3(0.4, 0.24, 0.02));
    for (final x in <double>[0.55, -0.55]) {
      p.chrome.cylinder(Vector3(x, 0.95, _cabFront + 0.2), 0.03, 0.3, axis: Vector3(0, 0, 1), radiusTop: 0.08, segments: 16);
    }
    // Red tow hooks.
    for (final x in <double>[0.9, -0.9]) {
      p.paint.box(Vector3(x, 0.52, _cabFront + 0.2), Vector3(0.06, 0.12, 0.2));
    }
  }

  // ------------------------------------------------------- pump and body

  void _pumpHouse(Parts p) {
    // The pump house between cab and body: red, with a brushed panel of
    // gauges, discharges and the big intake on each side.
    final house = <Vector2>[
      Vector2(_bodyFront, 0.62),
      Vector2(_cabRear, 0.62),
      Vector2(_cabRear, 2.9),
      Vector2(_bodyFront, 2.9),
    ];
    sideExtrude(p.paint, house, _half * 2 - 0.02, bevel: 0.015);
    final colors = <Vector4>[rgb(0.8, 0.05, 0.05), rgb(0.1, 0.3, 0.8), _yellow, rgb(0.1, 0.6, 0.2)];
    for (final side in <double>[1, -1]) {
      final x = side * (_half - 0.01);
      p.chrome.box(Vector3(x + side * 0.006, 1.7, 0.7), Vector3(0.012, 1.9, 0.56), color: _steel);
      for (int k = 0; k < 3; k++) {
        final at = Vector3(x + side * 0.02, 2.3, 0.53 + k * 0.17);
        p.dark.cylinder(at, 0.06, 0.02, axis: Vector3(1, 0, 0), segments: 16);
        p.plastic.cylinder(at + Vector3(side * 0.012, 0, 0), 0.048, 0.006, axis: Vector3(1, 0, 0), segments: 16, color: _white);
      }
      for (int k = 0; k < 4; k++) {
        final at = Vector3(x + side * 0.07, k < 2 ? 1.85 : 1.5, k.isEven ? 0.58 : 0.82);
        p.chrome.cylinder(at, 0.045, 0.12, axis: Vector3(1, 0, 0), segments: 14);
        p.plastic.cylinder(at + Vector3(side * 0.07, 0, 0), 0.058, 0.03, axis: Vector3(1, 0, 0), segments: 14, color: colors[k]);
      }
      final intake = Vector3(x + side * 0.1, 1.0, 0.7);
      p.chrome.cylinder(intake, 0.12, 0.2, axis: Vector3(1, 0, 0), segments: 20);
      p.chrome.cylinder(intake + Vector3(side * 0.11, 0, 0), 0.15, 0.04, axis: Vector3(1, 0, 0), segments: 20, color: _steel);
    }
    // The deck gun on top: a riser, an elbow and a nozzle pointing ahead.
    p.dark.cylinder(Vector3(0, 2.95, 0.7), 0.16, 0.1, segments: 18);
    tube(p.chrome, Vector3(0, 2.95, 0.7), Vector3(0, 3.3, 0.7), 0.06);
    p.chrome.sphere(Vector3(0, 3.32, 0.7), 0.075, segments: 14, rings: 8);
    tube(p.chrome, Vector3(0, 3.32, 0.7), Vector3(0, 3.5, 1.15), 0.05);
    p.paint.cylinder(Vector3(0, 3.53, 1.23), 0.05, 0.16, axis: Vector3(0, 0.37, 0.93), radiusTop: 0.035, segments: 14);
  }

  void _body(Parts p) {
    const floor = 0.55;
    // The side view, with the rear wheel's arch cut out of its bottom edge.
    final outline = filletOutline(<Vector2>[
      Vector2(_bodyRear, floor),
      ..._arch(_rearAxle, floor),
      Vector2(_bodyFront, floor),
      Vector2(_bodyFront, _bodyTop),
      Vector2(_bodyRear, _bodyTop),
    ], 0.0, radii: <double>[0.05, for (int k = 0; k < 17; k++) 0, 0, 0, 0.05]);
    sideExtrude(p.paint, outline, _half * 2, bevel: 0.02);
    for (final side in <double>[1, -1]) {
      _flare(p.chrome, _rearAxle, floor, side, _steel);
      // A chrome rub rail along the bottom, either side of the arch.
      for (final (z0, z1) in <(double, double)>[(_bodyRear + 0.02, _rearAxle - _archR - 0.08), (_rearAxle + _archR + 0.08, _cabFront - 0.05)]) {
        p.chrome.box(Vector3(side * (_half + 0.01), 0.6, (z0 + z1) / 2), Vector3(0.03, 0.05, z1 - z0), color: _steel);
      }
    }
  }

  void _compartments(Parts p) {
    // Roll-up doors: a brushed panel with a slat line every 7 cm and a
    // lift bar along the bottom.
    void door(double side, double z0, double z1, double y0, double y1) {
      final x = side * _half;
      final zc = (z0 + z1) / 2, w = z1 - z0;
      p.chrome.box(Vector3(x + side * 0.006, (y0 + y1) / 2, zc), Vector3(0.012, y1 - y0, w), color: _steel);
      for (double y = y0 + 0.07; y < y1 - 0.03; y += 0.07) {
        p.dark.box(Vector3(x + side * 0.0135, y, zc), Vector3(0.003, 0.008, w - 0.02), color: rgb(0.3, 0.3, 0.32));
      }
      p.chrome.box(Vector3(x + side * 0.02, y0 + 0.08, zc), Vector3(0.025, 0.04, w - 0.1));
    }

    for (final side in <double>[1, -1]) {
      door(side, -0.9, 0.3, 0.72, 2.45);
      door(side, -2.0, -1.0, 0.72, 2.45);
      door(side, _rearAxle - 0.62, _rearAxle + 0.62, 1.34, 2.45);
      door(side, -4.5, -3.4, 0.72, 2.45);
      // Warning lights high on the body's front and rear corners.
      (side > 0 ? _lightsB : _lightsA).box(Vector3(side * (_half + 0.012), 2.52, 0.25), Vector3(0.02, 0.1, 0.16));
      (side > 0 ? _lightsA : _lightsB).box(Vector3(side * (_half + 0.012), 2.52, -4.45), Vector3(0.02, 0.1, 0.16));
    }
  }

  void _top(Parts p) {
    // Hose in the bed: three loads side by side, in different colours.
    for (final (x, c) in <(double, Vector4)>[(-0.95, _yellow), (-0.45, rgb(0.85, 0.12, 0.1)), (0.05, _white)]) {
      p.plastic.roundedBox(Vector3(x, _bodyTop + 0.09, -2.05), Vector3(0.46, 0.18, 4.9), 0.04, steps: 1, color: c);
    }
    // Top rails along both edges.
    for (final side in <double>[1, -1]) {
      p.chrome.box(Vector3(side * (_half - 0.03), _bodyTop + 0.08, -2.1), Vector3(0.05, 0.16, 5.0), color: _steel);
    }
    // An extension ladder (two sections) on brackets along the left side.
    for (final (y, shift) in <(double, double)>[(_bodyTop + 0.24, 0.0), (_bodyTop + 0.33, -0.35)]) {
      final z0 = -4.35 + shift, z1 = 0.05 + shift;
      for (final x in <double>[0.42, 1.1]) {
        beam(p.chrome, Vector3(x, y, z0), Vector3(x, y, z1), 0.035, 0.07, color: _steel);
      }
      for (double z = z0 + 0.15; z < z1 - 0.05; z += 0.3) {
        tube(p.chrome, Vector3(0.42, y, z), Vector3(1.1, y, z), 0.015, segments: 8, color: _steel);
      }
    }
    for (final z in <double>[-0.2, -3.9]) {
      p.dark.box(Vector3(0.76, _bodyTop + 0.12, z), Vector3(0.9, 0.06, 0.08));
    }
    // A hard suction hose on the right side of the top.
    tube(p.dark, Vector3(-1.1, _bodyTop + 0.3, -4.2), Vector3(-1.1, _bodyTop + 0.3, -0.6), 0.07, segments: 14);
  }

  void _rear(Parts p) {
    const z = _bodyRear;
    // A roll-up door in the middle of the back.
    p.chrome.box(Vector3(0, 1.6, z - 0.006), Vector3(1.2, 1.7, 0.012), color: _steel);
    for (double y = 0.82; y < 2.42; y += 0.07) {
      p.dark.box(Vector3(0, y, z - 0.0135), Vector3(1.18, 0.008, 0.003), color: rgb(0.3, 0.3, 0.32));
    }
    // Chevron panels either side: red and yellow diagonal stripes that
    // fill the panel edge to edge, each a thin plate on the back.
    for (final side in <double>[1, -1]) {
      final x0 = side > 0 ? 0.65 : -1.0, x1 = side > 0 ? 1.0 : -0.65;
      for (int k = -6; k < 12; k++) {
        final y = 0.6 + k * 0.16;
        // A stripe leaning outward and up, clipped to the panel.
        var s = <Vector2>[
          Vector2(-1.2, y - side * 0.4),
          Vector2(1.2, y + side * 0.4),
          Vector2(1.2, y + side * 0.4 + 0.16),
          Vector2(-1.2, y - side * 0.4 + 0.16),
        ];
        s = clipY(clipY(s, 2.2), 0.75, above: true);
        s = clipX(clipX(s, x1), x0, above: true);
        if (s.length < 3) continue;
        p.paintDecal.withTransform(Matrix4.translationValues(0, 0, z - 0.004), () {
          p.paintDecal.extrude(s, 0.008, color: k.isEven ? _yellow : _red);
        });
      }
      // Tail lamps stacked at the corner: stop, turn and reverse, and a
      // warning light up high.
      final x = side * 1.1;
      p.tail.box(Vector3(x, 1.18, z - 0.01), Vector3(0.18, 0.16, 0.02));
      p.amber.box(Vector3(x, 0.99, z - 0.01), Vector3(0.18, 0.16, 0.02));
      p.head.box(Vector3(x, 0.82, z - 0.01), Vector3(0.18, 0.12, 0.02));
      (side > 0 ? _lightsA : _lightsB).roundedBox(Vector3(x, 2.4, z - 0.02), Vector3(0.18, 0.18, 0.04), 0.02, steps: 1);
      // Grab rails up the rear corners.
      tube(p.chrome, Vector3(side * 1.18, 1.0, z - 0.08), Vector3(side * 1.18, 2.3, z - 0.08), 0.018);
    }
    // The tailboard step.
    p.chrome.box(Vector3(0, 0.55, z - 0.16), Vector3(2.4, 0.06, 0.32), color: _steel);
  }

  void _chassis(Parts p) {
    // Frame rails, axle housings and a fuel tank under it all.
    for (final x in <double>[0.45, -0.45]) {
      p.dark.box(Vector3(x, 0.55, -0.3), Vector3(0.1, 0.25, 8.0));
    }
    for (final z in <double>[_frontAxle, _rearAxle]) {
      tube(p.dark, Vector3(-0.95, _r, z), Vector3(0.95, _r, z), 0.08);
    }
    p.dark.sphere(Vector3(0, _r, _rearAxle), 0.2, segments: 14, rings: 8);
    p.chrome.cylinder(Vector3(-0.8, 0.6, -1.0), 0.22, 0.9, axis: Vector3(0, 0, 1), segments: 18, color: _steel);
  }

  /// A truck wheel: a big tyre on a polished aluminium disc with hand
  /// holes, lug nuts and a hub; axle along x, outer face toward +x.
  Mesh _truckWheel() {
    final b = MeshBuilder();
    const hw = _tyreWidth / 2, rr = 0.29;
    b.withTransform(Matrix4.rotationZ(-math.pi / 2), () {
      b.lathe(
        <Vector2>[
          Vector2(rr - 0.005, -hw + 0.01),
          Vector2(rr + 0.03, -hw),
          Vector2(_r - 0.06, -hw - 0.006),
          Vector2(_r - 0.02, -hw + 0.02),
          Vector2(_r, -hw + 0.06),
          Vector2(_r, hw - 0.06),
          Vector2(_r - 0.02, hw - 0.02),
          Vector2(_r - 0.06, hw + 0.006),
          Vector2(rr + 0.03, hw),
          Vector2(rr - 0.005, hw - 0.01),
        ],
        segments: 40,
        color: rgb(0.04, 0.04, 0.045),
      );
    });
    final polish = rgb(0.78, 0.79, 0.8);
    b.cylinder(Vector3(0, 0, 0), rr - 0.004, _tyreWidth - 0.02, axis: Vector3(1, 0, 0), segments: 32, color: rgb(0.5, 0.5, 0.52));
    b.cylinder(Vector3(hw - 0.03, 0, 0), rr - 0.01, 0.02, axis: Vector3(1, 0, 0), segments: 32, color: polish);
    for (int k = 0; k < 8; k++) {
      final a = 2 * math.pi * (k + 0.5) / 8;
      b.cylinder(Vector3(hw - 0.018, math.cos(a) * 0.21, math.sin(a) * 0.21), 0.035, 0.01, axis: Vector3(1, 0, 0), segments: 10, color: rgb(0.05, 0.05, 0.055));
    }
    b.cylinder(Vector3(hw - 0.0, 0, 0), 0.13, 0.04, axis: Vector3(1, 0, 0), segments: 20, color: polish);
    for (int k = 0; k < 10; k++) {
      final a = 2 * math.pi * k / 10;
      b.cylinder(Vector3(hw + 0.03, math.cos(a) * 0.1, math.sin(a) * 0.1), 0.014, 0.03, axis: Vector3(1, 0, 0), segments: 6, color: polish);
    }
    b.cylinder(Vector3(hw + 0.05, 0, 0), 0.07, 0.08, axis: Vector3(1, 0, 0), radiusTop: 0.03, segments: 16, color: polish);
    return b.build();
  }

  @override
  void tick(double dt) {
    _clock += dt;
    _flash();
  }

  void _flash() {
    if (!_lightsOn) {
      _flashA.emissive = 0.08;
      _flashB.emissive = 0.08;
      _strobe.emissive = 0.05;
      return;
    }
    // The banks swap about two and a half times a second; the white
    // strobes double-flash.
    final phase = (_clock * 2.5) % 1.0;
    _flashA.emissive = phase < 0.5 ? 1.0 : 0.1;
    _flashB.emissive = phase < 0.5 ? 0.1 : 1.0;
    final s = (_clock * 2.5) % 2.0;
    _strobe.emissive = (s < 0.12 || (s > 0.25 && s < 0.37)) ? 1.0 : 0.08;
  }

  @override
  void setLights({bool? headlights, bool? brake}) {
    super.setLights(headlights: headlights, brake: brake);
    if (headlights == null) return;
    _lightsOn = headlights;
    _flash();
  }
}
