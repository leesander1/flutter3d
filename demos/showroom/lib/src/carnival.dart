/// A 2026 Kia Carnival in Snow White Pearl, modelled in code.
///
/// The facelifted fourth-generation minivan: 5.16 m long, 2.0 m wide,
/// 1.78 m tall on a 3.09 m wheelbase and 19" wheels. It has a blacked-out
/// floating roof, a silver D-pillar garnish, sliding side doors, tall
/// corner headlamps beside a wide grille, and a full-width tail lamp bar.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

import 'package:flutter3d_engine/modeling.dart';

const double _wheelbase = 3.09;
const double _axle = _wheelbase / 2;
const double _r = 0.38, _tyreWidth = 0.245, _track = 0.86;
const double _noseZ = 2.33, _tailZ = -2.63;

/// Snow White Pearl.
final Vector4 carnivalWhite = rgb(0.93, 0.93, 0.915);

class Carnival extends Vehicle {
  Carnival(super.scene, {Vector4? paint}) : paint = paint ?? carnivalWhite;

  final Vector4 paint;

  @override
  String get name => '2026 Kia Carnival';

  @override
  String get blurb => 'Snow White Pearl · 3.5 V6 · 20" wheels';

  @override
  Vector3 get focus => Vector3(0, 0.85, 0);

  @override
  double get viewDistance => 10.5;

  late final Hull shape = Hull(
    noseZ: _noseZ,
    tailZ: _tailZ,
    halfWidth: keyed(<List<double>>[
      // The nose's corners round back over its last quarter metre, so the
      // front face is not a flat slab with sharp edges.
      <double>[_noseZ, 0.8],
      <double>[2.29, 0.885],
      <double>[2.23, 0.935],
      <double>[2.14, 0.965],
      <double>[2.0, 0.985],
      <double>[_axle, 0.997],
      <double>[-_axle, 0.997],
      <double>[-2.3, 0.985],
      <double>[-2.53, 0.94],
      <double>[_tailZ, 0.88],
    ]),
    sill: (z) {
      if (z > 1.95) return 0.29 + (z - 1.95) * 0.15;
      if (z < -2.25) return 0.29 + (-2.25 - z) * 0.3;
      return 0.29;
    },
    shoulder: keyed(<List<double>>[
      <double>[_noseZ, 0.9],
      <double>[2.1, 0.94],
      <double>[1.6, 0.96],
      <double>[-1.0, 0.99],
      <double>[_tailZ, 1.0],
    ]),
    // A short overhang and a tall, blunt nose; the hood climbs from it to
    // the windshield's foot near the front axle, and the beltline then runs
    // almost level.
    belt: keyed(<List<double>>[
      <double>[_noseZ, 1.03],
      <double>[2.0, 1.1],
      <double>[1.7, 1.15],
      <double>[1.4, 1.17],
      <double>[0.0, 1.18],
      <double>[-1.5, 1.2],
      <double>[-2.45, 1.215],
      <double>[_tailZ, 1.2],
    ]),
    top: keyed(<List<double>>[
      <double>[_noseZ, 1.04],
      <double>[2.0, 1.115],
      <double>[1.7, 1.16],
      <double>[1.45, 1.165],
      <double>[1.3, 1.155],
      <double>[0.0, 1.16],
      <double>[_tailZ, 1.18],
    ]),
    arches: <Arch>[
      (z: _axle, radius: _r, inner: _track - _tyreWidth / 2 - 0.06),
      (z: -_axle, radius: _r, inner: _track - _tyreWidth / 2 - 0.06),
    ],
    shoulderSoft: 0.04,
  );

  static const double _wsTop = 0.62;

  late final Greenhouse cabin = Greenhouse(
    body: shape,
    frontZ: 1.4,
    rearZ: -2.61,
    // A long, raked windshield from just behind the front wheel. At the
    // back the roof rounds over into a leaning rear window rather than
    // ending in a square cut.
    roof: keyed(<List<double>>[
      // A straight, flat windshield: evenly spaced keys on one line, so the
      // curve through them has no bow.
      <double>[1.4, 1.17],
      <double>[1.205, 1.3225],
      <double>[1.01, 1.475],
      <double>[0.815, 1.6275],
      <double>[_wsTop, 1.78],
      <double>[0.45, 1.794],
      <double>[0.0, 1.8],
      <double>[-0.3, 1.8],
      <double>[-1.5, 1.8],
      <double>[-2.1, 1.79],
      <double>[-2.3, 1.765],
      <double>[-2.42, 1.71],
      <double>[-2.51, 1.56],
      <double>[-2.58, 1.33],
      <double>[-2.61, 1.2],
    ]),
    baseHalf: keyed(<List<double>>[
      <double>[1.4, 0.86],
      <double>[0.8, 0.9],
      <double>[0.0, 0.915],
      <double>[-2.0, 0.915],
      <double>[-2.61, 0.85],
    ]),
    topHalf: keyed(<List<double>>[
      <double>[1.4, 0.8],
      <double>[0.5, 0.78],
      <double>[0.0, 0.8],
      <double>[-2.1, 0.79],
      <double>[-2.61, 0.7],
    ]),
    corner: 0.07,
  );

  final Surface _paint = Surface(specular: 0.85, shininess: 100, reflectivity: 0.38);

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
        rimRadius: 0.254,
        spokes: 5,
        split: true,
        spokeWidth: 0.03,
        rim: rgb(0.16, 0.16, 0.17),
        face: rgb(0.72, 0.73, 0.75),
        pocket: rgb(0.05, 0.05, 0.055),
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
      extra: <double>[...shape.archStations(), 2.32, 2.305, 2.29, 2.27, 2.245, 2.215, 2.18],
    );
    loftMirrored(
      stations,
      shape.section,
      (z, s, c) {
        if (s < 0.2) return (p.plastic, rgb(0.05, 0.05, 0.055));
        // A black sill garnish along the bottom, and bumpers' lower edges.
        if (c.y < 0.4) return (p.plastic, null);
        // The deck under the cabin, seen through the glass.
        if (z < 1.38 && z > -2.6 && c.x.abs() < cabin.baseHalf(z) - 0.02 && s > 0.75) {
          return (p.plastic, rgb(0.08, 0.075, 0.07));
        }
        return (p.paint, null);
      },
      capStart: (p.paint, null),
      capEnd: (p.paint, null),
    );
  }

  void _cabin(Parts p) {
    final stations = stationsBetween(cabin.rearZ, cabin.frontZ, 0.04, extra: <double>[_wsTop, 1.3, -0.08, 0.06, -2.3]);
    final black = rgb(0.025, 0.025, 0.03);
    loftOpen(stations, cabin.section, (z, s, c) {
      final row = cabin.row(s);
      // The windshield's foot: one dark band across the whole cowl.
      if (z > 1.3) return (p.plastic, rgb(0.05, 0.05, 0.055));
      if (row < 0.6) return (p.gloss, black); // window seal
      if (z > _wsTop) {
        // Windshield (black along the cowl), A-pillars, front side glass.
        if (row > 8.5) return z > 1.3 ? (p.plastic, null) : (p.glass, null);
        if (row > 5) return (p.gloss, black);
        return (p.glass, null);
      }
      // The rear window, curving down from the roof.
      if (z < -2.3) return row > 7 ? (p.gloss, rgb(0.03, 0.035, 0.045)) : (p.gloss, black);
      if (row > 7) return (p.paint, null); // roof
      // The floating roof: black from the window tops to the roof corner.
      if (row > 5) return (p.gloss, black);
      // B pillar (the D-pillar garnish is laid on below).
      if (z > -0.08 && z < 0.06) return (p.gloss, black);
      return (p.glass, null);
    }, outwardFrom: Vector3(0, 1.2, 0));

    // The silver garnish right behind the sliding door's glass, leaning
    // back at the top, with dark glass behind it to the tailgate.
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q, double lift) => cabin.onSide(q.x, q.y, side, lift);
      double lo(double z) => cabin.base(z) + 0.035;
      double hi(double z) => cabin.rowY(z, 5) - 0.01;
      const f0 = -1.1, f1 = -1.24, w = 0.2;
      decal(
        p.chrome,
        <Vector2>[Vector2(f0, lo(f0)), Vector2(f1, hi(f1)), Vector2(f1 - w, hi(f1 - w)), Vector2(f0 - w, lo(f0 - w))],
        (q) => on(q, 0.006),
        maxEdge: 0.02,
      );
      const r = -2.3;
      decal(
        p.gloss,
        <Vector2>[Vector2(f0 - w, lo(f0 - w)), Vector2(f1 - w, hi(f1 - w)), Vector2(r, hi(r)), Vector2(r, lo(r))],
        (q) => on(q, 0.004),
        maxEdge: 0.03,
        color: black,
      );
    }

    // A body-colour spoiler where the roof turns down, with the high
    // brake lamp under it.
    final t = cabin.roof(-2.3);
    p.paint.roundedBox(Vector3(0, t + 0.005, -2.36), Vector3(1.42, 0.04, 0.2), 0.018, steps: 1);
    p.tail.box(Vector3(0, t - 0.03, -2.44), Vector3(0.46, 0.012, 0.01));

    // A black cowl panel lying along the windshield's foot, over the strip
    // where the glass meets the hood.
    const c0 = 1.27, c1 = 1.5;
    final y0 = cabin.roof(c0) + 0.012, y1 = math.max(cabin.roof(c1), shape.top(c1)) + 0.01;
    final along = Vector3(0, y1 - y0, c1 - c0);
    p.dark.withTransform(
      Matrix4.translationValues(0, (y0 + y1) / 2, (c0 + c1) / 2)..rotateX(-math.atan2(along.y, along.z)),
      () => p.dark.box(Vector3.zero(), Vector3(1.6, 0.012, along.length + 0.04), color: rgb(0.04, 0.04, 0.045)),
    );

    // Roof rails.
    for (final x in <double>[0.66, -0.66]) {
      p.plastic.roundedBox(Vector3(x, 1.825, -0.9), Vector3(0.04, 0.035, 2.3), 0.012, steps: 1);
      for (final z in <double>[0.2, -2.0]) {
        p.plastic.box(Vector3(x, 1.805, z), Vector3(0.05, 0.04, 0.14));
      }
    }

    // Seats and headrests through the glass, and the dash.
    for (final (z, xs) in <(double, List<double>)>[
      (0.25, <double>[0.42, -0.42]),
      (-0.75, <double>[0.42, -0.42]),
      (-1.75, <double>[0.45, 0, -0.45]),
    ]) {
      for (final x in xs) {
        p.plastic.box(Vector3(x, 1.3, z), Vector3(0.46, 0.28, 0.1), color: rgb(0.11, 0.1, 0.095));
        p.plastic.box(Vector3(x, 1.5, z - 0.02), Vector3(0.24, 0.13, 0.09), color: rgb(0.11, 0.1, 0.095));
      }
    }
    p.plastic.box(Vector3(0, 1.22, 0.85), Vector3(1.6, 0.1, 0.3), color: rgb(0.06, 0.06, 0.065));
  }

  void _front(Parts p) {
    final face = mirroredOutline(shape.section(_noseZ));
    // A wide black grille with a chrome lattice.
    final grille = <Vector2>[Vector2(-0.6, 0.5), Vector2(0.6, 0.5), Vector2(0.64, 0.93), Vector2(-0.64, 0.93)];
    decal(p.dark, grille, shape.onNose);
    for (int row = 0; row < 7; row++) {
      final y = 0.54 + row * 0.058;
      for (int k = -6; k <= 6; k++) {
        final x = k * 0.1 + (row.isOdd ? 0.05 : 0);
        if (x.abs() > 0.56) continue;
        p.chrome.box(Vector3(x, y, _noseZ + 0.006), Vector3(0.06, 0.008, 0.004));
      }
    }
    // A chrome line across the top of the grille.
    p.chrome.box(Vector3(0, 0.95, _noseZ + 0.005), Vector3(1.24, 0.012, 0.006));
    // Lower bumper: a black intake.
    decal(p.dark, <Vector2>[
      Vector2(-0.55, 0.41),
      Vector2(0.55, 0.41),
      Vector2(0.6, 0.48),
      Vector2(-0.6, 0.48),
    ], shape.onNose);
    decal(p.dark, clipY(face, 0.4), (q) => shape.onNose(q, 0.002), color: rgb(0.06, 0.06, 0.065));

    // Tall corner headlamps: a black housing wrapping round the corner, a
    // vertical LED strip on its outer edge and four stacked lamp cells.
    for (final side in <double>[1, -1]) {
      decal(
        p.gloss,
        sided(<Vector2>[Vector2(0.67, 0.54), Vector2(0.79, 0.53), Vector2(0.78, 0.98), Vector2(0.69, 0.98)], side),
        shape.onNose,
      );
      decal(
        p.gloss,
        <Vector2>[Vector2(2.325, 0.53), Vector2(2.325, 0.99), Vector2(2.1, 1.04), Vector2(2.18, 0.66)],
        (q) => shape.onSide(q.x, q.y, side, 0.004),
        maxEdge: 0.02,
      );
      decal(
        p.head,
        <Vector2>[Vector2(2.24, 0.57), Vector2(2.25, 0.98), Vector2(2.14, 1.015), Vector2(2.22, 0.92)],
        (q) => shape.onSide(q.x, q.y, side, 0.008),
        maxEdge: 0.02,
      );
      for (int k = 0; k < 4; k++) {
        final y = 0.62 + k * 0.088;
        p.head.box(Vector3(side * 0.73, y, _noseZ + 0.008), Vector3(0.08, 0.05, 0.006));
      }
      p.amber.box(Vector3(side * 0.66, 0.45, _noseZ + 0.008), Vector3(0.1, 0.02, 0.006));
    }
  }

  void _rear(Parts p) {
    final face = mirroredOutline(shape.section(_tailZ));
    // Full-width lamp bar under the rear glass, joining tall corner lamps.
    decal(p.gloss, <Vector2>[
      Vector2(0.9, 1.06),
      Vector2(-0.9, 1.06),
      Vector2(-0.9, 1.14),
      Vector2(0.9, 1.14),
    ], shape.onTail);
    p.tail.box(Vector3(0, 1.1, _tailZ - 0.007), Vector3(1.56, 0.022, 0.006));
    for (final side in <double>[1, -1]) {
      decal(
        p.gloss,
        sided(<Vector2>[
          Vector2(0.88, 0.76),
          Vector2(0.72, 0.78),
          Vector2(0.72, 1.08),
          Vector2(0.88, 1.08),
        ], side).reversed.toList(),
        shape.onTail,
      );
      p.tail.box(Vector3(side * 0.84, 0.93, _tailZ - 0.008), Vector3(0.05, 0.28, 0.006));
      p.tail.box(Vector3(side * 0.77, 0.81, _tailZ - 0.008), Vector3(0.1, 0.02, 0.006));
      p.head.box(Vector3(side * 0.77, 0.88, _tailZ - 0.008), Vector3(0.06, 0.04, 0.006));
      // The lamps wrap round onto the sides.
      decal(
        p.tail,
        <Vector2>[Vector2(-2.62, 0.8), Vector2(-2.62, 1.17), Vector2(-2.57, 1.17), Vector2(-2.585, 0.8)],
        (q) => shape.onSide(q.x, q.y, side, 0.006),
        maxEdge: 0.02,
      );
    }
    // Plate recess, bumper and skid plate.
    decal(p.dark, <Vector2>[
      Vector2(0.27, 0.64),
      Vector2(-0.27, 0.64),
      Vector2(-0.27, 0.82),
      Vector2(0.27, 0.82),
    ], shape.onTail);
    p.chrome.box(Vector3(0, 0.73, _tailZ - 0.012), Vector3(0.48, 0.12, 0.004), color: rgb(0.9, 0.9, 0.88));
    decal(p.dark, clipY(face, 0.5), (q) => shape.onTail(q, 0.002), color: rgb(0.06, 0.06, 0.065));
    decal(p.chrome, <Vector2>[
      Vector2(0.45, 0.4),
      Vector2(-0.45, 0.4),
      Vector2(-0.45, 0.43),
      Vector2(0.45, 0.43),
    ], (q) => shape.onTail(q, 0.006));
    p.chrome.box(Vector3(0, 1.0, _tailZ - 0.01), Vector3(0.5, 0.025, 0.006));
  }

  void _sides(Parts p) {
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q, [double lift = 0.003]) => shape.onSide(q.x, q.y, side, lift);
      // Panel gaps: front door, sliding door, and the sliding door's rail
      // under the rear quarter glass.
      for (final z in <double>[1.1, 0.0, -1.1]) {
        decal(
          p.dark,
          <Vector2>[Vector2(z, 0.42), Vector2(z, 1.14), Vector2(z - 0.006, 1.14), Vector2(z - 0.006, 0.42)],
          on,
          maxEdge: 0.04,
        );
      }
      decal(
        p.dark,
        <Vector2>[Vector2(-1.1, 1.12), Vector2(-2.35, 1.135), Vector2(-2.35, 1.15), Vector2(-1.1, 1.135)],
        on,
        maxEdge: 0.04,
      );
      // Chrome beltline strip, door handles, sill garnish.
      decal(
        p.chrome,
        <Vector2>[Vector2(1.08, 1.14), Vector2(-1.1, 1.155), Vector2(-1.1, 1.167), Vector2(1.08, 1.152)],
        (q) => on(q, 0.005),
        maxEdge: 0.05,
      );
      for (final z in <double>[0.12, -0.98]) {
        p.paintDecal.withTransform(Matrix4.translationValues(side * 0.995, 1.07, z), () {
          p.paintDecal.roundedBox(Vector3.zero(), Vector3(0.03, 0.035, 0.2), 0.012, steps: 1);
        });
      }
      decal(
        p.chrome,
        <Vector2>[Vector2(1.15, 0.44), Vector2(-1.15, 0.44), Vector2(-1.15, 0.46), Vector2(1.15, 0.46)],
        (q) => on(q, 0.005),
        maxEdge: 0.05,
      );

      // Mirror: a body-colour cap on a black stalk, a turn repeater.
      p.plastic.box(Vector3(side * 0.95, 1.21, 0.95), Vector3(0.1, 0.05, 0.12));
      p.paint.withTransform(Matrix4.translationValues(side * 1.04, 1.26, 0.91), () {
        p.paint.roundedBox(Vector3.zero(), Vector3(0.14, 0.13, 0.2), 0.05, steps: 2);
      });
      p.amber.box(Vector3(side * 1.07, 1.23, 0.87), Vector3(0.08, 0.012, 0.06));
    }
  }
}
