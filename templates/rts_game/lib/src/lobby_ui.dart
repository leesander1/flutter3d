/// RTS Game lobby UI — host and join screens for live PvP matchmaking.
///
/// M9: the mode-select screen routes PvP through a lobby before opening the
/// game screen. [RtsHostLobbyScreen] lets the host create a lobby, watch the
/// roster fill, and start the match; [RtsJoinLobbyScreen] lets a replica
/// join by lobby id and waits for the host to start.
///
/// Both screens are pure presentation over already-wired netcode objects
/// ([RtsLobby] / [RtsLobbyClient]), so they are fully exercisable in
/// widget tests without a real socket.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'game.dart';
import 'lobby.dart';
import 'net.dart' show RtsMode;

/// Host-side lobby screen.
///
/// The host owns the authoritative [RtsLobby] (and its sim); it seats no
/// client transport of its own — the host view renders the authoritative sim
/// directly. Replicas join by [RtsLobby.lobbyId].
class RtsHostLobbyScreen extends StatefulWidget {
  const RtsHostLobbyScreen({super.key, required this.lobby});

  final RtsLobby lobby;

  @override
  State<RtsHostLobbyScreen> createState() => _RtsHostLobbyScreenState();
}

class _RtsHostLobbyScreenState extends State<RtsHostLobbyScreen> {
  StreamSubscription<void>? _seatSub;

  @override
  void initState() {
    super.initState();
    _seatSub = widget.lobby.onSeatChanged.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _seatSub?.cancel();
    super.dispose();
  }

  void _start() {
    widget.lobby.start();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RtsGameScreen(mode: RtsMode.pvp, lobby: widget.lobby),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lobby = widget.lobby;
    final seats = lobby.seats;
    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      appBar: AppBar(
        title: const Text('Host a match'),
        backgroundColor: const Color(0xFF11161E),
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('RTS GAME',
                style: TextStyle(fontSize: 28, letterSpacing: 4)),
            const SizedBox(height: 8),
            Text(
              'Lobby id: ${lobby.lobbyId}',
              style: const TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 16),
            Text(
              '${seats.length} player${seats.length == 1 ? '' : 's'} joined',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 16),
            for (final seat in seats)
              Text('Player ${seat.playerId} — joined',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _start,
              child: const Text('Start match'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Replica-side lobby screen.
///
/// The replica connects a [RtsLobbyClient] (which reconciles its sim to
/// host snapshots) and waits for the host to start. When started, it opens
/// the game screen over that client.
class RtsJoinLobbyScreen extends StatefulWidget {
  const RtsJoinLobbyScreen({super.key, required this.client});

  final RtsLobbyClient client;

  @override
  State<RtsJoinLobbyScreen> createState() => _RtsJoinLobbyScreenState();
}

class _RtsJoinLobbyScreenState extends State<RtsJoinLobbyScreen> {
  StreamSubscription<void>? _startedSub;

  @override
  void initState() {
    super.initState();
    _startedSub = widget.client.onStarted.listen((_) {
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) =>
                RtsGameScreen(mode: RtsMode.pvp, client: widget.client),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _startedSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      appBar: AppBar(
        title: const Text('Join a match'),
        backgroundColor: const Color(0xFF11161E),
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('RTS GAME',
                style: TextStyle(fontSize: 28, letterSpacing: 4)),
            const SizedBox(height: 8),
            Text(
              'Player ${client.playerId}',
              style: const TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 16),
            client.started
                ? const Text('Match started!',
                    style: TextStyle(fontSize: 16))
                : const Text('Waiting for the host to start…',
                    style: TextStyle(color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}
