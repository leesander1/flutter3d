/// Tools for a bench's models, run from tests (`flutter test`): turnaround
/// preview stills, and glTF export. They write files, so they need
/// `dart:io` and are not part of `bench.dart`.
library;

import 'dart:io';
import 'dart:ui' as ui;

import '../../flutter3d.dart';
import '../modeling/inspect.dart';
import 'model_bench.dart';
import 'studio.dart';

/// Render turnaround stills of each model in [models] (or only the one
/// whose id is [only]) to `<dir>/<id>_<view>.png`, and return a line per
/// model with its triangle count and size.
///
/// Call it inside `tester.runAsync` in a `testWidgets` test. The stills
/// come from the canvas device, which sorts triangles instead of using a
/// depth buffer: use them for shape and proportion, and check details in
/// the app on the GPU device.
Future<List<String>> renderPreviews(
  List<BenchEntry> models, {
  String dir = 'build/preview',
  String? only,
  Scene3D Function() studio = buildStudio,
  int width = 1200,
  int height = 700,
}) async {
  final out = Directory(dir)..createSync(recursive: true);
  final report = <String>[];
  for (final entry in models) {
    if (only != null && only != entry.id) continue;
    final scene = studio();
    final m = entry.make(scene)..build();
    final orbit = OrbitController(target: m.focus, distance: m.viewDistance, damping: 0);
    Future<void> view(String name, double yaw, {double pitch = 0.18, double? distance}) async {
      orbit
        ..yaw = yaw
        ..pitch = pitch
        ..distance = distance ?? m.viewDistance
        ..update(scene.camera, 0);
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      final rect = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
      paintStudioBackdrop(canvas, rect);
      scene.render(canvas, rect);
      final img = await rec.endRecording().toImage(width, height);
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
      File('${out.path}/${entry.id}_$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    }

    await view('front34', 0.7);
    await view('front', 0.0, pitch: 0.08);
    await view('side', 1.5708, pitch: 0.05);
    await view('rear34', 2.45);
    await view('rear', 3.1416, pitch: 0.1);
    await view('top', 0.9, pitch: 0.85);
    await view('close', 0.45, pitch: 0.1, distance: m.viewDistance * 0.62);
    orbit.target = m.noseView;
    await view('nose', 0.35, pitch: 0.05, distance: m.viewDistance * 0.3);
    orbit.target = m.tailView;
    await view('tail', 2.8, pitch: 0.1, distance: m.viewDistance * 0.32);
    report.add('${entry.id}: ${measureModel(scene, m.root)}');
  }
  return report;
}

/// Save each model in [models] (or only [only]) as `<dir>/<id>.glb`, and
/// return a line per file with the model's triangle count and size.
List<String> exportModels(List<BenchEntry> models, {String dir = 'build/export', String? only}) {
  final out = Directory(dir)..createSync(recursive: true);
  final report = <String>[];
  for (final entry in models) {
    if (only != null && only != entry.id) continue;
    final scene = buildStudio(floor: false);
    final m = entry.make(scene)..build();
    final file = File('${out.path}/${entry.id}.glb')..writeAsBytesSync(exportGlb(scene, root: m.root));
    report.add('${file.path}: ${measureModel(scene, m.root)}');
  }
  return report;
}
