# flutter3d example — 3D sandbox

![The sandbox: mines, crates and the gold HUD](../docs/media/example.png)

A small build-and-economy sandbox in one file (`lib/main.dart`):

- a `Scene3DView` with an orbit camera, drawn by the GPU scene device where
  there is one (WebGPU, Flutter GPU) and the canvas device otherwise,
- picking: tap a tile to build a mine,
- the deterministic economy: mines cost gold and mint it; reach 200 to win,
- physics: "Drop a crate" spawns a rigid body that falls and settles,
- motion: a new mine pops up with a tween,
- a HUD of ordinary Flutter widgets over the 3D view.

"Server runner" opens the same game layer running through an authoritative
server and a client replica (native only).

```bash
flutter run -d chrome
flutter run -d macos
flutter test
```

On macOS and iOS the GPU device needs `FLTEnableFlutterGPU` set to true in
`Info.plist`; without it the view falls back to the canvas device.
