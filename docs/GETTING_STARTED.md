# Getting started

flutter3d is a 3D engine for Flutter, written in Dart. A scene is a widget:
you build it in code, put a `Scene3DView` in your widget tree, and it draws
on the GPU where it can (Flutter GPU on mobile and desktop, WebGPU in the
browser) and on a canvas everywhere else.

This page takes you from an empty app to a scene you can orbit, light and
animate. Each step is short, and the [live examples](/examples) show the
finished code running.

## Requirements

- Flutter 3.47 or later, and Dart 3.13 or later.
- Any platform Flutter runs on: iOS, Android, macOS, Windows, Linux or the
  web.

## Install

Add the package:

```bash
flutter pub add flutter3d
```

Until it is published on pub.dev, depend on it from git instead:

```yaml
dependencies:
  flutter3d:
    git:
      url: https://github.com/leesander1/flutter3d.git
      ref: main
```

### Switch on Flutter GPU (iOS and macOS)

The GPU device needs Flutter GPU, which is opt-in on Apple platforms. Add this
to `ios/Runner/Info.plist` and `macos/Runner/Info.plist`:

```xml
<key>FLTEnableFlutterGPU</key>
<true/>
```

Without it, `Scene3DView` falls back to the canvas device with no error.
`scene.drawnOnGpu` tells you which device drew the last frame. In the browser
the engine uses WebGPU where the browser has it.

## Your first scene

A scene needs a camera, at least one light, and something to look at. This is
a complete app:

```dart
import 'package:flutter3d/material.dart';

void main() {
  final scene = Scene3D(
    lights: [Light.directional(direction: Vector3(0.4, 0.8, 0.5))],
  );
  final cube = scene.add(
    (MeshBuilder(color: Vector4(0.44, 0.89, 1, 1))
          ..roundedBox(Vector3.zero(), Vector3.all(1.6), 0.18))
        .build(),
    surface: Surface(specular: 0.8, shininess: 48),
  );
  var angle = 0.0;

  runApp(MaterialApp(
    home: Scene3DView(
      scene: scene,
      orbit: OrbitController(distance: 6, pitch: 0.4),
      onFrame: (dt) => scene.setRotation(
          cube, Quaternion.axisAngle(Vector3(0, 1, 0), angle += dt)),
    ),
  ));
}
```

<!-- live: spinning-cube -->

Here is what each part does:

- `Scene3D` holds everything: the entities, the camera, the lights and the
  render settings.
- `MeshBuilder` makes a mesh out of shapes such as `box`, `roundedBox`,
  `sphere`, `cylinder`, `torus`, `lathe`, `extrude` and `grid`. `build()`
  turns it into a `Mesh`.
- `scene.add` places a mesh in the scene. It returns an `Entity`, the handle
  you use to move, turn, scale or hide it later.
- `Surface` says how the mesh takes light: how shiny it is, whether it glows
  or reflects, which textures it uses.
- `Scene3DView` draws the scene. It calls `onFrame` before each frame with
  the seconds since the last one.
- `OrbitController` lets the user drag to orbit and scroll or pinch to zoom.

### Which import?

- `package:flutter3d/material.dart` gives you Flutter's Material widgets and
  the engine in one import, without the clashes between Flutter's
  `Matrix4`, `Transform`, `Colors` and `Material` and the engine's.
- `package:flutter3d/widgets.dart` gives you the widgets library and the
  engine.
- `package:flutter3d/flutter3d.dart` gives you the engine alone. Import it
  with a prefix (`as f3d`) next to `package:flutter/material.dart`.

## Moving things

Every entity has a transform. Set it whenever you like, usually in
`onFrame`:

```dart
scene.setPosition(cube, Vector3(0, 1, 0));
scene.setRotation(cube, Quaternion.axisAngle(Vector3(0, 1, 0), 0.5));
scene.setScale(cube, Vector3.all(2));
scene.setVisible(cube, false);
```

Give an entity a `parent` and it moves with its parent. `scene.group()` makes
an empty entity to hang other entities from:

```dart
final car = scene.group(position: Vector3(0, 0, 0));
final body = scene.add(bodyMesh, parent: car);
final wheel = scene.add(wheelMesh, parent: car, position: Vector3(0.8, 0.3, 1.2));
```

For a timed move, use the scene's tweens:

```dart
scene.motion.moveTo(scene.world, cube, Vector3(0, 2, 0), 0.6, ease: Ease.outBack);
```

## Cameras and picking

`Camera` has a position, a point to look at, a field of view and near and far
planes. An `OrbitController` moves the camera for you around a `target`. Set
its `yaw`, `pitch` and `distance`, and limit them with `minPitch`,
`maxPitch`, `minDistance` and `maxDistance`.

Tap handling comes with the view. `onPick` receives the entity under the
finger, or null:

```dart
Scene3DView(
  scene: scene,
  orbit: orbit,
  onPick: (hit) {
    if (hit != null) print('tapped ${hit.entity} at ${hit.point}');
  },
)
```

## Layering with widgets

`Scene3DView` is an ordinary widget. Put a HUD over it with a `Stack`, give it
a fixed size inside a card, or pin it behind a scrolling page. The landing
page of this site is one `Scene3DView` under a `ListView`. Set
`interactive: false` when the page, not the user, should drive the camera.

## Where next

- [Rendering](RENDERING.md): lights, materials, textures, shadows, fog and
  post effects.
- [Modelling in code](MODELING.md): build whole models out of parts, with the
  model bench.
- [Physics](PHYSICS.md): rigid bodies, collisions and joints.
- [glTF & assets](ASSETS.md): load and animate models made in Blender and
  other tools.
- [Multiplayer](MULTIPLAYER.md): lockstep and authoritative servers.
