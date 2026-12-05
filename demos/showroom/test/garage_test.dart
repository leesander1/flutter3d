import 'package:flutter3d_engine/bench.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showroom/src/garage.dart';

void main() {
  for (final entry in kGarage) {
    test('${entry.id} builds and ticks', () {
      final scene = buildStudio();
      final sw = Stopwatch()..start();
      final model = entry.make(scene)..build();
      // The bench shows a spinner while a model builds: keep it short.
      expect(sw.elapsedMilliseconds, lessThan(2500), reason: '${entry.id} build time');
      model.tick(1 / 60);
      for (final a in model.actions) {
        a.run();
      }
      model.tick(1 / 60);
      model.setLights(headlights: true);
      expect(measureModel(scene, model.root).triangles, greaterThan(100));
    });
  }
}
