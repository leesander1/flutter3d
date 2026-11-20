/// Stub GPU scene device for targets without one: [Scene3D] falls back to
/// the canvas device.
library;

import 'canvas_render_device.dart';
import 'render_system.dart';

class GpuSceneDevice {
  GpuSceneDevice._();

  /// Whether this target can create a GPU scene device at all.
  static bool get isSupported => false;

  /// True when the device draws into an HTML canvas the view must host
  /// (web); false when it hands back an [image] to paint (native).
  static bool get usesHtmlCanvas => false;

  static Future<GpuSceneDevice?> create([Object? canvasElement]) async => null;

  /// The last frame, on devices that present one as an image.
  Object? get image => null;

  /// Why the last [create] failed, for diagnostics.
  static String? lastError;

  bool get isAlive => false;

  int trianglesDrawn = 0;

  /// Draws skipped by the last render for being off screen.
  int drawsCulled = 0;

  void render(List<DrawCommand> commands, CanvasRenderDevice settings,
      int width, int height) {}

  void dispose() {}
}
