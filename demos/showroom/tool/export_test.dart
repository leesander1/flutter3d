// Exports every showroom model as a binary glTF file (.glb), and prints
// its triangle count and size.
//
//   flutter test tool/export_test.dart
//
// Output goes to the directory in the EXPORT_DIR environment variable
// (default: build/export). Set ONLY to one model's id to export just that
// one. The files open in Blender, three.js, Unity, Godot or any glTF viewer.
import 'dart:io';

import 'package:flutter3d_engine/bench_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/garage.dart';

void main() {
  test('export models', () {
    final env = Platform.environment;
    // ignore: avoid_print
    exportModels(kGarage, dir: env['EXPORT_DIR'] ?? 'build/export', only: env['ONLY']).forEach(print);
  });
}
