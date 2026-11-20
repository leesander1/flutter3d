/// M13 widget tests for the RTS Game game screen — the end-game victory/defeat
/// overlay surfaced by the wrapped authoritative step.\n
///\n/// M12 wired victory/defeat detection into the game screen: for a hosted
/// lobby match the screen wraps the lobby's authoritative step, runs
/// [rtsCheckVictory] after every tick, and once a winner is found shows a
/// victory/defeat overlay and stops accepting new actions. These tests drive
/// that path end-to-end over an in-process [RtsLobby] whose sim is seeded so
/// elimination declares a winner on the first ticks.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/lobby.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/sim.dart';
import 'package:rts_game/src/simulation.dart';
import 'package:rts_game/src/ui.dart';

/// A sim where player 0 owns a town center and player 1 owns nothing, so the
/// first authoritative step eliminates player 1 and player 0 wins.
RtsSimulation _humanWinSim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  rtsAddPlayer(sim.world, 0, 0xFF4466AA);
  rtsAddPlayer(sim.world, 1, 0xFFAA4433);
  final e0 = sim.world.spawn();
  sim.world.addComponent(e0, RtsBuilding(
    owner: 0,
    kind: BuildingKind.townCenter,
    hp: 600,
    maxHp: 600,
    defense: 10,
    buildTicksLeft: 0,
    x: 4,
    z: 4,
  ));
  return sim;
}

/// A sim where player 0 owns a house that completes after one build tick, so
/// the first authoritative steps surface a "House complete" event log entry.
RtsSimulation _buildCompleteSim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  rtsAddPlayer(sim.world, 0, 0xFF4466AA);
  final e = sim.world.spawn();
  sim.world.addComponent(e, RtsBuilding(
    owner: 0,
    kind: BuildingKind.house,
    hp: 100,
    maxHp: 100,
    defense: 0,
    // Two ticks: lobby.start() runs one before the screen exists, and the
    // second finishes it on screen (buildings already standing when the
    // screen opens are not news).
    buildTicksLeft: 2,
    x: 2,
    z: 2,
  ));
  return sim;
}

/// A sim where player 1 owns a town center and player 0 owns nothing, so the
/// first authoritative step eliminates player 0 and player 1 wins (human loss).
RtsSimulation _humanLossSim() {
  final sim = RtsSimulation(ticksPerSecond: 20);
  rtsAddPlayer(sim.world, 0, 0xFF4466AA);
  rtsAddPlayer(sim.world, 1, 0xFFAA4433);
  final e1 = sim.world.spawn();
  sim.world.addComponent(e1, RtsBuilding(
    owner: 1,
    kind: BuildingKind.townCenter,
    hp: 600,
    maxHp: 600,
    defense: 10,
    buildTicksLeft: 0,
    x: 4,
    z: 4,
  ));
  return sim;
}

void main() {
  testWidgets('hosted lobby match shows Victory! overlay when player 0 wins',
      (WidgetTester tester) async {
    final sim = _humanWinSim();
    final lobby = RtsLobby(simulation: sim);
    lobby.start(); // started; the first authoritative step eliminates player 1

    await tester.pumpWidget(MaterialApp(
      home: RtsGameScreen(mode: RtsMode.pvp, lobby: lobby),
    ));
    // The engine's first frame only records a baseline timestamp; the next
    // frame accumulates one tick and the wrapped step runs victory detection.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Victory!'), findsOneWidget);
    expect(find.text('Player 0 wins'), findsOneWidget);
  });

  testWidgets('hosted lobby match shows Defeat overlay when player 0 loses',
      (WidgetTester tester) async {
    final sim = _humanLossSim();
    final lobby = RtsLobby(simulation: sim);
    lobby.start(); // player 0 owns nothing -> eliminated

    await tester.pumpWidget(MaterialApp(
      home: RtsGameScreen(mode: RtsMode.pvp, lobby: lobby),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Defeat'), findsOneWidget);
    expect(find.text('Player 1 wins'), findsOneWidget);
  });

  testWidgets('event log surfaces a completed building',
      (WidgetTester tester) async {
    final sim = _buildCompleteSim();
    final lobby = RtsLobby(simulation: sim);
    lobby.start();

    await tester.pumpWidget(MaterialApp(
      home: RtsGameScreen(mode: RtsMode.pvp, lobby: lobby),
    ));
    // A few frames accumulate ticks; the house completes and is logged.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('House complete'), findsOneWidget);
  });

  testWidgets('event log entries disappear after a few seconds',
      (WidgetTester tester) async {
    RtsGameScreen.eventLogMs = 150;
    addTearDown(() => RtsGameScreen.eventLogMs = 5000);
    final sim = _buildCompleteSim();
    final lobby = RtsLobby(simulation: sim);
    lobby.start();

    await tester.pumpWidget(MaterialApp(
      home: RtsGameScreen(mode: RtsMode.pvp, lobby: lobby),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('House complete'), findsOneWidget);

    // The log times out on the wall clock, not the test's fake one.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('House complete'), findsNothing);
  });

  testWidgets('camera controls render rotate + zoom buttons',
      (WidgetTester tester) async {
    final sim = _humanWinSim();
    final lobby = RtsLobby(simulation: sim);
    lobby.start();

    await tester.pumpWidget(MaterialApp(
      home: RtsGameScreen(mode: RtsMode.pvp, lobby: lobby),
    ));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byIcon(Icons.rotate_left), findsOneWidget);
    expect(find.byIcon(Icons.rotate_right), findsOneWidget);
    expect(find.byIcon(Icons.zoom_in), findsOneWidget);
    expect(find.byIcon(Icons.zoom_out), findsOneWidget);
  });

  testWidgets('tapping camera buttons does not crash',
      (WidgetTester tester) async {
    final sim = _humanWinSim();
    final lobby = RtsLobby(simulation: sim);
    lobby.start();

    await tester.pumpWidget(MaterialApp(
      home: RtsGameScreen(mode: RtsMode.pvp, lobby: lobby),
    ));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(Icons.rotate_left));
    await tester.tap(find.byIcon(Icons.rotate_right));
    await tester.tap(find.byIcon(Icons.zoom_in));
    await tester.tap(find.byIcon(Icons.zoom_out));
    await tester.pump();

    // No crash; the painter still renders the scene.
    expect(tester.takeException(), isNull);
  });

  testWidgets('army button selects your soldiers and toggles off', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: RtsGameScreen(mode: RtsMode.solo)));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey<String>('army')));
    await tester.pump();
    // The seeded city has two hoplites and an archer.
    expect(find.textContaining('Army of 3 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('army')));
    await tester.pump();
    expect(find.textContaining('Army of'), findsNothing);
  });

  testWidgets('the world animates without rebuilding the HUD every frame',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: RtsGameScreen(mode: RtsMode.solo),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    RtsGameScreen.debugBuilds = 0;
    // Two seconds at 60 frames a second: 120 frames, 40 sim ticks.
    for (int i = 0; i < 120; i++) {
      await tester.pump(const Duration(microseconds: 16667));
    }
    expect(RtsGameScreen.debugBuilds, lessThan(20),
        reason: 'only when a number on the HUD changes');
    // And the HUD is still live: it shows the player's current stock.
    final hud = tester.widget<RtsHud>(find.byType(RtsHud));
    expect(find.text('${hud.player.food}'), findsWidgets);
  });
}
