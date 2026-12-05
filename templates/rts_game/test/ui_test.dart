/// M5 unit tests for the RTS Game UI layer (`ui.dart`) and the move/attack
/// actions wired into the simulation dispatcher (`sim.dart` / `simulation.dart`).
library;

import 'package:material_ui/material_ui.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';
import 'package:rts_game/src/ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Build a simulation with a human player 0 registered.
RtsSimulation _sim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  rtsAddPlayer(sim.world, 0, 0xFF4466AA);
  return sim;
}

/// Count scheduled commands of [type] across the pending queue.
int _countType(f3d.LockstepSimulation sim, String type) {
  var count = 0;
  for (final commands in sim.scheduledCommands.values) {
    for (final c in commands) {
      if (c.data['type'] == type) count++;
    }
  }
  return count;
}

/// The [RtsPlayer] entity for player id 0.
RtsPlayer _player0(RtsSimulation sim) {
  for (final e in sim.world.entities) {
    final p = sim.world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == 0) return p;
  }
  fail('player 0 not found');
}

void main() {
  test('action bus schedules PLACE_BUILDING at the input latency tick', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    bus.placeBuilding(BuildingKind.house, 3, 3);

    expect(_countType(sim, Cmd.placeBuilding), 1);
    // Scheduled at currentTick (0) + latency (4) = tick 4.
    expect(sim.scheduledCommands[4], isNotNull);
    expect(sim.scheduledCommands[4]!.first.data['kind'], BuildingKind.house);
    expect(sim.scheduledCommands[4]!.first.data['x'], 3);
    expect(sim.scheduledCommands[4]!.first.data['z'], 3);
  });

  test('action bus schedules DESTROY at the input latency tick', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    bus.destroyBuilding(3, 3);

    expect(_countType(sim, Cmd.destroy), 1);
    expect(sim.scheduledCommands[4], isNotNull);
    expect(sim.scheduledCommands[4]!.first.data['x'], 3);
    expect(sim.scheduledCommands[4]!.first.data['z'], 3);
  });

  test('destroy command removes the human building via dispatcher', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    // A grass tile at (3,3) occupied by a house owned by player 0.
    final te = sim.world.spawn();
    sim.world.addComponent(
        te, RtsTile(x: 3, z: 3, terrain: TerrainType.grass));
    final be = sim.world.spawn();
    sim.world.addComponent(be, RtsBuilding(
      owner: 0,
      kind: BuildingKind.house,
      hp: 100,
      maxHp: 100,
      defense: 0,
      buildTicksLeft: 0,
      x: 3,
      z: 3,
    ));
    sim.world.componentOf<RtsTile>(te)!.occupant = be;

    bus.destroyBuilding(3, 3);
    for (var i = 0; i < 6; i++) {
      sim.step();
    }

    expect(sim.world.componentOf<RtsBuilding>(be), isNull,
        reason: 'the scheduled destroy command demolished the building');
    expect(sim.world.componentOf<RtsTile>(te)!.occupant, isNull,
        reason: 'the tile occupant is cleared');
  });

  test('action bus schedules research and move commands', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    bus.research(1);
    bus.moveUnit(9, 5, 5);

    expect(_countType(sim, Cmd.research), 1);
    expect(_countType(sim, Cmd.moveUnit), 1);
  });

  test('move command steps a unit toward its destination via the dispatcher', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    // Spawn a unit owned by player 0 at (1,1).
    final ue = sim.world.spawn();
    sim.world.addComponent(
      ue,
      RtsUnit(
        owner: 0,
        kind: UnitKind.villager,
        hp: 60,
        attack: 2,
        speed: 2,
        attackCooldown: 0,
        tileX: 1,
        tileZ: 1,
      ),
    );

    bus.moveUnit(ue, 4, 1);

    // Advance ticks until the command fires (tick 4) and the unit steps.
    for (var i = 0; i < 10; i++) {
      sim.step();
    }
    final u = sim.world.componentOf<RtsUnit>(ue);
    expect(u!.tileX, 4);
    expect(u.tileZ, 1);
  });

  test('trade command converts resources via the dispatcher', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    // Give player 0 a completed market so the trade is valid.
    final be = sim.world.spawn();
    sim.world.addComponent(be, RtsBuilding(
      owner: 0,
      kind: BuildingKind.market,
      hp: 200,
      maxHp: 200,
      defense: 0,
      buildTicksLeft: 0,
      x: 2,
      z: 2,
    ));
    final p = _player0(sim);
    p.wood = 100;
    final woodBefore = p.wood;
    final goldBefore = p.gold;

    bus.trade(RtsResource.wood, RtsResource.gold, 5);
    expect(_countType(sim, Cmd.trade), 1);
    expect(sim.scheduledCommands[4], isNotNull);
    expect(sim.scheduledCommands[4]!.first.data['from'], RtsResource.wood.index);
    expect(sim.scheduledCommands[4]!.first.data['to'], RtsResource.gold.index);
    expect(sim.scheduledCommands[4]!.first.data['amount'], 5);

    // Fire the scheduled command (tick 4) through the dispatcher.
    for (var i = 0; i < 6; i++) {
      sim.step();
    }
    expect(p.wood, woodBefore - 5 * kTradeRate);
    expect(p.gold, goldBefore + 5);
  });

  testWidgets('RtsHud renders player resources', (WidgetTester tester) async {
    final player = RtsPlayer(id: 0, color: 0xFF4466AA)
      ..food = 40
      ..wood = 25
      ..population = 3
      ..populationCap = 10;
    await tester.pumpWidget(
      MaterialApp(home: Stack(children: [RtsHud(player: player)])),
    );

    expect(find.text('40'), findsOneWidget);
    expect(find.text('25'), findsOneWidget);
    expect(find.text('3/10'), findsOneWidget);
  });

  testWidgets('RtsTradeMenu lists conversion rows', (WidgetTester tester) async {
    final player = RtsPlayer(id: 0, color: 0xFF4466AA)
      ..wood = 100
      ..gold = 50;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Material(
            color: const Color(0xFF1B2430),
            child: RtsTradeMenu(
              player: player,
              hasMarket: true,
              onTrade: (_, __, ___) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('wood -> gold'), findsOneWidget);
    expect(find.text('food -> gold'), findsOneWidget);
  });

  test('action bus schedules SPECIALIZE at the input latency tick', () {
    final sim = _sim();
    final bus = RtsActionBus(sim: sim, humanPlayerId: 0);

    bus.specialize(Specialization.military);

    expect(_countType(sim, Cmd.specialize), 1);
    expect(sim.scheduledCommands[4], isNotNull);
    expect(sim.scheduledCommands[4]!.first.data['spec'],
        Specialization.military);

    // Fire it through the dispatcher: with no academy, the sim action rejects
    // it, but the command still scheduled.
    for (var i = 0; i < 6; i++) {
      sim.step();
    }
    expect(_player0(sim).specialization, Specialization.none);
  });

  testWidgets('RtsSpecializeMenu lists the two specializations',
      (WidgetTester tester) async {
    final player = RtsPlayer(id: 0, color: 0xFF4466AA)
      ..gold = 100;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Material(
            color: const Color(0xFF1B2430),
            child: RtsSpecializeMenu(
              player: player,
              hasAcademy: true,
              onSpecialize: (spec) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Economy'), findsOneWidget);
    expect(find.text('Military'), findsOneWidget);
  });

  testWidgets('a menu whose rows are all disabled can still be closed',
      (WidgetTester tester) async {
    // Already specialized: both rows are greyed out, so only the close
    // button gets the player out of the menu.
    final player = RtsPlayer(id: 0, color: 0xFF4466AA)
      ..gold = 100
      ..specialization = Specialization.economy;
    var closed = 0, picked = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Material(
            color: const Color(0xFF1B2430),
            child: RtsSpecializeMenu(
              player: player,
              hasAcademy: true,
              onSpecialize: (spec) => picked++,
              onClose: () => closed++,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Military'));
    expect(picked, 0, reason: 'already specialized: the row is disabled');
    await tester.tap(find.byTooltip('Close'));
    expect(closed, 1);
  });

  testWidgets('every side menu has a close button', (WidgetTester tester) async {
    final player = RtsPlayer(id: 0, color: 0xFF4466AA);
    var closed = 0;
    void close() => closed++;
    for (final menu in <Widget>[
      RtsBuildMenu(player: player, onPlace: (_) {}, onClose: close),
      RtsResearchMenu(player: player, onResearch: (_) {}, onClose: close),
      RtsTradeMenu(player: player, hasMarket: false, onTrade: (_, __, ___) {}, onClose: close),
      RtsSpecializeMenu(player: player, hasAcademy: false, onSpecialize: (_) {}, onClose: close),
    ]) {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: Material(color: const Color(0xFF1B2430), child: menu))));
      await tester.tap(find.byTooltip('Close'));
    }
    expect(closed, 4);
  });
}
