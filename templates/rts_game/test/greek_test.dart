import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/greek.dart';

void main() {
  test('every menu title and the game name can be carved', () {
    for (final word in ['RTS GAME', 'BUILD', 'RESEARCH', 'TRADE', 'SPECIALIZATION']) {
      // Each letter adds width: none are silently skipped.
      final letters = word.length;
      expect(inscriptionWidth(word), greaterThan(0.3 * (letters - 1)), reason: word);
    }
    // The whole alphabet is there.
    for (final ch in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('')) {
      expect(inscriptionWidth('A$ch'), greaterThan(inscriptionWidth('A')), reason: ch);
    }
  });

  test('inscription and Greek key paint ink where expected', () async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    paintInscription(c, 'RTS GAME', const Offset(10, 10), 40);
    paintGreekKey(c, const Rect.fromLTWH(0, 70, 200, 14), RtsMarble.terracotta);
    final img = await rec.endRecording().toImage(200, 90);
    final px = (await img.toByteData())!.buffer.asUint8List();
    int alphaIn(int y0, int y1) {
      var n = 0;
      for (int y = y0; y < y1; y++) {
        for (int x = 0; x < 200; x++) {
          if (px[(y * 200 + x) * 4 + 3] > 0) n++;
        }
      }
      return n;
    }

    expect(alphaIn(8, 62), greaterThan(800), reason: 'letters drawn');
    expect(alphaIn(70, 84), greaterThan(800), reason: 'key band drawn');
    expect(alphaIn(62, 69), lessThan(50), reason: 'nothing between them');
  });
}
