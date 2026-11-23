/// Shape helpers beyond the lofts: side-view extrusions (boxy vehicles,
/// fins), beams between two points (struts, rails, ladders) and lofted
/// lifting surfaces with a real airfoil section (wings, tailplanes).
///
/// Units are metres; the axes are the showroom's: +z forward, +y up, +x the
/// vehicle's left side.
library;

import 'dart:math' as math;

import '../../flutter3d.dart';

import 'loft.dart';

/// Extrude a side-view [outline] (points as (z, y): forward, up) across the
/// vehicle: [width] along x, centred on x = [x]. Round its corners first
/// with `filletOutline` for a softer silhouette; [bevel] catches a
/// highlight along the side edges.
void sideExtrude(
  MeshBuilder b,
  List<Vector2> outline,
  double width, {
  double x = 0,
  Vector4? color,
  Vector4? capColor,
  double bevel = 0,
  double smoothAngle = 0,
}) {
  // Turning -90 degrees about y takes the outline's x to world z and the
  // extrusion's z to world x.
  b.withTransform(Matrix4.translationValues(x, 0, 0)..rotateY(-math.pi / 2), () {
    b.extrude(outline, width, color: color, capColor: capColor, bevel: bevel, smoothAngle: smoothAngle);
  });
}

/// A box from [a] to [b]: [width] across and [thickness] through, with its
/// thickness facing [up] as far as the direction allows. [round] rounds its
/// edges. Places struts, legs, rails and rungs between two known points.
void beam(
  MeshBuilder bld,
  Vector3 a,
  Vector3 b,
  double width,
  double thickness, {
  Vector3? up,
  double round = 0,
  Vector4? color,
}) {
  final d = b - a;
  final len = d.length;
  if (len < 1e-6) return;
  final fwd = d / len;
  var side = (up ?? Vector3(0, 1, 0)).cross(fwd);
  if (side.length2 < 1e-8) side = Vector3(1, 0, 0).cross(fwd);
  side.normalize();
  final upn = fwd.cross(side)..normalize();
  final mid = (a + b) * 0.5;
  // Columns: local x = across, y = through, z = along; then the position.
  final m = Matrix4(
    side.x, side.y, side.z, 0, //
    upn.x, upn.y, upn.z, 0,
    fwd.x, fwd.y, fwd.z, 0,
    mid.x, mid.y, mid.z, 1,
  );
  bld.withTransform(m, () {
    if (round > 0) {
      bld.roundedBox(Vector3.zero(), Vector3(width, thickness, len), round, steps: 1, color: color);
    } else {
      bld.box(Vector3.zero(), Vector3(width, thickness, len), color: color);
    }
  });
}

/// A round tube from [a] to [b] (a cylinder whose axis runs between them).
void tube(MeshBuilder bld, Vector3 a, Vector3 b, double radius, {int segments = 12, Vector4? color}) {
  final d = b - a;
  final len = d.length;
  if (len < 1e-6) return;
  bld.cylinder((a + b) * 0.5, radius, len, axis: d / len, segments: segments, color: color);
}

/// Half thickness and camber of a NACA four-digit airfoil at chord
/// fraction [x] (0 = leading edge, 1 = trailing edge): [t] is the maximum
/// thickness as a fraction of chord, [m] the camber, [p] where it peaks.
(double half, double camber) naca(double x, {double t = 0.12, double m = 0.02, double p = 0.4}) {
  final half = 5 * t * (0.2969 * math.sqrt(x) - 0.126 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1036 * x * x * x * x);
  final camber = m == 0
      ? 0.0
      : x < p
      ? m / (p * p) * (2 * p * x - x * x)
      : m / ((1 - p) * (1 - p)) * ((1 - 2 * p) + 2 * p * x - x * x);
  return (half, camber);
}

/// Where one quad of a lifting surface goes, from its chord fraction
/// (0 at the leading edge) and its span position (x across the vehicle).
typedef SurfacePick = (MeshBuilder, Vector4?) Function(double chord, double span);

/// A wing or tailplane: an airfoil section swept across x from -[span] to
/// +[span] (or 0 to [span] with [oneSided]), the chord line at height
/// [y]. At each span position x, [leadingZ] is the leading edge's z and
/// [chord] the chord length; [dihedral] (radians) lifts the tips.
///
/// [chordStops] lists chord fractions that must be section points (panel
/// lines such as a flap's hinge) and [spanStops] span positions that must
/// be stations, so [pick] can colour exact bands. The tips round off over
/// the last [tipRound] metres.
void liftingSurface({
  required List<MeshBuilder> builders,
  required double span,
  required double y,
  required double Function(double x) leadingZ,
  required double Function(double x) chord,
  required SurfacePick pick,
  double thickness = 0.12,
  double camber = 0.02,
  double dihedral = 0,
  double step = 0.2,
  double tipRound = 0.12,
  bool oneSided = false,
  List<double> chordStops = const <double>[],
  List<double> spanStops = const <double>[],
}) {
  // Chord fractions: cosine spaced (fine at the nose), plus the stops.
  const n = 14;
  final fr = <double>{for (int i = 0; i <= n; i++) 0.5 - 0.5 * math.cos(math.pi * i / n), ...chordStops}.toList()
    ..sort();
  final x0 = oneSided ? 0.0 : -span;
  final tip = <double>[for (final f in <double>[0.7, 0.35, 0.12]) span - tipRound * f];
  final stations = stationsBetween(
    x0,
    span,
    step,
    extra: <double>[
      ...tip,
      if (!oneSided) ...tip.map((s) => -s),
      ...spanStops,
    ],
  ).toSet().toList()
    ..sort();

  // Thickness falls away over the tip.
  double tipScale(double s) {
    final into = span - s.abs();
    if (into >= tipRound) return 1;
    final t = (into / tipRound).clamp(0.0, 1.0);
    return math.max(0.04, math.sqrt(t));
  }

  // The section, in the loft's own plane: x is minus world z (so the loft
  // can be turned to run across the vehicle), y is height.
  List<Vector2> section(double s) {
    final le = leadingZ(s), c = chord(s), k = tipScale(s);
    Vector2 at(double f, double sign) {
      final (half, cam) = naca(f, t: thickness, m: camber);
      return Vector2(-(le - f * c), y + (cam + sign * half * k) * c);
    }

    return <Vector2>[
      for (final f in fr.reversed) at(f, 1), // trailing edge, over the top
      for (final f in fr.skip(1)) at(f, -1), // nose, back underneath
      at(1, 1), // closing the trailing edge
    ];
  }

  // Chord fraction of a section point, for the pick.
  double fracOf(double s, double localX) => ((leadingZ(s) + localX) / chord(s)).clamp(0.0, 1.0);

  final tanD = math.tan(dihedral);
  for (final b in builders) {
    b.warp = (p) => Vector3(p.x, p.y + p.z.abs() * tanD, p.z);
  }
  // Turning +90 degrees about y takes the loft's z to world x and its x
  // (minus world z) back to world z.
  for (final b in builders) {
    b.push(Matrix4.rotationY(math.pi / 2));
  }
  loftOpen(
    stations,
    section,
    (s, _, c) => pick(fracOf(s, c.x), s),
    // Each section's own mid-chord: a swept wing's sections lie metres
    // apart along the chord, so no one point is inside them all.
    outwardAt: (s) => Vector2(-(leadingZ(s) - chord(s) / 2), y),
  );
  for (final b in builders) {
    b.pop();
    b.warp = null;
  }
}

/// A body of revolution-like shape with an elliptical section swept along
/// z: [halfWidth] and [halfHeight] at each z, centred on (0, [centreY]).
/// For wheel fairings, pods, tanks and nacelles; set the ends to a few
/// millimetres to close them. It is mirrored across x = 0: to put one off
/// the centreline, push a translation on the builders [pick] returns.
void ellipsoidLoft(
  List<double> stations,
  double Function(double z) halfWidth,
  double Function(double z) halfHeight,
  double Function(double z) centreY,
  LoftPick pick, {
  int points = 11,
}) {
  List<Vector2> half(double z) {
    final w = halfWidth(z), h = halfHeight(z), c = centreY(z);
    return <Vector2>[
      for (int i = 0; i < points; i++)
        () {
          final a = -math.pi / 2 + math.pi * i / (points - 1);
          final x = i == 0 || i == points - 1 ? 0.0 : w * math.cos(a);
          return Vector2(x, c + h * math.sin(a));
        }(),
    ];
  }

  loftMirrored(stations, half, pick);
}
