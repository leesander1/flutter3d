/// A 2025 Cadillac Escalade in matte black, modelled in code.
///
/// The refreshed full-size SUV: 5.38 m long, 2.06 m wide, 1.94 m tall on a
/// 3.07 m wheelbase and 22" wheels. It has a tall flat hood, a huge mesh
/// grille flush with the hood line, vertical lamps at the front corners,
/// running boards, a level beltline, and tall tail lamps running up the
/// D-pillars.
library;

import 'dart:math' as math;

import 'package:flutter3d/flutter3d.dart';

import 'loft.dart';
import 'vehicle.dart';

const double _wheelbase = 3.071;
const double _axle = _wheelbase / 2;
const double _r = 0.42, _tyreWidth = 0.275, _track = 0.87;
const double _noseZ = 2.535, _tailZ = -2.847;

/// Matte black: little specular, no reflection.
final Vector4 escaladeMatteBlack = rgb(0.12, 0.12, 0.125);

class Escalade extends Vehicle {
  Escalade(super.scene, {Vector4? paint}) : paint = paint ?? escaladeMatteBlack;

  final Vector4 paint;

  @override
  String get name => '2025 Cadillac Escalade';

  @override
  String get blurb => 'Matte black · 6.2 V8 · 22" wheels';

  @override
  Vector3 get focus => Vector3(0, 0.95, 0);

  @override
  double get viewDistance => 11.2;

  late final Hull shape = Hull(
    noseZ: _noseZ,
    tailZ: _tailZ,
    halfWidth: keyed(<List<double>>[
      <double>[_noseZ, 0.96],
      <double>[2.42, 1.0],
      <double>[2.2, 1.02],
      <double>[_axle, 1.03],
      <double>[-_axle, 1.03],
      <double>[-2.6, 1.02],
      <double>[-2.78, 0.99],
      <double>[_tailZ, 0.96],
    ]),
    sill: (z) {
      if (z > 2.2) return 0.43 + (z - 2.2) * 0.15;
      if (z < -2.4) return 0.43 + (-2.4 - z) * 0.25;
      return 0.43;
    },
    shoulder: keyed(<List<double>>[
      <double>[_noseZ, 1.1],
      <double>[2.3, 1.13],
      <double>[_axle, 1.15],
      <double>[_tailZ, 1.17],
    ]),
    belt: keyed(<List<double>>[
      <double>[_noseZ, 1.28],
      <double>[2.4, 1.3],
      <double>[1.9, 1.32],
      <double>[1.3, 1.33],
      <double>[0.0, 1.335],
      <double>[_tailZ, 1.34],
    ]),
    // A long, nearly level hood; behind the cowl the deck drops well under
    // the window line so it never cuts through the windshield's foot.
    top: keyed(<List<double>>[
      <double>[_noseZ, 1.29],
      <double>[2.4, 1.315],
      <double>[2.0, 1.33],
      <double>[1.45, 1.335],
      <double>[1.3, 1.28],
      <double>[0.0, 1.27],
      <double>[_tailZ, 1.28],
    ]),
    arches: <Arch>[
      (z: _axle, radius: _r, inner: _track - _tyreWidth / 2 - 0.06),
      (z: -_axle, radius: _r, inner: _track - _tyreWidth / 2 - 0.06),
    ],
    archGap: 0.06,
    wellInner: 0.66,
    shoulderSoft: 0.05,
  );

  static const double _wsTop = 0.4;

  late final Greenhouse cabin = Greenhouse(
    body: shape,
    frontZ: 1.25,
    rearZ: -2.8,
    roof: keyed(<List<double>>[
      <double>[1.25, 1.33],
      <double>[1.0, 1.52],
      <double>[0.7, 1.73],
      <double>[_wsTop, 1.88],
      <double>[0.0, 1.915],
      <double>[-1.5, 1.922],
      <double>[-2.5, 1.915],
      <double>[-2.8, 1.9],
    ]),
    baseHalf: keyed(<List<double>>[
      <double>[1.25, 0.95],
      <double>[0.8, 0.97],
      <double>[0.0, 0.975],
      <double>[-2.4, 0.975],
      <double>[-2.8, 0.95],
    ]),
    topHalf: keyed(<List<double>>[
      <double>[1.25, 0.88],
      <double>[0.5, 0.88],
      <double>[0.0, 0.9],
      <double>[-2.4, 0.9],
      <double>[-2.8, 0.88],
    ]),
    corner: 0.06,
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
        rimRadius: 0.2794,
        spokes: 6,
        split: true,
        spokeWidth: 0.026,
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
    final stations = stationsBetween(_tailZ, _noseZ, 0.05, extra: shape.archStations());
    loftMirrored(
      stations,
      shape.section,
      (z, s, c) {
        if (s < 0.2) return (p.plastic, rgb(0.04, 0.04, 0.045));
        if (c.y < 0.5) return (p.plastic, null);
        // The deck under the cabin, seen through the glass.
        if (z < 1.23 && z > -2.78 && c.x.abs() < cabin.baseHalf(z) - 0.02 && s > 0.75) {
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
      extra: <double>[_wsTop, 1.14, -0.05, 0.09, -1.28, -1.18, -2.3],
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
      if (z < -2.3) return (p.paint, null);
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
    for (final side in <double>[1, -1]) {
      p.tail.box(Vector3(side * 0.86, 1.62, cabin.rearZ - 0.01), Vector3(0.05, 0.5, 0.01));
    }

    // Roof rails.
    for (final x in <double>[0.72, -0.72]) {
      p.plastic.roundedBox(Vector3(x, 1.965, -1.1), Vector3(0.045, 0.04, 2.9), 0.014, steps: 1);
      for (final z in <double>[0.3, -2.5]) {
        p.plastic.box(Vector3(x, 1.94, z), Vector3(0.055, 0.05, 0.16));
      }
    }

    // A black cowl panel lying along the windshield's foot, over the
    // strip where the glass meets the hood.
    const c0 = 1.04, c1 = 1.34;
    final y0 = cabin.roof(c0) + 0.015, y1 = math.max(cabin.roof(c1), shape.top(c1)) + 0.012;
    final along = Vector3(0, y1 - y0, c1 - c0);
    p.dark.withTransform(
        Matrix4.translationValues(0, (y0 + y1) / 2, (c0 + c1) / 2)..rotateX(-math.atan2(along.y, along.z)), () {
      p.dark.box(Vector3.zero(), Vector3(1.72, 0.012, along.length + 0.04), color: rgb(0.04, 0.04, 0.045));
    });

    // Seats and headrests through the glass, and the dash.
    final hide = rgb(0.1, 0.085, 0.075);
    for (final (z, xs) in <(double, List<double>)>[
      (0.3, <double>[0.45, -0.45]),
      (-0.75, <double>[0.45, -0.45]),
      (-1.8, <double>[0.48, 0, -0.48]),
    ]) {
      for (final x in xs) {
        p.plastic.box(Vector3(x, 1.46, z), Vector3(0.5, 0.28, 0.1), color: hide);
        p.plastic.box(Vector3(x, 1.67, z - 0.02), Vector3(0.26, 0.14, 0.09), color: hide);
      }
    }
    p.plastic.box(Vector3(0, 1.38, 0.86), Vector3(1.7, 0.1, 0.26), color: rgb(0.05, 0.05, 0.055));
  }

  void _front(Parts p) {
    final face = mirroredOutline(shape.section(_noseZ));
    // The grille: a tall black mesh flush with the hood line, in a thin
    // dark-chrome frame.
    const gt = 1.25, gb = 0.78;
    decal(p.dark, <Vector2>[Vector2(-0.6, gb), Vector2(0.6, gb), Vector2(0.64, gt), Vector2(-0.64, gt)], shape.onNose);
    for (int row = 0; row < 9; row++) {
      final y = gb + 0.04 + row * 0.051;
      for (int k = -8; k <= 8; k++) {
        final x = k * 0.07 + (row.isOdd ? 0.035 : 0);
        if (x.abs() > 0.56 + (y - gb) * 0.08) continue;
        p.chrome.box(Vector3(x, y, _noseZ + 0.006), Vector3(0.05, 0.026, 0.004), color: rgb(0.2, 0.2, 0.21));
      }
    }
    final frame = rgb(0.3, 0.31, 0.33);
    p.chrome.box(Vector3(0, gt + 0.008, _noseZ + 0.006), Vector3(1.3, 0.014, 0.006), color: frame);
    p.chrome.box(Vector3(0, gb - 0.008, _noseZ + 0.006), Vector3(1.22, 0.014, 0.006), color: frame);
    for (final side in <double>[1, -1]) {
      p.chrome.withTransform(
        Matrix4.translationValues(side * 0.627, (gt + gb) / 2, _noseZ + 0.006)..rotateZ(side * 0.083),
        () {
          p.chrome.box(Vector3.zero(), Vector3(0.014, gt - gb + 0.02, 0.006), color: frame);
        },
      );
    }

    // Vertical lamps at the corners: a black housing with two light pipes,
    // a slim lamp across the top, and a third pipe wrapping round the side.
    for (final side in <double>[1, -1]) {
      decal(
        p.gloss,
        sided(<Vector2>[Vector2(0.69, 0.84), Vector2(0.93, 0.84), Vector2(0.95, 1.26), Vector2(0.69, 1.26)], side),
        shape.onNose,
      );
      for (final x in <double>[0.75, 0.8]) {
        p.head.box(Vector3(side * x, 1.04, _noseZ + 0.008), Vector3(0.016, 0.36, 0.006));
      }
      p.head.box(Vector3(side * 0.82, 1.235, _noseZ + 0.008), Vector3(0.2, 0.022, 0.006));
      p.amber.box(Vector3(side * 0.88, 0.95, _noseZ + 0.008), Vector3(0.05, 0.12, 0.006));
      decal(
        p.gloss,
        <Vector2>[Vector2(2.53, 0.84), Vector2(2.53, 1.27), Vector2(2.38, 1.29), Vector2(2.42, 0.86)],
        (q) => shape.onSide(q.x, q.y, side, 0.004),
        maxEdge: 0.02,
      );
      decal(
        p.head,
        <Vector2>[Vector2(2.5, 0.88), Vector2(2.5, 1.24), Vector2(2.485, 1.24), Vector2(2.485, 0.88)],
        (q) => shape.onSide(q.x, q.y, side, 0.008),
        maxEdge: 0.02,
      );
    }

    // Lower bumper: a wide black intake with slats, black plastic below.
    decal(p.dark, <Vector2>[
      Vector2(-0.78, 0.49),
      Vector2(0.78, 0.49),
      Vector2(0.74, 0.68),
      Vector2(-0.74, 0.68),
    ], shape.onNose);
    for (int k = 1; k <= 3; k++) {
      p.chrome.box(
        Vector3(0, 0.49 + k * 0.047, _noseZ + 0.006),
        Vector3(1.42, 0.01, 0.004),
        color: rgb(0.2, 0.2, 0.21),
      );
    }
    decal(p.dark, clipY(face, 0.49), (q) => shape.onNose(q, 0.002), color: rgb(0.05, 0.05, 0.055));
  }

  void _rear(Parts p) {
    final face = mirroredOutline(shape.section(_tailZ));
    for (final side in <double>[1, -1]) {
      // Tail lamps continue down the tailgate's edges.
      p.tail.box(Vector3(side * 0.88, 1.12, _tailZ - 0.008), Vector3(0.05, 0.42, 0.006));
      p.head.box(Vector3(side * 0.88, 0.97, _tailZ - 0.01), Vector3(0.035, 0.07, 0.006));
      // Exhaust tips.
      p.chrome.box(Vector3(side * 0.62, 0.6, _tailZ + 0.0), Vector3(0.2, 0.07, 0.06), color: rgb(0.32, 0.33, 0.35));
      p.dark.box(Vector3(side * 0.62, 0.6, _tailZ - 0.032), Vector3(0.17, 0.045, 0.004));
    }
    // Dark-chrome bar across the tailgate, plate recess, black bumper.
    p.chrome.box(Vector3(0, 1.24, _tailZ - 0.008), Vector3(1.5, 0.03, 0.006), color: rgb(0.3, 0.31, 0.33));
    decal(p.dark, <Vector2>[
      Vector2(0.28, 0.82),
      Vector2(-0.28, 0.82),
      Vector2(-0.28, 1.0),
      Vector2(0.28, 1.0),
    ], shape.onTail);
    p.chrome.box(Vector3(0, 0.91, _tailZ - 0.012), Vector3(0.48, 0.12, 0.004), color: rgb(0.88, 0.88, 0.86));
    decal(p.dark, clipY(face, 0.66), (q) => shape.onTail(q, 0.002), color: rgb(0.05, 0.05, 0.055));
  }

  void _sides(Parts p) {
    for (final side in <double>[1, -1]) {
      (Vector3, Vector3) on(Vector2 q, [double lift = 0.003]) => shape.onSide(q.x, q.y, side, lift);
      // Panel gaps: the front door, and the rear door's front and back.
      for (final z in <double>[1.03, -0.02, -1.23]) {
        decal(
          p.dark,
          <Vector2>[Vector2(z, 0.52), Vector2(z, 1.32), Vector2(z - 0.006, 1.32), Vector2(z - 0.006, 0.52)],
          on,
          maxEdge: 0.04,
        );
      }
      // Door handles, dark chrome.
      for (final z in <double>[0.12, -1.1]) {
        p.chrome.withTransform(Matrix4.translationValues(side * 1.03, 1.22, z), () {
          p.chrome.roundedBox(Vector3.zero(), Vector3(0.03, 0.035, 0.22), 0.012, steps: 1, color: rgb(0.3, 0.31, 0.33));
        });
      }
      // Running board between the wheels.
      p.plastic.roundedBox(Vector3(side * 0.96, 0.4, 0), Vector3(0.24, 0.045, 2.05), 0.015, steps: 1);
      for (final z in <double>[0.7, -0.7]) {
        p.plastic.box(Vector3(side * 0.82, 0.42, z), Vector3(0.12, 0.05, 0.08));
      }
      // Mirror: a body-colour cap on a black stalk, a turn repeater.
      p.plastic.box(Vector3(side * 0.99, 1.4, 1.08), Vector3(0.12, 0.06, 0.13));
      p.paint.withTransform(Matrix4.translationValues(side * 1.09, 1.45, 1.04), () {
        p.paint.roundedBox(Vector3.zero(), Vector3(0.16, 0.16, 0.24), 0.05, steps: 2);
      });
      p.amber.box(Vector3(side * 1.12, 1.41, 0.96), Vector3(0.1, 0.014, 0.07));
    }
  }
}
