/// GPU scene device facade: the depth-buffered renderer for [Scene3D].
/// WebGPU on the web, Flutter GPU on native targets, and a stub (canvas
/// fallback) in pure-Dart environments.
library;

export 'gpu_scene_device_stub.dart'
    if (dart.library.js_interop) 'gpu_scene_device_web.dart'
    if (dart.library.io) 'gpu_scene_device_io.dart';
