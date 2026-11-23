/// What every showroom vehicle shares: a lofted body and greenhouse, wheels
/// on steering knuckles, lamps that glow, and one mesh per material.
///
/// Units are metres. The origin is on the ground midway between the axles;
/// +z is forward, +y is up and +x is the left side.
library;

import 'dart:math' as math;

import '../../flutter3d.dart';

import 'loft.dart';
import 'model.dart';

Vector4 rgb(double r, double g, double b, [double a = 1]) => Vector4(r, g, b, a);

/// A wheel arch over the axle at [z]: wheel [radius], and the x of the
/// wheel well's inner wall.
typedef Arch = ({double z, double radius, double inner});

/// The lower body: a section swept from [tailZ] to [noseZ].
///
/// The section runs from the bottom centre out along the floor, up the side
/// to the shoulder, over the beltline and in along the top (the hood ahead
/// of the cowl, the deck under the greenhouse behind it). Over a wheel the
/// floor steps up at the well's inner wall, so each arch is a pocket in the
/// side rather than a tunnel through the body.
class Hull {
  Hull({
    required this.noseZ,
    required this.tailZ,
    required this.halfWidth,
    required this.sill,
    required this.shoulder,
    required this.belt,
    required this.top,
    required this.arches,
    this.archGap = 0.05,
    this.wellInner = 0.6,
    this.shoulderSoft = 0.05,
  });

  final double noseZ, tailZ;

  /// Half width at the shoulder, height of the bottom edge, of the shoulder
  /// line, of the top outer edge (beltline, fender tops), and of the top on
  /// the centreline (hood, deck).
  final double Function(double z) halfWidth, sill, shoulder, belt, top;
  final List<Arch> arches;

  /// Space between tyre and arch.
  final double archGap;

  /// Floor half width where there is no wheel.
  final double wellInner;

  /// How far the beltline edge is rounded in from the side.
  final double shoulderSoft;

  /// Arch height over [z] (0 where there is none) and the well's inner wall.
  (double, double) arch(double z) {
    for (final a in arches) {
      final ra = a.radius + archGap;
      final dz = z - a.z;
      if (dz.abs() < ra) return (a.radius + math.sqrt(ra * ra - dz * dz), a.inner);
    }
    return (0, wellInner);
  }

  /// Stations doubled at the arch edges, so the arch walls are vertical.
  List<double> archStations() => <double>[
    for (final a in arches) ...<double>[
      a.z - a.radius - archGap - 0.002,
      a.z - a.radius - archGap + 0.002,
      a.z + a.radius + archGap - 0.002,
      a.z + a.radius + archGap + 0.002,
    ],
  ];

  /// The +x half of the section at [z], bottom centre to top centre.
  List<Vector2> section(double z) {
    final w = halfWidth(z), yb = sill(z), ysh = shoulder(z);
    final (archY, inner) = arch(z);
    final ya = math.max(yb, archY);
    final ytw = math.max(belt(z), ya + 0.05), ytc = math.max(top(z), ya + 0.04);
    final soft = shoulderSoft;
    final pts = smoothPolyline(
      <Vector2>[
        Vector2(0, yb),
        Vector2(inner, yb),
        Vector2(inner + 0.001, ya),
        Vector2(w - 0.04, ya + 0.01),
        Vector2(w - 0.004, (ya + ysh) / 2),
        Vector2(w, ysh),
        Vector2(w - soft * 0.3, ysh + (ytw - ysh) * 0.7),
        Vector2(w - soft, ytw),
        Vector2(w - soft * 3, ytw + (ytc - ytw) * 0.15),
        Vector2(w * 0.45, ytc - (ytc - ytw) * 0.1),
        Vector2(0, ytc),
      ],
      steps: 3,
      sharp: <int>{1, 2},
    );
    return <Vector2>[
      for (int i = 0; i < pts.length; i++) Vector2(math.max(pts[i].x, 0), math.max(pts[i].y, i >= 6 ? ya : yb)),
    ];
  }

  /// Height of the body's top surface at |x| = [x].
  double topAt(double z, double x) {
    final s = section(z);
    for (int i = s.length - 1; i > 0; i--) {
      final a = s[i], b = s[i - 1];
      if ((x >= a.x && x <= b.x) || (x <= a.x && x >= b.x)) {
        final t = (b.x - a.x).abs() < 1e-9 ? 0.0 : (x - a.x) / (b.x - a.x);
        return a.y + (b.y - a.y) * t;
      }
    }
    return top(z);
  }

  double _xAt(double z, double y) {
    final s = section(z);
    var best = 0.0;
    for (int i = 0; i < s.length - 1; i++) {
      final a = s[i], b = s[i + 1];
      if ((y - a.y) * (y - b.y) <= 0 && (b.y - a.y).abs() > 1e-9) {
        best = math.max(best, a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y));
      }
    }
    return best;
  }

  /// The side surface at (z, y) on [side] (+1 left, -1 right), pushed out
  /// by [lift]: a point and its normal. Used to lay decals on the sides.
  (Vector3, Vector3) onSide(double z, double y, double side, double lift) {
    const e = 0.01;
    final x = _xAt(z, y);
    final dxdz = (_xAt(z + e, y) - _xAt(z - e, y)) / (2 * e);
    final dxdy = (_xAt(z, y + e) - _xAt(z, y - e)) / (2 * e);
    final n = Vector3(1, -dxdy, -dxdz)..normalize();
    final p = Vector3(x, y, z) + n * lift;
    return (Vector3(p.x * side, p.y, p.z), Vector3(n.x * side, n.y, n.z));
  }

  /// A point on the flat nose face (x, y), pushed forward by [lift].
  (Vector3, Vector3) onNose(Vector2 p, [double lift = 0.003]) => (Vector3(p.x, p.y, noseZ + lift), Vector3(0, 0, 1));

  /// A point on the flat tail face (x, y), pushed back by [lift].
  (Vector3, Vector3) onTail(Vector2 p, [double lift = 0.003]) => (Vector3(p.x, p.y, tailZ - lift), Vector3(0, 0, -1));
}

/// The cabin above the beltline: windshield, roof, side glass and pillars,
/// swept from the cowl [frontZ] back to [rearZ].
class Greenhouse {
  Greenhouse({
    required this.body,
    required this.frontZ,
    required this.rearZ,
    required this.roof,
    required this.baseHalf,
    required this.topHalf,
    this.corner = 0.06,
  });

  final Hull body;
  final double frontZ, rearZ;

  /// Roof height, and the half widths at the window line and at the roof.
  final double Function(double z) roof, baseHalf, topHalf;

  /// Radius of the roof's side corners.
  final double corner;

  /// Height of the window line (where the greenhouse meets the body).
  double base(double z) => body.topAt(z, baseHalf(z)) - 0.03;

  /// The whole section at [z], from the left window line over the roof to
  /// the right one.
  List<Vector2> section(double z) {
    final wb = baseHalf(z), wr = topHalf(z);
    final b = base(z);
    final t = math.max(roof(z), b + 0.002);
    final h = t - b;
    final c = math.min(corner, h * 0.4);
    final half = smoothPolyline(<Vector2>[
      Vector2(wb, b),
      Vector2(wb - (wb - wr) * 0.55, b + h * 0.6),
      Vector2(wr, t - c),
      Vector2(wr - c * 0.7, t - c * 0.15),
      Vector2(wr * 0.5, t),
      Vector2(0, t),
    ], steps: 3);
    return <Vector2>[...half, for (int i = half.length - 2; i >= 0; i--) Vector2(-half[i].x, half[i].y)];
  }

  /// The rear end's outline (closed along the window line).
  List<Vector2> rearOutline() => section(rearZ);

  late final int _points = section(rearZ).length;

  /// Which row of the section a loft quad at [s] is, counted from the
  /// window line (0) up the side and over to the roof's middle. Rows 0 to
  /// 5 run up the side, 6 to 9 round the roof corner, the rest are roof.
  /// Choosing materials by row keeps their edges on the mesh's own lines.
  double row(double s) => (s < 0.5 ? s : 1 - s) * (_points - 1);

  /// Height of the top of row [r] at [z] (on the side).
  double rowY(double z, int r) => section(z)[r].y;

  double _xAt(double z, double y) {
    final s = section(z);
    var best = 0.0;
    for (int i = 0; i < s.length ~/ 2; i++) {
      final a = s[i], b = s[i + 1];
      if ((y - a.y) * (y - b.y) <= 0 && (b.y - a.y).abs() > 1e-9) {
        best = math.max(best, a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y));
      }
    }
    return best;
  }

  /// The side glass surface at (z, y) on [side], pushed out by [lift].
  (Vector3, Vector3) onSide(double z, double y, double side, double lift) {
    const e = 0.01;
    final x = _xAt(z, y);
    final dxdz = (_xAt(z + e, y) - _xAt(z - e, y)) / (2 * e);
    final dxdy = (_xAt(z, y + e) - _xAt(z, y - e)) / (2 * e);
    final n = Vector3(1, -dxdy, -dxdz)..normalize();
    final p = Vector3(x, y, z) + n * lift;
    return (Vector3(p.x * side, p.y, p.z), Vector3(n.x * side, n.y, n.z));
  }
}

/// One builder per material; models add parts to whichever fits.
class Parts {
  Parts(Vector4 paint) : paint = MeshBuilder()..color = paint, paintDecal = MeshBuilder()..color = paint;

  final MeshBuilder paint, paintDecal;
  final MeshBuilder gloss = MeshBuilder()..color = rgb(0.025, 0.025, 0.03);
  final MeshBuilder plastic = MeshBuilder()..color = rgb(0.07, 0.07, 0.075);
  final MeshBuilder glass = MeshBuilder()..color = rgb(0.03, 0.04, 0.05, 0.78);
  final MeshBuilder dark = MeshBuilder()..color = rgb(0.02, 0.02, 0.025);
  final MeshBuilder chrome = MeshBuilder()..color = rgb(0.62, 0.63, 0.65);
  final MeshBuilder head = MeshBuilder()..color = rgb(1, 0.98, 0.94);
  final MeshBuilder tail = MeshBuilder()..color = rgb(0.85, 0.03, 0.04);
  final MeshBuilder amber = MeshBuilder()..color = rgb(1, 0.55, 0.08);
}

/// The same as [ModelAction] (the name it had before [Model] existed).
typedef VehicleAction = ModelAction;

/// A vehicle: a [Model] with a sprung [body], wheels on steering knuckles
/// and lamps.
abstract class Vehicle extends Model {
  Vehicle(super.scene);

  /// The sprung body (pitched and rolled for weight transfer).
  late final Entity body;

  final List<Entity> _knuckles = <Entity>[];
  final List<Entity> _wheels = <Entity>[];
  final List<double> _radii = <double>[];
  final List<Vector3> _homes = <Vector3>[];
  double _rolled = 0, steer = 0;

  final Surface headlamps = Surface(specular: 0.8, shininess: 60, depthBias: -0.35);
  final Surface taillamps = Surface(specular: 0.6, shininess: 40, depthBias: -0.35);
  final Surface signals = Surface(specular: 0.6, shininess: 40, depthBias: -0.35);

  @override
  Vector3 get noseView => Vector3(0, 0.75, 2.3);

  @override
  Vector3 get tailView => Vector3(0, 0.95, -2.5);

  /// The steering knuckles, one per wheel: fronts first (left, right), then
  /// each rear pair. Add parts that turn with the wheel but don't roll (a
  /// brake caliper) to them.
  List<Entity> get knuckles => List<Entity>.unmodifiable(_knuckles);

  /// Where [body] sits on the root: raised for a lifted truck.
  Vector3 get bodyOffset => Vector3.zero();

  @override
  void build() {
    root = scene.group();
    body = scene.group(parent: root, position: bodyOffset);
    buildBody();
    setLights(headlights: true);
  }

  /// Add the body to [body] and the wheels with [addWheels].
  void buildBody();

  /// Add [parts] to [body]: [paintSurface] for the paint.
  ///
  /// With [trimBias] (the default) trim, glass and lamps are drawn with a
  /// negative depth bias, so decals lying a few millimetres off a curved
  /// body win against it. The bias is a fixed amount of depth, which grows
  /// with the square of the distance in metres (around 25 cm at 60 m), so
  /// parts tucked just inside the body then show through it from afar.
  /// Models whose details all stand clearly proud (the fire engine) pass
  /// false; it also clears the lamp surfaces' bias.
  void addParts(Parts parts, Surface paintSurface, {bool trimBias = true}) {
    final k = trimBias ? 1.0 : 0.0;
    if (!trimBias) {
      for (final s in <Surface>[headlamps, taillamps, signals]) {
        s.depthBias = 0;
      }
    }
    scene.add(parts.paint.build(), parent: body, surface: paintSurface);
    scene.add(
      parts.paintDecal.build(),
      parent: body,
      surface: Surface(
        specular: paintSurface.specular,
        shininess: paintSurface.shininess,
        reflectivity: paintSurface.reflectivity,
        depthBias: -0.15 * k,
      ),
    );
    scene.add(parts.plastic.build(), parent: body, surface: Surface(specular: 0.15, shininess: 16));
    scene.add(
      parts.glass.build(),
      parent: body,
      surface: Surface(specular: 1, shininess: 140, reflectivity: 0.6, depthBias: -0.04 * k),
    );
    scene.add(
      parts.gloss.build(),
      parent: body,
      surface: Surface(specular: 0.7, shininess: 70, reflectivity: 0.3, depthBias: -0.2 * k),
    );
    scene.add(parts.dark.build(), parent: body, surface: Surface(specular: 0.3, shininess: 24, depthBias: -0.25 * k));
    scene.add(
      parts.chrome.build(),
      parent: body,
      surface: Surface(specular: 0.9, shininess: 90, reflectivity: 0.5, depthBias: -0.3 * k),
    );
    scene.add(parts.head.build(), parent: body, surface: headlamps);
    scene.add(parts.tail.build(), parent: body, surface: taillamps);
    scene.add(parts.amber.build(), parent: body, surface: signals);
  }

  /// Four wheels: [wheel] is one wheel mesh with its axle along x and its
  /// outer face toward +x, at [track] either side. [rearTrack] moves the
  /// rear pair; [rearInner] adds an inner rear pair there (a truck's dual
  /// wheels).
  void addWheels(
    Mesh wheel, {
    required double radius,
    required double track,
    required double frontZ,
    required double rearZ,
    double? rearTrack,
    double? rearInner,
    Mesh? rearWheel,
    double? rearRadius,
    Surface? tyre,
  }) {
    final surface = tyre ?? Surface(specular: 0.4, shininess: 34);
    final rear = <double>[rearTrack ?? track, ?rearInner];
    // Fronts first (they steer), then each rear pair: even = left.
    final spots = <(double, double, Mesh, double)>[
      (track, frontZ, wheel, radius),
      for (final x in rear) (x, rearZ, rearWheel ?? wheel, rearRadius ?? radius),
    ];
    for (final (x, z, mesh, r) in spots) {
      for (final side in <double>[1, -1]) {
        final home = Vector3(side * x, r, z);
        final knuckle = scene.group(parent: root, position: home);
        _knuckles.add(knuckle);
        _homes.add(home);
        _radii.add(r);
        _wheels.add(scene.add(mesh, parent: knuckle, surface: surface));
      }
    }
    _poseWheels();
  }

  /// Raise (+) or drop (-) each wheel from its ride height by [travel]
  /// metres, in [knuckles] order: the suspension articulating.
  void setTravel(List<double> travel) {
    for (int i = 0; i < _knuckles.length && i < travel.length; i++) {
      scene.setPosition(_knuckles[i], _homes[i] + Vector3(0, travel[i], 0));
    }
  }

  void _poseWheels() {
    final yAxis = Vector3(0, 1, 0), xAxis = Vector3(1, 0, 0);
    for (int i = 0; i < _wheels.length; i++) {
      final left = i.isEven;
      scene.setRotation(_knuckles[i], Quaternion.axisAngle(yAxis, i < 2 ? steer : 0));
      final face = Quaternion.axisAngle(yAxis, left ? 0 : math.pi);
      final spin = (_rolled / _radii[i]) % (2 * math.pi);
      final roll = Quaternion.axisAngle(xAxis, left ? spin : -spin);
      scene.setRotation(_wheels[i], face * roll);
    }
  }

  /// Roll the wheels for [metres] of travel and set the steering angle
  /// (radians, positive = left).
  void drive(double metres, {double? steerAngle}) {
    // Kept within a few thousand turns so the angle stays precise.
    _rolled = (_rolled + metres) % 10000;
    if (steerAngle != null) steer = steerAngle;
    _poseWheels();
  }

  @override
  void setLights({bool? headlights, bool? brake}) {
    if (headlights != null) {
      headlamps.emissive = headlights ? 1.0 : 0.15;
      taillamps.emissive = headlights ? 0.6 : 0.1;
    }
    if (brake != null) taillamps.emissive = brake ? 1.0 : 0.6;
  }
}

/// A wheel with its axle along x and its outer face toward +x: a tyre of
/// [radius] and [width] on a rim of [rimRadius] with [spokes] spokes.
Mesh wheelMesh({
  required double radius,
  required double width,
  required double rimRadius,
  int spokes = 10,
  bool split = true,
  double spokeWidth = 0.024,
  Vector4? rim,
  Vector4? face,
  Vector4? pocket,
  Vector4? caliper,
}) {
  final tire = rgb(0.04, 0.04, 0.045);
  final rimC = rim ?? rgb(0.2, 0.2, 0.22);
  final faceC = face ?? rgb(0.55, 0.56, 0.58);
  final b = MeshBuilder();
  final hw = width / 2;
  final r = radius, rr = rimRadius;
  b.withTransform(Matrix4.rotationZ(-math.pi / 2), () {
    b.lathe(
      <Vector2>[
        Vector2(rr - 0.005, -hw + 0.01),
        Vector2(rr + 0.02, -hw),
        Vector2(r - 0.045, -hw - 0.006),
        Vector2(r - 0.014, -hw + 0.014),
        Vector2(r, -hw + 0.045),
        Vector2(r, hw - 0.045),
        Vector2(r - 0.014, hw - 0.014),
        Vector2(r - 0.045, hw + 0.006),
        Vector2(rr + 0.02, hw),
        Vector2(rr - 0.005, hw - 0.01),
      ],
      segments: 44,
      color: tire,
    );
  });
  // Barrel, dark face behind the spokes, brake disc and caliper.
  b.cylinder(Vector3(-0.01, 0, 0), rr - 0.004, width - 0.03, axis: Vector3(1, 0, 0), segments: 36, color: rimC);
  b.cylinder(
    Vector3(hw - 0.06, 0, 0),
    rr - 0.01,
    0.004,
    axis: Vector3(1, 0, 0),
    segments: 36,
    color: pocket ?? rgb(0.03, 0.03, 0.035),
  );
  b.cylinder(
    Vector3(hw - 0.08, 0, 0),
    rr - 0.06,
    0.025,
    axis: Vector3(1, 0, 0),
    segments: 28,
    color: rgb(0.4, 0.4, 0.41),
  );
  b.roundedBox(
    Vector3(hw - 0.075, rr - 0.08, 0.06),
    Vector3(0.06, 0.08, 0.2),
    0.02,
    steps: 1,
    color: caliper ?? rgb(0.18, 0.18, 0.19),
  );
  for (int k = 0; k < spokes; k++) {
    final a = 2 * math.pi * k / spokes;
    final offsets = split ? <double>[0.06, -0.06] : <double>[0];
    for (final o in offsets) {
      b.withTransform(Matrix4.rotationX(a + o * (split ? 1 : 0)), () {
        b.wedge(
          Vector3(hw - 0.02, rr * 0.55, 0),
          Vector3(0.024, rr * 0.84, spokeWidth),
          insetSide: 0.004,
          color: faceC,
        );
      });
    }
  }
  b.torus(Vector3(hw - 0.012, 0, 0), rr - 0.008, 0.01, axis: Vector3(1, 0, 0), segments: 36, sides: 5, color: faceC);
  b.cylinder(Vector3(hw - 0.012, 0, 0), rr * 0.26, 0.03, axis: Vector3(1, 0, 0), segments: 16, color: faceC);
  b.cylinder(
    Vector3(hw + 0.004, 0, 0),
    rr * 0.13,
    0.006,
    axis: Vector3(1, 0, 0),
    segments: 14,
    color: rgb(0.05, 0.05, 0.055),
  );
  return b.build();
}

/// Mirror a right-side (+x) outline to [side], keeping its winding.
List<Vector2> sided(List<Vector2> pts, double side) => <Vector2>[
  for (final p in (side > 0 ? pts : pts.reversed)) Vector2(p.x * side, p.y),
];

/// The part of a closed polygon left of (or, with [above], right of) the
/// line x = [cut].
List<Vector2> clipX(List<Vector2> poly, double cut, {bool above = false}) => <Vector2>[
  for (final p in clipY(<Vector2>[for (final q in poly) Vector2(q.y, q.x)], cut, above: above)) Vector2(p.y, p.x),
];
