# Rendering

How a scene is lit and drawn: lights, surfaces, textures, shadows, the
environment, post effects, and the tools that keep big scenes fast.

<!-- live: materials -->

## Devices

A `Scene3D` draws through a render device, which `Scene3DView` picks for you:

| Platform | Device |
|---|---|
| iOS, Android, macOS, Windows, Linux | Flutter GPU (Impeller) |
| Web | WebGPU |
| Anywhere the GPU path is missing | Canvas (Flutter's own `Canvas`) |

The GPU devices have a depth buffer, shadow maps and every post effect. The
canvas device sorts triangles back to front and has a planar shadow, fog, and
the cheaper post effects, so a scene still looks right where there is no GPU
path. `scene.drawnOnGpu` says which device drew the last frame. Pass
`useGpu: false` to `Scene3DView` to force the canvas.

The render settings live on `scene.device`, and the same settings work on
every device.

## Lights

A scene takes a list of lights and an ambient level:

```dart
final scene = Scene3D(
  ambient: 0.35,
  lights: [
    Light.directional(direction: Vector3(0.5, 0.8, 0.4), intensity: 0.8),
    Light.point(position: Vector3(0, 2, 0), color: Vector4(1, 0.6, 0.3, 1), radius: 8),
    Light.spot(
      position: Vector3(-3, 5, 2),
      direction: Vector3(0.4, -1, -0.3),
      innerAngle: 0.25,
      outerAngle: 0.45,
    ),
  ],
);
```

- **Directional** light comes from far away (a sun). Its `direction` points
  from the surface toward the light.
- **Point** light shines from a position in all directions and fades out by
  its `radius`.
- **Spot** light is a point light limited to a cone. It is at full strength
  inside `innerAngle` and fades to nothing at `outerAngle`, both in radians.

A light's `position` and `color` are vectors you can change in place, which
is how the examples move lamps and make firelight flicker:

```dart
lamp.position.setValues(math.sin(t) * 5, 2, 0);
```

Ambient light is a hemisphere: `scene.device.skyColor` comes from above and
`groundColor` from below.

## Surfaces

`Surface` sets how a mesh takes light. Pass one to `scene.add`, or add it as a
component to an entity.

| Field | What it does |
|---|---|
| `specular`, `shininess` | The size and strength of the highlight. |
| `reflectivity` | How much of the environment the surface mirrors (0 to 1). |
| `emissive` | Glow that ignores lights, from 0 to 1. |
| `unlit` | Draw the colour as it is, with no lighting at all. |
| `doubleSided` | Draw back faces too, for leaves, flags and glass. |
| `castsShadow` | Set it to false to leave the mesh out of the shadow pass. |
| `layer`, `depthBias` | Draw order and depth nudges for decals and floors. |
| `shadowCatcher` | Invisible except for the shadows that fall on it. |

Colour comes from the mesh (each vertex carries one), from the `tint` passed
to `scene.add`, and from a texture.

### Textures

Every map is an `ImageTexture`: a width, a height and RGBA bytes. You can make
one from a decoded image, or in code:

```dart
final checker = ImageTexture.checker(cells: 8);
final bumps = ImageTexture.normalFromHeight(128, (u, v) => math.sin(u * 20) * 0.01);

Surface(
  texture: checker,        // colour
  normalMap: bumps,        // bumps without triangles
  normalScale: 1.4,
  roughnessMap: rough,     // where it is matte and where it shines
  emissiveMap: glow,       // where it glows
  occlusionMap: ao,        // baked contact shadow
  uvScaleU: 4, uvScaleV: 4 // repeat the texture
)
```

`uvOffsetU`, `uvOffsetV` and `uvRotation` move and turn the texture, so you
can scroll it for water or conveyor belts.

## Shadows

On the GPU devices, turn on shadow maps. Objects then shadow themselves, each
other and uneven ground:

```dart
scene.device
  ..shadowDirection = Vector3(-0.35, -1, -0.3) // the way the light travels
  ..shadowMaps = true
  ..shadowCenter = Vector3(0, 1, 0) // usually what the camera looks at
  ..shadowExtent = 12;              // half the width covered; smaller is sharper
```

For big outdoor scenes, use cascades. Each cascade covers more distance at
less detail:

```dart
scene.device
  ..shadowCascades = 3
  ..shadowDistance = 120
  ..shadowCascadeSplit = 0.7
  ..shadowMapSize = 2048;
```

The canvas device draws a soft planar shadow on the ground instead. Set
`shadowPlaneY` (usually 0), `shadowOpacity` and `shadowBlur`. Set them on
GPU scenes too, so the canvas fallback still has a shadow.

## Environment and fog

Reflective surfaces mirror a simple sky: `envSky` straight up, `envHorizon` at
the horizon and `envGround` straight down. Fog fades geometry to `fogColor`
between `fogStart` and `fogEnd`, measured from the camera:

```dart
scene.device
  ..envSky = Vector3(0.55, 0.65, 1)
  ..envHorizon = Vector3(1, 0.9, 0.95)
  ..envGround = Vector3(0.1, 0.08, 0.15)
  ..fogColor = Vector3(0.05, 0.07, 0.12)
  ..fogStart = 30
  ..fogEnd = 90;
```

The view is transparent wherever nothing is drawn, so paint a sky with
ordinary widgets behind the `Scene3DView` and match the fog colour to its
horizon.

## Post effects

`PostEffects` grades the finished frame:

```dart
scene.device.postEffects = PostEffects(
  exposure: 1.1,
  toneMapping: ToneMapping.aces, // or reinhard, none
  bloom: 0.6,                    // glow around bright parts
  bloomThreshold: 1,
  saturation: 1.1,
  contrast: 1.05,
  vignette: 0.3,
  ambientOcclusion: 0.5,         // darken creases and contacts
);
```

The canvas device applies exposure, grading and vignette. Bloom, tone mapping
and ambient occlusion need a GPU device.

## Many objects

### Instancing

An `InstancedMesh` draws one mesh many times in a single call. Each copy has
its own transform and tint:

```dart
final field = InstancedMesh(pillar, capacity: 4096);
for (final p in positions) {
  field.addAt(p, scale: Vector3(1, 3, 1), tint: Vector4(0.4, 0.7, 1, 1));
}
final e = scene.group();
scene.world
  ..addComponent(e, field)
  ..addComponent(e, Surface(specular: 0.6));

// Later, every frame if you like:
field.setTransform(i, matrix);
field.setTint(i, colour);
```

<!-- live: instancing -->

### Level of detail

`LevelOfDetail` swaps in simpler meshes as an entity gets further away.
`generate` makes the simpler levels for you:

```dart
scene.world.addComponent(tree, LevelOfDetail.generate(treeMesh,
    distances: [20, 60, 150], ratios: [1, 0.3, 0.08]));
```

Entities outside the camera's view are skipped before they are drawn.

## Particles

A `ParticleEmitter` is a component on an entity. It spawns, moves and fades
its own particles, and the scene draws them as soft billboards:

```dart
final fire = scene.group(position: Vector3(0, 0.3, 0));
scene.world.addComponent(fire, ParticleEmitter(
  rate: 90,                       // per second
  lifetime: 0.9,
  velocity: Vector3(0, 1.8, 0),
  spread: Vector3(0.35, 0.4, 0.35),
  gravity: Vector3.zero(),
  startSize: 0.5, endSize: 0.1,
  startColor: Vector4(1, 0.75, 0.3, 0.95),
  endColor: Vector4(1, 0.2, 0.05, 0),
));
```

Set `emitting` to start and stop it, and call `burst(count, at)` for a
one-off puff.

<!-- live: particles -->
