# Showroom

![The Carnival on the turntable](../../docs/media/showroom.png)

Vehicles modelled in code with flutter3d, on a turntable in a studio. Drag
to orbit, scroll or pinch to zoom, pick a vehicle along the bottom, and
switch the lamps on and off.

| Vehicle | File |
| --- | --- |
| 2026 Kia Carnival, Snow White Pearl | `lib/src/carnival.dart` |
| 2025 Cadillac Escalade, matte black | `lib/src/escalade.dart` |

Each body is lofted: cross-sections swept along the length
(`lib/src/loft.dart`). The shared pieces are in `lib/src/vehicle.dart`:

- `Hull`: the lower body, with wheel-arch pockets;
- `Greenhouse`: the cabin above the beltline;
- `wheelMesh`: the wheels;
- `Vehicle`: the entity tree and the lamps.

Lamps, grilles and trim are decals laid onto those surfaces. To add a
vehicle, write a `Vehicle` subclass and list it in `lib/src/garage.dart`.

```bash
flutter run -d macos    # or -d chrome, or an iOS simulator
flutter test tool/preview_test.dart   # turnaround stills in build/preview
```

On iOS and macOS the GPU device needs `FLTEnableFlutterGPU` (set in both
`Info.plist` files). Without it the view falls back to the canvas device.
