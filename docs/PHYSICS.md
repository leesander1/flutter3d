# flutter3d Physics — Design, Usage & Examples

The physics system is a from-scratch rigid-body engine:

- **Shapes:** spheres, oriented boxes, capsules, convex hulls and static
  triangle meshes, plus a flat ground plane or a terrain height function.
- **Contacts:** up to four points per pair. Box faces are clipped against each
  other, so boxes rest flat, tip over edges and stack.
- **Solver:** sequential impulses with warm starting. It handles restitution,
  spin from off-centre hits, and Coulomb friction between every pair of bodies
  (the friction force at a contact is capped at μ × its normal force).
- **Also:** swept collision for fast movers, sleeping with wake propagation, a
  spatial-hash broad phase, collision layers, raycasts by shape, and point,
  distance and hinge joints (hinges with angle limits and motors).

![Twenty crates dropped with a random tumble in the example sandbox](media/physics_crates.png)

The code lives in [`lib/src/physics.dart`](../lib/src/physics.dart) (the
bodies, the system, joints and raycasts) and its parts:

- `physics_narrow.dart`: contact points between shapes.
- `physics_mesh.dart`: `MeshCollider`.
- `physics_convex.dart`: `ConvexHull`.
- `physics_solver.dart`: the impulse solver.

All of it is exported from `package:flutter3d_engine/flutter3d.dart`.

---

## Shapes

| Shape | How to make it | Notes |
|-------|----------------|-------|
| Box | `RigidBody(size: Vector3(w, h, d))` | `size` is the **full** extent; `rotation` orients it |
| Sphere | `RigidBody(radius: r)` | |
| Capsule | `RigidBody.capsule(radius: r, halfHeight: h)` | segment along local y from −h to +h, rounded by r; total height `2(h + r)` |
| Triangle mesh | `RigidBody.mesh(MeshCollider(vertices, indices))` | static only; `MeshCollider.fromMesh(mesh)` reuses a render mesh |
| Convex hull | `RigidBody.convex(ConvexHull(points))` | moves; up to 64 points around the centre of mass; `ConvexHull.fromMesh(mesh)` |
| Ground | on by default (`enableGroundPlane`) | flat `y = 0`, or `groundHeight = (x, z) => …` for terrain |

`RigidBody.shape` reports which one a body is (`BodyShape.box / sphere /
capsule / mesh / convex`).

Mesh triangles are **one-sided**: the front faces counter-clockwise, which is
the same winding the renderer treats as front-facing. Bodies resting on or
sliding along the front are pushed out through it, and a body wholly behind a
triangle passes through it. Triangles are bucketed in a grid, so large level
meshes stay cheap to query.

| Pair | Contact points |
|------|----------------|
| box–box | separating axes (15), then the incident face is clipped against the reference face (up to 4 points), or the closest points of two edges |
| sphere–sphere, sphere–box, sphere–capsule | the closest points |
| capsule–capsule | the closest points of the two segments, plus the ends (2 points when lying side by side) |
| capsule–box, capsule–triangle | both ends and the nearest point along the segment |
| box–triangle | separating axes (13); box corners over the triangle and triangle corners inside the box |
| any–ground | box corners, sphere bottom, capsule ends; terrain normals are sampled per point |

---

## What happens each tick

1. **Forces:** gravity and angular damping change the velocities.
2. **Contacts** at the current poses, with a small margin (`contactMargin`,
   2 cm) so resting contacts are found before they touch.
3. **Wake:** sleeping bodies that are hit faster than `sleepSpeed` wake up,
   and so does everything resting on them.
4. **Velocity solve:** at least `max(2 × iterations, 8)` passes over every
   contact point, more for tall stacks (two per layer of the tallest stack,
   up to `2 × maxIterations`). Each pass solves three things at each point:
   - **Normal impulse:** it only pushes, never pulls, and makes the bodies
     bounce by their restitution when they close faster than `restSpeed`.
     Contacts that are still apart let the bodies close the gap and no
     further.
   - **Friction:** two tangent impulses capped by μ × the normal impulse.
     When every point of a contact shares one normal (a face resting on a
     face), friction is solved once at the patch centre, with a twist about
     the normal and a circular cap of μ × the total normal impulse. That
     converges much faster than separate friction at each corner.
   - **Warm starting:** each point starts from the impulses of the point that
     was at the same place on the body last tick.

   The passes alternate direction to cancel the bias of a fixed order.
5. **Overlap removal (split impulses):** a separate impulse pass computes
   "push" velocities that remove 80% of each overlap. They are added for the
   position step only and then discarded, so removing an overlap never makes
   anything bounce. Because they also rotate the bodies, a tilted box levels
   out instead of being lifted.
6. **Integrate** positions and rotations.
7. **Swept collision:** a body that moved more than half its own size is
   stopped where its bounds would first have touched something (an exact
   time of impact for two spheres).
8. **Deep overlaps** (deeper than `deepOverlap`, 5 cm), such as bodies
   spawned inside each other or a very hard landing, are pushed straight
   apart.
9. **Events** (`onCollide`), the joints' position correction, and **sleep**
   by island: bodies that touch or are jointed sleep and wake together.

Rotation follows the renderer's convention: a body's world orientation is
`rotation.asRotationMatrix()`, which is what `Matrix4.compose` uses.
vector_math's `Quaternion.rotate()` applies the inverse rotation, so the
physics code does not use it.

---

## RigidBody

| Member | Default | Meaning |
|--------|---------|---------|
| `position`, `velocity` | zero | world position, m/s |
| `rotation`, `angularVelocity` | identity, zero | orientation; rad/s about world axes |
| `size` | `all(1.0)` | full box extents |
| `radius` | `null` | sphere / capsule radius |
| `capsuleHalfHeight` | `0` | capsule half-segment (0 = sphere) |
| `meshShape` | `null` | `MeshCollider` for static mesh bodies |
| `mass` | `1.0` | `0` (or `dynamic: false`) = static |
| `friction` | `0.35` | Coulomb μ; a pair uses `sqrt(μa · μb)`, the ground uses the body's |
| `restitution` | `null` | bounce; `null` uses the system's; a pair averages the two |
| `angularRestitution` | `0` | on a hard ground bounce, spin about the normal is reversed and scaled by this |
| `angularDamping` | `0.01` | spin decay per second |
| `collisionLayer` / `collisionMask` | `1` / `-1` | a pair collides when each mask has the other's layer |

Inertia comes from the shape: a solid box, a solid sphere, a capsule
approximated as a cylinder with its caps, or a convex hull's exact volume,
centroid and inertia tensor.

Methods: `applyImpulse`, `applyForce`, `applyTorque`, `applyImpulseAtPoint`,
`aabb()`. The static helper `RigidBody.materialRestitution(friction)` returns
`1 − friction`, and setting `deriveRestitutionFromFriction` on a body uses that
value as its restitution.

## PhysicsSystem

| Field | Default | Meaning |
|-------|---------|---------|
| `gravity` | `(0, −9.81, 0)` | |
| `iterations` | `4` | base solver effort (see above) |
| `maxIterations` | `32` | cap on the extra passes tall stacks get |
| `restSpeed` | `1.0` | slower impacts settle instead of bouncing |
| `restitution` | `0.3` | default bounce |
| `sleepSpeed` / `sleepFrames` | `0.1` / `30` | below this linear *and* angular speed for this many ticks → sleep |
| `cellSize` | `2.0` | spatial-hash cell; `0` = test all pairs |
| `contactMargin` | `0.02` | contact look-ahead distance |
| `deepOverlap` | `0.05` | overlaps deeper than this are pushed straight out |
| `enableGroundPlane` | `true` | the implicit ground |
| `groundHeight` | `null` | terrain height function replacing the flat plane |
| `rayMask` | `-1` | layers raycasts may hit |
| `onCollide` | `null` | `ContactEvent` per touching pair per tick |

`ContactEvent` carries the two entities (`a`, `b`), the `normal` from `a`
toward `b`, the `depth`, the pair's `restitution`, and the `impactSpeed`, which
is the closing speed along the normal before solving. Ground contacts don't
emit events.

`raycast(world, origin, direction, {maxDistance})` returns the nearest
`RaycastHit` (`body`, `point`, `normal`, `distance`). It tests each body's real
shape: oriented boxes, spheres, capsules and mesh triangles.

## Joints

Joints are components on their own entity, naming the two bodies' entities:

| Joint | What it does |
|-------|--------------|
| `PointJoint(a, b, anchorA, anchorB)` | ball and socket: the two body-local anchors stay together; `maxForce` lets it break free |
| `DistanceJoint(a, b, length)` | a rod of fixed length; `stiffness` below 1 makes it springy |
| `HingeJoint(a, b, axisA:, axisB:, anchorA:, anchorB:)` | a shared axis through a pinned anchor; `angle` reads the turn, `lowerAngle` / `upperAngle` stop it, `motorSpeed` with `maxMotorTorque` drives it |

Set `active = false` to switch a joint off. Jointed bodies sleep and wake
together, and a running motor keeps them awake.

```dart
// A door on a hinge that opens up to 110 degrees one way.
world.addComponent(world.spawn(), f3d.HingeJoint(frame, door,
    axisA: f3d.Vector3(0, 1, 0), axisB: f3d.Vector3(0, 1, 0),
    anchorA: f3d.Vector3(0.5, 0, 0), anchorB: f3d.Vector3(-0.5, 0, 0),
    lowerAngle: 0, upperAngle: 110 * math.pi / 180));
```

---

## Examples

### Drop a box, a ball and a capsule on a ramp mesh

```dart
final world = f3d.World()..systems.add(f3d.PhysicsSystem()..enableGroundPlane = false);

// A 20 x 20 floor of two triangles, tilted 0.3 rad.
final floor = f3d.MeshCollider(
  [f3d.Vector3(-10, 0, -10), f3d.Vector3(10, 0, -10), f3d.Vector3(10, 0, 10), f3d.Vector3(-10, 0, 10)],
  [0, 2, 1, 0, 3, 2], // counter-clockwise seen from above
);
world.addComponent(world.spawn(), f3d.RigidBody.mesh(floor,
    rotation: f3d.Quaternion.axisAngle(f3d.Vector3(0, 0, 1), 0.3)));

world.addComponent(world.spawn(), f3d.RigidBody(position: f3d.Vector3(-3, 4, 0)));
world.addComponent(world.spawn(), f3d.RigidBody(position: f3d.Vector3(0, 4, 0), radius: 0.5));
world.addComponent(world.spawn(),
    f3d.RigidBody.capsule(radius: 0.3, halfHeight: 0.5, position: f3d.Vector3(3, 4, 0)));

for (int i = 0; i < 600; i++) {
  world.tick(1 / 60);
}
```

### Friction decides whether a crate holds on a ramp

```dart
// tan(20 deg) = 0.36: a crate with mu 0.6 stays, one with mu 0.2 slides.
final tilt = f3d.Quaternion.axisAngle(f3d.Vector3(0, 0, 1), 20 * math.pi / 180);
world.addComponent(world.spawn(), f3d.RigidBody(
    size: f3d.Vector3(20, 1, 4), rotation: tilt, mass: 0, dynamic: false, friction: 0.6));
world.addComponent(world.spawn(), f3d.RigidBody(
    position: f3d.Vector3(-0.34, 0.94, 0), rotation: tilt.clone(), friction: 0.6));
```

### Terrain

```dart
final physics = f3d.PhysicsSystem()
  ..groundHeight = (x, z) => 2 * math.exp(-(x * x + z * z) / 8); // a hill
```

### Collision events

```dart
physics.onCollide = (e) {
  if (e.impactSpeed > 3) playThud(volume: e.impactSpeed / 10);
};
```

### Layers

```dart
// "friendly" (layer 1) and "hostile" (layer 2) bodies never touch each other,
// but both collide with the world (layer 4).
f3d.RigidBody(collisionLayer: 1, collisionMask: 4);
f3d.RigidBody(collisionLayer: 2, collisionMask: 4);
```

---

## Determinism

Pairs are solved in a fixed order (sorted by body index), so the spatial hash
and the all-pairs fallback give identical results. The same initial state and
the same inputs replay identically, which is what lockstep multiplayer relies
on.

## Limitations

- Mesh colliders are static; two meshes never collide with each other. For
  moving irregular shapes use a `ConvexHull` (or several bodies jointed).
- Joints are velocity constraints in the impulse solver, with a position
  correction afterwards, so a heavily loaded chain stretches a little.
- Swept collision uses bounding boxes (except sphere–sphere, which is exact).

## Tests

- [`test/physics_solver_test.dart`](../test/physics_solver_test.dart):
  - friction between bodies: ramps hold or slide, a shoved block stops after
    v²/(2μg);
  - tipping, towers, and a ball rolling without slipping;
  - capsules;
  - mesh floors and ramps, and one-sided triangles;
  - raycasts by shape;
  - convex hulls, and hinge limits and motors.
- [`test/features_test.dart`](../test/features_test.dart): gravity, sleep and
  wake, restitution, layers, swept collision, sphere contacts, joints,
  raycasts, and an off-centre hit spinning a box.
- [`test/stability_test.dart`](../test/stability_test.dart),
  [`test/physics_terrain_test.dart`](../test/physics_terrain_test.dart) and
  [`test/physics_keys_test.dart`](../test/physics_keys_test.dart).
