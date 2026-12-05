import 'package:material_ui/material_ui.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'lobby.dart';
import 'lobby_ui.dart';
import 'simulation.dart';

/// A ready host lobby + connected replica client pair for an in-process PvP
/// demo. The host owns the authoritative [RtsLobby]; the replica is a
/// [RtsLobbyClient] that joined over the same shared loopback transport, so
/// the host screen and the join screen can both open the same match.
class RtsLobbyDemoPair {
  RtsLobbyDemoPair({required this.lobby, required this.client});

  /// The authoritative host lobby.
  final RtsLobby lobby;

  /// The replica client that joined the lobby in-process.
  final RtsLobbyClient client;

  /// Builds a host [RtsLobby] + connected [RtsLobbyClient] over a shared
  /// in-memory loopback transport.
  static RtsLobbyDemoPair build({required RtsSimulation simulation}) {
    final lobby = RtsLobby(simulation: simulation);
    final transport = f3d.MockSocket();
    lobby.join(transport); // host seats the replica transport
    final client =
        RtsLobbyClient(simulation: simulation, transport: transport);
    return RtsLobbyDemoPair(lobby: lobby, client: client);
  }
}

/// Chooser for a live PvP match: host the authoritative lobby or join it as a
/// replica client.
class RtsLobbySelectScreen extends StatelessWidget {
  const RtsLobbySelectScreen({super.key, required this.pair});

  /// The ready host lobby + connected replica client for the match.
  final RtsLobbyDemoPair pair;

  @override
  Widget build(BuildContext context) {
    final lobby = pair.lobby;
    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      appBar: AppBar(
        title: const Text('PvP lobby'),
        backgroundColor: const Color(0xFF11161E),
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('RTS GAME',
                style: TextStyle(fontSize: 28, letterSpacing: 4)),
            const SizedBox(height: 8),
            Text('Lobby: ${lobby.lobbyId}',
                style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 8),
            Text(
              '${lobby.seatCount} player${lobby.seatCount == 1 ? '' : 's'} seated',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => _pushHost(context),
              child: const Text('Host a match'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () => _pushJoin(context),
              child: const Text('Join by URL'),
            ),
          ],
        ),
      ),
    );
  }

  void _pushHost(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RtsHostLobbyScreen(lobby: pair.lobby),
      ),
    );
  }

  void _pushJoin(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RtsJoinLobbyScreen(client: pair.client),
      ),
    );
  }
}
