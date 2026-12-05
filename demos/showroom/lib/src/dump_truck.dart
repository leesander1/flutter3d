/// A tandem-axle dump truck with a working dumper, modelled in code.
///
/// A generic conventional (long-hood) vocational truck: 8.6 m long and
/// 2.5 m wide, with a steel dump body on a hinge at its rear. A telescopic
/// hydraulic hoist in front of the body pushes it up to 50 degrees; the
/// tailgate, hinged at its top, swings free as the body rises, and the
/// load of gravel pours out. Construction yellow, with a dark grey body.
///
/// Units are metres. The origin is on the ground midway between the front
/// axle and the tandem; +z is forward, +y up and +x the left side.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';

const double _frontAxle = 3.0, _rearA = -2.1, _rearB = -3.45;
const double _r = 0.52;
const double _half = 1.25;

// The cab and hood.
const double _bumper = 4.35, _hoodFront = 4.2, _cabFront = 2.05, _cabRear = 0.55;
const double _hoodTop = 2.02, _cabRoof = 3.0, _sill = 0.95;

// The dump body: its floor, sides and the hinge it tips on.
const double _bedFront = 0.25, _bedRear = -4.55, _bedFloor = 1.5, _bedTop = 2.85;
const double _bedHalf = 1.22;
final Vector3 _hinge = Vector3(0, 1.38, -4.35);

// The hoist: its foot on the chassis, its head on the body's front wall.
final Vector3 _hoistFoot = Vector3(0, 0.98, 0.45);
final Vector3 _hoistHead = Vector3(0, 2.35, 0.37); // in the body's (lowered) frame

final Vector4 _yellow = rgb(0.98, 0.7, 0.05);
final Vector4 _grey = rgb(0.22, 0.23, 0.25);
final Vector4 _black = rgb(0.03, 0.03, 0.035);
final Vector4 _steel = rgb(0.7, 0.71, 0.73);
final Vector4 _gravel = rgb(0.52, 0.47, 0.4);

class DumpTruck extends Vehicle {
  DumpTruck(super.scene);

  @override
  String get name => 'Dump truck';

  @override
  String get blurb => 'Tandem axle · 16 yd³ body · telescopic hoist';

  @override
  Vector3 get focus => Vector3(0, 1.7, 0);

  @override
  double get viewDistance => 24;

  @override
  Vector3 get noseView => Vector3(0, 1.6, 3.6);

  @override
  Vector3 get tailView => Vector3(0, 1.9, -4.2);

  final Surface _paint = Surface(specular: 0.7, shininess: 80, reflectivity: 0.2);
  final Surface _bodyPaint = Surface(specular: 0.25, shininess: 20);

  late final Entity _dumper, _tailgate, _load, _hoist, _pile;
  final List<Entity> _stages = <Entity>[];
  late final ParticleEmitter _pour;

  /// How far the body is tipped, radians (0 down, up to [maxTip]).
  double tip = 0;
  static const double maxTip = 50 * math.pi / 180;
  double _target = 0;

  /// How full the body is, 0..1.
  double load = 1;

  double _gateSwing = 0;

  @override
  List<VehicleAction> get actions => <VehicleAction>[
    (label: _target > 0 ? 'Lower body' : 'Raise body', run: () => _target = _target > 0 ? 0 : maxTip),
    (label: 'Load gravel', run: () {
      // Back under the loader: a full body, and the last heap cleared.
      if (tip < 0.05) load = 1;
    }),
  ];

  @override
  void buildBody() {
    scene.device.shadowExtent = 10;
    final p = Parts(_yellow);
    _hood(p);
    _cab(p);
    _chassis(p);
    addParts(p, _paint, trimBias: false);
    _buildDumper();
    _buildHoist();
    final wheel = wheelMesh(radius: _r, width: 0.3, rimRadius: 0.3, spokes: 10, split: false);
    // The front axle, the first rear axle with dual wheels, then the second.
    addWheels(wheel, radius: _r, track: 1.05, frontZ: _frontAxle, rearZ: _rearA, rearTrack: 1.05, rearInner: 0.72);
    addWheels(wheel, radius: _r, track: 1.05, frontZ: _rearB, rearZ: _rearB, rearTrack: 0.72);
    _pose();
  }

  // ----------------------------------------------------------------- hood

  void _hood(Parts p) {
    // The hood: narrower than the cab, its top sloping down to the grille.
    final side = <Vector2>[
      Vector2(_cabFront, 1.0),
      Vector2(_hoodFront, 1.0),
      Vector2(_hoodFront + 0.02, 1.9),
      Vector2(_hoodFront - 0.15, _hoodTop),
      Vector2(_cabFront, _hoodTop + 0.06),
    ];
    sideExtrude(p.paint, filletOutline(side, 0.0, radii: <double>[0, 0, 0.05, 0.12, 0]), 1.55, bevel: 0.04);
    // The grille: chrome surround, black bars.
    p.chrome.roundedBox(Vector3(0, 1.48, _hoodFront + 0.03), Vector3(1.3, 0.88, 0.05), 0.04, steps: 1);
    for (int k = 0; k < 9; k++) {
      p.dark.box(Vector3(0, 1.14 + k * 0.085, _hoodFront + 0.058), Vector3(1.16, 0.035, 0.01));
    }
    // Headlamps either side of the grille, turn signals below them.
    for (final s in <double>[1, -1]) {
      p.chrome.roundedBox(Vector3(s * 0.66, 1.5, _hoodFront - 0.05), Vector3(0.28, 0.26, 0.18), 0.04, steps: 1);
      p.head.box(Vector3(s * 0.66, 1.5, _hoodFront + 0.045), Vector3(0.22, 0.18, 0.012));
      p.amber.box(Vector3(s * 0.66, 1.28, _hoodFront + 0.03), Vector3(0.22, 0.07, 0.012));
      // Front fenders: black, over the steer tyres.
      final c = Vector2(_frontAxle, _r);
      final arc = <Vector2>[
        for (int k = 0; k <= 12; k++)
          () {
            final a = math.pi * k / 12;
            return c + Vector2(math.cos(a), math.sin(a)) * 0.68;
          }(),
        for (int k = 12; k >= 0; k--)
          () {
            final a = math.pi * k / 12;
            return c + Vector2(math.cos(a), math.sin(a)) * 0.6;
          }(),
      ];
      sideExtrude(p.dark, arc, 0.38, x: s * (0.98), color: _black, bevel: 0.01);
    }
    // The bumper, heavy and steel, with tow hooks.
    p.chrome.roundedBox(Vector3(0, 0.72, _bumper), Vector3(2.45, 0.36, 0.25), 0.04, steps: 1, color: _steel);
    for (final x in <double>[0.8, -0.8]) {
      p.dark.box(Vector3(x, 0.62, _bumper + 0.15), Vector3(0.08, 0.14, 0.1), color: _black);
    }
  }

  // ------------------------------------------------------------------ cab

  void _cab(Parts p) {
    final outline = filletOutline(<Vector2>[
      Vector2(_cabRear, _sill),
      Vector2(_cabFront, _sill),
      Vector2(_cabFront, 2.15),
      Vector2(_cabFront - 0.22, _cabRoof),
      Vector2(_cabRear, _cabRoof),
    ], 0.0, radii: <double>[0, 0, 0.04, 0.1, 0.06]);
    sideExtrude(p.paint, outline, _half * 2, bevel: 0.03);
    // The windshield on the raked front, in a black frame.
    final rake = math.atan2(0.22, _cabRoof - 2.15);
    final face = Matrix4.translationValues(0, 2.57, _cabFront - 0.11 + 0.012)..rotateX(-rake);
    p.dark.withTransform(face, () => p.dark.box(Vector3.zero(), Vector3(2.3, 0.72, 0.01)));
    p.glass.withTransform(face, () => p.glass.box(Vector3(0, 0, 0.008), Vector3(2.2, 0.64, 0.01)));
    p.dark.withTransform(face, () => p.dark.box(Vector3(0, 0, 0.016), Vector3(0.05, 0.64, 0.01)));
    for (final s in <double>[1, -1]) {
      final x = s * _half;
      // Door window, door gap and handle, a step under the door.
      p.dark.box(Vector3(x + s * 0.004, 2.5, 1.3), Vector3(0.012, 0.7, 1.12));
      p.glass.box(Vector3(x + s * 0.011, 2.5, 1.3), Vector3(0.01, 0.62, 1.04));
      for (final z in <double>[0.72, 1.92]) {
        p.dark.box(Vector3(x + s * 0.005, 1.6, z), Vector3(0.01, 1.3, 0.012));
      }
      p.chrome.box(Vector3(x + s * 0.012, 1.95, 0.9), Vector3(0.02, 0.04, 0.16));
      p.chrome.box(Vector3(x - s * 0.05, 0.55, 1.3), Vector3(0.3, 0.04, 0.7), color: _steel);
      // A big mirror on arms by the door.
      tube(p.chrome, Vector3(x, 2.4, 1.9), Vector3(x + s * 0.3, 2.45, 2.0), 0.018);
      tube(p.chrome, Vector3(x, 2.0, 1.9), Vector3(x + s * 0.3, 2.1, 2.0), 0.018);
      p.dark.roundedBox(Vector3(x + s * 0.33, 2.3, 2.0), Vector3(0.06, 0.5, 0.26), 0.02, steps: 1);
    }
    // Amber beacons on the roof, and a sun visor.
    for (final x in <double>[0.85, -0.85]) {
      p.amber.cylinder(Vector3(x, _cabRoof + 0.07, 1.6), 0.08, 0.14, segments: 14);
    }
    p.dark.box(Vector3(0, _cabRoof - 0.04, _cabFront - 0.1), Vector3(2.3, 0.04, 0.3), color: _black);
    // An exhaust stack behind the cab on the right.
    p.chrome.cylinder(Vector3(-1.05, 2.4, 0.4), 0.09, 2.6, segments: 16);
    p.dark.cylinder(Vector3(-1.05, 3.72, 0.4), 0.07, 0.04, segments: 14, color: _black);
  }

  void _chassis(Parts p) {
    // Frame rails, a fuel tank and a battery box, rear fenders and mud
    // flaps, and tail lamps on the frame's end.
    for (final x in <double>[0.48, -0.48]) {
      p.dark.box(Vector3(x, 0.98, -0.2), Vector3(0.12, 0.28, 9.0), color: _black);
    }
    p.chrome.cylinder(Vector3(0.95, 0.75, -0.45), 0.28, 1.1, axis: Vector3(0, 0, 1), segments: 22, color: _steel);
    p.dark.box(Vector3(-0.95, 0.75, -0.45), Vector3(0.45, 0.45, 0.9), color: _black);
    for (final s in <double>[1, -1]) {
      for (final z in <double>[_rearA, _rearB]) {
        tube(p.dark, Vector3(-0.95, _r, z), Vector3(0.95, _r, z), 0.09, color: _black);
      }
      // Tandem fenders: flat plates over both rear axles.
      p.dark.box(Vector3(s * 1.02, 1.17, (_rearA + _rearB) / 2), Vector3(0.62, 0.04, 2.6), color: _black);
      p.dark.box(Vector3(s * 1.02, 0.55, _rearB - 0.78), Vector3(0.58, 0.85, 0.02), color: _black);
      p.tail.box(Vector3(s * 0.82, 0.98, _bedRear + 0.05), Vector3(0.24, 0.12, 0.03));
      p.amber.box(Vector3(s * 0.55, 0.98, _bedRear + 0.05), Vector3(0.12, 0.12, 0.03));
    }
    p.dark.box(Vector3(0, 0.95, _bedRear + 0.03), Vector3(2.0, 0.14, 0.12), color: _black);
    // Hinge brackets at the back of the frame.
    for (final x in <double>[0.6, -0.6]) {
      p.chrome.box(Vector3(x, 1.24, _hinge.z), Vector3(0.1, 0.28, 0.3), color: _steel);
    }
  }

  // --------------------------------------------------------------- dumper

  void _buildDumper() {
    // The body tips about the hinge: its group sits on the hinge, and its
    // parts are built relative to it.
    _dumper = scene.group(parent: body, position: _hinge);
    final h = _hinge;
    final b = MeshBuilder()..color = _grey;
    Vector3 at(double x, double y, double z) => Vector3(x, y - h.y, z - h.z);
    final len = _bedFront - _bedRear, mid = (_bedFront + _bedRear) / 2;
    // Floor, sides and front wall, with a heavy top rail.
    b.box(at(0, _bedFloor, mid), Vector3(_bedHalf * 2, 0.1, len));
    for (final s in <double>[1, -1]) {
      b.box(at(s * _bedHalf, (_bedFloor + _bedTop) / 2, mid), Vector3(0.06, _bedTop - _bedFloor, len));
      b.roundedBox(at(s * (_bedHalf + 0.02), _bedTop - 0.04, mid), Vector3(0.14, 0.14, len + 0.04), 0.03, steps: 1);
      // Upright ribs along the outside.
      for (int k = 0; k < 6; k++) {
        final z = _bedRear + 0.35 + k * (len - 0.7) / 5;
        b.box(at(s * (_bedHalf + 0.06), (_bedFloor + _bedTop) / 2 - 0.05, z), Vector3(0.08, _bedTop - _bedFloor - 0.15, 0.1));
      }
      // A long rail under the floor on each side, down to the hinge.
      b.box(at(s * 0.6, _bedFloor - 0.12, mid - 0.1), Vector3(0.14, 0.18, len - 0.2), color: _black);
    }
    b.box(at(0, (_bedFloor + _bedTop) / 2, _bedFront), Vector3(_bedHalf * 2, _bedTop - _bedFloor, 0.08));
    // The cab protector: a canopy reaching forward over the cab's roof.
    b.box(at(0, _bedTop + 0.25, _bedFront + 0.35), Vector3(_bedHalf * 2 + 0.1, 0.06, 0.8));
    b.box(at(0, _bedTop + 0.12, _bedFront + 0.02), Vector3(_bedHalf * 2 + 0.1, 0.3, 0.08));
    // The hoist's bracket on the front wall.
    b.box(at(0, _hoistHead.y, _hoistHead.z - 0.02), Vector3(0.4, 0.3, 0.18), color: _black);
    // Hinge eyes.
    for (final x in <double>[0.6, -0.6]) {
      b.cylinder(at(x, h.y, h.z), 0.1, 0.16, axis: Vector3(1, 0, 0), segments: 14, color: _steel);
    }
    scene.add(b.build(), parent: _dumper, surface: _bodyPaint);

    // The tailgate, hanging from its top hinge at the back.
    _tailgate = scene.group(parent: _dumper, position: at(0, _bedTop - 0.05, _bedRear - 0.06));
    final g = MeshBuilder()..color = _grey;
    final gateH = _bedTop - _bedFloor - 0.02;
    g.box(Vector3(0, -gateH / 2, 0), Vector3(_bedHalf * 2 + 0.08, gateH, 0.08));
    for (final x in <double>[-0.8, 0, 0.8]) {
      g.box(Vector3(x, -gateH / 2, -0.06), Vector3(0.1, gateH - 0.1, 0.06));
    }
    g.cylinder(Vector3.zero(), 0.06, _bedHalf * 2 + 0.2, axis: Vector3(1, 0, 0), segments: 12, color: _steel);
    scene.add(g.build(), parent: _tailgate, surface: _bodyPaint);

    // The load: a heap of gravel, heaped toward the middle, that shrinks
    // as it pours out.
    _load = scene.group(parent: _dumper, position: at(0, _bedFloor + 0.05, mid));
    final l = MeshBuilder()..color = _gravel;
    l.grid(_bedHalf * 2 - 0.1, len - 0.2, 16, 26, height: (x, z) {
      final u = x / (_bedHalf - 0.05), v = z / (len / 2 - 0.1);
      final dome = math.max(0.0, 1 - 0.5 * u * u - 0.7 * v * v);
      return 0.8 + 0.65 * dome + 0.03 * math.sin(x * 9 + z * 7) * math.cos(z * 5 - x * 3);
    });
    l.box(Vector3(0, 0.39, 0), Vector3(_bedHalf * 2 - 0.1, 0.78, len - 0.2));
    scene.add(l.build(), parent: _load, surface: Surface(specular: 0.05, shininess: 6));

    // Gravel pouring off the tail.
    _pour = ParticleEmitter(
      rate: 0,
      // Long enough to reach the ground from the tail, no longer.
      lifetime: 0.55,
      maxParticles: 400,
      velocity: Vector3(0, -1, -1.4),
      spread: Vector3(0.9, 0.3, 0.4),
      gravity: Vector3(0, -9.8, 0),
      drag: 0.3,
      startSize: 0.17,
      endSize: 0.13,
      area: Vector3(1.0, 0.05, 0.1),
      startColor: Vector4(0.5, 0.45, 0.38, 1),
      endColor: Vector4(0.45, 0.4, 0.34, 0.9),
    );
    final spout = scene.group(parent: _dumper, position: at(0, _bedFloor + 0.2, _bedRear - 0.15));
    scene.world.addComponent(spout, _pour);

    // The heap it leaves on the ground behind the truck, growing as the
    // body empties.
    _pile = scene.group(parent: root, position: Vector3(0, 0, _bedRear - 1.2));
    final pile = MeshBuilder()..color = _gravel;
    pile.grid(3.6, 3.0, 24, 20, height: (x, z) {
      final d = math.sqrt(x * x / 3.0 + z * z / 2.1);
      final h = math.max(0.0, 1 - d * d);
      return h > 0 ? h + 0.04 * math.sin(x * 11 + z * 9) * math.cos(z * 7 - x * 5) : -0.15;
    });
    scene.add(pile.build(), parent: _pile, surface: Surface(specular: 0.05, shininess: 6));
  }

  void _buildHoist() {
    // A four-stage telescopic cylinder: a stage each, nested, spread along
    // its length as it extends.
    _hoist = scene.group(parent: body, position: _hoistFoot);
    final radii = <double>[0.16, 0.13, 0.1, 0.075];
    for (int i = 0; i < radii.length; i++) {
      final s = scene.group(parent: _hoist);
      final m = MeshBuilder();
      m.cylinder(Vector3(0, 0.7, 0), radii[i], 1.4, segments: 20, color: i == 0 ? _black : _steel);
      if (i == 0) m.cylinder(Vector3(0, 0, 0), 0.22, 0.1, segments: 20, color: _black);
      scene.add(m.build(), parent: s, surface: Surface(specular: i == 0 ? 0.3 : 0.9, shininess: i == 0 ? 20 : 90, reflectivity: i == 0 ? 0 : 0.4));
      _stages.add(s);
    }
  }

  // --------------------------------------------------------------- motion

  /// Where the hoist's head is now (the body's bracket, turned with it).
  Vector3 _head() {
    final rel = Vector3(0, _hoistHead.y - _hinge.y, _hoistHead.z - _hinge.z);
    final r = Matrix4.rotationX(-tip).transformed3(rel);
    return _hinge + r;
  }

  void _pose() {
    // The body, nose up about the hinge.
    scene.setRotation(_dumper, Quaternion.axisAngle(Vector3(1, 0, 0), -tip));
    // The tailgate hangs plumb as the body tips, and swings a little.
    scene.setRotation(_tailgate, Quaternion.axisAngle(Vector3(1, 0, 0), tip * 0.95 + _gateSwing));
    // The hoist points from its foot to the body's bracket; its stages
    // spread out along the length between.
    final d = _head() - _hoistFoot;
    final length = d.length;
    final dir = d / length;
    final axis = Vector3(0, 1, 0).cross(dir);
    final angle = math.acos(dir.y.clamp(-1.0, 1.0));
    scene.setRotation(_hoist, axis.length2 < 1e-9 ? Quaternion.identity() : Quaternion.axisAngle(axis.normalized(), angle));
    const stage = 1.4;
    for (int i = 0; i < _stages.length; i++) {
      final reach = math.max(0.0, length - stage);
      scene.setPosition(_stages[i], Vector3(0, reach * i / (_stages.length - 1), 0));
    }
    // The load: shrinks as it pours.
    scene.setScale(_load, Vector3(1, math.max(load, 0.001), math.max(load, 0.02)));
    final poured = 1 - load;
    scene.setScale(_pile, Vector3(math.max(math.sqrt(poured), 0.001), math.max(poured, 0.001), math.max(math.sqrt(poured), 0.001)));
  }

  @override
  void tick(double dt) {
    // The hoist runs at a steady speed: about 6 s to full tip.
    final step = maxTip / 6 * dt;
    tip += (_target - tip).clamp(-step * 1.4, step);
    // Past about 25 degrees the gravel slides out over the tailgate.
    final pouring = tip > 25 * math.pi / 180 && load > 0;
    if (pouring) load = math.max(0, load - dt * 0.18 * (tip / maxTip));
    _pour.rate = pouring ? 260 * (tip / maxTip) : 0;
    _pour.emitting = pouring;
    _gateSwing = pouring ? 0.35 + 0.05 * math.sin(tip * 40) : _gateSwing * math.max(0, 1 - dt * 3);
    _pose();
  }
}
