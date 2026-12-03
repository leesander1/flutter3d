# glTF & assets

Most of the engine's demos build their models in code (see
[Modelling in code](MODELING.md)), but you can also load models made in
Blender, Maya or any other tool that writes glTF 2.0. The loaders are pure
Dart. They take bytes and never touch the file system, so they work the same
on every platform, the web included.

## Loading a glTF model

Load a binary `.glb` from your app's assets and add it to the scene:

```dart
import 'package:flutter/services.dart' show rootBundle;

final bytes = (await rootBundle.load('assets/robot.glb')).buffer.asUint8List();
final model = loadGlb(bytes);
await decodeGltfTextures(model); // turn embedded images into textures
final robot = scene.spawnGltf(model);
```

A `.gltf` whose buffers or images are separate files needs a `resolve`
callback. It gets each file's relative URI and returns its bytes:

```dart
final model = loadGltf(text, resolve: (uri) => files[uri]);
```

What is read:

- the node tree, with each node's position, rotation and scale;
- triangle meshes: positions, normals, UVs, vertex colours and indices;
- materials: base colour, metallic, roughness, emissive, alpha mode, double
  sides, and the base colour image;
- skins, animations and morph targets;
- cameras, as `model.cameras`.

Draco-compressed meshes are not read. Export without Draco.

## Placing it

`spawnGltf` returns a `GltfInstance`. `nodes` holds one entity per glTF node,
in file order. Move, turn or parent the model through its first node, or pass
a parent:

```dart
final holder = scene.group(position: Vector3(2, 0, 0));
final robot = scene.spawnGltf(model, parent: holder);
scene.setRotation(holder, Quaternion.axisAngle(Vector3(0, 1, 0), math.pi));
```

glTF uses the same axes as the engine (+y up, the front facing +z) and the
same unit (metres), so nothing needs converting.

## Animation

Skins, node animation and morph weights all play through the instance:

```dart
print(robot.animations); // [Idle, Walk, Run, Wave]
robot.play('Walk');
robot.play('Wave', blend: true, weight: 0.6); // on top of the walk
robot.play('Run', speed: 1.5);                // replaces what was playing
robot.stop();                                 // back to the rest pose
```

`play` returns false when the model has no animation of that name. The scene
advances animations every frame. You don't need to tick anything.

## Exporting to glTF

Anything you build in code can be saved as a `.glb` and opened in Blender,
three.js, Unity, Godot or any glTF viewer:

```dart
final bytes = exportGlb(scene, root: truck.root);
File('truck.glb').writeAsBytesSync(bytes);
```

The export writes:

- the entity tree, with each entity's pose at the moment you export;
- every mesh with its normals and vertex colours, times the entity's tint;
- a material for each surface.

Hidden entities keep their node but lose their mesh. Textures, skins and
morph targets are not written yet. The [model bench](MODELING.md) has an
export button that does this for any model.

## OBJ

For simple static meshes there is a Wavefront OBJ loader:

```dart
final mesh = loadObj(objText, normalize: true).mesh;
scene.add(mesh);
```

`normalize` centres the mesh and scales it to fit a unit cube.

## Textures from images and canvases

Every texture is an `ImageTexture`. You can make one from encoded image bytes
or from a decoded `ui.Image`, or paint one with Flutter's canvas:

```dart
final wood = await textureFromBytes(pngBytes);

final sign = await paintTexture(512, 256, (canvas, size) {
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF203050));
  // ...text, gradients, anything Flutter can draw
});

scene.add(boardMesh, surface: Surface(texture: sign));
```

## Asset libraries

Games built on the engine's game layer can describe their content in a JSON
manifest and look items up by name at runtime:

```dart
final library = buildAssetLibrary('''
{
  "assets": {
    "crate": {"type": "mesh", "builder": "cuboid"},
    "gold":  {"type": "material", "color": [1, 0.85, 0.2, 1]},
    "check": {"type": "texture", "checks": 4}
  }
}
''')!;
```

Meshes can come from the built-in builders (`cuboid` and `iso`) or from inline
OBJ text.
