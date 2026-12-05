import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  /// [m] (a 5x4 colour matrix, 0..255 offsets) applied to 0..255 [rgb].
  List<double> apply(List<double> m, List<double> rgb) => <double>[
        for (int r = 0; r < 3; r++) m[r * 5] * rgb[0] + m[r * 5 + 1] * rgb[1] + m[r * 5 + 2] * rgb[2] + m[r * 5 + 4],
      ];

  test('the default grading leaves colours alone', () {
    final m = PostEffects().colorMatrix;
    final c = apply(m, <double>[200, 100, 50]);
    for (int i = 0; i < 3; i++) {
      expect(c[i], closeTo(<double>[200, 100, 50][i], 1e-6));
    }
  });

  test('saturation 0 is grey, contrast spreads from mid grey, exposure and tint scale', () {
    final grey = apply(PostEffects(saturation: 0).colorMatrix, <double>[255, 0, 0]);
    expect(grey[0], closeTo(grey[1], 1e-6));
    expect(grey[1], closeTo(grey[2], 1e-6));
    expect(grey[0], closeTo(0.2126 * 255, 1e-3));
    final contrast = apply(PostEffects(contrast: 2).colorMatrix, <double>[191.25, 127.5, 63.75]);
    expect(contrast[1], closeTo(127.5, 1e-6), reason: 'mid grey stays');
    expect(contrast[0], closeTo(255, 1e-6));
    expect(contrast[2], closeTo(0, 1e-6));
    final warm = apply(PostEffects(exposure: 2, tint: Vector3(1, 0.5, 0.25)).colorMatrix, <double>[50, 50, 50]);
    expect(warm, <double>[100, 50, 25]);
  });

  testWidgets('the canvas device grades and vignettes the frame', (tester) async {
    await tester.runAsync(() async {
      Future<ui.Image> shoot(PostEffects? post) async {
        final scene = Scene3D(camera: Camera(position: Vector3(0, 0, 6), lookAt: Vector3.zero()));
        scene.add((MeshBuilder(color: Vector4(1, 0, 0, 1))..box(Vector3.zero(), Vector3(8, 8, 0.1))).build(),
            surface: Surface(unlit: true));
        scene.device.postEffects = post;
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec)..drawRect(const Rect.fromLTWH(0, 0, 100, 100), Paint()..color = const Color(0xFF000000));
        scene.render(canvas, const Rect.fromLTWH(0, 0, 100, 100));
        return rec.endRecording().toImage(100, 100);
      }

      Future<List<int>> at(ui.Image img, int x, int y) async {
        final d = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final o = (y * 100 + x) * 4;
        return <int>[d.getUint8(o), d.getUint8(o + 1), d.getUint8(o + 2)];
      }

      final plain = await shoot(null);
      expect(await at(plain, 50, 50), <int>[255, 0, 0]);
      final graded = await shoot(PostEffects(saturation: 0, vignette: 0.8));
      final mid = await at(graded, 50, 50);
      expect(mid[0], closeTo(mid[1], 2), reason: 'grey');
      expect(mid[0], closeTo(54, 3));
      final corner = await at(graded, 2, 2);
      expect(corner[0], lessThan(mid[0] - 10), reason: 'darker corners');
    });
  });
}
