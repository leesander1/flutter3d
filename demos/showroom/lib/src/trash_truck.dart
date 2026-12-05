/// An automated side-loader garbage truck, modelled in code.
///
/// A generic cab-forward refuse truck: 9.1 m long and 2.5 m wide on a
/// tandem rear axle, with a packer body, an open hopper behind the cab, and
/// a robotic arm on the curb (right) side. Its actions run the arm through
/// a pick-up (reach out, grip the wheeled bin, pull it in, lift it up and
/// over the hopper, shake the trash out, and set it back down), and lift
/// the tailgate to unload. White cab, green body.
///
/// Units are metres. The origin is on the ground midway between the front
/// axle and the tandem; +z is forward, +y up and +x the left side (the arm
/// is on -x).
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';

const double _frontAxle = 3.05, _rearA = -2.35, _rearB = -3.6;
const double _r = 0.52;
const double _half = 1.25;

const double _cabFront = 4.1, _cabRear = 2.0, _cabRoof = 3.05, _cabFloor = 0.72;
const double _hopperFront = 1.75, _hopperRear = 0.3, _hopperTop = 3.55;
const double _bodyRear = -4.55, _bodyTop = 3.4, _bodyFloor = 1.05;

// The arm: it pivots high on the curb side, over the hopper.
const double _armX = -1.42, _armY = 3.62, _armZ = 1.02;
const double _armDrop = 2.35; // pivot down to the grip
const double _reachOut = 1.55; // how far the grip slides out
const double _binGap = 0.36; // grip to the bin's middle
const double _binGrip = 0.72; // the bin's height where it's gripped
const double _lift = 2.72; // radians up and over

final Vector4 _white = rgb(0.95, 0.95, 0.94);
final Vector4 _green = rgb(0.1, 0.42, 0.22);
final Vector4 _black = rgb(0.03, 0.03, 0.035);
final Vector4 _steel = rgb(0.7, 0.71, 0.73);
final Vector4 _armColour = rgb(0.18, 0.19, 0.2);

double _ease(double t) {
  final x = t.clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}

class TrashTruck extends Vehicle {
  TrashTruck(super.scene);

  @override
  String get name => 'Garbage truck';

  @override
  String get blurb => 'Automated side loader · 28 yd³ packer · robotic arm';

  @override
  Vector3 get focus => Vector3(-0.4, 1.9, 0);

  @override
  double get viewDistance => 25;

  @override
  Vector3 get noseView => Vector3(0, 1.8, 3.8);

  @override
  Vector3 get tailView => Vector3(0, 2.0, -4.4);

  final Surface _paint = Surface(specular: 0.7, shininess: 80, reflectivity: 0.2);
  final Surface _bodySurface = Surface(specular: 0.5, shininess: 50, reflectivity: 0.1);
  final Surface _beacon = Surface(unlit: true, castsShadow: false);

  late final Entity _armPivot, _slide, _bin, _lid, _tailgate;
  final List<Entity> _claws = <Entity>[];
  late final ParticleEmitter _trash;

  /// Seconds into a pick-up, or below 0 when idle.
  double _cycle = -1;
  bool _binFull = true;
  bool _gateOpen = false;
  double _gate = 0, _clock = 0;

  // Where the bin waits at the curb, in the truck's frame.
  final Vector3 _binHome = Vector3(_armX - _reachOut - _binGap, 0, _armZ);

  @override
  List<VehicleAction> get actions => <VehicleAction>[
    (label: 'Pick up bin', run: () {
      if (_cycle < 0 && !_gateOpen) _cycle = 0;
    }),
    (label: _gateOpen ? 'Close tailgate' : 'Open tailgate', run: () {
      if (_cycle < 0) _gateOpen = !_gateOpen;
    }),
  ];

  @override
  void buildBody() {
    scene.device.shadowExtent = 11;
    final p = Parts(_white);
    _cab(p);
    _packer(p);
    _chassis(p);
    addParts(p, _paint, trimBias: false);
    _buildTailgate();
    _buildArm();
    _buildBin();
    final wheel = wheelMesh(radius: _r, width: 0.3, rimRadius: 0.3, spokes: 10, split: false);
    addWheels(wheel, radius: _r, track: 1.05, frontZ: _frontAxle, rearZ: _rearA, rearTrack: 1.05, rearInner: 0.72);
    addWheels(wheel, radius: _r, track: 1.05, frontZ: _rearB, rearZ: _rearB, rearTrack: 0.72);
    _pose();
  }

  // ------------------------------------------------------------------ cab

  /// The arch over the front wheel, back foot over the top to front foot.
  List<Vector2> _arch(double floor) {
    const ar = 0.62;
    final a0 = math.asin(((floor - _r) / ar).clamp(-1.0, 1.0));
    return <Vector2>[
      for (int k = 0; k <= 16; k++)
        () {
          final a = math.pi - a0 - (math.pi - 2 * a0) * k / 16;
          return Vector2(_frontAxle + ar * math.cos(a), _r + ar * math.sin(a));
        }(),
    ];
  }

  void _cab(Parts p) {
    // A tall, flat-fronted cab over the front axle, its face leaning back a
    // touch, the wheel arch cut into its sides.
    final outline = filletOutline(<Vector2>[
      Vector2(_cabRear, _cabFloor),
      ..._arch(_cabFloor),
      Vector2(_cabFront, _cabFloor),
      Vector2(_cabFront, 1.9),
      Vector2(_cabFront - 0.12, _cabRoof - 0.08),
      Vector2(_cabFront - 0.26, _cabRoof),
      Vector2(_cabRear, _cabRoof),
    ], 0.0, radii: <double>[0, for (int k = 0; k < 17; k++) 0, 0.06, 0.02, 0.06, 0.1, 0.06]);
    sideExtrude(p.paint, outline, _half * 2, bevel: 0.03);
    // The wraparound windshield on the front face.
    final rake = math.atan2(0.12, _cabRoof - 0.08 - 1.9);
    final face = Matrix4.translationValues(0, 2.42, _cabFront - 0.06 + 0.012)..rotateX(-rake);
    p.dark.withTransform(face, () => p.dark.box(Vector3.zero(), Vector3(2.36, 0.98, 0.01)));
    p.glass.withTransform(face, () => p.glass.box(Vector3(0, 0, 0.008), Vector3(2.26, 0.9, 0.01)));
    for (final s in <double>[1, -1]) {
      final x = s * _half;
      // Tall door windows down to the waist, for seeing the curb.
      p.dark.box(Vector3(x + s * 0.004, 2.2, 3.05), Vector3(0.012, 1.4, 1.1));
      p.glass.box(Vector3(x + s * 0.011, 2.2, 3.05), Vector3(0.01, 1.32, 1.02));
      p.dark.box(Vector3(x + s * 0.004, 2.45, 2.25), Vector3(0.012, 0.9, 0.36));
      p.glass.box(Vector3(x + s * 0.011, 2.45, 2.25), Vector3(0.01, 0.82, 0.28));
      p.chrome.box(Vector3(x - s * 0.04, 0.42, 2.3), Vector3(0.3, 0.04, 0.5), color: _steel);
      // Mirrors on long arms.
      tube(p.chrome, Vector3(x, 2.7, 3.9), Vector3(x + s * 0.32, 2.7, 4.0), 0.018);
      p.dark.roundedBox(Vector3(x + s * 0.35, 2.45, 4.0), Vector3(0.06, 0.55, 0.26), 0.02, steps: 1);
    }
    // Front: a black grille panel, headlamps, signals, and a steel bumper.
    p.dark.box(Vector3(0, 1.35, _cabFront + 0.01), Vector3(1.4, 0.55, 0.02), color: _black);
    for (int k = 0; k < 5; k++) {
      p.chrome.box(Vector3(0, 1.15 + k * 0.1, _cabFront + 0.024), Vector3(1.3, 0.02, 0.01));
    }
    for (final s in <double>[1, -1]) {
      p.chrome.roundedBox(Vector3(s * 0.92, 1.35, _cabFront + 0.01), Vector3(0.42, 0.26, 0.03), 0.04, steps: 1);
      p.head.box(Vector3(s * 0.92, 1.35, _cabFront + 0.028), Vector3(0.36, 0.2, 0.012));
      p.amber.box(Vector3(s * 0.92, 1.1, _cabFront + 0.02), Vector3(0.3, 0.08, 0.012));
    }
    p.chrome.roundedBox(Vector3(0, 0.66, _cabFront + 0.14), Vector3(2.45, 0.3, 0.24), 0.04, steps: 1, color: _steel);
    // Amber beacons on the roof.
    final b = MeshBuilder()..color = rgb(1, 0.55, 0.05);
    for (final x in <double>[0.9, -0.9]) {
      b.cylinder(Vector3(x, _cabRoof + 0.08, 2.3), 0.08, 0.16, segments: 14);
    }
    scene.add(b.build(), parent: body, surface: _beacon);
  }

  // --------------------------------------------------------------- packer

  void _packer(Parts p) {
    // The packer body: a long green box with rounded edges and ribs.
    final g = p.paintDecal;
    final len = _hopperRear - _bodyRear, mid = (_hopperRear + _bodyRear) / 2;
    g.roundedBox(Vector3(0, (_bodyFloor + _bodyTop) / 2, mid), Vector3(_half * 2, _bodyTop - _bodyFloor, len), 0.14, steps: 3, color: _green);
    for (final s in <double>[1, -1]) {
      for (int k = 0; k < 5; k++) {
        final z = _bodyRear + 0.6 + k * (len - 1.2) / 4;
        g.box(Vector3(s * (_half + 0.02), (_bodyFloor + _bodyTop) / 2, z), Vector3(0.05, _bodyTop - _bodyFloor - 0.3, 0.1),
            color: rgb(0.08, 0.34, 0.18));
      }
      // A white stripe along each side.
      g.box(Vector3(s * (_half + 0.004), 1.5, mid), Vector3(0.01, 0.16, len - 0.3), color: _white);
    }
    // The hopper behind the cab: open at the top, black inside, its walls
    // standing a little taller than the body.
    final hl = _hopperFront - _hopperRear, hm = (_hopperFront + _hopperRear) / 2;
    for (final s in <double>[1, -1]) {
      g.box(Vector3(s * (_half - 0.04), (_bodyFloor + _hopperTop) / 2, hm), Vector3(0.08, _hopperTop - _bodyFloor, hl), color: _green);
    }
    g.box(Vector3(0, (_bodyFloor + _hopperTop) / 2, _hopperFront - 0.04), Vector3(_half * 2, _hopperTop - _bodyFloor, 0.08), color: _green);
    p.dark.box(Vector3(0, _bodyFloor + 0.3, hm), Vector3(_half * 2 - 0.16, 0.6, hl - 0.08), color: _black);
    p.dark.box(Vector3(0, _bodyTop - 0.4, _hopperRear + 0.02), Vector3(_half * 2 - 0.16, 0.8, 0.04), color: _black);
    // A steel rim round the hopper's mouth.
    for (final s in <double>[1, -1]) {
      p.chrome.box(Vector3(s * (_half - 0.04), _hopperTop + 0.03, hm), Vector3(0.12, 0.06, hl), color: _steel);
    }
    p.chrome.box(Vector3(0, _hopperTop + 0.03, _hopperFront - 0.04), Vector3(_half * 2, 0.06, 0.12), color: _steel);
  }

  void _chassis(Parts p) {
    for (final x in <double>[0.48, -0.48]) {
      p.dark.box(Vector3(x, 0.92, -0.4), Vector3(0.12, 0.26, 9.2), color: _black);
    }
    for (final z in <double>[_rearA, _rearB]) {
      tube(p.dark, Vector3(-0.95, _r, z), Vector3(0.95, _r, z), 0.09, color: _black);
    }
    for (final s in <double>[1, -1]) {
      p.dark.box(Vector3(s * 1.02, 1.12, (_rearA + _rearB) / 2), Vector3(0.6, 0.04, 2.6), color: _black);
      p.dark.box(Vector3(s * 1.02, 0.55, _rearB - 0.8), Vector3(0.56, 0.8, 0.02), color: _black);
    }
    // The fuel tank, on the street side.
    p.chrome.cylinder(Vector3(0.95, 0.72, 0.9), 0.27, 1.0, axis: Vector3(0, 0, 1), segments: 22, color: _steel);
  }

  void _buildTailgate() {
    // The tailgate: a deep, rounded rear door hinged along its top edge,
    // with its lamps.
    _tailgate = scene.group(parent: body, position: Vector3(0, _bodyTop - 0.1, _bodyRear));
    final g = Parts(_green);
    const h = _bodyTop - _bodyFloor - 0.05;
    g.paint.roundedBox(Vector3(0, -h / 2 + 0.05, -0.35), Vector3(_half * 2, h, 0.7), 0.16, steps: 3);
    g.paint.box(Vector3(0, -h + 0.25, -0.71), Vector3(_half * 2 - 0.3, 0.3, 0.02), color: _black);
    g.chrome.cylinder(Vector3(0, 0, 0), 0.08, _half * 2 + 0.08, axis: Vector3(1, 0, 0), segments: 14, color: _steel);
    for (final s in <double>[1, -1]) {
      g.tail.box(Vector3(s * 0.95, -h + 0.55, -0.705), Vector3(0.18, 0.3, 0.02));
      g.amber.box(Vector3(s * 0.95, -h + 0.85, -0.705), Vector3(0.18, 0.14, 0.02));
    }
    scene.add(g.paint.build(), parent: _tailgate, surface: _bodySurface);
    scene.add(g.chrome.build(), parent: _tailgate, surface: Surface(specular: 0.8, shininess: 80));
    scene.add(g.tail.build(), parent: _tailgate, surface: taillamps);
    scene.add(g.amber.build(), parent: _tailgate, surface: signals);
  }

  // ------------------------------------------------------------------ arm

  void _buildArm() {
    // A pivot high on the curb side; from it hangs the lift column, and on
    // the column's foot a slide that reaches out with the gripper.
    final mount = MeshBuilder()..color = _armColour;
    mount.box(Vector3(_armX + 0.12, _armY - 0.2, _armZ), Vector3(0.24, 0.5, 0.5));
    mount.box(Vector3(_armX + 0.2, (_bodyFloor + _armY) / 2, _armZ), Vector3(0.12, _armY - _bodyFloor, 0.3));
    scene.add(mount.build(), parent: body, surface: Surface(specular: 0.3, shininess: 30));

    _armPivot = scene.group(parent: body, position: Vector3(_armX, _armY, _armZ));
    final col = MeshBuilder()..color = _armColour;
    col.cylinder(Vector3.zero(), 0.12, 0.42, axis: Vector3(0, 0, 1), segments: 16, color: _steel);
    col.roundedBox(Vector3(-0.08, -_armDrop / 2, 0), Vector3(0.16, _armDrop + 0.1, 0.26), 0.04, steps: 1);
    // A hydraulic ram along the column.
    col.cylinder(Vector3(-0.02, -_armDrop / 2 + 0.1, 0.2), 0.05, _armDrop * 0.8, segments: 12, color: _steel);
    // The slide's housing at the foot.
    col.roundedBox(Vector3(-0.3, -_armDrop, 0), Vector3(0.7, 0.2, 0.3), 0.04, steps: 1);
    scene.add(col.build(), parent: _armPivot, surface: Surface(specular: 0.4, shininess: 40));

    _slide = scene.group(parent: _armPivot, position: Vector3(0, -_armDrop, 0));
    final s = MeshBuilder()..color = _armColour;
    s.box(Vector3(-0.1, 0.0, 0), Vector3(0.9, 0.12, 0.18), color: _steel);
    s.roundedBox(Vector3(-0.55, 0.0, 0), Vector3(0.12, 0.4, 0.62), 0.03, steps: 1);
    scene.add(s.build(), parent: _slide, surface: Surface(specular: 0.6, shininess: 60));
    // Two curved claws that close round the bin.
    for (final side in <double>[1, -1]) {
      final claw = scene.group(parent: _slide, position: Vector3(-0.58, 0, side * 0.3));
      final c = MeshBuilder()..color = _armColour;
      final pts = <Vector2>[
        for (int k = 0; k <= 8; k++)
          () {
            final a = k / 8 * 1.5;
            return Vector2(-math.sin(a) * 0.36, side * (math.cos(a) * 0.36 - 0.36));
          }(),
      ];
      for (int k = 0; k + 1 < pts.length; k++) {
        beam(c, Vector3(pts[k].x, 0, pts[k].y), Vector3(pts[k + 1].x, 0, pts[k + 1].y), 0.14, 0.05);
      }
      scene.add(c.build(), parent: claw, surface: Surface(specular: 0.4, shininess: 40));
      _claws.add(claw);
    }

    _trash = ParticleEmitter(
      rate: 0,
      emitting: false,
      lifetime: 0.9,
      maxParticles: 300,
      velocity: Vector3(0, -2, 0),
      spread: Vector3(0.6, 0.4, 0.6),
      gravity: Vector3(0, -9.8, 0),
      drag: 0.4,
      area: Vector3(0.25, 0.1, 0.25),
      startSize: 0.16,
      endSize: 0.12,
      startColor: Vector4(0.55, 0.5, 0.42, 1),
      endColor: Vector4(0.35, 0.33, 0.3, 1),
    );
    final spout = scene.group(parent: body, position: Vector3(-0.1, _hopperTop + 0.9, _armZ));
    scene.world.addComponent(spout, _trash);
  }

  void _buildBin() {
    // A 96-gallon wheeled cart: a tapered green tub on two wheels, with a
    // black lid hinged at the back (the side away from the street).
    _bin = scene.group(parent: root);
    final b = MeshBuilder()..color = _green;
    // Four segments turned 45 degrees: a square tub.
    b.withTransform(Matrix4.rotationY(math.pi / 4), () {
      b.lathe(<Vector2>[
        Vector2(0.001, 0.08),
        Vector2(0.38, 0.08),
        Vector2(0.46, 1.0),
        Vector2(0.5, 1.03),
        Vector2(0.46, 1.04),
        Vector2(0.42, 1.02),
        Vector2(0.001, 1.02),
      ], segments: 4, color: rgb(0.12, 0.4, 0.2));
    });
    for (final s in <double>[1, -1]) {
      b.cylinder(Vector3(0.28, 0.1, s * 0.25), 0.1, 0.06, axis: Vector3(0, 0, 1), segments: 14, color: _black);
    }
    b.cylinder(Vector3(0.36, 1.0, 0), 0.025, 0.56, axis: Vector3(0, 0, 1), segments: 10, color: _black);
    scene.add(b.build(), parent: _bin, surface: Surface(specular: 0.3, shininess: 30));
    _lid = scene.group(parent: _bin, position: Vector3(0.33, 1.05, 0));
    final l = MeshBuilder()..color = rgb(0.06, 0.06, 0.07);
    l.roundedBox(Vector3(-0.33, 0.02, 0), Vector3(0.68, 0.05, 0.68), 0.02, steps: 1);
    scene.add(l.build(), parent: _lid, surface: Surface(specular: 0.3, shininess: 30));
  }

  // --------------------------------------------------------------- motion

  /// The arm's pose at [t] seconds into a pick-up: how far up it has
  /// swung, how far the slide reaches out, how closed the claws are, and
  /// whether the bin is in its grip.
  ({double lift, double reach, double grip, bool holding, bool dumping}) _armAt(double t) {
    if (t < 0) return (lift: 0, reach: 0, grip: 0, holding: false, dumping: false);
    double phase(double a, double b) => _ease((t - a) / (b - a));
    if (t < 1.6) return (lift: 0, reach: phase(0, 1.6), grip: 0, holding: false, dumping: false);
    if (t < 2.2) return (lift: 0, reach: 1, grip: phase(1.6, 2.2), holding: false, dumping: false);
    if (t < 3.5) return (lift: 0, reach: 1 - phase(2.2, 3.5), grip: 1, holding: true, dumping: false);
    if (t < 5.8) return (lift: phase(3.5, 5.8), reach: 0, grip: 1, holding: true, dumping: false);
    if (t < 7.0) {
      // Shake it empty at the top.
      return (lift: 1 - 0.04 * (1 + math.sin((t - 5.8) * 22)) / 2, reach: 0, grip: 1, holding: true, dumping: true);
    }
    if (t < 9.2) return (lift: 1 - phase(7.0, 9.2), reach: 0, grip: 1, holding: true, dumping: false);
    if (t < 10.5) return (lift: 0, reach: phase(9.2, 10.5), grip: 1, holding: true, dumping: false);
    if (t < 11.1) return (lift: 0, reach: 1, grip: 1 - phase(10.5, 11.1), holding: false, dumping: false);
    return (lift: 0, reach: 1 - phase(11.1, 12.5), grip: 0, holding: false, dumping: false);
  }

  void _pose() {
    final a = _armAt(_cycle);
    final lift = a.lift * _lift;
    scene.setRotation(_armPivot, Quaternion.axisAngle(Vector3(0, 0, 1), lift));
    scene.setPosition(_slide, Vector3(-a.reach * _reachOut, -_armDrop, 0));
    for (int i = 0; i < _claws.length; i++) {
      final side = i == 0 ? 1.0 : -1.0;
      // Open, the claws swing wide of the bin; closed, they hug it.
      scene.setRotation(_claws[i], Quaternion.axisAngle(Vector3(0, 1, 0), side * (1 - a.grip) * 0.9));
    }
    // The bin: in the grip it rides with the arm (its middle just beyond
    // the claws, gripped below its rim); otherwise it stands at the curb.
    if (a.holding) {
      final turn = Quaternion.axisAngle(Vector3(0, 0, 1), lift);
      final grip = Vector3(_armX, _armY, _armZ) + turn.asRotationMatrix().transformed(Vector3(-a.reach * _reachOut - _binGap, -_armDrop, 0));
      // The bin's base is below its grip point, in the arm's turned frame.
      final base = grip + turn.asRotationMatrix().transformed(Vector3(0, -_binGrip, 0));
      scene.setPosition(_bin, base + bodyOffset);
      scene.setRotation(_bin, turn);
    } else {
      scene.setPosition(_bin, _binHome);
      scene.setRotation(_bin, Quaternion.identity());
    }
    // The lid falls open as the bin turns over, and shuts as it comes down.
    final open = (lift / _lift * 2.2 - 0.6).clamp(0.0, 1.9);
    scene.setRotation(_lid, Quaternion.axisAngle(Vector3(0, 0, 1), -open));
    // The tailgate swings up and out.
    scene.setRotation(_tailgate, Quaternion.axisAngle(Vector3(1, 0, 0), _gate * 1.3));
  }

  @override
  void tick(double dt) {
    _clock += dt;
    if (_cycle >= 0) {
      _cycle += dt;
      if (_cycle > 12.5) {
        _cycle = -1;
        _binFull = true; // ready for the next street
      }
    }
    final a = _armAt(_cycle);
    final dumping = a.dumping && _binFull;
    _trash.emitting = dumping;
    _trash.rate = dumping ? 180 : 0;
    if (a.dumping && _cycle > 6.9) _binFull = false;
    final want = _gateOpen ? 1.0 : 0.0;
    _gate += (want - _gate).clamp(-dt * 0.3, dt * 0.3);
    _beacon.emissive = (_clock % 0.8) < 0.4 ? 1.0 : 0.15;
    _pose();
  }
}
