# flutter3d status

Release **0.1.0**. This page lists what has been checked, on which
platforms, and the known gaps. For what changed, see
[CHANGELOG.md](../CHANGELOG.md).

## Platforms

| Platform | GPU scene device | Canvas device | How it was checked |
| --- | --- | --- | --- |
| macOS | Flutter GPU (Metal) | yes | demos, example, shipped games |
| iOS | Flutter GPU (Metal) | yes | simulator and TestFlight builds of three games |
| Web | WebGPU | yes | headless Chrome captures, demos |
| Android | Flutter GPU (Vulkan), not yet verified | expected | not yet run on a device |
| Windows, Linux | not yet verified | expected | not yet run |

On iOS and macOS, Flutter GPU is opt-in: set `FLTEnableFlutterGPU` to true
in the app's `Info.plist`. `Scene3DView` falls back to the canvas device
where no GPU device is drawing. `Scene3D.drawnOnGpu` reports which device
drew the frame.

Frame-time numbers so far come from debug runs and headless Chrome. No
release-mode figures from a real browser window or a phone have been
recorded yet.

## Tests

The engine has 338 tests, and CI runs them on every push together with
`flutter analyze --fatal-infos`. The example and the RTS template (198
tests) are checked as well. Two kinds of check were done locally and are
not committed:

- real glTF files: a Blender export with nine skinned meshes, a textured
  skinned model, and a Unity morph-target file;
- meshopt files, compared against the meshoptimizer reference.

## Known gaps

The most important come first.

1. **GPU device coverage.** The native GPU path is verified on macOS and iOS
   only. There is no WebGL fallback: browsers without WebGPU use the canvas
   device.
2. **Canvas device shading.** The canvas device lights per vertex. Normal
   and roughness maps need a GPU device. Emissive maps, colour grading and
   the vignette also work on the canvas.
3. **Textures.** Only the first UV set (`TEXCOORD_0`) is read.
4. **Morphs and skins on the GPU.** These fall back to the CPU for that
   frame:
   - more than four weighted morph targets at once;
   - skins with more than 80 joints;
   - a morphed skin.

   Morph targets without normal offsets keep the base normals on the GPU.
5. **glTF compression.** Draco-compressed files are refused with a clear
   error. Meshopt-compressed files load.
6. **Isometric games.** Polis and the RTS template draw their ground on the
   canvas and their models on the GPU. Models drawn on the GPU have no ink
   outlines. Screen-space ambient occlusion assumes a perspective camera, so
   it is off in isometric views.
7. **Physics.**
   - Towers stand still up to about 20 boxes at the default settings, and
     taller ones sway.
   - Mesh colliders are static.
   - Point joints have no cone or twist limits.
   - See [PHYSICS.md](PHYSICS.md#limitations).
8. **Name clashes with Flutter.** Flutter and the engine both define
   `Matrix4` and `Transform`. Import `package:flutter3d_engine/material.dart` (or
   `widgets.dart`) to get the engine's meaning for both. Flutter's
   `Transform` widget then needs a prefixed import.

## Next

- Run the GPU device on Android, Windows and Linux.
- Record release-mode frame times on phones and in a real browser window.
- Add a WebGL fallback for browsers without WebGPU.
- Add cone and twist limits for point joints.
- Publish to pub.dev (drop `publish_to: none`) once the API settles.
