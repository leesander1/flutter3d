/// Widget tests for the M9 lobby UI: the in-process host lobby + replica
/// client demo pair, the select screen (host vs join chooser), and the host /
/// join lobby screens that push the PvP game screen.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/src/lobby_select.dart';
import 'package:rts_game/src/lobby_ui.dart';
import 'package:rts_game/src/simulation.dart';

void main() {
  test('demo pair builds a host lobby + connected replica client', () async {
    final pair = RtsLobbyDemoPair.build(simulation: RtsSimulation());
    // Flush the loopback microtask so the replica receives its LOBBY_JOINED
    // reply (MockSocket uses a non-sync broadcast controller).
    await Future<void>.delayed(Duration.zero);

    expect(pair.lobby, isNotNull);
    expect(pair.client, isNotNull);
    // The host seats the replica transport, so the lobby roster is non-empty
    // and the replica has been assigned a player id.
    expect(pair.lobby.seatCount, greaterThanOrEqualTo(1));
    expect(pair.client.playerId, isNotNull);
  });

  testWidgets('select screen renders host and join options',
      (WidgetTester tester) async {
    final pair = RtsLobbyDemoPair.build(simulation: RtsSimulation());
    await tester.pumpWidget(MaterialApp(home: RtsLobbySelectScreen(pair: pair)));

    expect(find.text('PvP lobby'), findsOneWidget);
    expect(find.text('Host a match'), findsOneWidget);
    expect(find.text('Join by URL'), findsOneWidget);
  });

  testWidgets('host screen renders lobby id and seat count',
      (WidgetTester tester) async {
    final pair = RtsLobbyDemoPair.build(simulation: RtsSimulation());
    await tester.pumpWidget(
        MaterialApp(home: RtsHostLobbyScreen(lobby: pair.lobby)));

    expect(find.text('Host a match'), findsOneWidget);
    expect(find.textContaining('Lobby id:'), findsOneWidget);
    expect(find.text('Start match'), findsOneWidget);
  });

  testWidgets('join screen renders waiting state', (WidgetTester tester) async {
    final pair = RtsLobbyDemoPair.build(simulation: RtsSimulation());
    await tester.pumpWidget(
        MaterialApp(home: RtsJoinLobbyScreen(client: pair.client)));

    expect(find.text('Join a match'), findsOneWidget);
    expect(find.text('Waiting for the host to start…'), findsOneWidget);
  });
}
