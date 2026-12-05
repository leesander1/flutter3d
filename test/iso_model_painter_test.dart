import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// A 0.6-wide block with a team-coloured cap.
BspModel _block() {
  final b = BspModelBuilder();
  b.box(-0.3, 0, -0.3, 0.3, 0.7, 0.3, 0xFFB08050);
  b.box(-0.3, 0.7, -0.3, 0.3, 0.8, 0.3, 0xFFFFFFFF, team: true);
  return b.build();
}

Future<Uint8List> _render(void Function(ui.Canvas c) paint, {int w = 200, int h = 160}) async {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFF000000));
  paint(canvas);
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData())!.buffer.asUint8List();
}

int _lit(Uint8List px) {
  var n = 0;
  for (int i = 0; i < px.length; i += 4) {
    if (px[i] + px[i + 1] + px[i + 2] > 30) n++;
  }
  return n;
}

void main() {
  test('IsoFrame maps the ground and back, at any rotation', () {
    for (final rot in [0.0, 0.6, 2.4]) {
      final p = IsoProjectionMatrix(tileWidth: 64, tileHeight: 32, originX: 100, originY: 50, rotation: rot);
      final f = IsoFrame.of(p);
      final (x, z) = f.groundAt(f.sx(3.25, 7.5), f.sy(3.25, 0, 7.5));
      expect(x, closeTo(3.25, 1e-9));
      expect(z, closeTo(7.5, 1e-9));
      // Up is up the screen by a tile height per unit.
      expect(f.sy(3, 1, 7) - f.sy(3, 0, 7), closeTo(-32, 1e-9));
    }
  });

  test('IsoLighting: sun-facing faces are brighter, colours stay opaque', () {
    final l = IsoLighting();
    int lum(int c) => ((c >> 16) & 255) + ((c >> 8) & 255) + (c & 255);
    const grey = 0xFF808080;
    final toSun = l.shade(grey, l.sun[0], l.sun[1], l.sun[2]);
    final away = l.shade(grey, -l.sun[0], -l.sun[1], -l.sun[2]);
    expect(lum(toSun), greaterThan(lum(away)));
    expect(toSun >>> 24, 0xFF);
    expect(isoMix(0xFF000000, 0xFFFFFFFF, 0.5), 0xFF808080);
  });

  test('IsoModelPainter draws a model, tints team faces, and casts a shadow', () async {
    final p = IsoProjectionMatrix(tileWidth: 64, tileHeight: 32, originX: 100, originY: 100);
    final painter = IsoModelPainter(p)..useSprites = false;
    final model = _block();
    final red = await _render((c) {
      painter.beginFrame();
      c.save();
      c.translate(painter.frame.ox, painter.frame.oy);
      painter.draw(c, IsoModelInstance(model, 0, 0, team: 0xFFFF0000));
      c.restore();
    });
    final blue = await _render((c) {
      painter.beginFrame();
      c.save();
      c.translate(painter.frame.ox, painter.frame.oy);
      painter.draw(c, IsoModelInstance(model, 0, 0, team: 0xFF0000FF));
      c.restore();
    });
    expect(_lit(red), greaterThan(400));
    var redder = 0, bluer = 0;
    for (int i = 0; i < red.length; i += 4) {
      if (red[i] > red[i + 2] + 60) redder++;
      if (blue[i + 2] > blue[i] + 60) bluer++;
    }
    expect(redder, greaterThan(50), reason: 'team top drawn in the team colour');
    expect(bluer, greaterThan(50));

    // The shadow lands on the ground away from the sun (sun is up and +x).
    final shadow = await _render((c) {
      c.drawRect(const ui.Rect.fromLTWH(0, 0, 200, 160), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
      painter.beginFrame();
      painter.paintShadows(c, [IsoModelInstance(model, 0, 0)]);
    });
    var dark = 0;
    for (int i = 0; i < shadow.length; i += 4) {
      if (shadow[i] < 230) dark++;
    }
    expect(dark, greaterThan(100));
  });

  test('a settled camera turns models into cached sprites that look the same', () async {
    final p = IsoProjectionMatrix(tileWidth: 64, tileHeight: 32, originX: 100, originY: 100);
    final model = _block();
    Future<Uint8List> frame(IsoModelPainter painter) => _render((c) {
          painter.beginFrame();
          c.save();
          c.translate(painter.frame.ox, painter.frame.oy);
          painter.draw(c, IsoModelInstance(model, 0.5, 0.5, yaw: 0.3));
          c.restore();
        });

    final plain = await frame(IsoModelPainter(p)..useSprites = false);
    final painter = IsoModelPainter(p, settleMilliseconds: 0);
    await frame(painter);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await frame(painter); // rasterizes
    final stamped = await frame(painter);
    expect(painter.spriteCount, 1);
    var diff = 0;
    for (int i = 0; i < plain.length; i++) {
      diff += (plain[i] - stamped[i]).abs();
    }
    expect(diff / plain.length, lessThan(1.5));

    // Turning the camera drops the cache.
    p.rotation = math.pi / 3;
    painter.beginFrame();
    expect(painter.spriteCount, 0);
    painter.dispose();
  });

  test('paintIsoGroundMesh fills the visible tiles with blended colours', () async {
    final p = IsoProjectionMatrix(tileWidth: 40, tileHeight: 20, originX: 100, originY: 20);
    final px = await _render((c) {
      paintIsoGroundMesh(c, IsoFrame.of(p), x0: 0, x1: 3, z0: 0, z1: 3, colors: (x, z, out) {
        out
          ..[0] = 0xFF00FF00
          ..[1] = 0xFF00FF00
          ..[2] = 0xFF00FF00
          ..[3] = 0xFF00FF00
          ..[4] = 0xFF00FF00;
      });
    });
    // A 4 x 4 diamond of 40 x 20 tiles covers about 16 * 400 pixels.
    var green = 0;
    for (int i = 0; i < px.length; i += 4) {
      if (px[i + 1] > 200 && px[i] < 50) green++;
    }
    expect(green, closeTo(16 * 400, 600));
  });
}
