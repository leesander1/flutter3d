/// A twin-engine fighter jet with missiles that fire, modelled in code.
///
/// A generic single-seat fighter: 15.8 m long, an 11 m swept wing, twin
/// tails canted outward, side intakes, a bubble canopy with the pilot in
/// it, and two engines with afterburners. It carries four short-range
/// missiles, on the wingtip rails and on pylons under the wings.
///
/// Its actions fire the missiles one at a time (each drops clear, lights
/// its motor and streaks off trailing smoke, then a fresh one is loaded)
/// and light the afterburners.
///
/// The model comes from the flutter3d showroom (demos/showroom), with hooks
/// for flying it: the landing gear can be raised ([gearDown]), and the game
/// flies its own missiles in the world, launched from [hardpointWorld] with
/// [missileMesh], while [setLoaded] empties a rail and loads it again.
///
/// Units are metres. The origin is on the ground under the wing; +z is
/// forward, +y up and +x the left wing.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';

const double _noseZ = 8.2, _tailZ = -7.3; // radome tip, end of the fuselage
const double _wingY = 2.05, _span = 5.4;
final double _anhedral = -2 * math.pi / 180;
final double _sweep = math.tan(40 * math.pi / 180);
const double _nozzleX = 0.62, _nozzleY = 2.02;

final Vector4 _grey = rgb(0.6, 0.63, 0.66);
final Vector4 _darkGrey = rgb(0.4, 0.43, 0.47);
final Vector4 _black = rgb(0.03, 0.03, 0.035);

/// Wing leading edge (z) and chord at span position [x].
double _wingLE(double x) => 1.2 - x.abs() * _sweep;
double _wingChord(double x) => 5.2 - x.abs() / _span * 3.8;

/// Height of the wing's chord line at span [x] (with the anhedral).
double _wingYAt(double x) => _wingY + x.abs() * math.tan(_anhedral);

/// One missile: where it hangs, its entities and where it is in a shot.
class _Missile {
  _Missile(this.home, this.entity, this.flame);

  final Vector3 home;
  final Entity entity, flame;

  /// Seconds since launch; below 0 when it is on its rail.
  double t = -1;
  Vector3? lastTail;
}

class FighterJet extends Vehicle {
  /// With [gear] false the landing gear starts raised (in flight).
  FighterJet(super.scene, {bool gear = true}) : _gearDown = gear;

  @override
  String get name => 'Fighter jet';

  @override
  String get blurb => 'Twin engines · four missiles · tap Fire';

  @override
  Vector3 get focus => Vector3(0, 2.1, -0.4);

  @override
  double get viewDistance => 31;

  @override
  Vector3 get noseView => Vector3(0, 2.3, 6.4);

  @override
  Vector3 get tailView => Vector3(0, 2.6, -6.6);

  final Surface _paint = Surface(specular: 0.35, shininess: 30, reflectivity: 0.12);
  final Surface _flameSurface = Surface(unlit: true, castsShadow: false);
  final Surface _burner = Surface(unlit: true, castsShadow: false);
  final Surface _glow = Surface(emissive: 0.2, castsShadow: false);
  final Surface _beacon = Surface(specular: 0.6, shininess: 40);
  final math.Random _rand = math.Random(3);

  final List<_Missile> _missiles = <_Missile>[];
  late final ParticleEmitter _smoke;
  final List<Entity> _burners = <Entity>[];
  bool _afterburner = false;
  bool _lightsOn = true;
  double _clock = 0;
  int _next = 0;

  @override
  List<VehicleAction> get actions => <VehicleAction>[
    (label: 'Fire missile', run: fire),
    (label: _afterburner ? 'Afterburner off' : 'Afterburner on', run: () => afterburner(!_afterburner)),
  ];

  @override
  void buildBody() {
    // The jet is long: widen the studio's shadow box to cover it.
    scene.device.shadowExtent = 9.5;
    final p = Parts(_grey);
    _fuselage(p);
    _canopy(p);
    _intakes(p);
    _wings(p);
    _tails(p);
    _engines(p);
    addParts(p, _paint, trimBias: false);
    // The gear in its own group, so it can be raised.
    final g = Parts(_grey);
    _gear(g);
    _gearGroup = scene.group(parent: body);
    scene.add(g.paint.build(), parent: _gearGroup, surface: _paint);
    scene.add(g.chrome.build(), parent: _gearGroup, surface: Surface(specular: 0.9, shininess: 90, reflectivity: 0.5));
    scene.add(g.plastic.build(), parent: _gearGroup, surface: Surface(specular: 0.15, shininess: 16));
    gearDown = _gearDown;
    _weapons();
    _lights();
  }

  // ------------------------------------------------------------- fuselage

  final double Function(double) _bottom = keyed(<List<double>>[
    <double>[_noseZ, 2.08],
    <double>[7.2, 1.86],
    <double>[6.0, 1.72],
    <double>[5.0, 1.66],
    <double>[3.5, 1.6],
    <double>[2.0, 1.56],
    <double>[0.0, 1.56],
    <double>[-3.0, 1.6],
    <double>[-5.5, 1.7],
    <double>[_tailZ, 1.76],
  ]);

  final double Function(double) _top = keyed(<List<double>>[
    <double>[_noseZ, 2.12],
    <double>[7.2, 2.34],
    <double>[6.0, 2.54],
    <double>[5.0, 2.62],
    <double>[3.5, 2.66],
    <double>[2.0, 2.62],
    <double>[0.0, 2.56],
    <double>[-3.0, 2.5],
    <double>[-5.5, 2.4],
    <double>[_tailZ, 2.28],
  ]);

  // Narrow at the nose, flaring wide behind the cockpit where the body
  // blends into the wing roots.
  final double Function(double) _halfWidth = keyed(<List<double>>[
    <double>[_noseZ, 0.02],
    <double>[7.2, 0.3],
    <double>[6.0, 0.5],
    <double>[5.0, 0.62],
    <double>[3.5, 0.74],
    <double>[2.0, 1.0],
    <double>[0.0, 1.38],
    <double>[-3.0, 1.45],
    <double>[-5.5, 1.32],
    <double>[_tailZ, 1.18],
  ]);

  final double Function(double) _squareness = keyed(<List<double>>[
    <double>[_noseZ, 2.0],
    <double>[6.0, 2.3],
    <double>[3.5, 2.8],
    <double>[0.0, 3.6],
    <double>[_tailZ, 3.6],
  ]);

  static const int _points = 17;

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
    final stations = stationsBetween(_tailZ, _noseZ, 0.12, extra: <double>[6.6, 5.0, 6.25, 8.15, 8.18]);
    loftMirrored(
      stations,
      _section,
      (z, s, c) {
        // A darker radome, and a dark anti-glare panel ahead of the canopy.
        if (z > 6.6) return (p.paint, _darkGrey);
        if (z > 5.0 && z < 6.25 && s > 0.78) return (p.paint, rgb(0.2, 0.21, 0.23));
        return (p.paint, null);
      },
      capStart: (p.dark, rgb(0.15, 0.15, 0.16)),
    );
    // A pitot probe on the nose.
    tube(p.chrome, Vector3(0, 2.1, _noseZ - 0.05), Vector3(0, 2.1, _noseZ + 0.7), 0.018, segments: 8);
    // A dorsal spine and an airbrake hump between the tails.
    p.paint.roundedBox(Vector3(0, 2.6, -2.2), Vector3(0.7, 0.16, 5.0), 0.07, steps: 2);
  }

  void _canopy(Parts p) {
    // A bubble: an ellipsoid sitting on the spine, its lower half inside
    // the fuselage. One frame bow, near the front.
    const front = 5.15, back = 2.35;
    final stations = stationsBetween(back, front, 0.08, extra: <double>[4.42, 4.5, front - 0.02, back + 0.02]);
    double shape(double z) {
      final t = (z - (front + back) / 2) / ((front - back) / 2);
      return math.sqrt(math.max(0, 1 - math.pow(t.abs(), 2.4).toDouble()));
    }

    ellipsoidLoft(
      stations,
      (z) => math.max(0.004, 0.44 * shape(z)),
      (z) => math.max(0.004, 0.42 * shape(z)),
      (z) => 2.72,
      (z, s, c) => z > 4.42 && z < 4.5 ? (p.gloss, rgb(0.15, 0.16, 0.18)) : (p.glass, null),
    );
    // The pilot: helmet, dark visor and the seat's headrest.
    p.plastic.sphere(Vector3(0, 2.98, 3.85), 0.14, segments: 16, rings: 10, color: rgb(0.85, 0.86, 0.84));
    p.plastic.sphere(Vector3(0, 2.97, 3.93), 0.11, segments: 14, rings: 8, color: rgb(0.08, 0.08, 0.1));
    p.plastic.box(Vector3(0, 2.92, 3.62), Vector3(0.36, 0.42, 0.12), color: rgb(0.15, 0.15, 0.16));
    p.plastic.box(Vector3(0, 2.62, 3.9), Vector3(0.5, 0.25, 0.5), color: rgb(0.2, 0.22, 0.2));
  }

  void _intakes(Parts p) {
    // A box duct either side, its mouth raked back at the bottom, with a
    // dark opening standing just in front of the mouth.
    for (final side in <double>[1, -1]) {
      final duct = filletOutline(<Vector2>[
        Vector2(3.2, 2.28),
        Vector2(0.0, 2.26),
        Vector2(0.0, 1.56),
        Vector2(2.85, 1.56),
      ], 0.0, radii: <double>[0.04, 0, 0, 0.04]);
      sideExtrude(p.paint, duct, 0.56, x: side * 1.0, bevel: 0.02);
      final mouth = <Vector2>[Vector2(3.225, 2.22), Vector2(2.875, 1.62), Vector2(2.84, 1.62), Vector2(3.19, 2.22)];
      sideExtrude(p.dark, mouth, 0.46, x: side * 1.0, color: _black);
    }
  }

  // ---------------------------------------------------------------- wings

  void _wings(Parts p) {
    liftingSurface(
      builders: <MeshBuilder>[p.paint, p.dark],
      span: _span,
      y: _wingY,
      leadingZ: _wingLE,
      chord: _wingChord,
      thickness: 0.045,
      camber: 0,
      dihedral: _anhedral,
      tipRound: 0.05,
      chordStops: const <double>[0.76, 0.78],
      spanStops: const <double>[1.6, 1.62, 3.4, 3.42, 4.9, 4.92, -1.6, -1.62, -3.4, -3.42, -4.9, -4.92],
      pick: (f, s) {
        final a = s.abs();
        final hinge = f > 0.76 && f < 0.78 && a > 1.62 && a < 4.9;
        final cut = f > 0.77 && ((a > 1.6 && a < 1.62) || (a > 3.4 && a < 3.42) || (a > 4.9 && a < 4.92));
        if (hinge || cut) return (p.dark, rgb(0.25, 0.27, 0.3));
        return (p.paint, null);
      },
    );
    // Launch rails on the wingtips.
    for (final side in <double>[1, -1]) {
      final x = side * (_span + 0.02);
      p.paint.box(Vector3(x, _wingYAt(_span), _wingLE(_span) - 0.65), Vector3(0.08, 0.1, 1.3));
    }
  }

  void _tails(Parts p) {
    // Tailplanes, all-moving, at the waist of the tail.
    liftingSurface(
      builders: <MeshBuilder>[p.paint],
      span: 3.1,
      y: 2.0,
      leadingZ: (x) => -4.5 - x.abs() * 0.75,
      chord: (x) => 2.4 - x.abs() / 3.1 * 1.5,
      thickness: 0.04,
      camber: 0,
      step: 0.2,
      tipRound: 0.04,
      pick: (f, s) => (p.paint, null),
    );
    // Twin fins, canted outward, each with a rudder behind a hinge gap and
    // a dark band across the top.
    final fin = filletOutline(<Vector2>[
      Vector2(-3.6, -0.05),
      Vector2(-5.55, 2.2),
      Vector2(-6.3, 2.25),
      Vector2(-6.3, -0.05),
    ], 0.0, radii: <double>[0, 0.08, 0.04, 0]);
    final rudder = <Vector2>[Vector2(-6.33, 0.15), Vector2(-6.33, 2.0), Vector2(-6.75, 1.98), Vector2(-6.95, 0.15)];
    for (final side in <double>[1, -1]) {
      final m = Matrix4.translationValues(side * 0.98, 2.4, 0)..rotateZ(-side * 0.35);
      // The fin in three pieces laid edge to edge, the dark band between
      // (a band laid over the fin would share its edges and flicker).
      final dark = rgb(0.24, 0.26, 0.3);
      p.paint.withTransform(m, () => sideExtrude(p.paint, clipY(fin, 1.8), 0.1, bevel: 0.015));
      p.paint.withTransform(m, () => sideExtrude(p.paint, clipY(clipY(fin, 2.05), 1.8, above: true), 0.1, color: dark));
      p.paint.withTransform(m, () => sideExtrude(p.paint, clipY(fin, 2.05, above: true), 0.1, bevel: 0.015));
      p.paint.withTransform(m, () => sideExtrude(p.paint, rudder, 0.07, bevel: 0.01));

    }
  }

  void _engines(Parts p) {
    // Two nozzles: a ring of dark metal petals round a dark throat, with a
    // dim glow deep inside that brightens with the afterburner.
    final glow = MeshBuilder()..color = rgb(1, 0.5, 0.18);
    for (final side in <double>[1, -1]) {
      final at = Vector3(side * _nozzleX, _nozzleY, _tailZ);
      p.dark.withTransform(Matrix4.translationValues(at.x, at.y, at.z)..rotateX(-math.pi / 2), () {
        p.dark.lathe(<Vector2>[
          Vector2(0.5, -0.05),
          Vector2(0.5, 0.15),
          Vector2(0.46, 0.45),
          Vector2(0.43, 0.62),
          Vector2(0.4, 0.62),
          Vector2(0.37, 0.3),
          Vector2(0.33, 0.0),
        ], segments: 28, color: rgb(0.2, 0.2, 0.22));
      });
      p.dark.cylinder(at + Vector3(0, 0, -0.08), 0.34, 0.04, axis: Vector3(0, 0, 1), segments: 24, color: _black);
      glow.cylinder(at + Vector3(0, 0, -0.12), 0.3, 0.02, axis: Vector3(0, 0, 1), segments: 24);
      // The afterburner plume, shown when it is lit: an orange cone round
      // a bright core, with shock diamonds.
      final f = MeshBuilder();
      f.cylinder(Vector3(0, 0, -0.9), 0.34, 1.6, axis: Vector3(0, 0, -1), radiusTop: 0.06, segments: 20, color: rgb(1, 0.55, 0.15, 0.55));
      f.cylinder(Vector3(0, 0, -0.6), 0.2, 1.0, axis: Vector3(0, 0, -1), radiusTop: 0.03, segments: 16, color: rgb(1, 0.92, 0.7, 0.85));
      for (int k = 0; k < 3; k++) {
        f.sphere(Vector3(0, 0, -0.35 - k * 0.38), 0.1 - k * 0.022, segments: 12, rings: 6, color: rgb(1, 1, 0.9, 0.9));
      }
      final e = scene.group(parent: body, position: at + Vector3(0, 0, -0.55));
      scene.add(f.build(), parent: e, surface: _burner);
      _burners.add(e);
    }
    scene.add(glow.build(), parent: body, surface: _glow);
    afterburner(false);
  }

  void _gear(Parts p) {
    final strut = rgb(0.75, 0.76, 0.78);
    // Nose gear, and the two mains under the wing roots.
    tube(p.chrome, Vector3(0, 1.75, 5.6), Vector3(0, 0.3, 5.6), 0.05, color: strut);
    _wheel(p, Vector3(0, 0.3, 5.6), 0.3, 0.18);
    p.paint.box(Vector3(0.14, 1.5, 5.7), Vector3(0.015, 0.4, 0.5));
    for (final side in <double>[1, -1]) {
      final wheel = Vector3(side * 1.55, 0.38, -1.2);
      tube(p.chrome, Vector3(side * 1.25, 1.62, -1.15), wheel + Vector3(-side * 0.12, 0, 0), 0.07, color: strut);
      beam(p.chrome, Vector3(side * 1.25, 1.2, -0.9), Vector3(side * 1.5, 0.6, -1.15), 0.05, 0.05, color: strut);
      _wheel(p, wheel, 0.38, 0.26);
      // A gear door hanging beside each bay.
      p.paint.box(Vector3(side * 1.08, 1.38, -1.25), Vector3(0.015, 0.36, 0.8));
    }
  }

  void _wheel(Parts p, Vector3 at, double r, double width) {
    p.plastic.cylinder(at, r, width, axis: Vector3(1, 0, 0), segments: 22, color: rgb(0.04, 0.04, 0.045));
    p.plastic.cylinder(at, r * 0.55, width + 0.01, axis: Vector3(1, 0, 0), segments: 16, color: rgb(0.55, 0.56, 0.58));
  }

  // -------------------------------------------------------------- weapons

  /// A short-range missile, 2.9 m long, pointing along +z, centred on its
  /// middle: a seeker dome, canards near the nose, cruciform tail fins and
  /// a yellow warhead band.
  static Mesh missileMesh() {
    final b = MeshBuilder();
    const r = 0.064, half = 1.45;
    final white = rgb(0.86, 0.87, 0.86);
    b.withTransform(Matrix4.rotationX(math.pi / 2), () {
      // Lathe runs along y; turned, y becomes +z (the nose).
      b.lathe(<Vector2>[
        Vector2(0.0, -half),
        Vector2(r * 0.8, -half),
        Vector2(r, -half + 0.06),
        Vector2(r, half - 0.32),
        Vector2(r * 0.88, half - 0.18),
        Vector2(r * 0.55, half - 0.06),
        Vector2(0.0, half),
      ], segments: 20, color: white);
    });
    b.sphere(Vector3(0, 0, half - 0.07), r * 0.52, segments: 12, rings: 8, color: rgb(0.15, 0.18, 0.2));
    b.cylinder(Vector3(0, 0, half - 0.55), r + 0.003, 0.06, axis: Vector3(0, 0, 1), segments: 20, color: rgb(0.95, 0.78, 0.1));
    for (int k = 0; k < 4; k++) {
      final a = math.pi / 4 + k * math.pi / 2;
      b.withTransform(Matrix4.rotationZ(a), () {
        b.wedge(Vector3(0, r + 0.09, -half + 0.2), Vector3(0.01, 0.18, 0.3), insetFront: 0.12, color: white);
        b.wedge(Vector3(0, r + 0.045, half - 0.62), Vector3(0.01, 0.09, 0.16), insetFront: 0.06, color: white);
      });
    }
    b.cylinder(Vector3(0, 0, -half - 0.005), r * 0.6, 0.012, axis: Vector3(0, 0, 1), segments: 14, color: _black);
    return b.build();
  }

  void _weapons() {
    final missile = missileMesh();
    final pylons = MeshBuilder()..color = _grey;
    final flameMesh = (MeshBuilder()
          ..cylinder(Vector3(0, 0, -0.35), 0.06, 0.7, axis: Vector3(0, 0, -1), radiusTop: 0.008, segments: 12, color: rgb(1, 0.6, 0.15, 0.85))
          ..cylinder(Vector3(0, 0, -0.2), 0.035, 0.4, axis: Vector3(0, 0, -1), radiusTop: 0.005, segments: 10, color: rgb(1, 0.97, 0.8, 1)))
        .build();
    final surface = Surface(specular: 0.5, shininess: 50, reflectivity: 0.15);
    // Order of fire: left pylon, right pylon, left tip, right tip.
    final spots = <Vector3>[];
    for (final x in <double>[3.3, 5.5]) {
      for (final side in <double>[1, -1]) {
        final sx = side * x;
        final tip = x > 5;
        final y = _wingYAt(sx) - (tip ? 0.0 : 0.42);
        final z = tip ? _wingLE(sx) - 0.45 : _wingLE(sx) - 1.2;
        spots.add(Vector3(tip ? side * (_span + 0.09) : sx, y, z));
        if (!tip) {
          // A pylon from the wing's underside down to the missile's rail.
          beam(pylons, Vector3(sx, _wingYAt(sx) - 0.02, z - 0.4), Vector3(sx, y + 0.08, z - 0.4), 0.08, 1.4, up: Vector3(0, 0, 1));
        }
      }
    }
    scene.add(pylons.build(), parent: body, surface: _paint);
    for (final at in spots) {
      final e = scene.group(parent: body, position: at);
      scene.add(missile, parent: e, surface: surface);
      final f = scene.group(parent: e, position: Vector3(0, 0, -1.46));
      scene.setVisible(scene.add(flameMesh, parent: f, surface: _flameSurface), false);
      _missiles.add(_Missile(at, e, f));
    }
    // One emitter lays every missile's smoke trail.
    final smoke = scene.group();
    _smoke = ParticleEmitter(
      rate: 0,
      emitting: false,
      lifetime: 2.6,
      maxParticles: 2500,
      velocity: Vector3(0, 0.25, 0),
      spread: Vector3(0.35, 0.3, 0.35),
      drag: 1.4,
      startSize: 0.32,
      endSize: 1.9,
      startColor: Vector4(0.92, 0.92, 0.92, 0.55),
      endColor: Vector4(0.62, 0.63, 0.66, 0),
    );
    scene.world.addComponent(smoke, _smoke);
  }

  // ------------------------------------------------------------ in flight

  late final Entity _gearGroup;
  bool _gearDown;

  /// Whether the landing gear is down (shown).
  bool get gearDown => _gearDown;
  set gearDown(bool down) {
    _gearDown = down;
    _setShown(_gearGroup, down);
  }

  /// How many missile rails the jet has.
  int get hardpointCount => _missiles.length;

  /// Where missile [i] hangs, in world space (its position and how it is
  /// turned), to launch a missile of the game's own from.
  Matrix4 hardpointWorld(int i) => worldMatrixOf(scene.world, _missiles[i].entity);

  /// Show how loaded rail [i] is: 0 empty (just fired), growing to 1 as a
  /// fresh missile is loaded.
  void setLoaded(int i, double fraction) {
    final f = fraction.clamp(0.0, 1.0);
    scene.setScale(_missiles[i].entity, Vector3.all(math.max(f, 0.0001)));
  }

  /// Fire the next loaded missile, if there is one.
  void fire() {
    for (int k = 0; k < _missiles.length; k++) {
      final m = _missiles[(_next + k) % _missiles.length];
      if (m.t >= 0) continue;
      m.t = 0;
      m.lastTail = null;
      _next = (_missiles.indexOf(m) + 1) % _missiles.length;
      return;
    }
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
    // Hiding a group doesn't hide its meshes: hide its children.
    for (final e in subtreeOf(scene.world, group)) {
      scene.setVisible(e, on);
    }
  }

  // Seconds of a shot: the drop, then the motor; out of sight; reloaded.
  static const double _drop = 0.3, _gone = 2.6, _reload = 4.5, _slideIn = 0.5;

  void _fly(_Missile m, double dt) {
    m.t += dt;
    final t = m.t;
    final pos = m.home.clone();
    var scale = 1.0;
    if (t < _drop) {
      pos.y -= 0.5 * 9.8 * t * t;
    } else if (t < _gone) {
      // Motor burning: accelerating hard, climbing a little.
      final b = t - _drop;
      pos.y -= 0.5 * 9.8 * _drop * _drop - b * 1.2;
      pos.z += 4 * b + 0.5 * 110 * b * b;
    } else if (t < _reload) {
      scale = 0;
    } else if (t < _reload + _slideIn) {
      // The armourers load another: it grows back onto the rail.
      scale = ((t - _reload) / _slideIn).clamp(0.0, 1.0);
    } else {
      m.t = -1;
    }
    scene.setPosition(m.entity, pos);
    scene.setScale(m.entity, Vector3.all(math.max(scale, 0.0001)));
    final burning = t >= _drop && t < _gone;
    _setShown(m.flame, burning);
    if (burning) {
      scene.setScale(m.flame, Vector3(1, 1, 0.8 + _rand.nextDouble() * 0.5));
      // Smoke laid along the whole stretch flown this frame (the emitter
      // only spawns where it is, and the missile covers metres a frame):
      // dense near the jet, sparser further out, none once it is out of
      // sight.
      final tail = worldMatrixOf(scene.world, m.entity).transformed3(Vector3(0, 0, -1.6));
      final from = m.lastTail ?? tail;
      final out = (tail - m.home).length;
      if (out < 90) {
        final gap = out < 40 ? 0.12 : 0.4;
        final steps = math.max(1, (tail - from).length ~/ gap);
        for (int k = 1; k <= steps; k++) {
          _smoke.burst(1, from + (tail - from) * (k / steps));
        }
      }
      m.lastTail = tail;
    }
  }

  @override
  void tick(double dt) {
    _clock += dt;
    for (final m in _missiles) {
      if (m.t >= 0) _fly(m, dt);
    }
    if (_afterburner) {
      for (final e in _burners) {
        scene.setScale(e, Vector3(1, 1, 0.85 + _rand.nextDouble() * 0.3));
      }
    }
    _beacon.emissive = _lightsOn && (_clock % 1.1) < 0.12 ? 1.0 : 0.1;
  }

  void _lights() {
    // Position lights on the intakes, a red strobe on top of the left fin.
    final red = MeshBuilder()..color = rgb(1, 0.08, 0.06);
    final green = MeshBuilder()..color = rgb(0.1, 1, 0.35);
    red.roundedBox(Vector3(1.29, 2.0, 2.2), Vector3(0.02, 0.06, 0.14), 0.01, steps: 1);
    green.roundedBox(Vector3(-1.29, 2.0, 2.2), Vector3(0.02, 0.06, 0.14), 0.01, steps: 1);
    scene.add(red.build(), parent: body, surface: signals);
    scene.add(green.build(), parent: body, surface: signals);
    final beacon = MeshBuilder()..color = rgb(1, 0.05, 0.03);
    // The left fin's tip, through its cant.
    final tip = (Matrix4.translationValues(0.98, 2.4, 0)..rotateZ(-0.35)).transformed3(Vector3(0, 2.3, -5.9));
    beacon.sphere(tip, 0.045, segments: 10, rings: 6);
    scene.add(beacon.build(), parent: body, surface: _beacon);
  }

  @override
  void setLights({bool? headlights, bool? brake}) {
    super.setLights(headlights: headlights, brake: brake);
    if (headlights != null) {
      _lightsOn = headlights;
      signals.emissive = headlights ? 1.0 : 0.15;
    }
  }
}
