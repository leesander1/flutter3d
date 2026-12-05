// Renders turnaround stills of every showroom model to PNG files.
//
//   flutter test tool/preview_test.dart
//
// Output goes to the directory in the PREVIEW_DIR environment variable
// (default: build/preview). Set ONLY to one model's id (carnival,
// escalade, airplane, fire_truck, fighter_jet) to render just that one.
import 'dart:io';

import 'package:flutter3d_engine/bench_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/garage.dart';

void main() {
  testWidgets('render previews', (tester) async {
    await tester.runAsync(() async {
      final env = Platform.environment;
      final report = await renderPreviews(kGarage, dir: env['PREVIEW_DIR'] ?? 'build/preview', only: env['ONLY']);
      // ignore: avoid_print
      report.forEach(print);
    });
  });
}
