/// Luna, a goldendoodle, modelled in code after a 360-degree turnaround
/// drawing: a cartoon dog with a big round head, fluffy floppy ears, a
/// short muzzle with a black button nose and a smile, chunky legs and a
/// fluffy tail held up in a curl. Chocolate-brown curly coat.
///
/// She is sculpted as signed distance fields (see the engine's `sdf.dart`):
/// rounded shapes blended into one seamless surface like clay, with a
/// short curly coat rippling over it, meshed finely. Three surfaces, so
/// the head can tilt and the tail wag: the body (with neck and legs), the
/// head (with ears, muzzle and topknot) and the tail.
///
/// Units are metres. The origin is on the ground between her paws; +z is
/// forward (where she looks), +y up and +x her left.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';

final Vector4 _coat = rgb(0.56, 0.34, 0.17);
final Vector4 _coatDark = rgb(0.45, 0.26, 0.12);
final Vector4 _muzzle = rgb(0.64, 0.42, 0.24);
final Vector4 _innerEarTan = rgb(0.93, 0.74, 0.54);
final Vector4 _browColour = rgb(0.24, 0.13, 0.06);
final Vector4 _black = rgb(0.03, 0.025, 0.025);
// The cartoon's colours, from Luna World's turnaround sprites: a warm
// chocolate brown, the muzzle a touch lighter.
final Vector4 _toonCoat = rgb(0.6, 0.4, 0.23);
final Vector4 _toonMuzzle = rgb(0.63, 0.43, 0.25);
final Vector4 _padColour = rgb(0.16, 0.1, 0.08);
final Vector4 _tonguePink = rgb(0.98, 0.55, 0.6);

// Where the head and tail turn, in the dog's frame.
final Vector3 _headPivot = Vector3(0, 0.55, 0.23);
final Vector3 _tailPivot = Vector3(0, 0.45, -0.27);

double _hash(int x, int y, int z) {
  final h = math.sin(x * 127.1 + y * 311.7 + z * 74.7) * 43758.5453;
  return h - h.floorToDouble();
}

/// Smooth value noise in 0..1 at [x], [y], [z] (lattice spacing 1).
double _noise(double x, double y, double z) {
  final ix = x.floor(), iy = y.floor(), iz = z.floor();
  final fx = x - ix, fy = y - iy, fz = z - iz;
  final u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy), w = fz * fz * (3 - 2 * fz);
  double lerp(double a, double b, double t) => a + (b - a) * t;
  final x00 = lerp(_hash(ix, iy, iz), _hash(ix + 1, iy, iz), u);
  final x10 = lerp(_hash(ix, iy + 1, iz), _hash(ix + 1, iy + 1, iz), u);
  final x01 = lerp(_hash(ix, iy, iz + 1), _hash(ix + 1, iy, iz + 1), u);
  final x11 = lerp(_hash(ix, iy + 1, iz + 1), _hash(ix + 1, iy + 1, iz + 1), u);
  return lerp(lerp(x00, x10, v), lerp(x01, x11, v), w);
}

/// Whether the fields are being meshed for the cartoon style: big, soft
/// clumps of curls instead of the fine coat (set while a cartoon Luna
/// builds).
bool _cartoonCoat = false;

/// The curly coat: 0 in the hollows between curls, 1 on their tops. Puffy
/// bumps (folded noise) about 2.5 cm across, with finer curls on them.
/// For the cartoon style, round clumps about 6 cm across and twice as
/// deep, so the ink line round her goes wavy like the drawings'.
double _fur(Vector3 p) {
  if (_cartoonCoat) {
    final a = _noise(p.x * 11 + 4, p.y * 11 + 2, p.z * 11 + 8);
    return 1.2 * a * a;
  }
  final a = 1 - (2 * _noise(p.x * 42, p.y * 42, p.z * 42) - 1).abs();
  final b = 1 - (2 * _noise(p.x * 95 + 17, p.y * 95 + 5, p.z * 95 + 11) - 1).abs();
  return (a * a * 0.7 + b * 0.3).clamp(0.0, 1.0);
}

/// [p] turned about z by [a] (radians) round [c]: for tilted parts.
Vector3 _turnZ(Vector3 p, Vector3 c, double a) {
  final q = p - c;
  final cs = math.cos(a), sn = math.sin(a);
  return Vector3(q.x * cs - q.y * sn, q.x * sn + q.y * cs, q.z) + c;
}

// ------------------------------------------------------------------ fields

/// The body and neck, in the dog's frame (before the fur).
double _bodyShape(Vector3 p) {
  var d = sdEllipsoid(p, Vector3(0, 0.37, -0.03), Vector3(0.155, 0.15, 0.25));
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.37, 0.13), Vector3(0.15, 0.17, 0.14)), 0.06);
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.39, -0.19), Vector3(0.15, 0.15, 0.13)), 0.06);
  // The neck. The cartoon's sits a little further back, up under her big
  // head, and flows into the shoulders with a wider blend: no visible
  // stalk or crease where it meets the body.
  d = _cartoonCoat
      ? smoothUnion(d, sdCapsule(p, Vector3(0, 0.4, 0.1), Vector3(0, 0.57, 0.19), 0.095, 0.085), 0.09)
      : smoothUnion(d, sdCapsule(p, Vector3(0, 0.42, 0.15), Vector3(0, 0.6, 0.22), 0.1, 0.09), 0.05);
  // (The legs are their own parts, jointed, so they can move.)
  return d;
}

/// A smooth step from 0 at [a] to 1 at [b]. (Fur depth must change
/// gradually: a sudden change leaves a ledge in the surface that shows as
/// a line.)
double _ramp(double a, double b, double x) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// How deep the fur is at [p] on the body: fluffier on the chest.
double _bodyFur(Vector3 p) => 0.005 + 0.003 * _ramp(0.04, 0.14, p.z) * _ramp(0.2, 0.28, p.y);

double _bodyField(Vector3 p) {
  final d = _bodyShape(p);
  // The fur only matters near the skin (it is far cheaper to skip it).
  final furred = d.abs() > 0.03 ? d : d - _bodyFur(p) * _fur(p);
  // The cartoon's belly wisps along its underline.
  return _cartoonCoat ? _withTufts(p, furred, _bodyTufts, blend: 0.014) : furred;
}

/// The cartoon's body tufts: wisps along the underside of the belly.
final List<_Tuft> _bodyTufts = <_Tuft>[
  // The belly's underline: wisps hanging down and back, front to back.
  for (int k = 0; k < 11; k++)
    () {
      final z = 0.08 - 0.3 * k / 10;
      final x = (k.isEven ? 0.06 : -0.06) * (0.6 + 0.4 * _hash(k, 2, 9));
      final base = Vector3(x, 0.245, z);
      final dir = Vector3(x * 2, -1, -0.45)..normalize();
      return (a: base, b: base + dir * (0.024 + 0.012 * _hash(k, 4, 1)), ra: 0.02, rb: 0.004);
    }(),
];

/// The head, muzzle and topknot, in the head's frame (its origin at the
/// top of the neck), before the fur.
double _headShape(Vector3 p) {
  var d = sdEllipsoid(p, Vector3(0, 0.13, 0.05), Vector3(0.17, 0.155, 0.15));
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.205, 0.03), Vector3(0.15, 0.09, 0.13)), 0.05);
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.06, 0.195), Vector3(0.08, 0.064, 0.075)), 0.04);
  for (final s in <double>[1, -1]) {
    d = smoothUnion(d, sdEllipsoid(p, Vector3(s * 0.07, 0.05, 0.13), Vector3(0.07, 0.06, 0.07)), 0.04);
  }
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.0, 0.17), Vector3(0.065, 0.04, 0.055)), 0.03);
  d = smoothUnion(d, sdCapsule(p, Vector3(0, -0.08, -0.02), Vector3(0, 0.05, 0.02), 0.09), 0.04);
  // Brows: low tufts of fur over the eyes (the drawings ink them instead).
  if (!_cartoonCoat) d = smoothUnion(d, _brows(p), 0.012);
  return d;
}

/// The brows over each eye: short, soft ridges sloping down a little to
/// the outside, in the head's frame.
double _brows(Vector3 p) {
  var d = 1.0;
  for (final s in <double>[1, -1]) {
    final c = Vector3(s * 0.068, 0.188, 0.19);
    d = math.min(d, sdEllipsoid(_turnZ(p, c, s * 0.22), c, Vector3(0.04, 0.014, 0.022)));
  }
  return d;
}

/// How much of a brow [p] is on, 0..1 (soft at the edges).
double _onBrow(Vector3 p) => _ramp(0.022, 0.008, _brows(p));

/// How much of an ear's inside [p] is on, 0..1, in the ear's hinge frame:
/// the side facing the head, fading out toward its edges.
double _innerEar(Vector3 p, double s) {
  final c = Vector3(s * 0.028, -0.115, 0);
  final q = _turnZ(p, c, -s * 0.22) - c;
  // Across the flap (toward the head is -s), and how near its middle.
  final inward = _ramp(0.012, -0.012, q.x * s);
  final middle = _ramp(1.05, 0.7, math.sqrt((q.y / 0.14) * (q.y / 0.14) + (q.z / 0.085) * (q.z / 0.085)));
  return inward * middle;
}

/// Where each ear hangs from the head (left, then right), in the head's
/// frame: the ears are their own flaps on these hinges, so they can flop.
final List<Vector3> _earHinges = <Vector3>[Vector3(0.14, 0.165, 0.03), Vector3(-0.14, 0.165, 0.03)];

/// The cartoon's ears hang from higher up, at the top corners of the head.
final List<Vector3> _toonEarHinges = <Vector3>[Vector3(0.143, 0.215, 0.02), Vector3(-0.143, 0.215, 0.02)];

/// The cartoon ear in its hinge's frame: a big fluffy flap lying against
/// the side of the head from its top corner down to the jaw, widest near
/// the bottom, as the drawings frame her face with them.
double _toonEarShape(Vector3 p, double s) {
  final c = Vector3(s * 0.022, -0.13, -0.005);
  var d = sdEllipsoid(_turnZ(p, c, -s * 0.1), c, Vector3(0.048, 0.15, 0.092));
  // Fuller toward the bottom.
  d = smoothUnion(d, sdEllipsoid(p, Vector3(s * 0.03, -0.2, 0), Vector3(0.045, 0.075, 0.1)), 0.04);
  // Its top rounded over onto the head, standing a little proud of it, so
  // the ink line between ear and face runs all the way up.
  d = smoothUnion(d, sdEllipsoid(p, Vector3(-s * 0.004, -0.02, 0), Vector3(0.036, 0.045, 0.07)), 0.03);
  return d;
}

/// An ear in its hinge's frame: a long flap hanging beside the cheek,
/// tilted out a little, its top tucked into the head. [s] is 1 for the
/// left ear, -1 for the right.
double _earShape(Vector3 p, double s) {
  final c = Vector3(s * 0.028, -0.115, 0);
  var d = sdEllipsoid(_turnZ(p, c, -s * 0.22), c, Vector3(0.055, 0.14, 0.085));
  d = smoothUnion(d, sdSphere(p, Vector3(-s * 0.012, -0.005, 0), 0.05), 0.03);
  return d;
}

double _earField(Vector3 p, double s) {
  if (_cartoonCoat) {
    final d = _toonEarShape(p, s);
    return _withTufts(p, d.abs() > 0.03 ? d : d - 0.004 * _fur(p), s > 0 ? _leftEarTufts : _rightEarTufts);
  }
  final d = _earShape(p, s);
  return d.abs() > 0.03 ? d : d - 0.01 * _fur(p);
}

double _leftEar(Vector3 p) => _earField(p, 1);
double _rightEar(Vector3 p) => _earField(p, -1);

bool _onMuzzle(Vector3 p) => sdEllipsoid(p, Vector3(0, 0.055, 0.2), Vector3(0.095, 0.085, 0.09)) < 0.0;

double _headFur(Vector3 p) {
  // Short on the face, fluffy on the topknot, blending across the edges.
  final face = _ramp(0.012, -0.012, sdEllipsoid(p, Vector3(0, 0.055, 0.2), Vector3(0.095, 0.085, 0.09)));
  final hair = 0.006 + 0.004 * _ramp(0.13, 0.21, p.y);
  return hair + (0.002 - hair) * face;
}

double _headField(Vector3 p) {
  // The cartoon's face is on its beard too (for laying the eyes, nose and
  // mouth on it).
  if (_cartoonCoat) return math.min(_toonHeadField(p), _beardField(p));
  final d = _headShape(p);
  return d.abs() > 0.03 ? d : d - _headFur(p) * _fur(p);
}

// ------------------------------------------------------------ cartoon hair

/// A tuft of hair: a cone from [a] (radius [ra]) tapering to a rounded
/// end (radius [rb]) at [b]: a soft curl, as the drawings scallop it.
typedef _Tuft = ({Vector3 a, Vector3 b, double ra, double rb});

/// [d] with [tufts] grown out of it, blended in at their roots. Points
/// further than [reach] outside [d] skip the tufts (they cannot touch).
double _withTufts(Vector3 p, double d, List<_Tuft> tufts, {double reach = 0.08, double blend = 0.01}) {
  if (d > reach) return d;
  for (final t in tufts) {
    // Skip tufts too far off to reach (a cheap check by the root).
    final dx = p.x - t.a.x, dy = p.y - t.a.y, dz = p.z - t.a.z;
    final reachT = t.ra + 0.1;
    if (dx * dx + dy * dy + dz * dz > reachT * reachT) continue;
    d = smoothUnion(d, sdCapsule(p, t.a, t.b, t.ra, t.rb), blend);
  }
  return d;
}

/// Tufts standing out of an ellipsoid (centre [c], radii [r]) all over,
/// except where [skip] says (a face, the neck): [len] long, longer
/// upward by [up], drooping a little at the sides. Fibonacci-spread, with
/// lengths varied by a hash so they don't look combed.
List<_Tuft> _tuftsOn(Vector3 c, Vector3 r, int count, double len,
    {double up = 0,
    double ra = 0.034,
    double rb = 0.014,
    double sink = 0.9,
    double swirl = 0.6,
    double flow = 0,
    bool Function(Vector3 dir)? skip,
    int seed = 0}) {
  final out = <_Tuft>[];
  const golden = 2.399963;
  for (int i = 0; i < count; i++) {
    final y = 1 - 2 * (i + 0.5) / count;
    final rr = math.sqrt(1 - y * y);
    final dir = Vector3(math.cos(i * golden) * rr, y, math.sin(i * golden) * rr);
    if (skip != null && skip(dir)) continue;
    final n = Vector3(dir.x / r.x, dir.y / r.y, dir.z / r.z)..normalize();
    final base = c + Vector3(dir.x * r.x, dir.y * r.y, dir.z * r.z) * sink;
    final l = len * (0.7 + 0.6 * _hash(i, seed, 7)) * (1 + up * math.max(0, dir.y));
    // Swirled a little to one side (curls, not spikes), drooping at the
    // sides.
    final side = n.cross(Vector3(0, 1, 0));
    var tip = (n + side * (swirl * (_hash(i, seed, 3) - 0.3)) + Vector3(0, -0.35 * (1 - dir.y.abs()), 0))..normalize();
    if (flow > 0) {
      // Lying down along the hair, flowing away from the crown like
      // shingles: flush seen face on, a jagged edge on the outline.
      final away = dir - _crown;
      away.sub(n * away.dot(n));
      if (away.length2 > 1e-8) tip = (n * (1 - flow) + away.normalized() * flow)..normalize();
    }
    out.add((a: base, b: base + tip * l, ra: ra, rb: rb));
  }
  return out;
}

/// Where the hair parts on top of the head (a direction from its middle).
final Vector3 _crown = Vector3(0, 1, 0.25)..normalize();

// The head's rough ellipsoid (in the head's frame), for placing tufts.
final Vector3 _headC = Vector3(0, 0.15, 0.04), _headR = Vector3(0.172, 0.165, 0.152);

/// The head's fringe: as the drawings ink it, one fluffy mass with a short,
/// jagged edge of wisps all round its outline (a little longer on top),
/// leaving the face and the underside of the jaw clear.
final List<_Tuft> _headTufts = _tuftsOn(_headC, _headR, 170, 0.024,
    up: 0.3, ra: 0.018, rb: 0.003, sink: 0.97, swirl: 0.35, flow: 0.82, seed: 1,
    skip: (d) => d.y < -0.3 || (d.z > 0.35 && d.y < 0.5));

double _toonHeadField(Vector3 p) {
  final d = _headShape(p);
  // Blended smoothly so the top reads as one soft mass (few ink lines
  // inside it), while the outline stays jagged.
  return _withTufts(p, d.abs() > 0.03 ? d : d - 0.004 * _fur(p), _headTufts, blend: 0.016);
}

/// The beard: a puff round the muzzle and cheeks standing a little proud of
/// the face (so its ink line shows on it, as in the drawings), with wisps
/// hanging from its lower edge.
double _beardShape(Vector3 p) {
  var d = sdEllipsoid(p, Vector3(0, 0.056, 0.2), Vector3(0.106, 0.082, 0.1));
  for (final s in <double>[1, -1]) {
    d = smoothUnion(d, sdEllipsoid(p, Vector3(s * 0.078, 0.04, 0.15), Vector3(0.075, 0.07, 0.078)), 0.03);
  }
  return d;
}

final List<_Tuft> _beardTufts = <_Tuft>[
  for (int k = 0; k < 13; k++)
    () {
      final a = -2.75 + 2.35 * k / 12; // round the lower edge, side to side
      final base = Vector3(0.12 * math.cos(a), 0.05 + 0.07 * math.sin(a), 0.165 - 0.03 * math.cos(a).abs());
      final dir = Vector3(math.cos(a) * 0.7, -1, 0.3)..normalize();
      return (a: base, b: base + dir * (0.026 + 0.014 * _hash(k, 3, 1)), ra: 0.02, rb: 0.004);
    }(),
];

double _beardField(Vector3 p) {
  final d = _beardShape(p);
  return _withTufts(p, d.abs() > 0.03 ? d : d - 0.004 * _fur(p), _beardTufts, reach: 0.06);
}

/// The cartoon ear's jagged edge: wisps round its bottom and up its back,
/// lying back along it.
List<_Tuft> _earTufts(double s) => <_Tuft>[
  for (int k = 0; k < 13; k++)
    () {
      // From up the back edge (-z) round the bottom to its front corner
      // (+z); the front edge by the face stays smooth.
      final a = -1.9 + 2.9 * k / 12;
      final y = -0.14 - 0.12 * math.cos(a), z = 0.1 * math.sin(a);
      final base = Vector3(s * 0.034, y, z);
      final dir = Vector3(s * 0.2, -math.cos(a) - 0.5, math.sin(a))..normalize();
      return (a: base, b: base + dir * (0.022 + 0.014 * _hash(k, s.round(), 5)), ra: 0.02, rb: 0.004);
    }(),
];
final List<_Tuft> _leftEarTufts = _earTufts(1), _rightEarTufts = _earTufts(-1);

/// The cartoon tail: thin at the root and flaring into a bushy plume, with
/// pointed, flame-like tufts fanning back from it and the longest at the
/// tip, as the drawings have it.
List<_Tuft> _makeTailTufts() {
  final out = <_Tuft>[];
  var i = 0;
  for (final s in <double>[0.3, 0.42, 0.54, 0.66, 0.78, 0.9, 0.98]) {
    final c = _spine(s);
    final t = (_spine(s + 0.01) - c)..normalize();
    final side = Vector3(1, 0, 0);
    final up = t.cross(side)..normalize();
    for (int k = 0; k < 7; k++) {
      final a = k * 2 * math.pi / 7 + s * 3;
      final out0 = side * math.cos(a) + up * math.sin(a);
      // Swept back along the tail, so they fan out like a feather duster.
      final dir = (out0 * 0.55 + t * 1.6)..normalize();
      final l = (0.05 + 0.07 * s) * (0.75 + 0.5 * _hash(i++, 9, 2));
      out.add((a: c + out0 * 0.012, b: c + out0 * 0.012 + dir * l * 0.85, ra: 0.034, rb: 0.012));
    }
  }
  final tip = _spine(1);
  final t = (tip - _spine(0.97))..normalize();
  out.add((a: tip, b: tip + t * 0.08, ra: 0.034, rb: 0.014));
  return out;
}

final List<_Tuft> _tailTufts = _makeTailTufts();

double _toonTailField(Vector3 p) {
  var d = sdSphere(p, Vector3(0, 0, 0.01), 0.04);
  const n = 10;
  double r(double s) => 0.024 + 0.03 * _ramp(0.2, 0.8, s);
  for (int k = 0; k < n; k++) {
    final s0 = k / n, s1 = (k + 1) / n;
    d = smoothUnion(d, sdCapsule(p, _spine(s0), _spine(s1), r(s0), r(s1)), 0.02);
  }
  // Blended wide, so the tufts merge into one bush with pointed tips.
  return _withTufts(p, d, _tailTufts, blend: 0.03, reach: 0.1);
}

/// The tail: a tapering plume curling up, in the tail's frame.
Vector3 _spine(double s) {
  final a = s * 1.7;
  return Vector3(0, math.sin(a) * 0.19, -math.sin(a * 0.6) * 0.09 + s * s * 0.04);
}

double _tailField(Vector3 p) {
  var d = sdSphere(p, Vector3(0, 0, 0.01), 0.055);
  const n = 10;
  for (int k = 0; k < n; k++) {
    final s0 = k / n, s1 = (k + 1) / n;
    final r0 = 0.05 - s0 * 0.022, r1 = math.max(0.012, 0.05 - s1 * 0.022 - (k == n - 1 ? 0.012 : 0));
    d = smoothUnion(d, sdCapsule(p, _spine(s0), _spine(s1), r0, r1), 0.02);
  }
  return d.abs() > 0.03 ? d : d - 0.009 * _fur(p);
}

// The legs, each in two parts that hinge: the upper leg from the shoulder
// or hip down to the knee, and the lower leg with its paw. Each is in its
// own joint's frame (the joint at the origin, the leg hanging down -y).
const double _upper = 0.16, _hipY = 0.33;

double _upperLeg(Vector3 p) {
  final d = sdCapsule(p, Vector3(0, 0.05, 0), Vector3(0, -_upper, 0), 0.066, 0.058);
  return d.abs() > 0.03 ? d : d - 0.005 * _fur(p);
}

/// The cartoon's short, chubby legs (as drawn, about 70% as long): really
/// modelled short, not squashed, so they keep their shape as they swing.
/// The lower leg's top sits well up inside the upper's bottom, so the knee
/// shows no seam when it bends.
const double _toonUpper = 0.115;

double _toonUpperLeg(Vector3 p) {
  final d = sdCapsule(p, Vector3(0, 0.05, 0), Vector3(0, -_toonUpper, 0), 0.072, 0.066);
  return d.abs() > 0.03 ? d : d - 0.005 * _fur(p);
}

double _toonLowerLeg(Vector3 p) {
  var d = sdCapsule(p, Vector3(0, 0.04, 0), Vector3(0, -0.085, 0.006), 0.056, 0.064);
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, -0.093, 0.026), Vector3(0.07, 0.03, 0.085)), 0.03);
  return d.abs() > 0.03 ? d : d - 0.005 * _fur(p);
}

/// Where the cartoon's paw meets the ground, below its knee.
const double _toonPawBottom = 0.123;

double _lowerLeg(Vector3 p) {
  var d = sdCapsule(p, Vector3(0, 0.02, 0), Vector3(0, -0.12, 0.008), 0.057, 0.062);
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, -0.13, 0.028), Vector3(0.066, 0.04, 0.082)), 0.03);
  // Feathering: fluffier round the paw.
  return d.abs() > 0.03 ? d : d - (0.005 + 0.003 * _ramp(-0.03, -0.09, p.y)) * _fur(p);
}

/// The coat's colour at [p] on the surface of [field]: matte hair, not a
/// shell. Darker and warmer in the hollows between curls and where parts
/// meet (under the ears, between the legs, round the neck: occlusion
/// measured from the field), lighter on the curls' tips, with fine strand
/// speckle and a soft mottling over it.
Vector4 _coatAt(Vector3 p, Vector4 base, double Function(Vector3) field) {
  // The surface's normal, from four samples round the point.
  const e = 0.006;
  final f1 = field(Vector3(p.x + e, p.y - e, p.z - e)), f2 = field(Vector3(p.x - e, p.y - e, p.z + e));
  final f3 = field(Vector3(p.x - e, p.y + e, p.z - e)), f4 = field(Vector3(p.x + e, p.y + e, p.z + e));
  final n = Vector3(f1 - f2 - f3 + f4, -f1 - f2 + f3 + f4, -f1 + f2 - f3 + f4);
  if (n.length2 > 1e-20) n.normalize();
  // How shut in it is: open air gives the step back as the distance.
  final o1 = field(p + n * 0.02), o2 = field(p + n * 0.055);
  final occluded = (((0.02 - o1) / 0.02) * 0.5 + ((0.055 - o2) / 0.055) * 0.5).clamp(0.0, 1.0);
  final ao = 1 - 0.6 * occluded;
  final curl = _fur(p);
  final strands = _noise(p.x * 260 + 3, p.y * 260 + 7, p.z * 260 + 1);
  final mottle = _noise(p.x * 11 + 5, p.y * 11, p.z * 11 + 9);
  final k = (0.84 + 0.24 * curl) * (0.9 + 0.2 * strands) * (0.94 + 0.12 * mottle) * ao;
  // Hollows go a warmer, deeper brown; tips a touch more golden.
  final warm = 1 - curl;
  return Vector4(
    (base.x * k * (1 + 0.04 * curl)).clamp(0.0, 1.0),
    (base.y * k * (1 - 0.06 * warm)).clamp(0.0, 1.0),
    (base.z * k * (1 - 0.14 * warm)).clamp(0.0, 1.0),
    1,
  );
}

/// The head's outward normal at [p].
Vector3 _headNormal(Vector3 p) {
  const e = 0.002;
  final n = Vector3(
    _headField(Vector3(p.x + e, p.y, p.z)) - _headField(Vector3(p.x - e, p.y, p.z)),
    _headField(Vector3(p.x, p.y + e, p.z)) - _headField(Vector3(p.x, p.y - e, p.z)),
    _headField(Vector3(p.x, p.y, p.z + e)) - _headField(Vector3(p.x, p.y, p.z - e)),
  );
  return n.length2 > 1e-20 ? (n..normalize()) : Vector3(0, 0, 1);
}

/// Where a ray from [from] along [dir] first meets the head's surface.
Vector3 _hitHead(Vector3 from, Vector3 dir) {
  var p = from.clone();
  var travelled = 0.0;
  for (int k = 0; k < 300; k++) {
    final d = _headField(p);
    if (d < 0.0005) break;
    final step = math.max(d * 0.8, 0.0008);
    p += dir * step;
    // A miss: stop rather than march off for ever.
    travelled += step;
    if (travelled > 1) break;
  }
  return p;
}

/// Where Luna is in each joint: one frame of an animation. Poses blend
/// linearly, so moves cross-fade.
class _Pose {
  _Pose();

  /// Body: up (m), forward (m) and pitch (radians, + nose down).
  double y = 0, z = 0, pitch = 0;

  /// Head: pitch (+ nose down) and turn (+ to her left).
  double headPitch = 0, headTurn = 0;

  /// Legs, front-left, front-right, back-left, back-right: the swing at the
  /// shoulder or hip (+ the paw goes back) and the bend at the knee
  /// (+ the paw goes back).
  final List<double> hip = List<double>.filled(4, 0), knee = List<double>.filled(4, 0);

  /// Tail: lift (+ up and over) and wag amplitude and speed.
  double tailLift = 0, wag = 0.4, wagSpeed = 9;

  void addScaled(_Pose o, double w) {
    y += o.y * w;
    z += o.z * w;
    pitch += o.pitch * w;
    headPitch += o.headPitch * w;
    headTurn += o.headTurn * w;
    for (int i = 0; i < 4; i++) {
      hip[i] += o.hip[i] * w;
      knee[i] += o.knee[i] * w;
    }
    tailLift += o.tailLift * w;
    wag += (o.wag - 0.4) * w;
    wagSpeed += (o.wagSpeed - 9) * w;
  }
}

enum _Move { stand, walk, run, sit, bow }

/// Luna's gaits and poses, for [Luna.gait] (in the same order as _Move).
enum LunaGait { stand, walk, run, sit, bow }

class Luna extends Model {
  /// [cartoon]: drawn like the 2D art (Luna World's sprites and the
  /// books): flat colour in two bands of light, an ink outline, and a
  /// bigger head.
  Luna(super.scene, {this.cartoon = false});

  /// Luna in the cartoon style.
  Luna.cartoon(Scene3D scene) : this(scene, cartoon: true);

  final bool cartoon;

  @override
  String get name => cartoon ? 'Luna (cartoon)' : 'Luna';

  @override
  String get blurb => 'Goldendoodle · good girl · walks, runs, jumps and talks';

  @override
  Vector3 get focus => Vector3(0, 0.38, 0.04);

  @override
  double get viewDistance => 2.4;

  @override
  Vector3 get noseView => Vector3(0, 0.66, 0.42);

  @override
  Vector3 get tailView => Vector3(0, 0.55, -0.3);

  // Hair is matte: no shiny highlight (that's what made it look plastic).
  late final Surface _furSurface =
      cartoon ? Surface(specular: 0, toonBands: 2) : Surface(specular: 0.02, shininess: 3);
  late final Surface _shiny =
      cartoon ? Surface(unlit: true) : Surface(specular: 0.9, shininess: 100, reflectivity: 0.2);

  /// How long the cartoon's legs are, of the realistic ones, and so how
  /// far her body sits lower.
  double get _drop => cartoon ? _hipY - (_toonUpper + _toonPawBottom) : 0;

  /// The cartoon's ink line, in metres.
  static const double _ink = 0.009;

  /// The cartoon's meshes by part. They're always the same and take a second
  /// or more to model, so every cartoon Luna shares one set.
  static final Map<String, Mesh> _cartoonMeshes = {};
  static Future<void>? _warming;

  /// Model the cartoon's meshes ahead of time, off the main thread, so the
  /// next [Luna.cartoon] builds at once. Safe to call again.
  static Future<void> warmCartoon() => _warming ??= () async {
        if (_cartoonMeshes.isNotEmpty) return;
        final made = await compute(_modelCartoon, null);
        made.forEach((key, mesh) => _cartoonMeshes.putIfAbsent(key, () => mesh));
      }();

  static Map<String, Mesh> _modelCartoon(void _) {
    Luna.cartoon(Scene3D()).build();
    return _cartoonMeshes;
  }

  /// The mesh for part [key]: modelled by [make], once for the cartoon.
  Mesh _shape(String key, Mesh Function() make) => cartoon ? _cartoonMeshes.putIfAbsent(key, make) : make();

  /// Add part [key], modelled by [make], under [parent], and its ink line
  /// for the cartoon.
  void _part(String key, Entity parent, Mesh Function() make) {
    final mesh = _shape(key, make);
    scene.add(mesh, parent: parent, surface: _furSurface);
    if (cartoon) {
      scene.add(_shape('$key ink', () => outlineShell(mesh, _ink)), parent: parent, surface: outlineSurface());
    }
  }

  /// The cartoon's lower leg: the coat, with dark pads on the sole of the
  /// paw (a big pad behind and three toe beans in front, as the drawings
  /// show when she lifts a foot).
  Vector4 _pawColour(Vector3 p) {
    if (p.y > -0.105) return _toonCoat;
    double spot(double x, double z, double rx, double rz) {
      final dx = (p.x - x) / rx, dz = (p.z - z) / rz;
      return dx * dx + dz * dz;
    }

    final onPad = spot(0, 0.012, 0.036, 0.03) < 1 ||
        spot(-0.03, 0.06, 0.014, 0.016) < 1 ||
        spot(0, 0.072, 0.014, 0.016) < 1 ||
        spot(0.03, 0.06, 0.014, 0.016) < 1;
    return onPad ? _padColour : _toonCoat;
  }

  /// The coat's colour at [p]: textured, or flat for the cartoon.
  Vector4 _coatOf(Vector3 p, Vector4 base, double Function(Vector3) field) =>
      cartoon ? (identical(base, _muzzle) ? _toonMuzzle : _toonCoat) : _coatAt(p, base, field);

  // The body's middle: it pitches and bobs about here.
  static final Vector3 _centre = Vector3(0, 0.37, 0);
  static final List<Vector3> _hips = <Vector3>[
    Vector3(0.085, _hipY, 0.15),
    Vector3(-0.085, _hipY, 0.15),
    Vector3(0.09, _hipY, -0.18),
    Vector3(-0.09, _hipY, -0.18),
  ];

  late final Entity _body, _bodyHolder, _head, _tail, _mouthOpen;
  final List<Entity> _upperLegs = <Entity>[], _lowerLegs = <Entity>[];

  // The ears: their hinges, and each one's swing (out, back) and speed.
  final List<Entity> _ears = <Entity>[];
  final List<Vector2> _earAngle = <Vector2>[Vector2.zero(), Vector2.zero()];
  final List<Vector2> _earSpin = <Vector2>[Vector2.zero(), Vector2.zero()];
  final List<Vector3?> _earPos = <Vector3?>[null, null], _earVel = <Vector3?>[null, null];
  final List<Vector3> _earAcc = <Vector3>[Vector3.zero(), Vector3.zero()];

  double _clock = 0;
  _Move _move = _Move.stand;
  final Map<_Move, double> _weights = <_Move, double>{for (final m in _Move.values) m: m == _Move.stand ? 1 : 0};

  // One-shots and the mouth.
  double _jump = -1, _tiltFor = 0, _tilt = 0, _barkFor = 0, _panting = 0, _pantFor = 0;
  bool _pant = false, _talk = false;
  double _open = 0;

  // Where the mouth is: the middle of the smile, on the muzzle.
  late final Vector3 _smile;

  @override
  List<ModelAction> get actions => <ModelAction>[
    (label: _move == _Move.walk ? 'Stop' : 'Walk', run: () => _go(_Move.walk)),
    (label: _move == _Move.run ? 'Stop' : 'Run', run: () => _go(_Move.run)),
    (label: 'Jump', run: () {
      if (_jump < 0 && _move != _Move.sit && _move != _Move.bow) _jump = 0;
    }),
    (label: _move == _Move.sit ? 'Stand' : 'Sit', run: () => _go(_Move.sit)),
    (label: _move == _Move.bow ? 'Stand' : 'Play bow', run: () => _go(_Move.bow)),
    (label: _pant ? 'Stop panting' : 'Pant', run: () => _pant = !_pant),
    (label: _talk ? 'Hush' : 'Talk', run: () => _talk = !_talk),
    (label: 'Bark', run: () => _barkFor = 0.75),
    (label: 'Tilt head', run: () => _tiltFor = 1.8),
  ];

  /// Start [m], or back to standing if she is already doing it.
  void _go(_Move m) => _move = _move == m ? _Move.stand : m;

  /// What she is doing, for a game driving her: she eases from one gait to
  /// the next.
  LunaGait get gait => LunaGait.values[_move.index];
  set gait(LunaGait g) => _move = _Move.values[g.index];

  // Where a game hangs clothes on her (hats, collars, shirts, shoes):

  /// The head, in its own coordinates: the pivot at the origin, the muzzle
  /// toward +z, the top of the head at about (0, 0.31, 0.03). Things added
  /// here grow with the cartoon's big head and turn and tilt with it.
  Entity get headMount => _head;

  /// The body, in the model's coordinates (y up, nose toward +z, feet at
  /// y = 0 when standing); it pitches and bobs with her.
  Entity get bodyMount => _bodyHolder;

  /// The four lower legs (front left, front right, back left, back right),
  /// each in its own coordinates: the knee at the origin, the sole of the
  /// paw at y = -0.123 (cartoon).
  List<Entity> get pawMounts => List<Entity>.unmodifiable(_lowerLegs);

  /// The cartoon body's surface (signed distance, model coordinates,
  /// without fur), for fitting clothes over it.
  static double cartoonBodySurface(Vector3 p) {
    _cartoonCoat = true;
    try {
      return _bodyShape(p);
    } finally {
      _cartoonCoat = false;
    }
  }

  /// The cartoon head's surface (head coordinates, without hair).
  static double cartoonHeadSurface(Vector3 p) {
    _cartoonCoat = true;
    try {
      return _headShape(p);
    } finally {
      _cartoonCoat = false;
    }
  }

  /// The cartoon lower leg's surface (lower-leg coordinates).
  static double cartoonPawSurface(Vector3 p) => _toonLowerLeg(p);

  /// How wide the cartoon's ink lines are, for matching clothes to her.
  static const double inkWidth = _ink;

  /// Jump, if she is standing, walking or running.
  void jump() {
    if (_jump < 0 && _move != _Move.sit && _move != _Move.bow) _jump = 0;
  }

  /// Bark once.
  void bark() => _barkFor = 0.75;

  /// Tilt her head, as if asking a question.
  void tiltHead() => _tiltFor = 1.8;

  @override
  void build() {
    _cartoonCoat = cartoon;
    try {
      _build();
    } finally {
      _cartoonCoat = false;
    }
  }

  void _build() {
    root = scene.group();
    // The body pitches and bobs as a whole: the head, tail and legs ride
    // on it.
    _body = scene.group(parent: root, position: _centre);
    final holder = _bodyHolder = scene.group(parent: _body, position: -_centre);
    Mesh body() => sdfMesh(_bodyField, Vector3(-0.23, 0.17, -0.43), Vector3(0.23, 0.73, 0.43), 0.007,
        color: (p) => _coatOf(p, _coat, _bodyField));
    _part('body', holder, body);

    // Legs: one upper and one lower mesh, shared by all four.
    late final upper = cartoon
        ? sdfMesh(_toonUpperLeg, Vector3(-0.09, -0.2, -0.09), Vector3(0.09, 0.13, 0.09), 0.006, color: (_) => _toonCoat)
        : sdfMesh(_upperLeg, Vector3(-0.09, -0.21, -0.09), Vector3(0.09, 0.13, 0.09), 0.006,
            color: (p) => _coatOf(p, _coat, _upperLeg));
    late final lower = cartoon
        ? sdfMesh(_toonLowerLeg, Vector3(-0.09, -0.15, -0.09), Vector3(0.09, 0.11, 0.13), 0.006, color: _pawColour)
        : sdfMesh(_lowerLeg, Vector3(-0.09, -0.19, -0.09), Vector3(0.09, 0.09, 0.13), 0.006,
            color: (p) => _coatOf(p, _coat, _lowerLeg));
    for (final hip in _hips) {
      final u = scene.group(parent: _body, position: hip - _centre);
      _part('upper', u, () => upper);
      final l = scene.group(parent: u, position: Vector3(0, cartoon ? -_toonUpper : -_upper, 0));
      _part('lower', l, () => lower);
      _upperLegs.add(u);
      _lowerLegs.add(l);
    }

    _head = scene.group(parent: _body, position: _headPivot - _centre);
    // The drawings give her a big, chibi head.
    if (cartoon) scene.setScale(_head, Vector3.all(1.32));
    Mesh head() => cartoon
        ? sdfMesh(_toonHeadField, Vector3(-0.27, -0.17, -0.2), Vector3(0.27, 0.43, 0.32), 0.006, color: (_) => _toonCoat)
        : sdfMesh(_headField, Vector3(-0.21, -0.17, -0.15), Vector3(0.21, 0.34, 0.32), 0.006,
        color: (p) {
          final c = _coatOf(p, _onMuzzle(p) ? _muzzle : _coat, _headField);
          // Darker brows (the drawings have none).
          final b = cartoon ? 0.0 : _onBrow(p);
          return b > 0 ? c + (_browColour - c) * b : c;
        });
    _part('head', _head, head);
    if (cartoon) {
      // The beard, its own part so it gets its own ink line over the face.
      Mesh beard() => sdfMesh(_beardField, Vector3(-0.2, -0.08, 0.04), Vector3(0.2, 0.16, 0.32), 0.005,
          color: (_) => _toonMuzzle);
      _part('beard', _head, beard);
    }
    // The ears, each on its hinge, a shade darker.
    for (int i = 0; i < 2; i++) {
      final s = i == 0 ? 1.0 : -1.0;
      final field = i == 0 ? _leftEar : _rightEar;
      Mesh ear() => sdfMesh(field, Vector3(s > 0 ? -0.1 : -0.15, -0.35, -0.16), Vector3(s > 0 ? 0.15 : 0.1, 0.07, 0.16), 0.006,
          color: (p) {
            // A lighter, warm tan on the inside of the ear.
            final k = _innerEar(p, s);
            if (cartoon) return _toonCoat;
            return _coatAt(p, k > 0 ? _coatDark + (_innerEarTan - _coatDark) * k : _coatDark, field);
          });
      final g = scene.group(parent: _head, position: (cartoon ? _toonEarHinges : _earHinges)[i]);
      _part('ear $i', g, ear);
      _ears.add(g);
    }
    _face();

    _tail = scene.group(parent: _body, position: _tailPivot - _centre);
    Mesh tail() => cartoon
        ? sdfMesh(_toonTailField, Vector3(-0.16, -0.08, -0.3), Vector3(0.16, 0.4, 0.14), 0.006, color: (_) => _toonCoat)
        : sdfMesh(_tailField, Vector3(-0.08, -0.08, -0.17), Vector3(0.08, 0.27, 0.1), 0.006,
            color: (p) => _coatOf(p, _coat, _tailField));
    _part('tail', _tail, tail);
    // The drawings' tail is a big, proud plume.
    if (cartoon) scene.setScale(_tail, Vector3.all(1.3));
    _pose(0);
  }

  /// The cartoon's face, as the drawings ink it: small, tall black oval
  /// eyes with a glint, a tick over each, a wide rounded button nose in dark
  /// brown, and a line from it down into a big upturned smile.
  void _cartoonFace() {
    if (!_cartoonMeshes.containsKey('glint')) _shapeCartoonFace();
    scene.add(_cartoonMeshes['face']!, parent: _head, surface: _shiny);
    _part('nose', _head, () => _cartoonMeshes['nose']!);
    scene.add(_cartoonMeshes['glint']!, parent: _head, surface: Surface(unlit: true, castsShadow: false));
  }

  void _shapeCartoonFace() {
    final back = Vector3(0, 0, -1);
    final ink = MeshBuilder()..color = _black;
    // A flattened ellipsoid lying on the head at [at], facing out along
    // the surface: [r] its half width, height and depth.
    void onSkin(MeshBuilder b, Vector3 at, Vector3 r, {Vector4? color, double lift = 0}) {
      final n = _headNormal(at);
      final m = Matrix4.compose(at + n * lift, Quaternion.fromTwoVectors(Vector3(0, 0, 1), n), r);
      b.withTransform(m, () => b.sphere(Vector3.zero(), 1, segments: 20, rings: 12, color: color));
    }

    for (final side in <double>[1, -1]) {
      final eye = _hitHead(Vector3(side * 0.07, 0.155, 0.4), back);
      onSkin(ink, eye, Vector3(0.016, 0.022, 0.009));
      onSkin(ink, eye + Vector3(side * 0.004 + 0.003, 0.009, 0), Vector3(0.0045, 0.0055, 0.004),
          color: rgb(1, 1, 1), lift: 0.008);
      // The tick over the eye, sloping down to the outside.
      Vector3 brow(double t) =>
          _hitHead(Vector3(side * (0.055 + 0.035 * t), 0.2 - 0.012 * t * t, 0.4), back) + Vector3(0, 0, 0.002);
      for (int k = 0; k < 4; k++) {
        tube(ink, brow(k / 4), brow((k + 1) / 4), 0.0042, segments: 8);
      }
    }
    // The smile: a line down from the nose, then a wide U turning up at
    // its ends into the cheeks.
    final nose = _hitHead(Vector3(0, 0.09, 0.4), back);
    final top = _hitHead(Vector3(0, 0.05, 0.4), back);
    tube(ink, nose + Vector3(0, -0.02, 0.002), top + Vector3(0, 0, 0.003), 0.005, segments: 8);
    for (final side in <double>[1, -1]) {
      Vector3 pt(double t) =>
          _hitHead(Vector3(side * 0.068 * t, 0.048 + 0.03 * t * t * t, 0.4), back) + Vector3(0, 0, 0.002);
      for (int k = 0; k < 8; k++) {
        tube(ink, pt(k / 8), pt((k + 1) / 8), 0.0052, segments: 8);
      }
    }
    _cartoonMeshes['face'] = ink.build();
    // The nose: a wide rounded triangle, dark brown, with a glint.
    final nb = MeshBuilder()..color = rgb(0.09, 0.06, 0.05);
    nb.withTransform(Matrix4.compose(nose + Vector3(0, 0.004, -0.008), Quaternion.identity(), Vector3(0.034, 0.022, 0.026)),
        () => nb.sphere(Vector3.zero(), 1, segments: 24, rings: 14));
    nb.withTransform(Matrix4.compose(nose + Vector3(0, -0.009, -0.006), Quaternion.identity(), Vector3(0.017, 0.016, 0.022)),
        () => nb.sphere(Vector3.zero(), 1, segments: 18, rings: 10));
    _cartoonMeshes['nose'] = nb.build();
    final glint = MeshBuilder()..color = rgb(0.5, 0.45, 0.45);
    glint.withTransform(
        Matrix4.compose(nose + Vector3(-0.009, 0.015, 0.01), Quaternion.axisAngle(Vector3(1, 0, 0), -0.6), Vector3(0.009, 0.005, 0.004)),
        () => glint.sphere(Vector3.zero(), 1, segments: 12, rings: 8));
    _cartoonMeshes['glint'] = glint.build();
  }

  void _face() {
    if (cartoon) {
      _cartoonFace();
    } else {
      _features();
    }
    _mouthShape();
  }

  /// The realistic face's eyes, nose and smile.
  void _features() {
    // A black button nose and big shiny eyes set into the surface, and a
    // smile under the nose.
    final f = MeshBuilder()..color = _black;
    final back = Vector3(0, 0, -1);
    final nose = _hitHead(Vector3(0, 0.088, 0.4), back);
    f.sphere(nose + Vector3(0, 0, -0.004), 0.03, segments: 20, rings: 12);
    for (final side in <double>[1, -1]) {
      final eye = _hitHead(Vector3(side * 0.066, 0.15, 0.4), back);
      f.sphere(eye + Vector3(0, 0, -0.006), 0.022, segments: 18, rings: 12);
      f.sphere(eye + Vector3(side * 0.005 + 0.002, 0.009, 0.012), 0.0055, segments: 8, rings: 5, color: rgb(1, 1, 1));
    }
    final top = _hitHead(Vector3(0, 0.06, 0.4), back);
    tube(f, nose + Vector3(0, -0.022, 0.002), top + Vector3(0, -0.01, 0.003), 0.0045, segments: 8);
    for (final side in <double>[1, -1]) {
      Vector3 pt(double t) => _hitHead(Vector3(side * 0.05 * t, 0.048 + 0.018 * t * t, 0.4), back) + Vector3(0, 0, 0.002);
      for (int k = 0; k < 6; k++) {
        tube(f, pt(k / 6), pt((k + 1) / 6), 0.0045, segments: 8);
      }
    }
    scene.add(f.build(), parent: _head, surface: _shiny);
  }

  void _mouthShape() {
    final back = Vector3(0, 0, -1);
    // The mouth, cartoon style as in the drawing: under the smile line a
    // dark crescent that opens (it is drawn full open, lying on the muzzle,
    // and squashed up to the smile to shut it), and a little pink tongue
    // that hangs out of it.
    _smile = _hitHead(Vector3(0, 0.05, 0.4), back);
    _mouthOpen = scene.group(parent: _head, position: _smile);
    const w = 0.05, depth = 0.072, nu = 18, nv = 10;
    Vector3 on(double u, double v) {
      final x = u * w;
      final top = 0.05 + 0.014 * (x / w) * (x / w);
      final y = top - v * depth * math.pow(1 - (x / w) * (x / w), 0.6).toDouble();
      final s = _hitHead(Vector3(x, y, 0.4), back);
      // Lifted off the skin (clear of the fur) along its normal.
      return s + _headNormal(s) * 0.004 - _smile;
    }
    Mesh mouth() {
    final m = MeshBuilder()..color = rgb(0.32, 0.06, 0.08);
    final grid = <List<Vector3>>[
      for (int j = 0; j <= nv; j++) <Vector3>[for (int i = 0; i <= nu; i++) on(-1 + 2 * i / nu, j / nv)],
    ];
    for (int j = 0; j < nv; j++) {
      for (int i = 0; i < nu; i++) {
        // Counter-clockwise seen from the front (+z).
        m.tri(grid[j][i], grid[j + 1][i], grid[j + 1][i + 1]);
        m.tri(grid[j][i], grid[j + 1][i + 1], grid[j][i + 1]);
      }
    }
    return m.build();
    }

    scene.add(_shape('mouth', mouth), parent: _mouthOpen, surface: Surface(specular: 0.25, shininess: 20, doubleSided: true));
    // The tongue, as in the drawing: a pink half-moon lying in the bottom
    // of the open mouth, curving with the muzzle and peeking just past the
    // lower lip, with a soft crease down its middle. It opens and shuts
    // with the mouth.
    const tw = 0.033, tu = 16, tv = 10;
    Vector3 tongueAt(double u, double v) {
      final x = u * tw;
      final round = math.sqrt(math.max(0.0, 1 - u * u));
      final edge = depth * math.pow(1 - (x / w) * (x / w), 0.6).toDouble(); // the opening's depth here
      final top = 0.05 - edge * 0.38;
      final bottom = 0.05 - edge - 0.011 * round; // just past the lip
      final y = top + (bottom - top) * v * (0.3 + 0.7 * round);
      // Raised into a soft mound, highest along the middle.
      final lift = 0.0055 + 0.008 * round * math.sin(math.pi * math.min(1.0, v * 1.05));
      final s = _hitHead(Vector3(x, y, 0.4), back);
      return s + _headNormal(s) * lift - _smile;
    }

    Mesh tongue() {
    final tg = MeshBuilder();
    final tGrid = <List<Vector3>>[
      for (int j = 0; j <= tv; j++) <Vector3>[for (int i = 0; i <= tu; i++) tongueAt(-1 + 2 * i / tu, j / tv)],
    ];
    for (int j = 0; j < tv; j++) {
      for (int i = 0; i < tu; i++) {
        // Pink, a little deeper toward the back and along the crease.
        final u = (-1 + 2 * (i + 0.5) / tu).abs();
        final crease = u < 0.12 ? 0.85 : 1.0;
        final shade = (0.86 + 0.14 * (j + 0.5) / tv) * crease;
        final col = Vector4(_tonguePink.x * shade, _tonguePink.y * shade, _tonguePink.z * shade, 1);
        tg.tri(tGrid[j][i], tGrid[j + 1][i], tGrid[j + 1][i + 1], color: col);
        tg.tri(tGrid[j][i], tGrid[j + 1][i + 1], tGrid[j][i + 1], color: col);
      }
    }
    return tg.build();
    }

    // The cartoon's tongue is flat bright pink, as drawn.
    scene.add(_shape('tongue', tongue),
        parent: _mouthOpen,
        surface: cartoon
            ? Surface(unlit: true, doubleSided: true, castsShadow: false)
            : Surface(specular: 0.2, shininess: 24, doubleSided: true));
    scene.setScale(_mouthOpen, Vector3(1, 0.001, 1));
  }

  // ---------------------------------------------------------------- poses

  /// Standing: breathing, the odd glance round.
  _Pose _stand(double t) => _Pose()
    ..y = math.sin(t * 2.2) * 0.003
    ..headTurn = 0.25 * math.sin(t * 0.37) * math.max(0, math.sin(t * 0.21))
    ..headPitch = 0.04 * math.sin(t * 0.5)
    ..wag = 0.4;

  /// A trot: diagonal legs together, the body bobbing twice a stride.
  _Pose _walk(double t) {
    final p = _Pose();
    final ph = t * 2 * math.pi * 1.7;
    const offsets = <double>[0, math.pi, math.pi, 0]; // FL with BR, FR with BL
    for (int i = 0; i < 4; i++) {
      final s = ph + offsets[i];
      p.hip[i] = -0.38 * math.sin(s);
      // The knee folds while the leg swings forward, off the ground.
      p.knee[i] = 0.75 * math.max(0, math.cos(s)) * (i < 2 ? 1 : 0.8);
    }
    p
      ..y = 0.012 * math.cos(ph * 2)
      ..pitch = 0.02 * math.sin(ph * 2)
      ..headPitch = -0.05 + 0.04 * math.sin(ph * 2)
      ..wag = 0.5
      ..wagSpeed = 10;
    return p;
  }

  /// A bounding run: front legs together, then back legs, the body rocking
  /// and stretching.
  _Pose _run(double t) {
    final p = _Pose();
    final ph = t * 2 * math.pi * 2.6;
    for (int i = 0; i < 4; i++) {
      final front = i < 2;
      final s = ph + (front ? 0 : math.pi * 0.85) + (i.isOdd ? 0.25 : 0);
      p.hip[i] = (front ? -0.75 : -0.7) * math.sin(s) + (front ? -0.1 : 0.1);
      p.knee[i] = 1.2 * math.max(0, math.cos(s));
    }
    p
      ..y = 0.035 + 0.04 * math.sin(ph)
      ..pitch = 0.12 * math.sin(ph + 0.6)
      ..headPitch = -0.15 + 0.08 * math.sin(ph + 1.2)
      ..tailLift = -0.4
      ..wag = 0.25
      ..wagSpeed = 7;
    return p;
  }

  /// Sitting: back legs folded under, chest up, front legs straight.
  _Pose _sit(double t) {
    final p = _Pose()
      ..pitch = -0.55
      ..y = -0.075
      ..z = -0.03
      ..headPitch = 0.22 + 0.03 * math.sin(t * 2.2)
      ..tailLift = -0.7
      ..wag = 0.55
      ..wagSpeed = 7;
    for (int i = 0; i < 2; i++) {
      p.hip[i] = 0.5; // keep the front legs plumb as the body tips back
      p.knee[i] = 0;
    }
    for (int i = 2; i < 4; i++) {
      p.hip[i] = -0.75;
      p.knee[i] = 1.85;
    }
    return p;
  }

  /// The play bow: front end down on the elbows, rump up, tail going.
  _Pose _bow(double t) {
    final p = _Pose()
      ..pitch = 0.42
      ..y = -0.06
      ..headPitch = -0.55 + 0.05 * math.sin(t * 5)
      ..tailLift = 0.3
      ..wag = 0.8
      ..wagSpeed = 15;
    for (int i = 0; i < 2; i++) {
      p.hip[i] = -1.25;
      p.knee[i] = -0.2;
    }
    for (int i = 2; i < 4; i++) {
      p.hip[i] = -0.42;
      p.knee[i] = 0;
    }
    return p;
  }

  /// A jump, [t] seconds in: crouch, spring up with the front legs tucked
  /// and the back legs kicked out, land and settle. Null when done.
  _Pose? _jumpAt(double t) {
    const crouch = 0.28, air = 0.62, land = 0.25;
    if (t > crouch + air + land) return null;
    final p = _Pose()..wag = 0.6;
    if (t < crouch) {
      final k = math.sin(t / crouch * math.pi / 2);
      p
        ..y = -0.07 * k
        ..pitch = -0.08 * k
        ..headPitch = 0.1 * k;
      for (int i = 0; i < 4; i++) {
        p.hip[i] = (i < 2 ? -0.45 : -0.6) * k;
        p.knee[i] = (i < 2 ? 0.75 : 1.1) * k;
      }
    } else if (t < crouch + air) {
      final s = (t - crouch) / air; // 0..1 through the air
      p
        ..y = 0.4 * 4 * s * (1 - s)
        ..z = 0.05 * math.sin(s * math.pi)
        ..pitch = -0.35 * math.cos(s * math.pi)
        ..headPitch = -0.1 * math.cos(s * math.pi)
        ..tailLift = -0.5;
      final tuck = math.sin(s * math.pi);
      for (int i = 0; i < 4; i++) {
        if (i < 2) {
          p.hip[i] = -0.8 * tuck + 0.35 * (1 - tuck) * (s > 0.5 ? -1 : 1);
          p.knee[i] = 1.4 * tuck;
        } else {
          p.hip[i] = 0.75 * tuck + 0.3 * s;
          p.knee[i] = -0.2 * tuck + 0.6 * s;
        }
      }
    } else {
      final s = (t - crouch - air) / land;
      final k = math.sin(s * math.pi);
      p
        ..y = -0.06 * k
        ..pitch = 0.1 * k
        ..headPitch = 0.1 * k;
      for (int i = 0; i < 4; i++) {
        p.hip[i] = -0.4 * k;
        p.knee[i] = 0.7 * k;
      }
    }
    return p;
  }

  _Pose _poseFor(_Move m, double t) => switch (m) {
        _Move.stand => _stand(t),
        _Move.walk => _walk(t),
        _Move.run => _run(t),
        _Move.sit => _sit(t),
        _Move.bow => _bow(t),
      };

  void _pose(double dt) {
    final t = _clock;
    // Cross-fade between moves over about a third of a second.
    for (final m in _Move.values) {
      final want = m == _move ? 1.0 : 0.0;
      _weights[m] = _weights[m]! + (want - _weights[m]!) * math.min(1, dt * 4.5);
    }
    final pose = _Pose()..wag = 0.4;
    var sum = 0.0;
    for (final m in _Move.values) {
      sum += _weights[m]!;
    }
    for (final m in _Move.values) {
      final w = _weights[m]! / math.max(sum, 1e-6);
      if (w > 1e-3) pose.addScaled(_poseFor(m, t), w);
    }
    // A jump plays over whatever she is doing.
    if (_jump >= 0) {
      final j = _jumpAt(_jump);
      if (j == null) {
        _jump = -1;
        _pantFor = 4; // puffed after a jump
      } else {
        _blendInto(pose, j, math.min(1.0, _jump / 0.08));
      }
    }

    scene.setPosition(_body, _centre + Vector3(0, pose.y - _drop, pose.z));
    scene.setRotation(_body, Quaternion.axisAngle(Vector3(1, 0, 0), pose.pitch));
    for (int i = 0; i < 4; i++) {
      scene.setRotation(_upperLegs[i], Quaternion.axisAngle(Vector3(1, 0, 0), pose.hip[i]));
      scene.setRotation(_lowerLegs[i], Quaternion.axisAngle(Vector3(1, 0, 0), pose.knee[i]));
    }
    // The head: tilt when asked, look about, bob while talking or barking.
    if (_tiltFor > 0) _tiltFor -= dt;
    _tilt += ((_tiltFor > 0 ? 0.32 : 0.0) - _tilt) * math.min(1, dt * 6);
    final chatter = _talk ? 0.04 * math.sin(t * 7.3) : 0.0;
    final bark = _barkFor > 0 ? -0.12 * math.max(0, math.sin(_barkFor * math.pi * 4)) : 0.0;
    scene.setRotation(
        _head,
        Quaternion.axisAngle(Vector3(0, 1, 0), pose.headTurn) *
            Quaternion.axisAngle(Vector3(0, 0, 1), _tilt) *
            Quaternion.axisAngle(Vector3(1, 0, 0), _headNod(pose) + chatter + bark));
    scene.setRotation(
        _tail,
        Quaternion.axisAngle(Vector3(0, 1, 0), math.sin(t * pose.wagSpeed) * pose.wag) *
            Quaternion.axisAngle(Vector3(1, 0, 0), -0.15 + pose.tailLift));
  }

  /// How far the head pitches on the body. The cartoon's big head sits
  /// on her shoulders as in the drawings, so it only nods: it mostly rides
  /// along with the body rather than holding itself level, which would lift
  /// it off the neck and bare the throat.
  double _headNod(_Pose pose) =>
      cartoon ? (pose.headPitch * 0.55 - pose.pitch * 0.2).clamp(-0.3, 0.25) : pose.headPitch - pose.pitch * 0.6;

  void _blendInto(_Pose into, _Pose j, double w) {
    into
      ..y = into.y * (1 - w) + j.y * w
      ..z = into.z * (1 - w) + j.z * w
      ..pitch = into.pitch * (1 - w) + j.pitch * w
      ..headPitch = into.headPitch * (1 - w) + j.headPitch * w
      ..tailLift = into.tailLift * (1 - w) + j.tailLift * w
      ..wag = into.wag * (1 - w) + j.wag * w;
    for (int i = 0; i < 4; i++) {
      into.hip[i] = into.hip[i] * (1 - w) + j.hip[i] * w;
      into.knee[i] = into.knee[i] * (1 - w) + j.knee[i] * w;
    }
  }

  // ---------------------------------------------------------------- mouth

  void _mouth(double dt) {
    final t = _clock;
    if (_pantFor > 0) _pantFor -= dt;
    // Panting when asked, while running, and for a while after a jump.
    final panting = _pant || _move == _Move.run || _pantFor > 0;
    _panting += ((panting ? 1.0 : 0.0) - _panting) * math.min(1, dt * 3);
    var open = _panting * (0.39 + 0.05 * math.sin(t * 15));
    if (_talk) {
      // Chattering: syllables of different lengths and sizes.
      final s = math.sin(t * 9.1) * math.sin(t * 3.7 + 1) + 0.3 * math.sin(t * 17.3);
      open = math.max(open, 0.28 * math.max(0, s));
    }
    if (_barkFor > 0) {
      // Two sharp barks.
      _barkFor -= dt;
      open = math.max(open, 0.45 * math.max(0, math.sin(_barkFor * math.pi * 4)));
    }
    // The cartoon smiles with her mouth a little open, tongue showing.
    if (cartoon) open = math.max(open, 0.3);
    _open += (open - _open) * math.min(1, dt * 18);
    // The crescent opens down from the smile (0.45 is wide open).
    final o = (_open / 0.45).clamp(0.0, 1.0);
    scene.setScale(_mouthOpen, Vector3(1, math.max(o, 0.001), 1));
    // Quick breaths: the chest heaves.
    final heave = 1 + _panting * 0.02 * math.sin(t * 15);
    scene.setScale(_body, Vector3(heave, heave, 1));
  }

  @override
  void tick(double dt) {
    _clock += dt;
    if (_jump >= 0) _jump += dt;
    _pose(dt);
    _mouth(dt);
    _flop(dt);
  }

  /// The ears hang like pendulums from their hinges: they hang plumb when
  /// the head tilts, swing and bounce as she moves, float out as she falls
  /// through a jump and flap as she lands.
  void _flop(double dt) {
    if (dt <= 0) return;
    final h = worldMatrixOf(scene.world, _head);
    final r = h.getRotation()..transpose(); // world to head
    for (int i = 0; i < 2; i++) {
      final side = i == 0 ? 1.0 : -1.0;
      final at = h.transformed3((cartoon ? _toonEarHinges : _earHinges)[i].clone());
      // The hinge's acceleration, smoothed (from its last two moves).
      final last = _earPos[i];
      if (last != null) {
        final v = (at - last) / dt;
        final lastV = _earVel[i];
        if (lastV != null) {
          final a = (v - lastV) / dt;
          _earAcc[i] += (a - _earAcc[i]) * math.min(1, dt * 20);
        }
        _earVel[i] = v;
      }
      _earPos[i] = at;
      // Which way the ear hangs: along gravity less the head's own
      // acceleration, in the head's frame.
      final pull = Vector3(0, -9.8, 0) - _earAcc[i];
      final weight = (pull.length / 9.8).clamp(0.0, 1.0);
      final d = r.transformed(pull.normalized());
      final hangOut = math.atan2(d.x, -d.y), hangBack = -math.atan2(d.z, -d.y);
      // Weightless at the top of a jump: they float up and out.
      final targetOut = hangOut * weight + side * 0.9 * (1 - weight);
      final targetBack = hangBack * weight + 0.35 * (1 - weight);
      // A loose spring, lightly damped: floppy.
      final steps = (dt / (1 / 120)).ceil().clamp(1, 8);
      final h2 = dt / steps;
      for (int k = 0; k < steps; k++) {
        final stiff = cartoon ? 110.0 : 60.0, damp = cartoon ? 12.0 : 5.0;
        _earSpin[i].x += (stiff * (targetOut - _earAngle[i].x) - damp * _earSpin[i].x) * h2;
        _earSpin[i].y += (stiff * (targetBack - _earAngle[i].y) - damp * _earSpin[i].y) * h2;
        _earAngle[i].x = (_earAngle[i].x + _earSpin[i].x * h2).clamp(-1.3, 1.3);
        _earAngle[i].y = (_earAngle[i].y + _earSpin[i].y * h2).clamp(-1.2, 1.2);
      }
      if (cartoon) {
        // The cartoon's ears lie against the head: they may lift away
        // from it a little, never swing into it, and only sway a little
        // fore and aft.
        final out = side * _earAngle[i].x;
        if (out < 0 || out > 0.45) {
          _earAngle[i].x = side * out.clamp(0.0, 0.45);
          _earSpin[i].x = 0;
        }
        if (_earAngle[i].y.abs() > 0.25) {
          _earAngle[i].y = _earAngle[i].y.clamp(-0.25, 0.25);
          _earSpin[i].y = 0;
        }
      }
      scene.setRotation(_ears[i],
          Quaternion.axisAngle(Vector3(0, 0, 1), _earAngle[i].x) * Quaternion.axisAngle(Vector3(1, 0, 0), _earAngle[i].y));
    }
  }
}
