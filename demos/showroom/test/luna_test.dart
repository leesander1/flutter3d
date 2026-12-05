import 'package:flutter3d_engine/bench.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/luna.dart';

void main() {
  test('Luna jumps up and lands, and every move runs', () {
    final scene = buildStudio();
    final luna = Luna(scene)..build();
    // Her body is the root's first child.
    final body = subtreeOf(scene.world, luna.root).elementAt(1);
    double height() => scene.transformOf(body).position.y;
    for (int i = 0; i < 30; i++) {
      luna.tick(1 / 60);
    }
    final standing = height();
    luna.actions.firstWhere((a) => a.label == 'Jump').run();
    var peak = standing, low = standing;
    for (int i = 0; i < 90; i++) {
      luna.tick(1 / 60);
      if (height() > peak) peak = height();
      if (height() < low) low = height();
    }
    expect(peak - standing, greaterThan(0.25), reason: 'she leaves the ground');
    expect(standing - low, greaterThan(0.03), reason: 'she crouches first');
    for (int i = 0; i < 60; i++) {
      luna.tick(1 / 60);
    }
    expect(height(), closeTo(standing, 0.02), reason: 'and lands where she started');
    // Every other action, for a while each.
    for (final label in <String>['Walk', 'Run', 'Sit', 'Play bow', 'Pant', 'Talk', 'Bark', 'Tilt head']) {
      luna.actions.firstWhere((a) => a.label == label).run();
      for (int i = 0; i < 60; i++) {
        luna.tick(1 / 60);
      }
    }
  });
}
