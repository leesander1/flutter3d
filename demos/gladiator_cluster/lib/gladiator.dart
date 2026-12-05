/// A Jeep Gladiator, modelled from scratch in code with the engine's
/// [MeshBuilder] — no asset files.
///
/// Units are metres. The origin is on the ground midway between the axles;
/// +z is forward, +y is up and +x is the driver's (left) side. Real-truck
/// proportions (3.49 m wheelbase, 5.54 m long, 1.88 m wide), lifted and on
/// 37" tyres.
///
/// The truck is a small entity tree so parts can move on their own: four
/// wheels that spin (the front pair on steering knuckles), four doors on
/// hinges, a removable hardtop, and lamp meshes whose glow is switched by
/// raising [Surface.emissive].
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart';

const double kWheelbase = 3.49;
const double kAxleZ = kWheelbase / 2;
const double kTrackX = 0.80;
const double kWheelRadius = 0.47; // 37" tyres

/// How far the body sits above stock height (suspension lift + taller tyres).
const double kLift = 0.12;

Vector4 _rgb(double r, double g, double b, [double a = 1]) =>
    Vector4(r, g, b, a);

final Vector4 _white = _rgb(0.95, 0.95, 0.94);
final Vector4 _black = _rgb(0.055, 0.055, 0.06);
final Vector4 _plastic = _rgb(0.09, 0.09, 0.095);
final Vector4 _cabin = _rgb(0.16, 0.155, 0.15);
final Vector4 _seat = _rgb(0.22, 0.2, 0.185);
final Vector4 _liner = _rgb(0.12, 0.12, 0.125);
final Vector4 _glass = _rgb(0.07, 0.1, 0.13, 0.62);
final Vector4 _tire = _rgb(0.05, 0.05, 0.055);
final Vector4 _rim = _rgb(0.3, 0.31, 0.33);
final Vector4 _rimDark = _rgb(0.1, 0.1, 0.11);
final Vector4 _lens = _rgb(1, 0.98, 0.9);
final Vector4 _amber = _rgb(1, 0.55, 0.08);
final Vector4 _red = _rgb(0.92, 0.07, 0.05);
final Vector4 _hook = _rgb(0.8, 0.08, 0.06);
final Vector4 _steel = _rgb(0.55, 0.56, 0.58);
final Vector4 _shock = _rgb(0.85, 0.1, 0.08);
final Vector4 _seam = _rgb(0.2, 0.2, 0.21);

/// The built truck and the handles that animate it.
class Gladiator {
  Gladiator._(this.scene);

  final Scene3D scene;

  /// Everything hangs off this: move or tilt it to place the truck.
  late final Entity root;

  /// The sprung body (tub, doors, top), raised [kLift] over the axles.
  late final Entity body;

  /// Front-left, front-right, rear-left, rear-right.
  final List<Entity> _knuckles = <Entity>[];
  final List<Entity> _wheels = <Entity>[];
  final List<Entity> _doors = <Entity>[];
  final Map<Entity, int> _doorOf = <Entity, int>{};

  /// Which door (0 FL, 1 FR, 2 RL, 3 RR) [entity] is part of, or null.
  int? doorOf(Entity entity) => _doorOf[entity];
  late final Entity _topGroup;
  final List<Entity> _topParts = <Entity>[];

  final Surface headlamps = Surface(specular: 0.6, shininess: 40);
  final Surface taillamps = Surface(specular: 0.6, shininess: 40);
  final Surface signals = Surface(specular: 0.6, shininess: 40);

  double _spin = 0;
  double steer = 0;
  final List<double> doorOpen = <double>[0, 0, 0, 0];
  bool _topOn = true;

  final Surface _plateSurface =
      Surface(specular: 0.3, shininess: 30, depthBias: -0.3, castsShadow: false);

  /// Put an image on the number plates.
  void setPlateTexture(ImageTexture texture) => _plateSurface.texture = texture;

  bool get topOn => _topOn;

  late final Entity _bedCover;

  /// Show or remove the tonneau cover over the bed.
  set bedCover(bool on) => scene.setVisible(_bedCover, on);

  /// Build the truck into [scene].
  ///
  /// [panelEdge] is the longest edge a body panel triangle may have: smaller
  /// sorts more cleanly up close, larger is cheaper for a small view.
  static Gladiator build(Scene3D scene,
      {Vector4? paint, double panelEdge = 0.16}) {
    final g = Gladiator._(scene).._panelEdge = panelEdge;
    g._build(paint ?? _white);
    return g;
  }

  // Shared looks.
  static Surface _paintSurface() =>
      Surface(specular: 0.6, shininess: 80, reflectivity: 0.3);
  static Surface _matteSurface() => Surface(specular: 0.1, shininess: 10);
  static Surface _glassSurface() => Surface(
      specular: 0.9, shininess: 120, reflectivity: 0.55, depthBias: -0.06);

  /// Small parts that sit on a panel (grille slots, hinges, handles): pulled
  /// toward the camera in the depth sort so the panel never covers them.
  static Surface _detailSurface() =>
      Surface(specular: 0.2, shininess: 16, depthBias: -0.3);

  double _panelEdge = 0.16;

  MeshBuilder _b() => MeshBuilder()..maxEdge = _panelEdge;

  /// How far the cabin leans in at the roof, as a fraction of its width.
  static const double _tumble = 0.075;

  /// Body shaping in body space: the cabin narrows toward the roof
  /// (tumblehome) and the sides tuck in under the sill, so the truck is not
  /// a straight-sided box.
  static Vector3 _shape(Vector3 p) {
    var k = 1.0;
    if (p.y > 1.22) k -= _tumble * math.min(1.0, (p.y - 1.22) / 0.62);
    if (p.y < 0.62) k -= 0.045 * math.min(1.0, (0.62 - p.y) / 0.17);
    return k == 1.0 ? p : Vector3(p.x * k, p.y, p.z);
  }

  /// The same shaping for a door, whose mesh is built around its hinge at
  /// (side * 0.78, 0.5) in body space.
  static Vector3 Function(Vector3) _doorShape(double side) => (p) {
        final y = p.y + 0.5;
        var dx = 0.0;
        if (y > 1.22) dx = 0.78 * _tumble * math.min(1.0, (y - 1.22) / 0.62);
        if (y < 0.62) dx = 0.78 * 0.045 * math.min(1.0, (0.62 - y) / 0.17);
        return dx == 0 ? p : Vector3(p.x - side * dx, p.y, p.z);
      };

  void _build(Vector4 paint) {
    root = scene.group();
    body = scene.group(parent: root, position: Vector3(0, kLift, 0));
    _buildBody(paint);
    _buildTop(paint);
    _buildDoors(paint);
    _buildWheels();
    _buildFlag();
    setLights(headlights: true);
  }

  // -------------------------------------------------------------------- body

  void _buildBody(Vector4 paint) {
    final gloss = _b()
      ..color = paint
      ..postWarp = _shape;
    final matte = _b()..color = _plastic;
    final glass = _b()
      ..color = _glass
      ..postWarp = _shape;
    final detail = MeshBuilder()
      ..color = _black
      ..postWarp = _shape;
    final lensDetail = MeshBuilder();
    final head = MeshBuilder()..color = _lens;
    final tail = MeshBuilder()..color = _red;
    final sig = MeshBuilder()..color = _amber;

    // Parts touch but never pass through each other: the canvas device
    // orders triangles by depth, and intersecting solids have no right order.

    // --- Nose: seven-slot grille, round lamps.
    // Keystone grille: wider at the top, corners rounded, edge bevelled.
    gloss.withTransform(
      Matrix4.translationValues(0, 0, 2.29),
      () => gloss.extrude(
          filletOutline(<Vector2>[
            Vector2(-0.56, 0.68), Vector2(0.56, 0.68), Vector2(0.625, 1.18),
            Vector2(-0.625, 1.18),
          ], 0.06, steps: 6),
          0.06,
          smoothAngle: 0.6,
          bevel: 0.014),
    );
    for (int i = -3; i <= 3; i++) {
      // Stadium-shaped slots; the outer pair are shorter to clear the lamps.
      final hgt = i.abs() == 3 ? 0.2 : 0.31;
      detail.withTransform(
        Matrix4.translationValues(i * 0.108, i.abs() == 3 ? 0.9 : 0.955, 2.325),
        () => detail.extrude(
            filletOutline(<Vector2>[
              Vector2(-0.029, -hgt / 2), Vector2(0.029, -hgt / 2),
              Vector2(0.029, hgt / 2), Vector2(-0.029, hgt / 2),
            ], 0.028, steps: 4),
            0.012),
      );
    }
    for (final s in <double>[1, -1]) {
      detail.cylinder(Vector3(s * 0.48, 1.0, 2.325), 0.118, 0.012,
          axis: Vector3(0, 0, 1), segments: 32);
      head.cylinder(Vector3(s * 0.48, 1.0, 2.34), 0.096, 0.03,
          axis: Vector3(0, 0, 1), segments: 32);
      // Projector lens and its bezel in the middle of the lamp.
      lensDetail.cylinder(Vector3(s * 0.48, 1.0, 2.36), 0.046, 0.012,
          axis: Vector3(0, 0, 1), segments: 20, color: _steel);
      lensDetail.sphere(Vector3(s * 0.48, 1.0, 2.362), 0.034,
          segments: 10, rings: 6, color: _rgb(0.8, 0.9, 1));
      // LED running-light strip along the front of each fender.
      head.box(Vector3(s * 0.855, 1.005, 2.262), Vector3(0.18, 0.018, 0.03));
      // Fog lamps in the bumper, amber markers on the fender fronts.
      head.cylinder(Vector3(s * 0.56, 0.6, 2.53), 0.045, 0.02,
          axis: Vector3(0, 0, 1), segments: 12);
      sig.box(Vector3(s * 0.855, 0.96, 2.26), Vector3(0.13, 0.05, 0.03));
    }

    // --- Hood: a rounded slab, bent so it narrows and dips toward the nose.
    gloss.warp = (p) {
      final t = ((p.z - 1.075) / 1.185).clamp(0.0, 1.0);
      final lift = ((p.y - 0.88) / 0.32).clamp(0.0, 1.0);
      return Vector3(p.x * (1 - 0.173 * t), p.y - 0.045 * t * t * lift, p.z);
    };
    gloss.roundedBox(
        Vector3(0, 1.04, 1.6675), Vector3(1.5, 0.32, 1.185), 0.06,
        steps: 3);
    gloss.warp = null;
    // Raised centre section with a vent either side (Rubicon hood).
    gloss.withTransform(
      Matrix4.translationValues(0, 1.2, 1.62),
      () => gloss.wedge(Vector3.zero(), Vector3(0.6, 0.035, 0.92),
          insetFront: 0.2, insetBack: 0.1, insetSide: 0.08),
    );
    // Rubicon hood: a black vent insert either side of the dome, louvred.
    for (final s in <double>[1, -1]) {
      detail.withTransform(
        Matrix4.translationValues(s * 0.21, 1.2215, 1.6)..rotateX(math.pi / 2),
        () => detail.extrude(
            filletOutline(<Vector2>[
              Vector2(-0.1, -0.13), Vector2(0.1, -0.13), Vector2(0.08, 0.13),
              Vector2(-0.08, 0.13),
            ], 0.025, steps: 4),
            0.004),
      );
      for (int k = 0; k < 4; k++) {
        detail.box(Vector3(s * 0.21, 1.2245, 1.51 + k * 0.06),
            Vector3(0.13, 0.002, 0.012),
            color: _rgb(0.3, 0.3, 0.31));
      }
    }
    for (final s in <double>[1, -1]) {
      detail.box(Vector3(s * 0.655, 1.1, 1.95), Vector3(0.02, 0.035, 0.07));
    }
    // Engine bay block under the hood, between the wheels.
    matte.box(Vector3(0, 0.64, 1.6675), Vector3(1.2, 0.48, 1.185),
        color: _black);

    // --- Fender flares, body colour: one trapezoid arch outboard of each
    // wheel arch.
    for (final s in <double>[1, -1]) {
      _flare(gloss, s * 0.855, 0.21, kAxleZ, paint);
      _flare(gloss, s * 0.87, 0.18, -kAxleZ, paint);
    }

    // --- Windscreen: a frame of four bars with the glass set in it.
    final screen = Matrix4.translationValues(0, 1.51, 0.935)..rotateX(-0.357);
    gloss.withTransform(screen, () {
      gloss.roundedBox(Vector3(0, 0.305, 0), Vector3(1.5, 0.06, 0.05), 0.02, steps: 1);
      gloss.roundedBox(Vector3(0, -0.305, 0), Vector3(1.5, 0.06, 0.05), 0.02, steps: 1);
      gloss.roundedBox(Vector3(0.722, 0, 0), Vector3(0.056, 0.55, 0.05), 0.02, steps: 1);
      gloss.roundedBox(Vector3(-0.722, 0, 0), Vector3(0.056, 0.55, 0.05), 0.02, steps: 1);
    });
    glass.withTransform(
        screen, () => glass.box(Vector3.zero(), Vector3(1.388, 0.55, 0.02)));
    // Wipers parked on the glass, the cowl grille under them, an antenna.
    detail.withTransform(screen, () {
      for (final s in <double>[1, -1]) {
        detail.withTransform(
          Matrix4.translationValues(s * 0.3 - 0.08, -0.2, 0.02)
            ..rotateZ(1.25),
          () => detail.box(Vector3.zero(), Vector3(0.018, 0.46, 0.012)),
        );
      }
    });
    detail.box(Vector3(0, 1.207, 1.12), Vector3(1.2, 0.006, 0.07));
    detail.cylinder(Vector3(-0.72, 1.5, 1.1), 0.006, 0.6, segments: 5);

    // --- Tub: sills, cowl pillars, rear cab wall, floor.
    for (final s in <double>[1, -1]) {
      // Stops short of the door bottoms so the two never share an edge.
      gloss.box(Vector3(s * 0.745, 0.435, 0.02), Vector3(0.05, 0.07, 2.1));
      gloss.roundedBox(Vector3(s * 0.75, 0.86, 1.04), Vector3(0.06, 0.72, 0.07), 0.02, steps: 1);
    }
    gloss.box(Vector3(0, 0.86, -1.03), Vector3(1.56, 0.72, 0.06));
    matte.box(Vector3(0, 0.86, 1.04), Vector3(1.44, 0.72, 0.07), color: _cabin);
    matte.box(Vector3(0, 0.46, 0.02), Vector3(1.44, 0.08, 2.03), color: _cabin);

    // --- Cabin: dash, wheel, seats, console.
    matte.box(Vector3(0, 1.08, 0.88), Vector3(1.44, 0.26, 0.24), color: _cabin);
    matte.torus(Vector3(0.38, 1.13, 0.66), 0.17, 0.02,
        axis: Vector3(0, 0.35, -1), segments: 16, sides: 6, color: _black);
    matte.box(Vector3(0, 0.65, 0.3), Vector3(0.2, 0.3, 0.9), color: _cabin);
    for (final s in <double>[1, -1]) {
      matte.box(Vector3(s * 0.38, 0.6, 0.36), Vector3(0.5, 0.2, 0.5),
          color: _seat);
      matte.withTransform(
        Matrix4.translationValues(s * 0.38, 1.03, 0.08)..rotateX(-0.16),
        () {
          matte.box(Vector3.zero(), Vector3(0.5, 0.62, 0.12), color: _seat);
          matte.box(Vector3(0, 0.41, 0), Vector3(0.26, 0.18, 0.1),
              color: _seat);
        },
      );
    }
    matte.box(Vector3(0, 0.6, -0.5), Vector3(1.3, 0.2, 0.48), color: _seat);
    matte.withTransform(
      Matrix4.translationValues(0, 1.0, -0.84)..rotateX(-0.12),
      () => matte.box(Vector3.zero(), Vector3(1.3, 0.56, 0.12), color: _seat),
    );

    // --- Sport bar, body colour (it shows with the top off). Built without
    // the cabin shaping: it stands inside the doors, not in their plane.
    final cage = MeshBuilder()..color = paint;
    for (final s in <double>[1, -1]) {
      cage.cylinder(Vector3(s * 0.62, 1.75, -0.09), 0.035, 1.8,
          axis: Vector3(0, 0, 1), segments: 12);
      for (final z in <double>[0.02, -0.94]) {
        cage.cylinder(Vector3(s * 0.62, 1.11, z), 0.035, 1.22, segments: 12);
      }
    }
    for (final z in <double>[0.78, 0.02, -0.94]) {
      cage.cylinder(Vector3(0, 1.75, z), 0.035, 1.24,
          axis: Vector3(1, 0, 0), segments: 12);
    }
    scene.add(cage.build(), parent: body, surface: _paintSurface());

    // --- Bed: side walls with the wheel arch cut out, floor, tailgate.
    for (final s in <double>[1, -1]) {
      gloss.maxEdge = 0.32;
      gloss.withTransform(
        Matrix4.translationValues(s * 0.75, 0, 0)..rotateY(math.pi / 2),
        () => gloss.extrude(_bedSide(), 0.06, smoothAngle: 0.6),
      );
      gloss.maxEdge = _panelEdge;
      matte.box(Vector3(s * 0.75, 1.235, -1.985), Vector3(0.09, 0.03, 1.83),
          color: _black);
      tail.roundedBox(Vector3(s * 0.7, 1.02, -2.916), Vector3(0.14, 0.22, 0.03), 0.014, steps: 2);
    }
    gloss.box(Vector3(0, 0.86, -1.1), Vector3(1.44, 0.72, 0.06));
    gloss.roundedBox(Vector3(0, 0.86, -2.87), Vector3(1.44, 0.72, 0.06), 0.025);
    // Number plate, reversing lamps, fuel door, hitch receiver.
    for (final s in <double>[1, -1]) {
      detail.box(Vector3(s * 0.7, 0.93, -2.926), Vector3(0.07, 0.05, 0.006),
          color: _lens);
    }
    matte.box(Vector3(0, 0.44, -3.0), Vector3(0.12, 0.1, 0.12), color: _black);
    matte.box(Vector3(0, 0.78, -1.985), Vector3(1.44, 0.06, 1.71),
        color: _liner);
    detail.box(Vector3(0, 1.13, -2.906), Vector3(0.4, 0.06, 0.012));
    _lettering(detail, 'JEEP',
        Matrix4.translationValues(0, 0.9, -2.903)..rotateY(math.pi), 0.13);

    // --- Bumpers, tow hooks, chassis, axles.
    // Steel bumpers whose ends sweep back toward the wheels.
    matte.maxEdge = 0.16;
    matte.warp = (p) {
      final k = (p.x.abs() / 0.86);
      return Vector3(p.x, p.y + 0.02 * k * k, p.z - 0.11 * k * k * k);
    };
    matte.roundedBox(Vector3(0, 0.6, 2.42), Vector3(1.72, 0.16, 0.2), 0.045,
        steps: 3, color: _black);
    matte.warp = null;
    // Winch with a roller fairlead, and a skid plate tucked under the nose.
    matte.cylinder(Vector3(0, 0.74, 2.4), 0.06, 0.34,
        axis: Vector3(1, 0, 0), segments: 10, color: _plastic);
    matte.withTransform(
      Matrix4.translationValues(0, 0.44, 2.28)..rotateX(0.5),
      () => matte.box(Vector3.zero(), Vector3(0.7, 0.02, 0.3),
          color: _rgb(0.2, 0.2, 0.21)),
    );
    matte.warp = (p) {
      final k = (p.x.abs() / 0.87);
      return Vector3(p.x, p.y, p.z + 0.07 * k * k * k);
    };
    matte.roundedBox(Vector3(0, 0.58, -2.98), Vector3(1.74, 0.16, 0.16), 0.045,
        steps: 3, color: _black);
    matte.warp = null;
    matte.maxEdge = _panelEdge;
    for (final s in <double>[1, -1]) {
      detail.box(Vector3(s * 0.34, 0.705, 2.44), Vector3(0.05, 0.05, 0.16),
          color: _hook);
      detail.box(Vector3(s * 0.4, 0.47, -3.0), Vector3(0.05, 0.05, 0.12),
          color: _hook);
    }
    matte.box(Vector3(0, 0.35, -0.2), Vector3(0.95, 0.1, 5.0), color: _black);
    // Axles sit at wheel height (the body is raised kLift above them); a
    // coil-over shock runs from each axle end up into the arch.
    const axleY = kWheelRadius - kLift;
    for (final z in <double>[kAxleZ, -kAxleZ]) {
      matte.cylinder(Vector3(0, axleY, z), 0.055, 1.24,
          axis: Vector3(1, 0, 0), segments: 8, color: _black);
      matte.sphere(Vector3(0.1, axleY, z), 0.15,
          segments: 10, rings: 6, color: _black);
      for (final s in <double>[1, -1]) {
        matte.cylinder(Vector3(s * 0.56, axleY + 0.23, z - 0.02), 0.035, 0.46,
            segments: 8, color: _shock);
        matte.cylinder(Vector3(s * 0.56, axleY + 0.2, z - 0.02), 0.055, 0.2,
            segments: 8, color: _steel);
      }
    }

    // --- Fuel door: driver's side, on the bed just behind the cab, between
    // the flare and the bed rail. Body colour, with a dark shut line.
    final badges = MeshBuilder()..color = paint;
    List<Vector2> pill(double w, double h, double r) => filletOutline(<Vector2>[
          Vector2(-w / 2, -h / 2), Vector2(w / 2, -h / 2), Vector2(w / 2, h / 2),
          Vector2(-w / 2, h / 2),
        ], r, steps: 5);
    final fuel = Matrix4.translationValues(0.781, 1.09, -1.3)
      ..rotateY(math.pi / 2);
    detail.withTransform(
        fuel, () => detail.extrude(pill(0.2, 0.17, 0.035), 0.006, color: _seam));
    badges.withTransform(
        fuel,
        () => badges.extrude(pill(0.18, 0.15, 0.03), 0.016,
            smoothAngle: 0.7, bevel: 0.004));

    // --- Rubicon: lettering down each side of the hood with a red stripe
    // under it, and a round Trail Rated badge on each front quarter.
    for (final s in <double>[1, -1]) {
      const slope = 0.75 * 0.173 / 1.185; // how fast the hood narrows
      const len = 0.42;
      final z0 = s > 0 ? 1.8 : 1.8 - len; // the text's left end
      final x0 = s * (0.75 * (1 - 0.173 * (z0 - 1.075) / 1.185) + 0.004);
      // Seen from outside, text runs rearward on the left side and forward
      // on the right; either way its right-hand direction follows the hood.
      final right = (s > 0 ? Vector3(slope, 0, -1) : Vector3(slope, 0, 1))
        ..normalize();
      final up = Vector3(0, 1, 0);
      final out = right.cross(up);
      final frame = Matrix4.columns(
        Vector4(right.x, right.y, right.z, 0),
        Vector4(up.x, up.y, up.z, 0),
        Vector4(out.x, out.y, out.z, 0),
        Vector4(x0, 1.045, z0, 1),
      );
      _lettering(detail, 'RUBICON', frame, 0.052, color: _black, align: 0);
      detail.withTransform(
          frame,
          () => detail.box(Vector3(len / 2, -0.018, 0), Vector3(len, 0.008, 0.006),
              color: _hook));
      detail.cylinder(Vector3(s * 0.782, 0.93, 1.04), 0.032, 0.008,
          axis: Vector3(1, 0, 0), segments: 16, color: _steel);
      detail.cylinder(Vector3(s * 0.786, 0.93, 1.04), 0.022, 0.006,
          axis: Vector3(1, 0, 0), segments: 16, color: _black);
    }

    // --- Number plates: a quad front and rear, carrying a painted texture
    // (see [setPlateTexture]). Plain white until one is set.
    final plates = MeshBuilder();
    // Rear: seen from behind, left-to-right runs toward -x.
    plates.quad(Vector3(0.16, 0.6, -2.905), Vector3(-0.16, 0.6, -2.905),
        Vector3(-0.16, 0.76, -2.905), Vector3(0.16, 0.76, -2.905));
    // Front, on the bumper.
    plates.quad(Vector3(-0.15, 0.535, 2.525), Vector3(0.15, 0.535, 2.525),
        Vector3(0.15, 0.665, 2.525), Vector3(-0.15, 0.665, 2.525));
    scene.add(plates.build(), parent: body, surface: _plateSurface);

    // --- Rock rails: a flat step plate under each sill with a tube along its
    // outer edge and two brackets back to the frame. Their own mesh, nudged
    // forward in the depth sort so the sill beside them never cuts in.
    final rails = MeshBuilder()..color = _black;
    for (final s in <double>[1, -1]) {
      rails.roundedBox(
          Vector3(s * 0.815, 0.415, 0.01), Vector3(0.15, 0.045, 1.96), 0.02,
          steps: 2);
      rails.cylinder(Vector3(s * 0.895, 0.425, 0.01), 0.032, 1.9,
          axis: Vector3(0, 0, 1), segments: 12);
      for (final z in <double>[0.62, -0.6]) {
        rails.box(Vector3(s * 0.6, 0.4, z), Vector3(0.3, 0.035, 0.07));
      }
    }
    scene.add(rails.build(),
        parent: body,
        surface: Surface(specular: 0.25, shininess: 20, depthBias: -0.12));

    // --- Tonneau cover: a black tri-fold lid over the bed.
    final cover = MeshBuilder()..color = _rgb(0.07, 0.07, 0.075);
    cover.maxEdge = 0.3;
    cover.roundedBox(
        Vector3(0, 1.268, -1.985), Vector3(1.53, 0.04, 1.8), 0.018,
        steps: 2);
    for (final z in <double>[-1.39, -1.985, -2.58]) {
      cover.box(Vector3(0, 1.289, z), Vector3(1.5, 0.004, 0.014),
          color: _rgb(0.02, 0.02, 0.02));
    }
    _bedCover = scene.add(cover.build(),
        parent: body, surface: Surface(specular: 0.18, shininess: 14));

    scene.add(badges.build(),
        parent: body,
        surface: Surface(
            specular: 0.6, shininess: 80, reflectivity: 0.3, depthBias: -0.3));
    scene.add(gloss.build(), parent: body, surface: _paintSurface());
    scene.add(matte.build(), parent: body, surface: _matteSurface());
    scene.add(glass.build(), parent: body, surface: _glassSurface());
    scene.add(detail.build(), parent: body, surface: _detailSurface());
    scene.add(lensDetail.build(),
        parent: body,
        surface: Surface(
            specular: 0.9, shininess: 60, reflectivity: 0.6, depthBias: -0.5));
    headlamps.depthBias = -0.4;
    taillamps.depthBias = -0.3;
    signals.depthBias = -0.3;
    scene.add(head.build(), parent: body, surface: headlamps);
    scene.add(tail.build(), parent: body, surface: taillamps);
    scene.add(sig.build(), parent: body, surface: signals);
  }

  /// Block lettering laid on a panel. [frame] places it: local x runs
  /// along the text, y is up, z points out of the panel. [align] 0.5 centres
  /// the text on the frame's origin, 0 starts it there.
  void _lettering(MeshBuilder b, String text, Matrix4 frame, double height,
      {Vector4? color, double align = 0.5}) {
    // Strokes per letter as (u0, v0, u1, v1) in a unit cell.
    const t = 0.24;
    const left = <double>[0, 0, t, 1], rightBar = <double>[1 - t, 0, 1, 1];
    const top = <double>[0, 1 - t, 1, 1], bottom = <double>[0, 0, 1, t];
    const strokes = <String, List<List<double>>>{
      'J': <List<double>>[rightBar, bottom, <double>[0, 0, t, 0.38]],
      'E': <List<double>>[
        left, top, <double>[0, 0.5 - t / 2, 0.8, 0.5 + t / 2], bottom,
      ],
      'P': <List<double>>[
        left, top, <double>[0, 0.42, 1, 0.42 + t], <double>[1 - t, 0.42, 1, 1],
      ],
      'R': <List<double>>[
        left, top, <double>[0, 0.42, 1, 0.42 + t], <double>[1 - t, 0.42, 1, 1],
        <double>[0.45, 0.2, 0.78, 0.42], <double>[0.72, 0, 1, 0.24],
      ],
      'U': <List<double>>[left, rightBar, bottom],
      'B': <List<double>>[
        left, <double>[0, 1 - t, 0.86, 1],
        <double>[0, 0.5 - t / 2, 0.86, 0.5 + t / 2], <double>[0, 0, 0.86, t],
        <double>[1 - t, 0.12, 1, 0.44], <double>[1 - t, 0.56, 1, 0.88],
      ],
      'I': <List<double>>[<double>[0.5 - t / 2, 0, 0.5 + t / 2, 1]],
      'C': <List<double>>[left, top, bottom],
      'O': <List<double>>[left, rightBar, top, bottom],
      'N': <List<double>>[
        left, rightBar, <double>[t, 0.62, 0.44, 0.9],
        <double>[0.36, 0.36, 0.64, 0.64], <double>[0.56, 0.1, 1 - t, 0.38],
      ],
    };
    final w = height * 0.7, gap = height * 0.32;
    final total = text.length * w + (text.length - 1) * gap;
    b.withTransform(frame, () {
      for (int i = 0; i < text.length; i++) {
        final x = -total * align + i * (w + gap);
        for (final r in strokes[text[i]] ?? const <List<double>>[]) {
          b.box(
              Vector3(x + (r[0] + r[2]) / 2 * w, (r[1] + r[3]) / 2 * height, 0),
              Vector3((r[2] - r[0]) * w, (r[3] - r[1]) * height, 0.008),
              color: color ?? _seam);
        }
      }
    });
  }

  /// A trapezoid arch flare over the wheel at [axleZ]: [width] wide, centred
  /// on [x].
  void _flare(
      MeshBuilder b, double x, double width, double axleZ, Vector4 color) {
    // Outline in (u, y) with u = -z (extrude runs along the local z axis,
    // turned to lie across the truck).
    List<Vector2> pts(List<List<double>> zy) =>
        <Vector2>[for (final p in zy) Vector2(-(axleZ + p[0]), p[1])];
    final outline = filletOutline(
      pts(<List<double>>[
        <double>[0.67, 0.52], <double>[0.5, 0.995], <double>[-0.5, 0.995],
        <double>[-0.67, 0.52], <double>[-0.585, 0.52], <double>[-0.44, 0.925],
        <double>[0.44, 0.925], <double>[0.585, 0.52],
      ]),
      0,
      radii: <double>[0.03, 0.2, 0.2, 0.03, 0.02, 0.14, 0.14, 0.02],
      steps: 7,
    );
    // Ear-clipped caps are long slivers; splitting them as finely as the
    // panels would cost thousands of triangles for no visible gain.
    final edge = b.maxEdge;
    b.maxEdge = 0.32;
    b.withTransform(
      Matrix4.translationValues(x, 0, 0)..rotateY(math.pi / 2),
      () => b.extrude(outline, width,
          color: color, smoothAngle: 0.6, bevel: 0.025),
    );
    b.maxEdge = edge;
  }

  /// The bed's side wall in (u = -z, y), with the rear wheel arch cut out.
  List<Vector2> _bedSide() {
    const a = -kAxleZ;
    final zy = <List<double>>[
      <double>[-1.07, 0.5], <double>[a + 0.585, 0.5], <double>[a + 0.44, 0.925],
      <double>[a - 0.44, 0.925], <double>[a - 0.585, 0.5], <double>[-2.9, 0.5],
      <double>[-2.9, 1.22], <double>[-1.07, 1.22],
    ];
    return filletOutline(
      <Vector2>[for (final p in zy) Vector2(-p[0], p[1])],
      0,
      radii: <double>[0, 0.02, 0.14, 0.14, 0.02, 0.03, 0.03, 0],
      steps: 7,
    );
  }

  // --------------------------------------------------------------------- top

  void _buildTop(Vector4 paint) {
    _topGroup = scene.group(parent: body);
    final shell = _b()
      ..color = paint
      ..postWarp = _shape;
    final glass = _b()
      ..color = _glass
      ..postWarp = _shape;
    final seams = MeshBuilder()
      ..color = _seam
      ..postWarp = _shape;
    // A gently bowed, round-edged roof.
    shell.warp = (p) {
      final x = p.x / 0.79;
      return Vector3(p.x, p.y - 0.03 * x * x, p.z);
    };
    shell.roundedBox(
        Vector3(0, 1.85, -0.125), Vector3(1.58, 0.09, 1.85), 0.04,
        steps: 3);
    // Third brake light on the back edge of the roof.
    seams.box(Vector3(0, 1.845, -1.052), Vector3(0.3, 0.03, 0.01),
        color: _rgb(0.55, 0.05, 0.04));
    shell.warp = null;
    for (final s in <double>[1, -1]) {
      shell.roundedBox(Vector3(s * 0.715, 1.51, -1.0), Vector3(0.07, 0.58, 0.1), 0.025, steps: 1);
    }
    shell.box(Vector3(0, 1.27, -1.025), Vector3(1.36, 0.1, 0.05));
    glass.box(Vector3(0, 1.56, -1.03), Vector3(1.36, 0.48, 0.02));
    // Freedom-panel seams: across the roof behind the front seats, and down
    // the middle of the front section.
    seams.box(Vector3(0, 1.891, 0.12), Vector3(1.4, 0.004, 0.012));
    seams.box(Vector3(0, 1.891, 0.46), Vector3(0.012, 0.004, 0.66));
    _topParts
      ..add(scene.add(shell.build(),
          parent: _topGroup,
          surface: _paintSurface()))
      ..add(scene.add(seams.build(),
          parent: _topGroup, surface: _detailSurface()))
      ..add(scene.add(glass.build(),
          parent: _topGroup, surface: _glassSurface()));
  }

  // ------------------------------------------------------------------- doors

  void _buildDoors(Vector4 paint) {
    // Front-left, front-right, rear-left, rear-right. Each hinges on its
    // front edge; the mesh is built relative to that hinge.
    for (int i = 0; i < 4; i++) {
      final front = i < 2;
      final side = i.isEven ? 1.0 : -1.0;
      final hinge = scene.group(
        parent: body,
        position: Vector3(side * 0.78, 0.5, front ? 1.0 : 0.0),
      );
      _doors.add(hinge);
      final shape = _doorShape(side);
      final shell = _b()
        ..color = paint
        ..postWarp = shape;
      final glass = _b()
        ..color = _glass
        ..postWarp = shape;
      final detail = MeshBuilder()
        ..color = _black
        ..postWarp = shape;
      // Build for the left side, mirrored for the right.
      final m = Matrix4.diagonal3Values(side, 1, 1);
      shell.withTransform(m, () => _doorShell(shell, front));
      glass.withTransform(m, () => _doorGlass(glass, front));
      detail.withTransform(m, () => _doorDetail(detail, front));
      for (final e in <Entity>[
        scene.add(shell.build(), parent: hinge, surface: _paintSurface()),
        scene.add(detail.build(), parent: hinge, surface: _detailSurface()),
        scene.add(glass.build(), parent: hinge, surface: _glassSurface()),
      ]) {
        _doorOf[e] = i;
      }
    }
  }

  static const double _doorLen = 0.97;

  void _doorShell(MeshBuilder b, bool front) {
    const len = _doorLen;
    // Outer face at x = 0, 6 cm thick, sill to beltline.
    b.roundedBox(
        Vector3(-0.03, 0.36, -len / 2), Vector3(0.06, 0.72, len - 0.02), 0.022);
    // Window frame: a raked front bar on the front door (it follows the
    // windscreen), upright bars elsewhere, and a top rail.
    final lean = front ? 0.2 : 0.0;
    const rise = 0.53; // beltline to the underside of the top rail
    b.withTransform(
      Matrix4.translationValues(-0.03, 0.72 + rise / 2, -0.03 - lean / 2)
        ..rotateX(-math.atan2(lean, rise)),
      () => b.roundedBox(Vector3.zero(),
          Vector3(0.045, math.sqrt(rise * rise + lean * lean), 0.04), 0.014,
          steps: 1),
    );
    b.roundedBox(Vector3(-0.03, 0.72 + rise / 2, -len + 0.03),
        Vector3(0.045, rise, 0.04), 0.014,
        steps: 1);
    b.roundedBox(Vector3(-0.03, 0.72 + rise + 0.02, -(len + lean) / 2),
        Vector3(0.045, 0.04, len - lean - 0.02), 0.014,
        steps: 1);
  }

  /// Exposed hinges, a handle, and a mirror on the front door.
  void _doorDetail(MeshBuilder b, bool front) {
    const len = _doorLen;
    b.box(Vector3(0.012, 0.2, 0.0), Vector3(0.03, 0.07, 0.12));
    b.box(Vector3(0.012, 0.58, 0.0), Vector3(0.03, 0.07, 0.12));
    b.roundedBox(Vector3(0.014, 0.6, -len + 0.14), Vector3(0.03, 0.04, 0.15), 0.013, steps: 1);
    if (front) {
      b.box(Vector3(0.07, 0.8, -0.1), Vector3(0.14, 0.03, 0.04));
      b.roundedBox(Vector3(0.17, 0.84, -0.1), Vector3(0.07, 0.17, 0.11), 0.03);
    }
  }

  void _doorGlass(MeshBuilder b, bool front) {
    const len = _doorLen;
    final lean = front ? 0.2 : 0.0;
    // Outline in (u = -z, y), extruded across the door's thickness.
    final outline = <Vector2>[
      Vector2(0.052, 0.725),
      Vector2(len - 0.052, 0.725),
      Vector2(len - 0.052, 1.238),
      Vector2(0.052 + lean, 1.238),
    ];
    b.withTransform(
      Matrix4.translationValues(-0.03, 0, 0)..rotateY(math.pi / 2),
      () => b.extrude(outline, 0.02),
    );
  }

  // -------------------------------------------------------------------- flag

  static const int _flagJoints = 7;
  static const double _flagStep = 0.1;
  late final PoseComponent _flagPose;

  /// A trail whip on the bed's rear corner with a flag that ripples. The
  /// flag is one mesh skinned to a chain of joints along its length; [wave]
  /// poses the chain.
  void _buildFlag() {
    final pole = MeshBuilder()..color = _rgb(0.12, 0.12, 0.13);
    pole.cylinder(Vector3(0.7, 1.95, -2.82), 0.008, 1.5, segments: 6);
    scene.add(pole.build(), parent: body, surface: _matteSurface());

    final joints = <Joint>[
      Joint(name: 'flag0'),
      for (int j = 1; j < _flagJoints; j++)
        Joint(name: 'flag$j', parentIndex: j - 1)..bindPosition = Vector3(0, 0, -_flagStep),
    ];
    final skeleton = Skeleton(joints);
    final cloth = MeshBuilder()
      ..color = _rgb(0.95, 0.32, 0.08)
      ..maxEdge = 0.05;
    final len = _flagStep * (_flagJoints - 1);
    // A pennant: full height at the pole, tapering to the tip.
    cloth.quad(Vector3(0, 0, 0), Vector3(0, 0.1, -len), Vector3(0, 0.2, -len), Vector3(0, 0.32, 0));
    final flag = scene.group(parent: body, position: Vector3(0.7, 2.36, -2.82));
    scene.world.addComponent(flag, SkinnedMesh.auto(cloth.build(), skeleton));
    scene.world.addComponent(
        flag, Surface(specular: 0.1, shininess: 8, doubleSided: true));
    _flagPose = PoseComponent(_flagJoints);
    for (int j = 0; j < _flagJoints; j++) {
      _flagPose.positions[j].setFrom(joints[j].bindPosition);
    }
    scene.world.addComponent(flag, _flagPose);
  }

  /// Ripple the flag: [time] in seconds, [wind] 0 (still air) to 1 (fast).
  void wave(double time, double wind) {
    final w = wind.clamp(0.0, 1.0);
    final swing = 0.1 + 0.22 * w, rate = 3 + 9 * w;
    final up = Vector3(0, 1, 0);
    for (int j = 0; j < _flagJoints; j++) {
      // Each joint turns a little more than the one before, and the wave
      // runs down the flag.
      _flagPose.rotations[j].setFrom(Quaternion.axisAngle(
          up, swing * math.sin(time * rate - j * 0.9) * (0.4 + j * 0.12)));
    }
  }

  // ------------------------------------------------------------------ wheels

  void _buildWheels() {
    final mesh = _wheelMesh();
    final surface = Surface(specular: 0.25, shininess: 24);
    for (int i = 0; i < 4; i++) {
      final side = i.isEven ? 1.0 : -1.0;
      final z = i < 2 ? kAxleZ : -kAxleZ;
      final knuckle = scene.group(
          parent: root, position: Vector3(side * kTrackX, kWheelRadius, z));
      _knuckles.add(knuckle);
      _wheels.add(scene.add(mesh, parent: knuckle, surface: surface));
    }
    _poseWheels();
  }

  /// One wheel, axle along x, outer face toward +x.
  Mesh _wheelMesh() {
    final b = MeshBuilder();
    const r = kWheelRadius;
    // Tyre: a lathed profile turned onto the x axis.
    b.withTransform(Matrix4.rotationZ(-math.pi / 2), () {
      b.lathe(
        <Vector2>[
          Vector2(0.255, -0.15), Vector2(0.3, -0.172), Vector2(0.36, -0.182),
          Vector2(r - 0.07, -0.178), Vector2(r - 0.03, -0.162),
          Vector2(r - 0.008, -0.135), Vector2(r, -0.1), Vector2(r, 0.1),
          Vector2(r - 0.008, 0.135), Vector2(r - 0.03, 0.162),
          Vector2(r - 0.07, 0.178), Vector2(0.36, 0.182), Vector2(0.3, 0.172),
          Vector2(0.255, 0.15),
        ],
        segments: 36,
        color: _tire,
      );
    });
    // Chunky tread lugs, staggered left and right, so you can see it roll.
    for (int k = 0; k < 22; k++) {
      b.withTransform(
        Matrix4.rotationX(2 * math.pi * k / 22),
        () {
          b.box(Vector3(k.isEven ? 0.06 : -0.06, r + 0.004, 0),
              Vector3(0.18, 0.024, 0.075),
              color: _tire * 1.5);
          // Shoulder lug wrapping onto the sidewall.
          b.box(Vector3(k.isEven ? 0.172 : -0.172, r - 0.05, 0),
              Vector3(0.02, 0.07, 0.06),
              color: _tire * 1.3);
        },
      );
    }
    // Rim: barrel, brake disc behind five spokes, beadlock ring, lug nuts.
    b.cylinder(Vector3(0.0, 0, 0), 0.258, 0.28,
        axis: Vector3(1, 0, 0), segments: 32, color: _rimDark);
    b.cylinder(Vector3(0.132, 0, 0), 0.17, 0.008,
        axis: Vector3(1, 0, 0), segments: 16, color: _steel);
    for (int k = 0; k < 5; k++) {
      b.withTransform(
        Matrix4.rotationX(2 * math.pi * k / 5),
        () {
          b.wedge(Vector3(0.15, 0.14, 0), Vector3(0.03, 0.2, 0.08),
              insetSide: 0.004, color: _rim);
          b.cylinder(Vector3(0.172, 0.085, 0.0), 0.012, 0.014,
              axis: Vector3(1, 0, 0), segments: 6, color: _steel);
        },
      );
    }
    b.cylinder(Vector3(0.155, 0, 0), 0.06, 0.04,
        axis: Vector3(1, 0, 0), segments: 12, color: _rim);
    b.torus(Vector3(0.14, 0, 0), 0.245, 0.016,
        axis: Vector3(1, 0, 0), segments: 32, sides: 6, color: _rim);
    return b.build();
  }

  void _poseWheels() {
    final yAxis = Vector3(0, 1, 0), xAxis = Vector3(1, 0, 0);
    for (int i = 0; i < 4; i++) {
      final left = i.isEven;
      if (i < 2) {
        scene.setRotation(_knuckles[i], Quaternion.axisAngle(yAxis, steer));
      }
      // The right-hand wheels are the same mesh turned to face outward, so
      // they roll the other way round their own axle.
      final face = Quaternion.axisAngle(yAxis, left ? 0 : math.pi);
      final roll = Quaternion.axisAngle(xAxis, left ? _spin : -_spin);
      scene.setRotation(_wheels[i], face * roll);
    }
  }

  // ---------------------------------------------------------------- controls

  /// Roll the wheels for [metres] of travel and set the steering angle
  /// (radians, positive = left).
  void drive(double metres, {double? steerAngle}) {
    _spin = (_spin + metres / kWheelRadius) % (2 * math.pi);
    if (steerAngle != null) steer = steerAngle;
    _poseWheels();
  }

  /// Swing door [i] (0 FL, 1 FR, 2 RL, 3 RR) to [t] in 0..1.
  void setDoor(int i, double t) {
    doorOpen[i] = t;
    final outward = i.isEven ? -1.0 : 1.0;
    scene.setRotation(_doors[i],
        Quaternion.axisAngle(Vector3(0, 1, 0), outward * t * 1.15));
  }

  bool _doorsOn = true;

  bool get doorsOn => _doorsOn;

  /// Fit or take off all four doors (the mirrors go with the front pair).
  set doorsOn(bool on) {
    if (on == _doorsOn) return;
    _doorsOn = on;
    for (final e in _doorOf.keys) {
      scene.setVisible(e, on);
    }
  }

  /// Fit or lift off the hardtop.
  set topOn(bool on) {
    _topOn = on;
    for (final e in _topParts) {
      scene.setVisible(e, on);
    }
  }

  /// Raise the top by [height] metres (for a lift-off animation).
  void liftTop(double height) =>
      scene.setPosition(_topGroup, Vector3(0, height, 0));

  void setLights({bool? headlights, bool? brake, bool? signal}) {
    if (headlights != null) {
      headlamps.emissive = headlights ? 1.0 : 0.15;
      taillamps.emissive = math.max(taillamps.emissive, headlights ? 0.45 : 0);
      if (!headlights && taillamps.emissive < 0.9) taillamps.emissive = 0.12;
    }
    if (brake != null) {
      taillamps.emissive = brake ? 1.0 : (headlamps.emissive > 0.5 ? 0.45 : 0.12);
    }
    if (signal != null) signals.emissive = signal ? 1.0 : 0.2;
  }
}
