/// The model bench: a turntable studio for any `Model` built in code, with
/// hot-reload rebuilds, action buttons, a wireframe, a 1 m grid and axes,
/// and triangle and size stats. Every app on the engine can open its own
/// models in it:
///
///     // lib/bench.dart, run with: flutter run -t lib/bench.dart
///     import 'package:flutter3d_engine/bench.dart';
///
///     void main() => runBench(<BenchEntry>[
///       (id: 'truck', label: 'Truck', make: Truck.new),
///     ]);
///
/// The preview and export tools are in `package:flutter3d_engine/bench_tools.dart`.
/// See docs/MODELING.md.
library;

export 'flutter3d.dart';
export 'modeling.dart';
export 'src/bench/model_bench.dart';
export 'src/bench/studio.dart';
