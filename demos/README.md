# flutter3d demos

![Gauge cluster and infotainment screen](../docs/media/cockpit.png)

![Scrolling through the Aurora page](../docs/media/aurora.gif)

Three apps built on `Scene3D` and `MeshBuilder`, with every model made in
code. All run on web and macOS. They draw with the depth-buffered GPU
scene device where there is one and fall back to the canvas device
elsewhere. The GPU device uses WebGPU in the browser and Flutter GPU on
macOS, switched on by `FLTEnableFlutterGPU` in each demo's `Info.plist`.

| Demo | What it is | Run |
| --- | --- | --- |
| `gladiator_cluster/` | A truck cockpit: a gauge cluster with a live 3D drive view, and an infotainment screen with Vehicle (orbit the truck, open doors, lift the hardtop), Off-Road (pitch and roll on a trail) and Trail (3D map) pages. The Jeep Gladiator is modelled in code in `lib/gladiator.dart`. | `cd gladiator_cluster && flutter run -d chrome` |
| `showroom/` | A turntable studio of vehicles modelled in code: a white 2026 Kia Carnival, a matte black 2025 Cadillac Escalade, a high-wing light airplane with a spinning propeller, and a fire engine with flashing warning lights. Drag to orbit, pick a vehicle, switch the lamps. How they are built is written up for other agents in [docs/MODELING.md](../docs/MODELING.md). | `cd showroom && flutter run -d chrome` |
| `aurora_web/` | A scroll-driven 3D landing page: one scene fixed behind ordinary scrolling widgets, with the camera flying between set pieces as you scroll. | `cd aurora_web && flutter run -d chrome` |

`gladiator_cluster/tool/preview_test.dart` renders turnaround stills of the
truck and prints a frame-time figure:

```bash
cd gladiator_cluster
PREVIEW_DIR=build/preview flutter test tool/preview_test.dart
```
