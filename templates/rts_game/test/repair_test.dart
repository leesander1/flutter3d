/// Wall/tower/gate repair tests: completed defensive buildings slowly
/// regenerate HP toward their max, so siege damage doesn't weaken a perimeter.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:flutter_test/flutter_test.dart';

void _runRepair(f3d.World world, int ticks) {
  for (int i = 0; i < ticks; i++) {
    RtsRepairSystem().update(world, 1.0 / 20.0);
  }
}

/// Adds a player so [rtsPlaceBuilding] has an owner to attach to.
void _addPlayer(f3d.World world) {
  rtsAddPlayer(world, 0, 0xFFD9A066);
}

void main() {
  test('repair: a damaged completed wall regenerates HP toward max', () {
    final world = f3d.World();
    _addPlayer(world);
    final wallEnt = rtsPlaceBuilding(world, 0, BuildingKind.wall, 3, 3)!;
    final b = world.componentOf<RtsBuilding>(wallEnt)!;
    b.buildTicksLeft = 0; // complete the wall
    final maxHp = b.maxHp;
    expect(maxHp, greaterThan(0));

    // Damage the wall below its max.
    b.hp = maxHp ~/ 2;
    final startHp = b.hp;

    _runRepair(world, 10);
    expect(b.hp, greaterThan(startHp),
        reason: 'the wall repaired itself over several ticks');
    expect(b.hp, lessThanOrEqualTo(maxHp),
        reason: 'repair never exceeds the building max');
  });

  test('repair: a damaged completed tower regenerates HP toward max', () {
    final world = f3d.World();
    _addPlayer(world);
    final towerEnt = rtsPlaceBuilding(world, 0, BuildingKind.tower, 2, 2)!;
    final b = world.componentOf<RtsBuilding>(towerEnt)!;
    b.buildTicksLeft = 0; // complete the tower
    final maxHp = b.maxHp;

    b.hp = maxHp - 40;
    final startHp = b.hp;

    _runRepair(world, 10);
    expect(b.hp, greaterThan(startHp),
        reason: 'the tower repaired itself over several ticks');
    expect(b.hp, lessThanOrEqualTo(maxHp),
        reason: 'repair never exceeds the building max');
  });

  test('repair: a damaged completed gate regenerates HP toward max', () {
    final world = f3d.World();
    _addPlayer(world);
    final gateEnt = rtsPlaceBuilding(world, 0, BuildingKind.gate, 4, 4)!;
    final b = world.componentOf<RtsBuilding>(gateEnt)!;
    b.buildTicksLeft = 0; // complete the gate
    final maxHp = b.maxHp;

    b.hp = maxHp ~/ 2;
    final startHp = b.hp;

    _runRepair(world, 10);
    expect(b.hp, greaterThan(startHp),
        reason: 'the gate repaired itself over several ticks');
    expect(b.hp, lessThanOrEqualTo(maxHp),
        reason: 'repair never exceeds the building max');
  });

  test('repair: an incomplete building does not repair', () {
    final world = f3d.World();
    _addPlayer(world);
    final wallEnt = rtsPlaceBuilding(world, 0, BuildingKind.wall, 3, 3)!;
    final b = world.componentOf<RtsBuilding>(wallEnt)!;
    // Leave buildTicksLeft > 0 (incomplete). Damage it anyway.
    final maxHp = b.maxHp;
    b.hp = maxHp ~/ 2;
    final startHp = b.hp;

    _runRepair(world, 10);
    expect(b.hp, startHp,
        reason: 'an incomplete building does not self-repair');
  });
}
