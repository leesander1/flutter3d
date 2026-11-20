/// Villager work: with [GameContent.villagerWork] on, villagers build every
/// building and work the producers; nothing rises or yields without them.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/ai.dart';
import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';

/// A 12x12 grass sim with player 0 (rich) and no AI.
RtsSimulation _sim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  final w = sim.world;
  for (int x = 0; x < 12; x++) {
    for (int z = 0; z < 12; z++) {
      final e = w.spawn();
      w.addComponent(e, RtsTile(x: x, z: z, terrain: TerrainType.grass));
    }
  }
  rtsAddPlayer(w, 0, 0xFF4466AA);
  final p = _p(sim);
  p
    ..food = 500
    ..wood = 500
    ..stone = 500
    ..gold = 500;
  return sim;
}

RtsPlayer _p(RtsSimulation sim, [int id = 0]) => sim.world.entities
    .map((e) => sim.world.componentOf<RtsPlayer>(e))
    .whereType<RtsPlayer>()
    .firstWhere((p) => p.id == id);

int _villager(RtsSimulation sim, int x, int z, {int owner = 0}) {
  final e = sim.world.spawn();
  sim.world.addComponent(
      e,
      RtsUnit(
        owner: owner,
        kind: UnitKind.villager,
        hp: 60,
        attack: 2,
        speed: 2,
        attackCooldown: 0,
        tileX: x,
        tileZ: z,
      ));
  return e;
}

RtsBuilding _b(RtsSimulation sim, int e) =>
    sim.world.componentOf<RtsBuilding>(e)!;

/// Turn grass tile (x, z) into a fresh resource tile of [t].
RtsTile _resource(RtsSimulation sim, int x, int z, TerrainType t,
    {int? stock}) {
  final tile = rtsTileAt(sim.world, x, z)!
    ..terrain = t
    ..stock = stock ?? GameContent.stockOf(t);
  return tile;
}

int _chebyshev(RtsUnit u, RtsTile t) => [
      ((u.tileX ?? 0) - t.x).abs(),
      ((u.tileZ ?? 0) - t.z).abs()
    ].reduce((a, b) => a > b ? a : b);

RtsUnit _u(RtsSimulation sim, int e) => sim.world.componentOf<RtsUnit>(e)!;

void _run(RtsSimulation sim, int ticks) {
  for (int i = 0; i < ticks; i++) {
    sim.step();
  }
}

void main() {
  setUp(() => GameContent.villagerWork = true);
  tearDown(() => GameContent.villagerWork = false);

  test('a site only rises while a villager builds it', () {
    final sim = _sim();
    final house = rtsPlaceBuilding(sim.world, 0, BuildingKind.house, 5, 5)!;
    final left = _b(sim, house).buildTicksLeft;
    _run(sim, 30);
    expect(_b(sim, house).buildTicksLeft, left, reason: 'nobody to build it');

    _villager(sim, 1, 1);
    _run(sim, 60);
    expect(_b(sim, house).isComplete, isTrue,
        reason: 'the idle villager walked over and built it');
  });

  test('more builders finish a site faster', () {
    int ticksToBuild(int builders) {
      final sim = _sim();
      final e =
          rtsPlaceBuilding(sim.world, 0, BuildingKind.barracks, 5, 5)!;
      for (int i = 0; i < builders; i++) {
        _villager(sim, 4 + i, 6);
      }
      var t = 0;
      while (!_b(sim, e).isComplete && t < 500) {
        sim.step();
        t++;
      }
      return t;
    }

    final one = ticksToBuild(1), three = ticksToBuild(3);
    expect(three, lessThan(one * 2 ~/ 3));
  });

  test('a producer yields only while worked, per worker up to its slots', () {
    final sim = _sim();
    final farm = rtsPlaceBuilding(sim.world, 0, BuildingKind.farm, 5, 5)!;
    _b(sim, farm).buildTicksLeft = 0;
    final p = _p(sim);
    final before = p.food;
    _run(sim, 60);
    expect(p.food, before, reason: 'an unworked farm grows nothing');

    for (int i = 0; i < 5; i++) {
      _villager(sim, 4, 4 + i % 3);
    }
    _run(sim, 40);
    expect(_b(sim, farm).crew, 3, reason: 'a farm takes three workers');
    expect(p.income, 9);
    final f0 = p.food;
    _run(sim, 20);
    expect(p.food - f0, 9);
  });

  test('a new site pulls the nearest worker off a producer', () {
    final sim = _sim();
    _resource(sim, 1, 3, TerrainType.ore);
    final mine = rtsPlaceBuilding(sim.world, 0, BuildingKind.mine, 2, 2)!;
    _b(sim, mine).buildTicksLeft = 0;
    final v = _villager(sim, 3, 3);
    _run(sim, 10);
    expect(_u(sim, v).job, mine);

    final house = rtsPlaceBuilding(sim.world, 0, BuildingKind.house, 8, 8)!;
    _run(sim, 5);
    expect(_u(sim, v).job, house);
    _run(sim, 200);
    expect(_b(sim, house).isComplete, isTrue);
    _run(sim, 100);
    expect(_u(sim, v).job, mine, reason: 'back to work after building');
  });

  test('a hungry town sends villagers to the farm first', () {
    final sim = _sim();
    final p = _p(sim)..population = 12;
    for (final (k, x) in <(int, int)>[
      (BuildingKind.mine, 2),
      (BuildingKind.lumberCamp, 5),
      (BuildingKind.farm, 8),
    ]) {
      _b(sim, rtsPlaceBuilding(sim.world, 0, k, x, 2)!).buildTicksLeft = 0;
    }
    p.food = 600; // plenty in store, but too few farmers for twelve
    final vs = [for (int i = 0; i < 3; i++) _villager(sim, 2, 5)];
    sim.step();
    final farm = rtsTileAt(sim.world, 8, 2)!.occupant;
    final onFarm = vs.where((v) => _u(sim, v).job == farm).length;
    expect(onFarm, RtsWorkSystem.farmersNeeded(12));
  });

  test('a villager moved by hand stays put until told to work', () {
    final sim = _sim();
    final farm = rtsPlaceBuilding(sim.world, 0, BuildingKind.farm, 5, 5)!;
    _b(sim, farm).buildTicksLeft = 0;
    final v = _villager(sim, 1, 1);
    rtsMoveUnit(sim.world, 0, v, 1, 9);
    _run(sim, 60);
    expect(_u(sim, v).job, isNull);
    expect((_u(sim, v).tileX, _u(sim, v).tileZ), (1, 9));

    sim.addCommandForTick(
        sim.currentTick + 1,
        workCmd(
            playerId: 0, tick: sim.currentTick + 1, unitId: v, x: 5, z: 5));
    _run(sim, 60);
    expect(_u(sim, v).job, farm);
    expect(_b(sim, farm).crew, 1);
  });

  test('jobs survive save and load', () {
    final sim = _sim();
    final farm = rtsPlaceBuilding(sim.world, 0, BuildingKind.farm, 5, 5)!;
    _b(sim, farm).buildTicksLeft = 0;
    final v = _villager(sim, 4, 4);
    final parked = _villager(sim, 1, 1);
    rtsMoveUnit(sim.world, 0, parked, 1, 2);
    _run(sim, 10);
    final json = jsonDecode(jsonEncode(encodeRtsState(sim)))
        as Map<String, dynamic>;
    final copy = RtsSimulation(ticksPerSecond: 20);
    decodeRtsState(copy, json);
    expect(_u(copy, v).job, farm);
    expect(_u(copy, parked).manual, isTrue);
  });

  test('the skirmish AI trains villagers and keeps them on the economy', () {
    final sim = buildSimulation(RtsMode.ai);
    int villagers() => sim.world.entities
        .map((e) => sim.world.componentOf<RtsUnit>(e))
        .where((u) => u != null && u.owner == 1 && u.kind == UnitKind.villager)
        .length;
    final start = villagers();
    _run(sim, 20 * 60);
    expect(villagers(), greaterThan(start));
    expect(sim.aiSeats.single, isA<RtsAI>());
    var working = 0;
    for (final e in sim.world.entities) {
      final b = sim.world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == 1) working += b.crew;
    }
    expect(working, greaterThan(start));
  });

  group('harvesting', () {
    test('woodcutters work at the trees, not at the camp', () {
      final sim = _sim();
      final trees = _resource(sim, 7, 2, TerrainType.forest);
      final camp =
          rtsPlaceBuilding(sim.world, 0, BuildingKind.lumberCamp, 2, 2)!;
      _b(sim, camp).buildTicksLeft = 0;
      final v = _villager(sim, 2, 9);
      final wood = _p(sim).wood;
      _run(sim, 200);
      final u = _u(sim, v);
      expect(u.job, camp);
      expect((u.srcX, u.srcZ), (7, 2));
      expect(_chebyshev(u, trees), lessThanOrEqualTo(1),
          reason: 'stands beside the trees');
      expect(_chebyshev(u, rtsTileAt(sim.world, 2, 2)!), greaterThan(1),
          reason: 'not at the camp');
      expect(_b(sim, camp).crew, 1);
      final cut = GameContent.stockOf(TerrainType.forest) - trees.stock;
      expect(cut, greaterThan(0));
      expect(_p(sim).wood - wood, cut, reason: 'every log comes off the tile');
    });

    test('a woodcutter stands on the far side of a tree next to the camp', () {
      final sim = _sim();
      final trees = _resource(sim, 4, 2, TerrainType.forest);
      final camp =
          rtsPlaceBuilding(sim.world, 0, BuildingKind.lumberCamp, 2, 2)!;
      _b(sim, camp).buildTicksLeft = 0;
      final v = _villager(sim, 2, 3);
      _run(sim, 200);
      final u = _u(sim, v);
      expect((u.srcX, u.srcZ), (4, 2));
      expect(_chebyshev(u, trees), lessThanOrEqualTo(1));
      expect(_chebyshev(u, rtsTileAt(sim.world, 2, 2)!), greaterThan(1),
          reason: 'out at the tree, not beside the camp');
      expect(_b(sim, camp).crew, 1);
    });

    test('workers spread over the outcrop, one per tile', () {
      final sim = _sim();
      for (final z in <int>[1, 2, 3]) {
        _resource(sim, 5, z, TerrainType.rock);
      }
      final q = rtsPlaceBuilding(sim.world, 0, BuildingKind.quarry, 2, 2)!;
      _b(sim, q).buildTicksLeft = 0;
      final vs = [for (int i = 0; i < 3; i++) _villager(sim, 1, 8 + i % 2)];
      _run(sim, 200);
      final worked = {for (final v in vs) (_u(sim, v).srcX, _u(sim, v).srcZ)};
      expect(worked, {(5, 1), (5, 2), (5, 3)});
    });

    test('a used-up tile turns to grass and the crew moves on', () {
      final sim = _sim();
      final first = _resource(sim, 4, 2, TerrainType.forest, stock: 9);
      final next = _resource(sim, 6, 2, TerrainType.forest);
      final camp =
          rtsPlaceBuilding(sim.world, 0, BuildingKind.lumberCamp, 2, 2)!;
      _b(sim, camp).buildTicksLeft = 0;
      final v = _villager(sim, 3, 3);
      final epoch = rtsTerrainEpoch(sim.world);
      _run(sim, 400);
      expect(first.terrain, TerrainType.grass);
      expect(first.stock, 0);
      expect(rtsTerrainEpoch(sim.world), greaterThan(epoch));
      expect((_u(sim, v).srcX, _u(sim, v).srcZ), (6, 2));
      expect(next.stock, lessThan(GameContent.stockOf(TerrainType.forest)));
    });

    test('with nothing left in reach the camp stands idle', () {
      final sim = _sim();
      _resource(sim, 4, 2, TerrainType.forest, stock: 30);
      final camp =
          rtsPlaceBuilding(sim.world, 0, BuildingKind.lumberCamp, 2, 2)!;
      _b(sim, camp).buildTicksLeft = 0;
      final v = _villager(sim, 3, 3);
      _run(sim, 60);
      expect(_u(sim, v).job, camp);
      _run(sim, 300);
      expect(_b(sim, camp).exhausted, isTrue);
      expect(_u(sim, v).job, isNull, reason: 'let go');
      final farm = rtsPlaceBuilding(sim.world, 0, BuildingKind.farm, 9, 9)!;
      final wood = _p(sim).wood;
      _b(sim, farm).buildTicksLeft = 0;
      _run(sim, 2);
      expect(_u(sim, v).job, farm, reason: 'finds other work');
      _run(sim, 100);
      expect(_p(sim).wood, wood, reason: 'an exhausted camp yields nothing');
      expect(rtsHasSourceNear(sim.world, BuildingKind.lumberCamp, 2, 2),
          isFalse);
    });

    test('the AI moves its woodcutters on when its forest is cut down', () {
      final sim = buildSimulation(RtsMode.ai);
      final w = sim.world;
      List<RtsBuilding> camps() => [
            for (final e in w.query<RtsBuilding>())
              if (w.componentOf<RtsBuilding>(e)!
                  case final b
                  when b.owner == 1 && b.kind == BuildingKind.lumberCamp)
                b
          ];
      // Its first build is a lumber camp; then nearly fell the woods by it.
      for (int i = 0; i < 20 * 60 && camps().isEmpty; i++) {
        sim.step();
      }
      final camp = camps().single;
      expect(rtsHasSourceNear(w, camp.kind, camp.x, camp.z), isTrue,
          reason: 'the AI puts its camp by the trees');
      const r = GameContent.gatherReach;
      for (int x = camp.x - r; x <= camp.x + r; x++) {
        for (int z = camp.z - r; z <= camp.z + r; z++) {
          final t = rtsTileAt(w, x, z);
          if (t != null && t.terrain == TerrainType.forest) t.stock = 3;
        }
      }
      _run(sim, 20 * 90);
      expect(camp.exhausted, isTrue);
      final fresh = camps().where((b) => !b.exhausted).toList();
      expect(fresh, isNotEmpty, reason: 'a new camp by the next forest');
      expect(rtsHasSourceNear(w, BuildingKind.lumberCamp, fresh.first.x,
          fresh.first.z), isTrue);
    });

    test('stocks and harvest spots survive save and load', () {
      final sim = _sim();
      final trees = _resource(sim, 5, 2, TerrainType.forest);
      final camp =
          rtsPlaceBuilding(sim.world, 0, BuildingKind.lumberCamp, 2, 2)!;
      _b(sim, camp).buildTicksLeft = 0;
      final v = _villager(sim, 3, 3);
      _run(sim, 120);
      final json = jsonDecode(jsonEncode(encodeRtsState(sim)))
          as Map<String, dynamic>;
      final copy = RtsSimulation(ticksPerSecond: 20);
      decodeRtsState(copy, json);
      expect(rtsTileAt(copy.world, 5, 2)!.stock, trees.stock);
      expect((_u(copy, v).srcX, _u(copy, v).srcZ), (5, 2));
    });
  });
}
