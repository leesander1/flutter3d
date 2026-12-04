/// A light utility helicopter, modelled in code: a rounded cabin with a big
/// glass nose, an engine hump with a four-blade main rotor, a slim tail boom
/// with a fin and a two-blade tail rotor, and skids. Red and white, with no
/// maker's markings.
///
/// About 12.7 m long with its rotors turning (10.8 m rotor). The rotors
/// spin in [tick]: set [rotorRate] for how fast.
///
/// Units are metres. The origin is on the ground under the mast; +z is
/// forward, +y up and +x the left side.
library;

import 'dart:math' as math;

import 'package:flutter3d/flutter3d.dart';
import 'package:flutter3d/modeling.dart';

const double _noseZ = 3.2, _boomEnd = -7.4;
const double _mastZ = -0.15, _rotorY = 3.32, _rotorR = 5.4;

final Vector4 _white = rgb(0.95, 0.95, 0.94);
final Vector4 _red = rgb(0.78, 0.07, 0.08);
final Vector4 _charcoal = rgb(0.15, 0.15, 0.17);
final Vector4 _blade = rgb(0.18, 0.18, 0.2);

class Helicopter extends Vehicle {
  Helicopter(super.scene);

  @override
  String get name => 'Helicopter';

  @override
  String get blurb => 'Four-blade rotor · six seats · on skids';

  @override
  Vector3 get focus => Vector3(0, 1.8, -1.6);

  @override
  double get viewDistance => 26;

  @override
  Vector3 get noseView => Vector3(0, 1.6, 2.4);

  @override
  Vector3 get tailView => Vector3(0, 2.2, -6.8);

  /// Main rotor speed, radians per second (the tail rotor turns faster).
  /// Idling by default; the game spins it up.
  double rotorRate = 4;

  final Surface _paint = Surface(specular: 0.7, shininess: 80, reflectivity: 0.25);
  final Surface _beacon = Surface(unlit: true, castsShadow: false);
  final Surface _nav = Surface(unlit: true, castsShadow: false);
  late final Entity _rotor, _tailRotor;
  double _angle = 0, _tailAngle = 0, _clock = 0;

  @override
  List<VehicleAction> get actions => <VehicleAction>[
    (label: rotorRate > 10 ? 'Spin down' : 'Spin up', run: () => rotorRate = rotorRate > 10 ? 4 : 32),
  ];

  // ---------------------------------------------------------------- cabin

  // The cabin and boom as one body: a deep, rounded cabin that narrows
  // sharply behind the engine into a slim boom.
  final double Function(double) _bottom = keyed(<List<double>>[
    <double>[_noseZ, 1.15],
    <double>[2.9, 0.78],
    <double>[2.2, 0.55],
    <double>[0.5, 0.5],
    <double>[-1.6, 0.56],
    <double>[-2.6, 1.3],
    <double>[-3.6, 1.82],
    <double>[_boomEnd, 1.98],
  ]);

  final double Function(double) _top = keyed(<List<double>>[
    <double>[_noseZ, 1.3],
    <double>[2.9, 1.82],
    <double>[2.2, 2.3],
    <double>[1.3, 2.48],
    <double>[-1.6, 2.5],
    <double>[-2.6, 2.4],
    <double>[-3.6, 2.2],
    <double>[_boomEnd, 2.16],
  ]);

  final double Function(double) _halfWidth = keyed(<List<double>>[
    <double>[_noseZ, 0.12],
    <double>[2.9, 0.62],
    <double>[2.2, 0.8],
    <double>[0.5, 0.84],
    <double>[-1.6, 0.8],
    <double>[-2.6, 0.42],
    <double>[-3.6, 0.2],
    <double>[_boomEnd, 0.11],
  ]);

  static const int _points = 23;

  List<Vector2> _section(double z) {
    final b = _bottom(z), t = _top(z), w = _halfWidth(z);
    final e = 2 / (z > -2.6 ? 2.7 : 2.0);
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

  @override
  void buildBody() {
    scene.device.shadowExtent = 9;
    final p = Parts(_white);
    _cabin(p);
    _engine(p);
    _tail(p);
    _skids(p);
    addParts(p, _paint, trimBias: false);
    _rotors();
    _lights();
  }

  void _cabin(Parts p) {
    final stations = stationsBetween(_boomEnd, _noseZ, 0.1, extra: <double>[2.95, 1.0, 0.98, -0.6, -0.62, -1.4]);
    loftMirrored(stations, _section, (z, s, c) {
      final y = c.y;
      // The glass nose: the whole front above the floor, framed at its edge.
      final yc = (_bottom(z) + _top(z)) / 2;
      if (z > 1.0 && z < 2.95 && y > _bottom(z) + 0.28) return (p.glass, null);
      // Side windows over the cabin doors, split by the door post.
      if (z < 0.98 && z > -1.4 && y > yc + 0.25 && y < _top(z) - 0.16 && c.x > 0.3 && (z > -0.6 || z < -0.62)) {
        return (p.glass, null);
      }
      // A red chin under the glass, a red lower body and a red band down
      // the boom.
      if (z > 2.4) return (p.paint, _red);
      if (z > -2.6 && y < yc - 0.2) return (p.paint, _red);
      if (z <= -2.6 && y > yc - 0.04 && y < yc + 0.04) return (p.paint, _red);
      return (p.paint, null);
    }, capStart: (p.paint, _white), capEnd: (p.paint, _red));
    // The instrument panel under the glass, and two crew seats.
    p.plastic.box(Vector3(0, 1.32, 2.15), Vector3(1.2, 0.36, 0.4), color: _charcoal);
    for (final x in <double>[0.36, -0.36]) {
      p.plastic.box(Vector3(x, 1.05, 1.35), Vector3(0.48, 0.12, 0.5), color: _charcoal);
      p.plastic.box(Vector3(x, 1.45, 1.08), Vector3(0.48, 0.7, 0.1), color: _charcoal);
    }
  }

  void _engine(Parts p) {
    // The engine hump on the roof, its intake grilles and exhaust, and the
    // mast with the rotor head on it.
    p.paint.roundedBox(Vector3(0, 2.66, -0.9), Vector3(1.15, 0.42, 2.6), 0.18, steps: 3);
    p.paint.roundedBox(Vector3(0, 2.62, 0.55), Vector3(0.9, 0.32, 0.6), 0.14, steps: 2);
    for (final side in <double>[1, -1]) {
      p.dark.roundedBox(Vector3(side * 0.58, 2.7, -0.1), Vector3(0.02, 0.22, 0.42), 0.04, steps: 1, color: _charcoal);
      p.dark.cylinder(Vector3(side * 0.45, 2.66, -2.2), 0.14, 0.36, axis: Vector3(side * 0.6, 0.2, -0.8), segments: 14,
          color: rgb(0.22, 0.2, 0.19));
    }
    p.chrome.cylinder(Vector3(0, 3.0, _mastZ), 0.11, 0.5, segments: 14, color: rgb(0.5, 0.5, 0.52));
  }

  void _tail(Parts p) {
    // The fin at the end of the boom, swept, with a red tip; a small
    // stabiliser either side ahead of it.
    final fin = filletOutline(<Vector2>[
      Vector2(-6.7, 2.05),
      Vector2(-7.55, 3.25),
      Vector2(-7.95, 3.25),
      Vector2(-7.7, 1.55),
      Vector2(-7.2, 1.55),
    ], 0.0, radii: <double>[0, 0.08, 0.06, 0.05, 0]);
    sideExtrude(p.paint, clipY(fin, 2.95), 0.1, bevel: 0.02);
    sideExtrude(p.paint, clipY(fin, 2.95, above: true), 0.1, bevel: 0.02, color: _red);
    liftingSurface(
      builders: <MeshBuilder>[p.paint],
      span: 0.95,
      y: 1.98,
      leadingZ: (x) => -5.55 - x.abs() * 0.12,
      chord: (x) => 0.55 - x.abs() * 0.12,
      thickness: 0.1,
      camber: 0,
      step: 0.1,
      tipRound: 0.04,
      pick: (f, s) => (p.paint, s.abs() > 0.8 ? _red : null),
    );
    // The tail rotor's gearbox at the top of the fin.
    p.paint.roundedBox(Vector3(-0.08, 2.75, -7.62), Vector3(0.22, 0.24, 0.3), 0.06, steps: 1);
  }

  void _skids(Parts p) {
    // Two skid tubes turned up at the front, on curved cross tubes.
    final c = rgb(0.25, 0.26, 0.28);
    for (final side in <double>[1, -1]) {
      final x = side * 1.05;
      tube(p.chrome, Vector3(x, 0.06, -1.9), Vector3(x, 0.06, 1.75), 0.05, color: c);
      tube(p.chrome, Vector3(x, 0.06, 1.75), Vector3(x, 0.3, 2.15), 0.05, color: c);
      for (final z in <double>[1.0, -1.2]) {
        tube(p.chrome, Vector3(x, 0.06, z), Vector3(side * 0.95, 0.38, z), 0.045, color: c);
        tube(p.chrome, Vector3(side * 0.95, 0.38, z), Vector3(side * 0.55, 0.56, z), 0.045, color: c);
      }
    }
  }

  void _rotors() {
    // The main rotor: hub and four blades, in a group spun about the mast.
    _rotor = scene.group(parent: body, position: Vector3(0, _rotorY, _mastZ));
    final hub = MeshBuilder()
      ..cylinder(Vector3.zero(), 0.26, 0.16, segments: 18, color: rgb(0.35, 0.35, 0.37))
      ..cylinder(Vector3(0, 0.14, 0), 0.12, 0.14, segments: 14, radiusTop: 0.06, color: rgb(0.35, 0.35, 0.37));
    scene.add(hub.build(), parent: _rotor, surface: Surface(specular: 0.3, shininess: 30));
    final r = MeshBuilder()..color = _blade;
    for (int k = 0; k < 4; k++) {
      r.withTransform(Matrix4.rotationY(k * math.pi / 2), () {
        // A slim blade with a white tip, slightly twisted down.
        r.roundedBox(Vector3(0, 0, (_rotorR + 0.2) / 2 + 0.1), Vector3(0.32, 0.04, _rotorR - 0.3), 0.015, steps: 1);
        r.box(Vector3(0, 0, _rotorR - 0.15), Vector3(0.32, 0.042, 0.3), color: _white);
      });
    }
    _mainBlades = _render(scene.add(r.build(), parent: _rotor, surface: Surface(specular: 0.3, shininess: 30, doubleSided: true)));
    // What the eye sees of blades too fast to follow: a faint disc with a
    // pale ring where the white tips sweep.
    final disc = MeshBuilder()
      ..cylinder(Vector3.zero(), _rotorR, 0.01, segments: 56, color: _blade)
      ..torus(Vector3(0, 0.01, 0), _rotorR - 0.15, 0.06, segments: 56, sides: 4, color: _white);
    _mainDisc = _render(scene.add(disc.build(), parent: _rotor, tint: Vector4(1, 1, 1, 0), surface: _discSurface));
    // The tail rotor on the left of the fin, spun about x.
    _tailRotor = scene.group(parent: body, position: Vector3(0.2, 2.75, -7.62));
    scene.add(
        (MeshBuilder()..cylinder(Vector3.zero(), 0.09, 0.12, axis: Vector3(1, 0, 0), segments: 12, color: rgb(0.35, 0.35, 0.37)))
            .build(),
        parent: _tailRotor,
        surface: Surface(specular: 0.3, shininess: 30));
    final t = MeshBuilder()..color = _blade;
    for (final dir in <double>[1, -1]) {
      t.roundedBox(Vector3(0.02, dir * 0.47, 0), Vector3(0.03, 0.8, 0.16), 0.01, steps: 1);
      t.box(Vector3(0.02, dir * 0.83, 0), Vector3(0.032, 0.12, 0.16), color: _red);
    }
    _tailBlades = _render(scene.add(t.build(), parent: _tailRotor, surface: Surface(specular: 0.3, shininess: 30, doubleSided: true)));
    final tailDisc = MeshBuilder()
      ..cylinder(Vector3(0.02, 0, 0), 0.89, 0.01, axis: Vector3(1, 0, 0), segments: 32, color: _blade)
      ..torus(Vector3(0.03, 0, 0), 0.83, 0.035, axis: Vector3(1, 0, 0), segments: 32, sides: 4, color: _red);
    _tailDisc = _render(scene.add(tailDisc.build(), parent: _tailRotor, tint: Vector4(1, 1, 1, 0), surface: _discSurface));
  }

  MeshRender _render(Entity e) => scene.world.componentOf<MeshRender>(e)!;

  /// The blur discs: no highlight, no shadow, seen from either side.
  final Surface _discSurface = Surface(specular: 0, doubleSided: true, castsShadow: false);

  late final MeshRender _mainBlades, _mainDisc, _tailBlades, _tailDisc;

  /// Blades that move more than a small part of the gap between them each
  /// frame strobe (the wagon-wheel effect): past that, fade them out and
  /// fade the blur disc in. [rate] is radians per second; [gap] the angle
  /// between blades.
  void _blur(MeshRender blades, MeshRender disc, double rate, double gap) {
    final sweep = rate / 60 / gap; // of a gap per frame at 60 fps
    final b = ((sweep - 0.06) / 0.14).clamp(0.0, 1.0);
    (blades.tint ??= Vector4.all(1)).w = b >= 1 ? 0.12 : 1 - b * 0.88;
    disc.tint!.w = b * 0.32;
  }

  void _lights() {
    final b = MeshBuilder()
      ..sphere(Vector3(0, 2.92, -1.9), 0.07, segments: 10, rings: 6, color: rgb(1, 0.05, 0.03))
      ..sphere(Vector3(0, 0.48, -0.4), 0.07, segments: 10, rings: 6, color: rgb(1, 0.05, 0.03));
    scene.add(b.build(), parent: body, surface: _beacon);
    final n = MeshBuilder()
      ..sphere(Vector3(0.96, 1.98, -5.55), 0.05, segments: 10, rings: 6, color: rgb(1, 0.1, 0.08))
      ..sphere(Vector3(-0.96, 1.98, -5.55), 0.05, segments: 10, rings: 6, color: rgb(0.1, 1, 0.35))
      ..sphere(Vector3(0, 2.2, _boomEnd - 0.02), 0.05, segments: 10, rings: 6, color: rgb(1, 1, 1));
    scene.add(n.build(), parent: body, surface: _nav);
    _nav.emissive = 1;
  }

  @override
  void tick(double dt) {
    _clock += dt;
    _angle = (_angle + rotorRate * dt) % (2 * math.pi);
    _tailAngle = (_tailAngle + rotorRate * 5.2 * dt) % (2 * math.pi);
    scene.setRotation(_rotor, Quaternion.axisAngle(Vector3(0, 1, 0), _angle));
    scene.setRotation(_tailRotor, Quaternion.axisAngle(Vector3(1, 0, 0), _tailAngle));
    _blur(_mainBlades, _mainDisc, rotorRate, math.pi / 2);
    _blur(_tailBlades, _tailDisc, rotorRate * 5.2, math.pi);
    _beacon.emissive = (_clock % 1.0) < 0.15 ? 1.0 : 0.15;
  }
}
