/// A 2025 Cadillac Escalade in matte black, modelled in code.
///
/// The refreshed full-size SUV: 5.38 m long, 2.06 m wide, 1.94 m tall on a
/// 3.07 m wheelbase and 24" wheels. It is built big and square: a tall
/// flat hood, a huge mesh grille flush with the hood line, vertical lamps at
/// the front corners, running boards, a high level beltline, a roof that
/// rounds off at the back, and tall tail lamps running up the D-pillars.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

import 'package:flutter3d_engine/modeling.dart';

const double _wheelbase = 3.071;
const double _axle = _wheelbase / 2;
const double _r = 0.435, _tyreWidth = 0.285, _track = 0.875;
const double _noseZ = 2.535, _tailZ = -2.7;

/// Matte black: little specular, no reflection.
final Vector4 escaladeMatteBlack = rgb(0.12, 0.12, 0.125);

class Escalade extends Vehicle {
  Escalade(super.scene, {Vector4? paint}) : paint = paint ?? escaladeMatteBlack;

  final Vector4 paint;

  @override
  String get name => '2025 Cadillac Escalade';

  @override
  String get blurb => 'Matte black · 6.2 V8 · 24" wheels';

  @override
  Vector3 get focus => Vector3(0, 1.0, 0);

  @override
  double get viewDistance => 11.6;

  late final Hull shape = Hull(
    noseZ: _noseZ,
    tailZ: _tailZ,
    halfWidth: keyed(<List<double>>[
      // The front corners are chamfered back, so the grille stands proud in
      // the middle and the lamps sit on the angled corners.
      <double>[_noseZ, 0.74],
      <double>[2.49, 0.87],
      <double>[2.43, 0.96],
      <double>[2.32, 1.01],
      <double>[2.2, 1.04],
      <double>[_axle, 1.045],
      <double>[-_axle, 1.045],
      <double>[-2.42, 1.03],
      <double>[-2.61, 0.99],
      <double>[_tailZ, 0.93],
    ]),
    sill: (z) {
      if (z > 2.2) return 0.45 + (z - 2.2) * 0.15;
      if (z < -2.3) return 0.45 + (-2.3 - z) * 0.25;
      return 0.45;
    },
    shoulder: keyed(<List<double>>[
      <double>[_noseZ, 1.18],
      <double>[2.3, 1.21],
      <double>[_axle, 1.23],
      <double>[_tailZ, 1.25],
    ]),
    belt: keyed(<List<double>>[
      <double>[_noseZ, 1.33],
      <double>[2.46, 1.37],
      <double>[2.4, 1.39],
      <double>[1.9, 1.41],
      <double>[1.3, 1.42],
      <double>[0.0, 1.425],
      <double>[_tailZ, 1.43],
    ]),
    // A long, nearly level hood; behind the cowl the deck drops well under
    // the window line so it never cuts through the windshield's foot.
    top: keyed(<List<double>>[
      // The hood crowns in the middle, with a rounded leading edge.
      <double>[_noseZ, 1.37],
      <double>[2.47, 1.42],
      <double>[2.4, 1.44],
      <double>[2.0, 1.46],
      <double>[1.6, 1.465],
      <double>[1.45, 1.45],
      <double>[1.3, 1.37],
      <double>[0.0, 1.36],
      <double>[_tailZ, 1.37],
    ]),
    arches: <Arch>[
      (z: _axle, radius: _r, inner: _track - _tyreWidth / 2 - 0.06),
      (z: -_axle, radius: _r, inner: _track - _tyreWidth / 2 - 0.06),
    ],
    archGap: 0.07,
    wellInner: 0.66,
    shoulderSoft: 0.05,
  );

  static const double _wsTop = 0.7;

  late final Greenhouse cabin = Greenhouse(
    body: shape,
    frontZ: 1.25,
    rearZ: -2.66,
    roof: keyed(<List<double>>[
      // A more upright windshield, straight from the cowl to the header.
      <double>[1.25, 1.42],
      <double>[1.1125, 1.54],
      <double>[0.975, 1.66],
      <double>[0.8375, 1.78],
      <double>[_wsTop, 1.9],
      <double>[0.5, 1.93],
      <double>[0.0, 1.94],
      <double>[-1.5, 1.942],
      // The roof rounds off over the tailgate.
      <double>[-2.28, 1.935],
      <double>[-2.47, 1.9],
      <double>[-2.6, 1.83],
      <double>[-2.66, 1.75],
    ]),
    baseHalf: keyed(<List<double>>[
      <double>[1.25, 0.97],
      <double>[0.8, 0.99],
      <double>[0.0, 0.995],
      <double>[-2.28, 0.99],
      <double>[-2.66, 0.93],
    ]),
    topHalf: keyed(<List<double>>[
      <double>[1.25, 0.9],
      <double>[0.5, 0.9],
      <double>[0.0, 0.92],
      <double>[-2.28, 0.91],
      <double>[-2.66, 0.82],
    ]),
    corner: 0.09,
  );

  final Surface _paint = Surface(specular: 0.16, shininess: 6);

  @override
  void buildBody() {
    final p = Parts(paint);
    _lowerBody(p);
    _cabin(p);
    _front(p);
    _rear(p);
    _sides(p);
    addParts(p, _paint);
    addWheels(
      wheelMesh(
        radius: _r,
        width: _tyreWidth,
        rimRadius: 0.3048,
        spokes: 6,
        split: true,
        spokeWidth: 0.028,
        rim: rgb(0.12, 0.12, 0.13),
        face: rgb(0.34, 0.35, 0.37),
        pocket: rgb(0.03, 0.03, 0.035),
        caliper: rgb(0.6, 0.08, 0.06),
      ),
      radius: _r,
      track: _track,
      frontZ: _axle,
      rearZ: -_axle,
    );
  }

  void _lowerBody(Parts p) {
    final stations = stationsBetween(
      _tailZ,
      _noseZ,
      0.05,
      extra: <double>[...shape.archStations(), 2.525, 2.51, 2.49, 2.465, 2.435, 2.4, 2.36],
    );
    loftMirrored(
      stations,
      shape.section,
      (z, s, c) {
        if (s < 0.2) return (p.plastic, rgb(0.04, 0.04, 0.045));
        if (c.y < 0.52) return (p.plastic, null);
        // The deck under the cabin, seen through the glass.
        if (z < 1.23 && z > -2.64 && c.x.abs() < cabin.baseHalf(z) - 0.02 && s > 0.75) {
          return (p.plastic, rgb(0.07, 0.065, 0.06));
        }
        return (p.paint, null);
      },
      capStart: (p.paint, null),
      capEnd: (p.paint, null),
    );
  }

  void _cabin(Parts p) {
    final stations = stationsBetween(
      cabin.rearZ,
      cabin.frontZ,
      0.04,
      extra: <double>[_wsTop, 1.14, -0.05, 0.09, -1.28, -1.18, -2.2],
    );
    final black = rgb(0.02, 0.02, 0.025);
    loftOpen(stations, cabin.section, (z, s, c) {
      final row = cabin.row(s);
      // The windshield's foot: one dark band across the whole cowl.
      if (z > 1.14) return (p.plastic, rgb(0.05, 0.05, 0.055));
      if (row < 0.6) return (p.gloss, black); // window seal
      if (z > _wsTop) {
        if (row > 8.5) return z > 1.14 ? (p.plastic, null) : (p.glass, null);
        if (row > 5) return (p.gloss, black);
        return (p.glass, null);
      }
      if (row > 7) return (p.paint, null); // roof
      if (row > 5) return (p.gloss, black);
      // B and C pillars blacked out; the D pillar in body colour.
      if ((z > -0.05 && z < 0.09) || (z > -1.28 && z < -1.18)) return (p.gloss, black);
      if (z < -2.2) return (p.paint, null);
      return (p.glass, null);
    }, outwardFrom: Vector3(0, 1.4, 0));

    // The back of the cabin: dark glass between body-colour D pillars,
    // with the tail lamps running up the pillars' edges.
    final rear = cabin.rearOutline();
    (Vector3, Vector3) onBack(Vector2 q, [double lift = 0]) =>
        (Vector3(q.x, q.y, cabin.rearZ - lift), Vector3(0, 0, -1));
    const g = 0.74;
    decal(p.paintDecal, clipX(rear, g, above: true), onBack, maxEdge: 0.1);
    decal(p.paintDecal, clipX(rear, -g), onBack, maxEdge: 0.1);
    decal(
      p.gloss,
      clipY(clipX(clipX(rear, g), -g, above: true), cabin.base(cabin.rearZ) + 0.05, above: true),
      onBack,
      maxEdge: 0.1,
      color: rgb(0.03, 0.035, 0.045),
    );
    final t = cabin.roof(cabin.rearZ);
    p.paint.roundedBox(Vector3(0, t - 0.02, cabin.rearZ - 0.05), Vector3(1.5, 0.05, 0.14), 0.02, steps: 1);
    final lb = cabin.base(cabin.rearZ) + 0.03, lt = t - 0.06;
    for (final side in <double>[1, -1]) {
      p.tail.box(Vector3(side * 0.79, (lb + lt) / 2, cabin.rearZ - 0.01), Vector3(0.05, lt - lb, 0.01));
    }

    // Roof rails.
    for (final x in <double>[0.72, -0.72]) {
      p.plastic.roundedBox(Vector3(x, 1.985, -0.98), Vector3(0.045, 0.04, 2.55), 0.014, steps: 1);
      for (final z in <double>[0.25, -2.2]) {
        p.plastic.box(Vector3(x, 1.96, z), Vector3(0.055, 0.05, 0.16));
      }
    }

    // A black cowl panel lying along the windshield's foot, over the
    // strip where the glass meets the hood.
    const c0 = 1.15, c1 = 1.34;
    final y0 = cabin.roof(c0) + 0.015, y1 = math.max(cabin.roof(c1), shape.top(c1)) + 0.012;
    final along = Vector3(0, y1 - y0, c1 - c0);
    p.dark.withTransform(
      Matrix4.translationValues(0, (y0 + y1) / 2, (c0 + c1) / 2)..rotateX(-math.atan2(along.y, along.z)),
      () {
        p.dark.box(Vector3.zero(), Vector3(1.72, 0.012, along.length + 0.04), color: rgb(0.04, 0.04, 0.045));
      },
    );

    // Seats and headrests through the glass, and the dash.
    final hide = rgb(0.1, 0.085, 0.075);
    for (final (z, xs) in <(double, List<double>)>[
      (0.3, <double>[0.45, -0.45]),
      (-0.75, <double>[0.45, -0.45]),
      (-1.8, <double>[0.48, 0, -0.48]),
    ]) {
      for (final x in xs) {
        p.plastic.box(Vector3(x, 1.54, z), Vector3(0.5, 0.28, 0.1), color: hide);
        p.plastic.box(Vector3(x, 1.75, z - 0.02), Vector3(0.26, 0.14, 0.09), color: hide);
      }
    }
    p.plastic.box(Vector3(0, 1.46, 0.86), Vector3(1.7, 0.1, 0.26), color: rgb(0.05, 0.05, 0.055));
  }

  void _front(Parts p) {
    final face = mirroredOutline(shape.section(_noseZ));
    // The grille: a tall black mesh filling the front face up to the hood
    // line, in a thin dark-chrome frame.
    const gt = 1.31, gb = 0.8;
    decal(p.dark, <Vector2>[
      Vector2(-0.58, gb),
      Vector2(0.58, gb),
      Vector2(0.64, gt),
      Vector2(-0.64, gt),
    ], shape.onNose);
    for (int row = 0; row < 10; row++) {
      final y = gb + 0.04 + row * 0.05;
      for (int k = -8; k <= 8; k++) {
        final x = k * 0.07 + (row.isOdd ? 0.035 : 0);
        if (x.abs() > 0.53 + (y - gb) * 0.1) continue;
        p.chrome.box(Vector3(x, y, _noseZ + 0.006), Vector3(0.05, 0.026, 0.004), color: rgb(0.2, 0.2, 0.21));
      }
    }
    final frame = rgb(0.3, 0.31, 0.33);
    p.chrome.box(Vector3(0, gt + 0.008, _noseZ + 0.006), Vector3(1.3, 0.014, 0.006), color: frame);
    p.chrome.box(Vector3(0, gb - 0.008, _noseZ + 0.006), Vector3(1.18, 0.014, 0.006), color: frame);
    for (final side in <double>[1, -1]) {
      p.chrome.withTransform(
        Matrix4.translationValues(side * 0.612, (gt + gb) / 2, _noseZ + 0.006)..rotateZ(side * 0.118),
        () {
          p.chrome.box(Vector3.zero(), Vector3(0.014, gt - gb + 0.03, 0.006), color: frame);
        },
      );
    }

    // Lamps on the chamfered corners: a black housing, three vertical light
    // pipes, a slim lamp along the top and an amber signal.
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q, double lift) => shape.onSide(q.x, q.y, side, lift);
      decal(
        p.gloss,
        <Vector2>[Vector2(2.533, 0.86), Vector2(2.533, 1.32), Vector2(2.34, 1.37), Vector2(2.38, 0.9)],
        (q) => on(q, 0.004),
        maxEdge: 0.02,
      );
      for (final z in <double>[2.51, 2.47, 2.43]) {
        decal(
          p.head,
          <Vector2>[
            Vector2(z, 0.93 + (2.51 - z) * 0.3),
            Vector2(z, 1.29),
            Vector2(z - 0.012, 1.29),
            Vector2(z - 0.012, 0.93 + (2.51 - z) * 0.3),
          ],
          (q) => on(q, 0.008),
          maxEdge: 0.02,
        );
      }
      decal(
        p.head,
        <Vector2>[Vector2(2.525, 1.3), Vector2(2.525, 1.315), Vector2(2.37, 1.35), Vector2(2.37, 1.335)],
        (q) => on(q, 0.008),
        maxEdge: 0.02,
      );
      decal(
        p.amber,
        <Vector2>[Vector2(2.4, 0.95), Vector2(2.4, 1.08), Vector2(2.385, 1.08), Vector2(2.385, 0.95)],
        (q) => on(q, 0.008),
        maxEdge: 0.02,
      );
    }

    // Lower bumper: a wide black intake with slats, black plastic below.
    decal(p.dark, <Vector2>[
      Vector2(-0.66, 0.51),
      Vector2(0.66, 0.51),
      Vector2(0.62, 0.72),
      Vector2(-0.62, 0.72),
    ], shape.onNose);
    for (int k = 1; k <= 3; k++) {
      p.chrome.box(Vector3(0, 0.51 + k * 0.052, _noseZ + 0.006), Vector3(1.2, 0.01, 0.004), color: rgb(0.2, 0.2, 0.21));
    }
    decal(p.dark, clipY(face, 0.51), (q) => shape.onNose(q, 0.002), color: rgb(0.05, 0.05, 0.055));
  }

  void _rear(Parts p) {
    final face = mirroredOutline(shape.section(_tailZ));
    for (final side in <double>[1, -1]) {
      // Tail lamps continue down the tailgate's edges.
      p.tail.box(Vector3(side * 0.84, 1.2, _tailZ - 0.008), Vector3(0.05, 0.42, 0.006));
      p.head.box(Vector3(side * 0.84, 1.05, _tailZ - 0.01), Vector3(0.035, 0.07, 0.006));
      // Exhaust tips.
      p.chrome.box(Vector3(side * 0.58, 0.62, _tailZ + 0.0), Vector3(0.2, 0.07, 0.06), color: rgb(0.32, 0.33, 0.35));
      p.dark.box(Vector3(side * 0.58, 0.62, _tailZ - 0.032), Vector3(0.17, 0.045, 0.004));
    }
    // Dark-chrome bar across the tailgate, plate recess, black bumper.
    p.chrome.box(Vector3(0, 1.32, _tailZ - 0.008), Vector3(1.44, 0.03, 0.006), color: rgb(0.3, 0.31, 0.33));
    decal(p.dark, <Vector2>[
      Vector2(0.28, 0.88),
      Vector2(-0.28, 0.88),
      Vector2(-0.28, 1.06),
      Vector2(0.28, 1.06),
    ], shape.onTail);
    p.chrome.box(Vector3(0, 0.97, _tailZ - 0.012), Vector3(0.48, 0.12, 0.004), color: rgb(0.88, 0.88, 0.86));
    decal(p.dark, clipY(face, 0.72), (q) => shape.onTail(q, 0.002), color: rgb(0.05, 0.05, 0.055));
  }

  void _sides(Parts p) {
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q, [double lift = 0.003]) => shape.onSide(q.x, q.y, side, lift);
      // Panel gaps: the front door, and the rear door's front and back.
      for (final z in <double>[1.0, -0.02, -1.2]) {
        decal(
          p.dark,
          <Vector2>[Vector2(z, 0.54), Vector2(z, 1.41), Vector2(z - 0.006, 1.41), Vector2(z - 0.006, 0.54)],
          on,
          maxEdge: 0.04,
        );
      }
      // Door handles, dark chrome.
      for (final z in <double>[0.12, -1.1]) {
        p.chrome.withTransform(Matrix4.translationValues(side * 1.045, 1.3, z), () {
          p.chrome.roundedBox(Vector3.zero(), Vector3(0.03, 0.035, 0.22), 0.012, steps: 1, color: rgb(0.3, 0.31, 0.33));
        });
      }
      // Running board between the wheels.
      p.plastic.roundedBox(Vector3(side * 0.97, 0.42, 0), Vector3(0.26, 0.05, 1.98), 0.015, steps: 1);
      for (final z in <double>[0.7, -0.7]) {
        p.plastic.box(Vector3(side * 0.82, 0.44, z), Vector3(0.12, 0.05, 0.08));
      }
      // Mirror: a body-colour cap on a black stalk, a turn repeater.
      p.plastic.box(Vector3(side * 1.0, 1.49, 1.08), Vector3(0.12, 0.06, 0.13));
      p.paint.withTransform(Matrix4.translationValues(side * 1.1, 1.54, 1.04), () {
        p.paint.roundedBox(Vector3.zero(), Vector3(0.16, 0.16, 0.24), 0.05, steps: 2);
      });
      p.amber.box(Vector3(side * 1.13, 1.5, 0.96), Vector3(0.1, 0.014, 0.07));
    }
  }
}
