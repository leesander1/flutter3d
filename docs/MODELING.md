# Building 3D models in code with flutter3d

A guide for AI agents (and people) who build 3D models for flutter3d apps.
Every model in this repository is Dart code that builds meshes: no
Blender, no asset files. This guide covers the conventions, the tools,
the workflow that produces good results, and the mistakes that have cost
real debugging time.

The worked examples are in `demos/showroom/lib/src/`:

| File | What it shows |
| --- | --- |
| `airplane.dart` | A light airplane: a lofted fuselage, wings and tail from an airfoil, gear in fairings, a spinning propeller, navigation lights and strobes. |
| `fighter_jet.dart` | A fighter jet: a blended fuselage, a bubble canopy with the pilot, swept wings, canted twin tails, afterburner plumes, and missiles that fire (drop, motor, smoke trail, reload) from the showroom's buttons. |
| `fire_truck.dart` | A fire engine: a boxy body from side-view outlines with wheel arches cut in, roll-up doors, a pump panel, ladders, dual rear wheels and flashing warning lights. |
| `carnival.dart`, `escalade.dart` | Cars: a lofted lower body (`Hull`), a greenhouse, decals for lamps and trim, matched to reference photos. |
The shared helpers they use are in the engine: `import
'package:flutter3d_engine/modeling.dart';` (section 3).

**One model system everywhere.** Every model is a `Model` (or a
`Vehicle`, a `Model` with wheels and lamps) from the engine, and every
app opens its own models on the engine's **model bench**
(`package:flutter3d_engine/bench.dart`, section 8) from a `lib/bench.dart`
entry point. The bench builds the very classes the app uses, so a model
that looks and behaves right on the bench does in the game:

| App | Its models | Open its bench |
| --- | --- | --- |
| Showroom (`demos/showroom`) | the cars, airplane, fire engine, fighter jet | `flutter run` (the app is the bench) |
| Midnight Run | the coupe and every kind of traffic | `flutter run -t lib/bench.dart` |
| Red Rock Crawl | the truck in every paint | `flutter run -t lib/bench.dart` |
| Gridiron | every player build for both teams, with their animations | `flutter run -t lib/bench.dart` |

---

## 1. The basics

A model is one or more `Mesh`es, each added to a `Scene3D` as an entity
with a `Surface` (its material). `MeshBuilder` makes meshes from shapes.

```dart
import 'package:flutter3d_engine/flutter3d.dart';

final scene = Scene3D(
  camera: Camera(fovDegrees: 35, near: 0.2, far: 200),
  ambient: 0.35,
  lights: <Light>[Light.directional(direction: Vector3(0.5, 0.8, 0.6), intensity: 0.6)],
);

final b = MeshBuilder()..color = Vector4(0.6, 0.05, 0.05, 1); // default colour
b.roundedBox(Vector3(0, 0.6, 0), Vector3(1.8, 0.8, 4.2), 0.08, steps: 2);
b.cylinder(Vector3(0, 1.2, 0), 0.1, 0.5, color: Vector4(0.7, 0.7, 0.72, 1));

final root = scene.group();                       // move/turn this to place the model
scene.add(b.build(), parent: root, surface: Surface(specular: 0.8, shininess: 90));
```

Show it with `Scene3DView(scene: scene, orbit: OrbitController(...),
onFrame: (dt) { ... })`.

### A model is a `Model`

Wrap that code in a class so the bench and the game can both build it:

```dart
import 'package:flutter3d_engine/modeling.dart';

class Crate extends Model {
  Crate(super.scene);

  @override String get name => 'Crate';
  @override Vector3 get focus => Vector3(0, 0.5, 0);    // where a camera looks
  @override double get viewDistance => 4;               // how far back it stands

  @override
  void build() {
    root = scene.group();
    final b = MeshBuilder()..color = Vector4(0.5, 0.35, 0.2, 1);
    b.roundedBox(Vector3(0, 0.5, 0), Vector3(1, 1, 1), 0.04, steps: 2);
    scene.add(b.build(), parent: root, surface: Surface(specular: 0.2));
  }

  // Optional: animate every frame, and offer buttons.
  @override void tick(double dt) {}
  @override List<ModelAction> get actions => <ModelAction>[];
}
```

A vehicle extends `Vehicle` instead and builds its body in `buildBody()`
(wheels with `addWheels`, lamps through `headlamps`/`taillamps`,
`drive()` to roll and steer, `setTravel()` for suspension).

### Conventions (follow them)

- **Units are metres.** Use real dimensions: a car is about 4.8 m long, a
  door handle about 0.15 m. Real sizes make lighting, shadows, camera
  distances and depth precision behave.
- **Axes:** +y is up, +z is forward (the front of the vehicle), +x is the
  vehicle's **left** side.
- **Origin:** on the ground. For a vehicle, midway between the axles (or
  under the wing for an aircraft), so `y = 0` is the ground plane.
- **Constants first.** Put the key dimensions (length, width, height,
  wheelbase, wheel radius, track) at the top of the file as named
  constants and build everything from them.

---

## 2. The workflow that works

1. **Gather reference.** Find the real dimensions and look at photos from
   the side, front, back and three-quarter views. Write the numbers down
   as constants. When matching photos, use a known length (the
   wheelbase) as the scale.
2. **Block out at true scale.** Rough boxes and cylinders for the main
   masses. Check the silhouette from the side and front before any
   detail.
3. **Shape the main surfaces** with the right technique (section 4): a
   loft for curved bodies, an extruded side outline for boxy ones, a lathe
   for round parts.
4. **Split by material.** One `MeshBuilder` per material (paint, glass,
   chrome, rubber, lamps); each becomes one mesh with its own `Surface`.
5. **Add detail**: lamps, trim, panel lines, handles, mirrors, interior
   shapes seen through glass.
6. **Moving parts** go on their own child entities, pivoted where they
   turn (section 6).
7. **Check it on the GPU device** (section 8), from every side, close up
   and far away. Count the triangles.
8. **Iterate against the reference.** Compare side by side and fix the
   biggest difference first: proportions before details.

---

## 3. The toolbox

### `MeshBuilder` (in the engine)

| Call | Makes |
| --- | --- |
| `box(center, size)` | An axis-aligned box. |
| `roundedBox(center, size, radius, steps:)` | A box with rounded, smooth-shaded edges. Most hard parts look better with a small radius. |
| `wedge(center, size, insetFront:, insetBack:, insetSide:)` | A box whose top face is pulled in: cabs, ramps, windscreens. |
| `cylinder(center, radius, length, axis:, radiusTop:, caps:)` | A cylinder or cone along any axis. |
| `sphere(center, radius)` | A UV sphere. |
| `torus(center, radius, tube, axis:)` | A ring. |
| `lathe(profile)` | A profile (x = radius, y = height, bottom to top) spun round the y axis: tyres, spinners, bottles, lamps. |
| `extrude(outline, depth, bevel:, smoothAngle:)` | A flat outline (x/y, any winding, may be concave) given depth along z. Round its corners first with `filletOutline(outline, radius, radii:)`. |
| `grid(width, depth, nx, nz, height:, colorAt:)` | A height-field sheet (ground, water, a painted pattern). |
| `quad`, `tri`, `triSmooth` | Single faces; `triSmooth` takes a normal per corner. |
| `addMesh(mesh)` | Append another mesh through the current transform. |
| `push(m)` / `pop()` / `withTransform(m, body)` | Place, turn or mirror anything added inside. Mirroring is safe: the winding is fixed for you. |
| `warp` / `postWarp` | Bend every point (taper, bow, dihedral). Normals are not bent, so keep it gentle. |
| `maxEdge` | Split big flat faces (only the canvas device needs this). |
| `color` | The colour for calls that pass none. Every call also takes `color:`. |

Every call takes an optional `color:` (`Vector4`, rgba 0..1). Vertex
colours times the `Surface` lighting give the final look; textures are
optional.

### The modelling library (`package:flutter3d_engine/modeling.dart`)

Import it next to `package:flutter3d_engine/flutter3d.dart`. The sources are in
`lib/src/modeling/`.

| Helper | File | Use it for |
| --- | --- | --- |
| `keyed([[z, value], ...])` | `loft.dart` | A smooth function through keyframes: widths, heights and profiles along a body. |
| `smoothPolyline(points, sharp:)` | `loft.dart` | Round a polyline (Catmull-Rom), keeping chosen corners sharp. |
| `loftMirrored(stations, half, pick, capStart:, capEnd:)` | `loft.dart` | Sweep a half cross-section along z and mirror it across x = 0: car bodies, fuselages, fairings. `pick` chooses builder and colour per quad. |
| `loftOpen(stations, profile, pick, outwardFrom:)` | `loft.dart` | Sweep an open (or closed-by-repeating-the-first-point) section: canopies, airfoils. |
| `stationsBetween(z0, z1, step, extra:)` | `loft.dart` | Loft stations, plus exact extra ones (a value listed twice makes a vertical wall). |
| `decal(builder, outline, place)` | `loft.dart` | Lay a flat outline onto a curved surface: lamps, windows, intakes. |
| `paintBands(mesh, field:, stops:, colors:, period:)` | `bands.dart` | Repaint a built mesh in bands of a scalar field, cutting triangles exactly on the band edges: camouflage, stripes and liveries with crisp, smooth edges. Build the painted skin in its own builder, then `scene.add(paintBands(b.build(), ...))`. |
| `sdfMesh(field, min, max, cell, color:)` with `sdSphere`, `sdEllipsoid`, `sdCapsule`, `smoothUnion` | `sdf.dart` | Organic shapes (animals, characters, rocks) as one seamless surface: build a signed distance field from primitives blended like clay, nudge it for surface detail (fur, bumps), and mesh it finely with smooth normals. Overlapping separate meshes read as a balloon animal; use this instead. See `demos/showroom/lib/src/luna.dart`. |
| `bandDecal(builder, lower, upper, place)` | `loft.dart` | A long thin strip on a surface: stripes, panel lines. |
| `clipY`, `clipX`, `mirroredOutline`, `sided` | `loft.dart`, `vehicle.dart` | Cut and mirror outlines. |
| `Hull`, `Greenhouse` | `vehicle.dart` | A car's lower body (with wheel arches) and cabin, with `onSide`/`onNose`/`onTail` to place decals. |
| `Parts`, `Vehicle`, `wheelMesh` | `vehicle.dart` | One builder per material; the vehicle base class (wheels, lamps, `tick`); a car wheel. |
| `sideExtrude(builder, outline, width)` | `shapes.dart` | A side-view outline (points as (z, y)) given width across the vehicle: truck bodies, cabs, tail fins. Cut wheel arches into the outline. |
| `beam(builder, a, b, width, thickness)` | `shapes.dart` | A box between two points: struts, legs, rails, ladder sides. |
| `tube(builder, a, b, radius)` | `shapes.dart` | A round tube between two points: pipes, rungs, antennas. |
| `liftingSurface(...)` / `naca(x)` | `shapes.dart` | A wing or tailplane with a real airfoil section, taper, dihedral, rounded tips and exact panel lines. |
| `ellipsoidLoft(stations, halfWidth, halfHeight, centreY, pick)` | `shapes.dart` | Teardrop and pod shapes: wheel fairings, tanks, nacelles. |
| `measureModel(scene, root)` | `inspect.dart` | Triangles, meshes and the real size (L × W × H) of a model. |

And in the engine itself (`package:flutter3d_engine/flutter3d.dart`):
`exportGlb(scene, root:)` saves a model as a `.glb` file (section 11),
`subtreeOf(world, root)` lists an entity and everything under it, and
`worldMatrixOf(world, entity)` gives an entity's world transform.

---

## 4. Choosing a technique by shape

| The part | Build it with | Example |
| --- | --- | --- |
| A smooth, curved body (car, fuselage, boat hull) | `loftMirrored` with a section from `keyed` widths and heights | `Hull` in `vehicle.dart`; `_section` in `airplane.dart` (a superellipse whose squareness changes along the body) |
| A boxy body (truck, bus, building) | `sideExtrude` of the side-view outline, corners from `filletOutline`, wheel arches cut into the bottom edge | `_cab`, `_body` in `fire_truck.dart` |
| A wing, fin, blade or tailplane | `liftingSurface`; flat fins with `sideExtrude` | `_wing`, `_tail` in `airplane.dart` |
| Anything round about an axis | `lathe` (rotate the builder so its y is your axis) | tyres, the spinner |
| Wheels | a lathed tyre plus cylinders for rim, disc, hub, lug nuts | `wheelMesh`, `_truckWheel` |
| Teardrops, pods, tanks | `ellipsoidLoft` | wheel fairings in `airplane.dart` |
| Rods and frames between known points | `beam`, `tube` | struts, ladders, mirror arms |
| Small hard parts | `roundedBox`, `cylinder`, `wedge` | lamps, handles, steps |

**Lofting tips**

- Every station must return the **same number of points**.
- Make cross-sections from a formula (superellipse, keyed widths) rather
  than hand-typed point lists, so you can tune the whole body with a few
  numbers.
- Put **exact stations** where something changes (a windshield's edge, a
  wheel arch, a panel line) with `stationsBetween(..., extra: [...])`.
- Close the ends with `capStart`/`capEnd`, or shrink the last sections
  to a few millimetres.

---

## 5. Materials, colour and markings

### One mesh per material

Use a `Parts`-style set of builders: paint, glass, chrome, rubber,
plastic, lamps. Add each as its own entity with a `Surface`:

| Material | Surface |
| --- | --- |
| Gloss paint | `Surface(specular: 0.85, shininess: 100, reflectivity: 0.35)` |
| Glass | alpha below 1 in the colour, `Surface(specular: 1, shininess: 140, reflectivity: 0.6, depthBias: -0.04)` |
| Chrome / polished metal | `Surface(specular: 0.9, shininess: 90, reflectivity: 0.5)` |
| Rubber, plastic | `Surface(specular: 0.15–0.4, shininess: 16–34)` |
| Lamps | `Surface(emissive: 1)`; change `emissive` at run time to switch them on and off |

Several colours can share one material: pass `color:` per shape (the
fire engine's red and white cab are both "paint").

### Colour regions follow the mesh, never a threshold

When you colour a loft per quad (the `pick` callback), choose by the
quad's **row in the section** (`s`) and its **station** (`z`), never by a
threshold on position such as `centre.y > 1.7`. A threshold cuts across
the quads, and the edge comes out as a sawtooth.

The airplane's windshield first used a height threshold and had a jagged
lower edge. Choosing it by section row and by stations placed exactly at
its front and back gives a clean curve, and the rows and stations just
outside it make its black seal:

```dart
if (z > 0.95 && z < 1.625 && s > 0.56) {
  if (z < 0.97 || z > 1.6 || s < 0.62) return (p.gloss, black); // seal
  return (p.glass, null);
}
```

When a marking must not follow the mesh lines (a stripe at an angle, a
window of any outline), use a decal.

### Never stack coplanar layers

Two surfaces in the same plane fight in the depth buffer and flicker.
Phone GPUs are worse at this than desktop ones: Midnight Run's road
paint sat 1.2 cm above the asphalt and broke into a sawtooth on an
iPhone that the Mac simulator never showed. In order of preference:

1. **Paint it into the surface.** Make the marking part of the mesh (its
   own strip of quads, or vertex colours) so there is only one layer.
2. **Make it a solid insert.** Give a marking more thickness than the
   panel it sits in, so it stands proud on both faces (the bands on the
   airplane's fin are extrusions 8 mm thicker than the fin).
3. **Stand it proud by real distance**: at least 5 mm to 1 cm at
   vehicle scale, more for things seen from far away. Decals take a
   `lift`. Never let two details share their outer face (a stripe
   crossing a panel line at the same height): give each its own depth.

### Depth bias grows with distance

A negative `depthBias` pulls a material toward the camera by a fixed
amount of *depth*, not of metres, and in metres that amount grows with
the square of the distance: a few millimetres up close, about 25 cm at
60 m (where the showroom stands in portrait). Anything drawn with a
biased material that sits just *inside* the body (a fuel tank, steps
tucked under a cab, tyres inside wheel fairings) then shows through the
body from far away. `Vehicle.addParts` biases trim, glass and lamps so
that decals on curved bodies win; so:

- keep parts that sit inside or behind the body in an unbiased material
  (`Parts.plastic`, or a `Surface` of your own), or move them outside
  it;
- for a model whose details all stand clearly proud, call
  `addParts(parts, paint, trimBias: false)` (the fire engine does).

### Long, thin decals

`decal()` splits triangles until every edge is shorter than `maxEdge`. A
long, thin outline triangulates into slivers, and each sliver is then
split thousands of times. The airplane's first cheat line made 790,000
triangles. Use `bandDecal` for stripes and panel lines: one quad per
pair of points along the strip, with no splitting.

---

## 6. Moving parts and animation

- Give every moving part its own entity, created with
  `scene.group(parent: body, position: pivot)`, with its mesh built
  around the pivot (the propeller is built around its hub; a door around
  its hinge).
- Animate in a per-frame hook. The showroom calls `Vehicle.tick(dt)` from
  the view's `onFrame`:

```dart
@override
void tick(double dt) {
  _angle = (_angle + dt * 13) % (2 * math.pi);           // about 2 turns a second
  scene.setRotation(_prop, Quaternion.axisAngle(Vector3(0, 0, 1), _angle));
  _beacon.emissive = (_clock % 1.0) < 0.18 ? 1.0 : 0.1;  // flash a lamp
}
```

- Flashing lights: put each bank of lamps in its own builder and mesh
  with its own `Surface`, then switch `emissive` (the fire engine
  alternates two red banks and double-flashes white strobes).
- Wheels: `Vehicle.addWheels` puts each wheel on a steering knuckle;
  `drive(metres, steerAngle:)` rolls and steers them. `rearInner:` adds
  dual rear wheels.
- Fast spinners (propellers, rotors) alias at 60 fps above a few turns a
  second; show them spinning slowly, or swap in a blurred disc.
- **Actions:** a model offers things to do on demand through
  `Vehicle.actions`, a list of `(label:, run:)`. The showroom shows them
  as buttons; a game can call the same functions (`FighterJet.fire()`).
- **Showing and hiding parts:** `setVisible` hides an entity's own mesh,
  not its children's; hide every entity in `subtreeOf(world, group)` to
  hide a group (the missile flames, the afterburner plumes).
- **Projectiles:** keep a fired part on the model's tree and move it from
  `tick` along a simple path (drop, then accelerate), hide it once it is
  out of sight, and grow a fresh one back onto its rail to reload
  (`fighter_jet.dart`, `_fly`).
- **Smoke and exhaust trails:** a `ParticleEmitter` only spawns where its
  entity is, and something fast covers metres a frame, so a trail comes
  out as beads. Lay the particles yourself with `emitter.burst(1, at)`
  every 10 to 15 cm along the stretch covered since the last frame, and
  stop once it is out of sight to keep the count down.

---

## 7. Budgets

| Model | Triangles |
| --- | --- |
| Fire engine | 22,000 |
| Fighter jet | 22,000 |
| Airplane | 27,000 |
| Escalade | 107,000 |
| Carnival | 177,000 |

Keep a hero model under about 150,000 triangles and a background one
under 20,000. The showroom's debug menu shows the count (section 8), and
so does `measureModel`:

```dart
final plane = Airplane(scene)..build();
print(measureModel(scene, plane.root));
// 28,100 triangles · 14 meshes · 8.49 L × 11.01 W × 2.82 H m
```

Where the triangles go: lathe and cylinder `segments`, loft station
`step`, decal `maxEdge`, and grids. A tyre does not need 64 segments
when it covers 80 pixels.

---

## 8. Checking your work: the model bench

Every app has a `lib/bench.dart` listing its models:

```dart
import 'package:flutter3d_engine/bench.dart';

final List<BenchEntry> kBenchModels = <BenchEntry>[
  (id: 'crate', label: 'Crate', make: Crate.new),     // id: file names for stills and exports
];

void main() => runBench(kBenchModels, title: 'My game models');
```

Run it with `flutter run -t lib/bench.dart` (the showroom app is a bench
already: register its models in `demos/showroom/lib/src/garage.dart`):

- **Hot reload rebuilds the model.** Edit its code, press `r`, and the
  vehicle is built again from the new code, keeping the camera where it
  was.
- **The debug menu** (the bug button) has:
  - *Wireframe*: every triangle, with the floor hidden (drawn by the
    canvas device, whose live view sorts whole triangles rather than
    using a depth buffer; the stills don't have that limit);
  - *Grid & axes*: a 1 m grid on the floor and arrows along x (red,
    left), y (green, up) and z (blue, forward), for checking size and
    direction;
  - *Stats*: triangles, meshes and the model's length, width and height.
- **Drag** to orbit; **pinch** (or scroll, or a trackpad pinch) to zoom.

- **Actions** are buttons; the light switch calls `setLights`.

Every app also keeps two tools and a test, all built on
`package:flutter3d_engine/bench_tools.dart`:

- `tool/preview_test.dart` (`renderPreviews`): turnaround stills of every
  bench model to `build/preview` (`ONLY=<id>` for one);
- `tool/export_test.dart` (`exportModels`): a `.glb` of each to
  `build/export`;
- `test/models_test.dart`: builds every bench model, runs its actions
  and ticks, and checks its triangle count and size are sane.

(Gridiron's are `tool/bench_preview_test.dart` and
`tool/bench_export_test.dart`; its older tools render the broadcast.)

Besides the bench:

- **Preview stills:** `demos/showroom/tool/preview_test.dart` renders
  turnaround stills to `build/preview/` (`ONLY=<id>` for one vehicle).
  They are drawn with a depth buffer on the CPU (`Scene3D.renderImage`),
  so overlapping parts, windows on curved bodies and thin fins come out
  the way the GPU draws them (including its pull for higher layers and
  `depthBias`). The lighting is the canvas device's: per vertex, with a
  flat projected shadow, no shadow maps or bloom. Trust the stills for
  shape, proportion and what overlaps what; judge materials in the app.
  Two surfaces within a few millimetres of each other can still look
  fine in a still and flicker in the app (see section 5), so keep real
  gaps.
- **The real look is the GPU device:** run the app on an iOS simulator,
  macOS or Chrome. iOS and macOS apps need `FLTEnableFlutterGPU` set to
  `true` in their `Info.plist`, or the view silently falls back to the
  canvas device.
- **Check on a phone too** for anything thin or layered (section 5).
- Look from every side, close up and from the default distance, with
  the lights on and off.
- When matching a real object, put your render next to a reference photo
  at the same angle and fix the largest difference first.

---

## 9. Pitfalls checklist

- [ ] Real sizes in metres; +z forward, +x left, origin on the ground.
- [ ] Every loft station returns the same number of points.
- [ ] Ends of lofts closed (caps, or sections shrunk to millimetres).
- [ ] `triangulate()` drops clockwise outlines; `decal()` fixes the
      winding for you, so raw triangulation needs counter-clockwise points.
- [ ] Non-uniform scale in a transform shades curved shapes wrongly
      (normals are not corrected). Build the shape at its real
      proportions (a loft) instead of squashing a sphere.
- [ ] No coplanar layers; markings painted in, inserted, or lifted by
      real millimetres.
- [ ] Colour regions chosen by section row and station, not by
      position thresholds.
- [ ] Long, thin marks with `bandDecal`, not `decal`.
- [ ] Moving parts on their own entities, pivoted at the hinge.
- [ ] Checked on the GPU device, and on a phone if layered or thin.
- [ ] Triangle count measured.
- [ ] Parts inside the body not drawn with a biased material.
- [ ] Rotating vectors in game code: vector_math's `Quaternion.rotated(v)`
      turns the opposite way to `q.asRotationMatrix()` and `Matrix4.compose`,
      which the engine draws with. Use `q.asRotationMatrix().transformed(v)`
      so what you compute matches what you see.

---

## 10. A new model, step by step

1. Copy the closest example (`airplane.dart`, `fire_truck.dart`,
   `fighter_jet.dart`, or a `Model` like `Crate` above) to
   `lib/src/<name>.dart` in the app that needs it, and rename the class.
2. Replace the constants with your reference dimensions.
3. Rebuild the main surfaces (`_fuselage` / `_cab` and `_body`) to match
   the side and front views; run the preview tool.
4. Add the details material by material.
5. Override `name`, `blurb`, `focus`, `viewDistance`, `noseView`,
   `tailView`, and `tick` for anything that moves.
6. Add it to the app's `lib/bench.dart` (the showroom's `garage.dart`),
   so it appears on the bench, in the stills, the exports and the models
   test.
7. Check it on the bench on the GPU device (the iOS simulator, macOS or
   Chrome) with the debug menu, then use the same class in the game.

---

## 11. Using a model elsewhere

**In a game.** Use the same class the bench shows. A model only imports
`package:flutter3d_engine/...`, so it can move between apps by copying its
file. Then:

```dart
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';

final truck = FireTruck(scene)..build();
scene.setPosition(truck.root, Vector3(4, 0, -10));       // place it
scene.setRotation(truck.root, Quaternion.axisAngle(Vector3(0, 1, 0), 0.6));
// every frame:
truck.tick(dt);                                          // lights, propellers
truck.drive(metres, steerAngle: 0.1);                    // wheels
```

The app needs a dependency on the engine (`flutter3d: path: ...` or a
git dependency) and, on iOS and macOS, `FLTEnableFlutterGPU` in its
`Info.plist`.

**In other tools (Blender, three.js, Unity, Godot).** Export it as glTF:

```bash
flutter test tool/export_test.dart              # every model on the app's bench
ONLY=fire_truck flutter test tool/export_test.dart
```

The files go to `build/export/<id>.glb`. In your own code,
`exportGlb(scene, root: model.root)` returns the bytes. The export
keeps the part tree (each moving part is its own node), vertex colours,
and materials from the surfaces (glossy or rough, metallic, see-through
glass, emissive lamps, unlit). It writes the current pose only, and no
textures. glTF's axes and units match the engine's, so nothing is
converted.
