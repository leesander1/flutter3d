// Exports every showroom vehicle as a binary glTF file (.glb), and prints
// its triangle count and size.
//
//   flutter test tool/export_test.dart
//
// Output goes to the directory in the EXPORT_DIR environment variable
// (default: build/export). Set ONLY to one vehicle's id (carnival,
// escalade, airplane, fire_truck) to export just that one. The files open
// in Blender, three.js, Unity, Godot or any glTF viewer.
import 'dart:io';

import 'package:flutter3d/flutter3d.dart';
import 'package:flutter3d/modeling.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/garage.dart';
import 'package:showroom/src/studio.dart';

void main() {
  test('export vehicles', () {
    final only = Platform.environment['ONLY'];
    final dir = Directory(Platform.environment['EXPORT_DIR'] ?? 'build/export')..createSync(recursive: true);
    for (final entry in kGarage) {
      if (only != null && only != entry.id) continue;
      final scene = buildStudio(floor: false);
      final v = entry.make(scene)..build();
      final file = File('${dir.path}/${entry.id}.glb')..writeAsBytesSync(exportGlb(scene, root: v.root));
      // ignore: avoid_print
      print('${file.path}: ${measureModel(scene, v.root)}');
    }
  });
}
