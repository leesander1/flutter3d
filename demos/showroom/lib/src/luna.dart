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

import 'package:flutter3d/flutter3d.dart';
import 'package:flutter3d/modeling.dart';

final Vector4 _coat = rgb(0.56, 0.34, 0.17);
final Vector4 _coatDark = rgb(0.45, 0.26, 0.12);
final Vector4 _muzzle = rgb(0.64, 0.42, 0.24);
final Vector4 _black = rgb(0.03, 0.025, 0.025);
final Vector4 _tonguePink = rgb(0.92, 0.45, 0.5);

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

/// The curly coat: 0 in the hollows between curls, 1 on their tops. Puffy
/// bumps (folded noise) about 2.5 cm across, with finer curls on them.
double _fur(Vector3 p) {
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

/// The body, neck and legs, in the dog's frame (before the fur).
double _bodyShape(Vector3 p) {
  var d = sdEllipsoid(p, Vector3(0, 0.37, -0.03), Vector3(0.155, 0.15, 0.25));
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.37, 0.13), Vector3(0.15, 0.17, 0.14)), 0.06);
  d = smoothUnion(d, sdEllipsoid(p, Vector3(0, 0.39, -0.19), Vector3(0.15, 0.15, 0.13)), 0.06);
  d = smoothUnion(d, sdCapsule(p, Vector3(0, 0.42, 0.15), Vector3(0, 0.6, 0.22), 0.1, 0.09), 0.05);
  for (final (x, z) in <(double, double)>[(0.085, 0.15), (-0.085, 0.15), (0.09, -0.18), (-0.09, -0.18)]) {
    var leg = sdCapsule(p, Vector3(x, 0.33, z), Vector3(x, 0.06, z + 0.01), 0.06, 0.064);
    leg = smoothUnion(leg, sdEllipsoid(p, Vector3(x, 0.035, z + 0.03), Vector3(0.066, 0.04, 0.082)), 0.03);
    d = smoothUnion(d, leg, 0.045);
  }
  return d;
}

/// How deep the fur is at [p] on the body: fluffier on the chest and the
/// legs' feathering.
double _bodyFur(Vector3 p) => p.z > 0.1 && p.y > 0.25 ? 0.008 : (p.y < 0.12 ? 0.007 : 0.005);

double _body(Vector3 p) {
  final d = _bodyShape(p);
  // The fur only matters near the skin (it is far cheaper to skip it).
  return d.abs() > 0.03 ? d : d - _bodyFur(p) * _fur(p);
}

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
  return d;
}

/// The ears: long flaps hanging beside the cheeks, tilted out a little.
double _ears(Vector3 p) {
  var d = 1.0;
  for (final s in <double>[1, -1]) {
    final c = Vector3(s * 0.168, 0.05, 0.03);
    d = math.min(d, sdEllipsoid(_turnZ(p, c, -s * 0.22), c, Vector3(0.055, 0.14, 0.085)));
  }
  return d;
}

bool _onMuzzle(Vector3 p) => sdEllipsoid(p, Vector3(0, 0.055, 0.2), Vector3(0.095, 0.085, 0.09)) < 0.0;

double _headFur(Vector3 p) {
  if (_ears(p) < 0.02) return 0.01; // the ears' long fur
  if (_onMuzzle(p)) return 0.002; // short on the face
  return p.y > 0.17 ? 0.01 : 0.006; // fluffy on the topknot
}

double _headField(Vector3 p) {
  final d = smoothUnion(_headShape(p), _ears(p), 0.015);
  return d.abs() > 0.03 ? d : d - _headFur(p) * _fur(p);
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

/// The coat's colour at [p]: darker in the curls' hollows.
Vector4 _coatAt(Vector3 p, Vector4 base) {
  final k = 0.82 + 0.26 * _fur(p);
  return Vector4(base.x * k, base.y * k, base.z * k, 1);
}

/// Where a ray from [from] along [dir] first meets the head's surface.
Vector3 _hitHead(Vector3 from, Vector3 dir) {
  var p = from.clone();
  for (int k = 0; k < 300; k++) {
    final d = _headField(p);
    if (d < 0.0005) break;
    p += dir * math.max(d * 0.8, 0.0008);
  }
  return p;
}

class Luna extends Model {
  Luna(super.scene);

  @override
  String get name => 'Luna';

  @override
  String get blurb => 'Goldendoodle · good girl · tap to wag';

  @override
  Vector3 get focus => Vector3(0, 0.38, 0.04);

  @override
  double get viewDistance => 2.4;

  @override
  Vector3 get noseView => Vector3(0, 0.66, 0.42);

  @override
  Vector3 get tailView => Vector3(0, 0.55, -0.3);

  final Surface _furSurface = Surface(specular: 0.1, shininess: 12);
  final Surface _shiny = Surface(specular: 0.9, shininess: 100, reflectivity: 0.2);

  late final Entity _head, _tail, _tongue;
  double _clock = 0, _tilt = 0, _tiltFor = 0, _wag = 1;
  bool _tongueOut = false;

  @override
  List<ModelAction> get actions => <ModelAction>[
    (label: 'Tilt head', run: () => _tiltFor = 1.8),
    (label: _tongueOut ? 'Tongue in' : 'Tongue out', run: () {
      _tongueOut = !_tongueOut;
      scene.setVisible(_tongue, _tongueOut);
    }),
    (label: _wag > 0.5 ? 'Calm down' : 'Wag', run: () => _wag = _wag > 0.5 ? 0.15 : 1),
  ];

  @override
  void build() {
    root = scene.group();
    final body = sdfMesh(_body, Vector3(-0.25, -0.01, -0.43), Vector3(0.25, 0.73, 0.43), 0.007,
        color: (p) => _coatAt(p, _coat));
    scene.add(body, parent: root, surface: _furSurface);

    _head = scene.group(parent: root, position: _headPivot);
    final head = sdfMesh(_headField, Vector3(-0.27, -0.17, -0.15), Vector3(0.27, 0.34, 0.32), 0.006, color: (p) {
      if (_ears(p) < 0.012) return _coatAt(p, _coatDark);
      if (_onMuzzle(p)) return _coatAt(p, _muzzle);
      return _coatAt(p, _coat);
    });
    scene.add(head, parent: _head, surface: _furSurface);
    _face();

    _tail = scene.group(parent: root, position: _tailPivot);
    final tail = sdfMesh(_tailField, Vector3(-0.08, -0.08, -0.17), Vector3(0.08, 0.27, 0.1), 0.006,
        color: (p) => _coatAt(p, _coat));
    scene.add(tail, parent: _tail, surface: _furSurface);
  }

  void _face() {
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
    final t = MeshBuilder()..color = _tonguePink;
    final tip = _hitHead(Vector3(0, 0.03, 0.4), back);
    t.withTransform(Matrix4.translationValues(tip.x, tip.y, tip.z)..scaleByVector3(Vector3(1, 0.4, 1)), () {
      t.sphere(Vector3.zero(), 0.03, segments: 14, rings: 8);
    });
    _tongue = scene.add(t.build(), parent: _head, surface: Surface(specular: 0.6, shininess: 60));
    scene.setVisible(_tongue, false);
  }

  @override
  void tick(double dt) {
    _clock += dt;
    // The tail wags; the head tilts when asked and bobs as she breathes.
    scene.setRotation(_tail, Quaternion.axisAngle(Vector3(0, 1, 0), math.sin(_clock * 11) * 0.45 * _wag) *
        Quaternion.axisAngle(Vector3(1, 0, 0), -0.15));
    if (_tiltFor > 0) _tiltFor -= dt;
    final want = _tiltFor > 0 ? 0.32 : 0.0;
    _tilt += (want - _tilt) * math.min(1, dt * 6);
    final bob = math.sin(_clock * 2.2) * 0.015;
    scene.setRotation(_head, Quaternion.axisAngle(Vector3(0, 0, 1), _tilt) * Quaternion.axisAngle(Vector3(1, 0, 0), bob));
  }
}
