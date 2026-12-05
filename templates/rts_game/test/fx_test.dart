/// Game-feel layer: unit glide, effect cues, and sim step pacing.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/fx.dart';
import 'package:rts_game/src/sim.dart';

f3d.World _world() {
  final w = f3d.World();
  rtsAddPlayer(w, 0, 0xFFD9A066);
  rtsAddPlayer(w, 1, 0xFF4466AA);
  w.systems
    ..add(RtsConstructionSystem())
    ..add(RtsUnitSystem())
    ..add(RtsCombatSystem());
  return w;
}

RtsUnit _unit(int owner, int x, int z, {int hp = 20}) => RtsUnit(
      owner: owner,
      kind: UnitKind.hoplite,
      hp: hp,
      attack: 5,
      speed: 1,
      attackCooldown: 0,
      tileX: x,
      tileZ: z,
    );

void main() {
  tearDown(() {
    GameContent.ticksPerStep = 1;
    GameContent.aggroRange = 0;
  });

  test('a unit glides between tiles instead of jumping', () {
    GameContent.ticksPerStep = 6;
    final w = _world();
    final e = w.spawn();
    final u = _unit(0, 2, 2);
    w.addComponent(e, u);
    final fx = RtsFx();
    fx.begin(w, 1.0);
    expect(fx.pose(e, 2.5, 2.5).x, 2.5);

    u.tileX = 3; // the sim stepped one tile east
    fx.begin(w, 1.05);
    final p = fx.pose(e, 3.5, 2.5);
    expect(p.x, greaterThan(2.5));
    expect(p.x, lessThan(3.5));
    expect(p.lift, greaterThanOrEqualTo(0));

    // After a step's worth of time it has arrived.
    for (int i = 0; i < 8; i++) {
      fx.begin(w, 1.1 + i * 0.05);
      fx.pose(e, 3.5, 2.5);
    }
    expect(fx.pose(e, 3.5, 2.5).x, closeTo(3.5, 1e-9));
  });

  test('a static render (no clock) snaps units to their tile', () {
    final w = _world();
    final e = w.spawn();
    final u = _unit(0, 2, 2);
    w.addComponent(e, u);
    final fx = RtsFx();
    fx.begin(w, 0);
    u.tileX = 9;
    fx.begin(w, 0);
    expect(fx.pose(e, 9.5, 2.5).x, 9.5);
  });

  test('placing, finishing and razing a building raise cues', () {
    final w = _world();
    final fx = RtsFx();
    fx.begin(w, 1.0);
    final p = w.entities
        .map((e) => w.componentOf<RtsPlayer>(e))
        .whereType<RtsPlayer>()
        .first
      ..wood = 999
      ..stone = 999;
    expect(p.id, 0);
    final b = rtsPlaceBuilding(w, 0, BuildingKind.house, 4, 4)!;
    fx.begin(w, 1.05);
    expect(fx.takeCues().map((c) => c.name), contains(Sfx.place));
    expect(fx.particleCount, greaterThan(0));

    w.componentOf<RtsBuilding>(b)!.buildTicksLeft = 0;
    fx.begin(w, 1.1);
    expect(fx.takeCues().map((c) => c.name), contains(Sfx.complete));
    expect(fx.buildingPop(b), greaterThanOrEqualTo(1));

    w.despawn(b);
    fx.begin(w, 1.15);
    expect(fx.takeCues().map((c) => c.name), contains(Sfx.collapse));
  });

  test('a strike lunges and a wound flashes, a death cues', () {
    final w = _world();
    final a = w.spawn(), d = w.spawn();
    final ua = _unit(0, 2, 2), ud = _unit(1, 3, 2);
    w.addComponent(a, ua);
    w.addComponent(d, ud);
    final fx = RtsFx();
    fx.begin(w, 1.0);
    ua.attackCooldown = 15;
    ud.hp -= 5;
    fx.begin(w, 1.05);
    final names = fx.takeCues().map((c) => c.name).toList();
    expect(names, containsAll(<String>[Sfx.clash, Sfx.hit]));
    expect(fx.pose(a, 2.5, 2.5).x, greaterThan(2.5), reason: 'lunges east');
    expect(fx.pose(d, 3.5, 2.5).flash, greaterThan(0));

    w.despawn(d);
    fx.begin(w, 1.1);
    expect(fx.takeCues().map((c) => c.name), contains(Sfx.death));
  });

  test('ticksPerStep paces unit movement in the sim', () {
    GameContent.ticksPerStep = 3;
    final w = _world();
    final e = w.spawn();
    final u = _unit(0, 0, 0)
      ..destX = 4
      ..destZ = 0;
    w.addComponent(e, u);
    for (int i = 0; i < 6; i++) {
      w.tick(0.05);
    }
    expect(u.tileX, 2, reason: 'one step per 3 ticks');
  });

  test('idle soldiers close in on an enemy within aggro range', () {
    GameContent.aggroRange = 4;
    final w = _world();
    final a = w.spawn(), b = w.spawn(), v = w.spawn(), far = w.spawn();
    final mine = _unit(0, 2, 2);
    final foe = _unit(1, 6, 2, hp: 200);
    final villager = RtsUnit(
        owner: 0,
        kind: UnitKind.villager,
        hp: 20,
        attack: 1,
        speed: 1,
        attackCooldown: 0,
        tileX: 2,
        tileZ: 5);
    final distant = _unit(0, 2, 12);
    w
      ..addComponent(a, mine)
      ..addComponent(b, foe)
      ..addComponent(v, villager)
      ..addComponent(far, distant);
    for (int i = 0; i < 30; i++) {
      w.tick(0.05);
    }
    expect((mine.tileX! - foe.tileX!).abs(), lessThanOrEqualTo(1));
    expect(foe.hp, lessThan(200), reason: 'it fights once beside the foe');
    expect((villager.tileX, villager.tileZ), (2, 5), reason: 'villagers stay');
    expect((distant.tileX, distant.tileZ), (2, 12), reason: 'out of range');
  });

  test('an ordered soldier ignores enemies on the way', () {
    GameContent.aggroRange = 4;
    final w = _world();
    final a = w.spawn(), b = w.spawn();
    final mine = _unit(0, 2, 2);
    w
      ..addComponent(a, mine)
      ..addComponent(b, _unit(1, 4, 4, hp: 999));
    expect(rtsMoveUnit(w, 0, a, 2, 9), isNotNull);
    for (int i = 0; i < 12; i++) {
      w.tick(0.05);
    }
    expect((mine.tileX, mine.tileZ), (2, 9));
  });
}
