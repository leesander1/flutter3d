// Native smoke test: run the cockpit, save one frame as a PNG, report
// whether the GPU scene device came up, and quit.
//
//   flutter build macos --debug -t tool/shot_main.dart
//   build/macos/Build/Products/Debug/gladiator_cluster.app/Contents/MacOS/gladiator_cluster
//
// The PNG path and the device status are printed to stdout.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:gladiator_cluster/main.dart';

final GlobalKey _key = GlobalKey();

Future<void> main() async {
  runApp(RepaintBoundary(key: _key, child: const CockpitApp()));
  final probe = await f3d.GpuSceneDevice.create();
  stdout.writeln('GPU_DEVICE ${probe == null ? 'unavailable: ${f3d.GpuSceneDevice.lastError}' : 'ok'}');
  probe?.dispose();
  await Future<void>.delayed(const Duration(seconds: 6));
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  final file = File('${Directory.systemTemp.path}/cockpit_native.png')
    ..writeAsBytesSync(bytes.buffer.asUint8List());
  stdout.writeln('SHOT ${file.path} ${image.width}x${image.height} lastError=${f3d.GpuSceneDevice.lastError}');
  exit(0);
}
