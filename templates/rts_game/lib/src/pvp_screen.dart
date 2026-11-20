/// Live PvP setup: create a match (and get a code to share) or join one by
/// its code, over the RTS Game relay (see `lockstep.dart`, `relay/`).
library;

import 'package:material_ui/material_ui.dart';

import 'game.dart';
import 'lockstep.dart';
import 'net.dart' show RtsMode;

/// The relay address typed on this screen, kept for the rest of the session.
String _relayUrl = kDefaultRelay;

class RtsPvpScreen extends StatefulWidget {
  const RtsPvpScreen({super.key, this.connect});

  /// For tests: how to reach the relay (defaults to a real WebSocket).
  final RtsConnect? connect;

  @override
  State<RtsPvpScreen> createState() => _RtsPvpScreenState();
}

class _RtsPvpScreenState extends State<RtsPvpScreen> {
  final TextEditingController _code = TextEditingController();
  final TextEditingController _relay = TextEditingController(text: _relayUrl);
  RtsMatchHost? _host;
  RtsMatchGuest? _guest;
  String? _error;
  bool _busy = false;
  bool _inGame = false;

  @override
  void dispose() {
    _code.dispose();
    _relay.dispose();
    // A match that never started is abandoned with this screen.
    if (!_inGame) {
      _host?.close();
      _guest?.close();
    }
    super.dispose();
  }

  String get _url {
    _relayUrl = _relay.text.trim();
    return _relayUrl;
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final host = await RtsMatchHost.create(
          _url, buildSimulation(RtsMode.pvp),
          connect: widget.connect ?? rtsWsConnect);
      host.guests.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _host = host);
    } catch (e) {
      setState(() => _error = 'Could not reach the relay at $_relayUrl ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    final code = _code.text.trim().toUpperCase();
    if (code.length != 4) {
      setState(() => _error = 'Match codes are 4 letters');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final guest = await RtsMatchGuest.join(
          _url, code, buildSimulation(RtsMode.pvp),
          connect: widget.connect ?? rtsWsConnect);
      setState(() => _guest = guest);
      await guest.started;
      if (mounted) _play(guest);
    } catch (e) {
      _guest?.close();
      if (mounted) {
        setState(() {
          _guest = null;
          _error = _why(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _why(Object e) =>
      e is StateError ? e.message : 'Could not join ($e)';

  void _start() {
    final host = _host!;
    host.start();
    _play(host);
  }

  void _play(RtsMatch match) {
    _inGame = true;
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => RtsGameScreen(mode: RtsMode.pvp, match: match),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final host = _host, guest = _guest;
    final Widget body;
    if (host != null) {
      final n = host.guests.value;
      body = Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        const Text('Share this code with your opponent',
            style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 8),
        SelectableText(host.code,
            key: const ValueKey<String>('match-code'),
            style: const TextStyle(
                fontSize: 48, letterSpacing: 12, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        Text(n == 0 ? 'Waiting for an opponent…' : 'Opponent joined',
            style: TextStyle(color: n == 0 ? Colors.grey : Colors.greenAccent)),
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey<String>('start-match'),
          onPressed: n == 0 ? null : _start,
          child: const Text('Start match'),
        ),
      ]);
    } else if (guest != null) {
      body = const Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        CircularProgressIndicator(),
        SizedBox(height: 16),
        Text('Joined — waiting for the host to start…'),
      ]);
    } else {
      body = Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        FilledButton.icon(
          key: const ValueKey<String>('create-match'),
          onPressed: _busy ? null : _create,
          icon: const Icon(Icons.add),
          label: const Text('Create a match'),
        ),
        const SizedBox(height: 24),
        const Text('or join one', style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 8),
        Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          SizedBox(
            width: 140,
            child: TextField(
              key: const ValueKey<String>('join-code'),
              controller: _code,
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.characters,
              maxLength: 4,
              style: const TextStyle(fontSize: 24, letterSpacing: 6),
              decoration: const InputDecoration(
                  hintText: 'CODE', counterText: ''),
              onSubmitted: (_) => _join(),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            key: const ValueKey<String>('join-match'),
            onPressed: _busy ? null : _join,
            child: const Text('Join'),
          ),
        ]),
        const SizedBox(height: 32),
        SizedBox(
          width: 320,
          child: TextField(
            controller: _relay,
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              labelText: 'Relay server',
              isDense: true,
            ),
          ),
        ),
      ]);
    }
    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      appBar: AppBar(
        title: const Text('Live PvP'),
        backgroundColor: const Color(0xFF11161E),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            body,
            if (_busy && host == null && guest == null) ...<Widget>[
              const SizedBox(height: 16),
              const CircularProgressIndicator(),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 16),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFFFF8A80))),
            ],
          ]),
        ),
      ),
    );
  }
}
