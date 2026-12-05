/// Showroom — vehicles modelled in code with the flutter3d engine, on the
/// engine's model bench: drag to orbit, pinch or scroll to zoom, pick a
/// vehicle along the bottom, and try its actions (fire the jet's missiles).
///
/// It is also where new models are built: hot reload rebuilds them from
/// their code, and the debug menu (the bug button) shows a wireframe, a
/// 1 m grid with axes, and the model's triangle count and size.
library;

import 'package:flutter3d_engine/bench.dart';

import 'src/garage.dart';

void main() => runBench(kGarage, title: 'Showroom');
