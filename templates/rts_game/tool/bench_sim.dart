/// Simulation benchmark: where a tick's time goes.
///
/// Runs an AI skirmish with the app's rules for [_minutes] game minutes and
/// prints the time per tick spent in each ECS system and in command dispatch
/// (which includes the AI's decisions), plus a state checksum so two runs can
/// be compared for determinism.
///
/// Run: `flutter test tool/bench_sim.dart`
/// (set the game length with `--dart-define=MINUTES=20`).
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/sim.dart';

const int _minutes = int.fromEnvironment('MINUTES', defaultValue: 10);

class _Timed extends f3d.System {
  _Timed(this.inner);
  final f3d.System inner;
  final Stopwatch sw = Stopwatch();

  @override
  void update(f3d.World world, double dt) {
    sw.start();
    inner.update(world, dt);
    sw.stop();
  }
}

void main() {
  test('sim benchmark', () {
    GameContent.villagerWork = true;
    GameContent.ticksPerStep = 6;
    GameContent.buildTimeScale = 6;
    try {
      final sim = buildSimulation(RtsMode.ai);
      final timed = <_Timed>[
        for (final s in sim.world.systems) _Timed(s),
      ];
      sim.world.systems
        ..clear()
        ..addAll(timed);
      const ticks = _minutes * 60 * 20;
      final total = Stopwatch()..start();
      for (int i = 0; i < ticks; i++) {
        sim.step();
      }
      total.stop();

      double us(Stopwatch s) => s.elapsedMicroseconds / ticks;
      var inSystems = 0.0;
      final out = StringBuffer();
      for (final t in timed) {
        inSystems += us(t.sw);
        out.writeln('  ${t.inner.runtimeType.toString().padRight(26)}'
            '${us(t.sw).toStringAsFixed(1).padLeft(8)} us/tick');
      }
      out.writeln('  ${'commands + AI'.padRight(26)}'
          '${(us(total) - inSystems).toStringAsFixed(1).padLeft(8)} us/tick');

      var units = 0, buildings = 0, sum = 0;
      for (final e in rtsActors(sim.world)) {
        final u = sim.world.componentOf<RtsUnit>(e);
        final b = sim.world.componentOf<RtsBuilding>(e);
        if (u != null) {
          units++;
          sum = (sum * 31 + e + (u.tileX ?? 0) * 7 + (u.tileZ ?? 0) * 13 +
                  u.hp.toInt()) &
              0x3fffffff;
        }
        if (b != null) {
          buildings++;
          sum = (sum * 31 + e + b.hp.toInt() + b.kind) & 0x3fffffff;
        }
      }
      // ignore: avoid_print
      print('$_minutes min skirmish: ${total.elapsedMilliseconds} ms total, '
          '${us(total).toStringAsFixed(1)} us/tick\n$out'
          '  end state: $units units, $buildings buildings, checksum $sum');
    } finally {
      GameContent.villagerWork = false;
      GameContent.ticksPerStep = 1;
      GameContent.buildTimeScale = 1;
    }
  });
}
