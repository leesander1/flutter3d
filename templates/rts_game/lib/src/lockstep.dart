/// Live PvP over the RTS Game relay: deterministic lockstep.
///
/// One player's app hosts the match and paces it. Every tick the host sends
/// a `TURN` naming the commands that run on that tick (its own and the ones
/// guests sent it), then steps its own sim. Guests run the same deterministic
/// sim and step it turn by turn, so only commands cross the network — a turn
/// is a few bytes, where the whole game state is ~250 KB.
///
/// The full state goes out once when the match starts. Every
/// [RtsMatchHost.checkEvery] ticks the host also sends a checksum of its
/// state; a guest whose own checksum differs (a desync) asks for the state
/// again and carries on from it.
///
/// Wire messages (JSON, wrapped by the relay — see `relay/main.go`):
///   guest → host  `INPUT {data}` · `RESYNC`
///   host → guest  `START {you}` · `STATE {state}` · `TURN {t, c, h?}`
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'net.dart';
import 'sim.dart';
import 'simulation.dart';

/// The relay the app connects to unless the player types another one.
/// Defaults to the public relay; point a build elsewhere with
/// `--dart-define=RTS_RELAY=ws://localhost:8787/ws` (or type it).
const String kDefaultRelay = String.fromEnvironment('RTS_RELAY',
    defaultValue: 'ws://localhost:8787/ws');

/// Opens a connection to [url] (the engine's WebSocket on web and native;
/// tests pass an in-memory one).
typedef RtsConnect = Future<f3d.NetworkTransport> Function(String url);

/// A real WebSocket to [url].
Future<f3d.NetworkTransport> rtsWsConnect(String url) =>
    f3d.WebSocketTransport.connect(url);

/// A live match as the game screen sees it, from either side.
abstract class RtsMatch {
  /// The simulation this device renders and steps.
  RtsSimulation get sim;

  /// This device's player id.
  int get me;

  /// Something the players should know ("Opponent left"), or null.
  ValueListenable<String?> get notice;

  /// Send a command (the same maps the action bus schedules locally).
  void submit(Map<String, dynamic> data);

  /// Advance one fixed tick (the engine's step).
  void step();

  /// Leave the match and close the connection.
  void close();
}

/// A checksum of the state the players can see diverge: every unit,
/// building and player's resources. Built from small integers with 30-bit
/// arithmetic so it comes out the same on native and on the web.
int rtsChecksum(RtsSimulation sim) {
  final w = sim.world;
  var h = sim.currentTick & 0x3fffffff;
  void mix(int v) => h = (h * 31 + v) & 0x3fffffff;
  for (final e in w.query<RtsUnit>()) {
    final u = w.componentOf<RtsUnit>(e)!;
    mix(e);
    mix(u.owner);
    mix(u.kind);
    mix(u.tileX ?? -1);
    mix(u.tileZ ?? -1);
    mix(u.hp.toInt());
  }
  for (final e in w.query<RtsBuilding>()) {
    final b = w.componentOf<RtsBuilding>(e)!;
    mix(e);
    mix(b.owner);
    mix(b.kind);
    mix(b.hp.toInt());
  }
  // Resources left on the map (trees felled, outcrops dug out).
  var stock = 0;
  for (final e in w.query<RtsTile>()) {
    final t = w.componentOf<RtsTile>(e)!;
    if (t.stock > 0) stock = (stock * 7 + t.x * 131 + t.z + t.stock) & 0x3fffffff;
  }
  mix(stock);
  for (final e in w.query<RtsPlayer>()) {
    final p = w.componentOf<RtsPlayer>(e)!;
    mix(p.id);
    mix(p.food.toInt());
    mix(p.wood.toInt());
    mix(p.stone.toInt());
    mix(p.gold.toInt());
    mix(p.population);
  }
  return h;
}

/// The hosting side: owns the room, seats guests and paces the ticks.
class RtsMatchHost implements RtsMatch {
  RtsMatchHost._(this._link, this.sim, this.maxGuests) {
    _sub = _link.incoming.listen(_onMessage);
    _downSub = _link.onDisconnected.listen((_) {
      _notice.value = 'Lost the connection to the relay';
    });
  }

  /// Open a room on the relay at [url]. Completes once the relay has given
  /// the room its code.
  static Future<RtsMatchHost> create(
    String url,
    RtsSimulation sim, {
    int maxGuests = 1,
    RtsConnect connect = rtsWsConnect,
  }) async {
    final link = await connect('$url?create=1');
    final host = RtsMatchHost._(link, sim, maxGuests);
    try {
      await host._room.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      host.close();
      rethrow;
    }
    return host;
  }

  /// Commands run this many ticks after they are sent, which hides the
  /// network delay on the host's own orders without holding anyone up.
  static const int delay = 3;

  /// Ticks between state checksums.
  static const int checkEvery = 40;

  final f3d.NetworkTransport _link;
  @override
  final RtsSimulation sim;
  final int maxGuests;
  late final StreamSubscription<String> _sub;
  late final StreamSubscription<void> _downSub;
  final Completer<String> _room = Completer<String>();
  final ValueNotifier<String?> _notice = ValueNotifier<String?>(null);

  /// Relay peer id -> player id.
  final Map<int, int> _seats = <int, int>{};

  /// Tick -> commands to run on it, as `[playerId, data]`.
  final Map<int, List<List<Object>>> _pending = <int, List<List<Object>>>{};
  List<int>? _check;
  bool _started = false;

  /// The 4-letter code guests type to join.
  late final String code;

  /// Fires whenever a guest joins or leaves.
  final ValueNotifier<int> guests = ValueNotifier<int>(0);

  bool get started => _started;

  @override
  int get me => 0;

  @override
  ValueListenable<String?> get notice => _notice;

  void _send(int to, Map<String, dynamic> msg) =>
      _link.send(jsonEncode(<String, dynamic>{'to': to, 'msg': msg}));

  void _onMessage(String raw) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['op']) {
      case 'ROOM':
        code = m['code'] as String;
        if (!_room.isCompleted) _room.complete(code);
      case 'ERROR':
        if (!_room.isCompleted) {
          _room.completeError(StateError(m['error'] as String? ?? 'relay error'));
        }
      case 'PEER':
        final peer = m['peer'] as int;
        if (_started || _seats.length >= maxGuests) {
          _send(peer, <String, dynamic>{
            'op': 'REFUSED',
            'why': _started ? 'that match has already started' : 'that match is full',
          });
          return;
        }
        _seats[peer] = _seats.length + 1;
        guests.value = _seats.length;
      case 'LEFT':
        if (_seats.remove(m['peer'] as int) != null) {
          guests.value = _seats.length;
          if (_started) _notice.value = 'Your opponent left the match';
        }
      case 'FROM':
        final peer = m['peer'] as int;
        final player = _seats[peer];
        final msg = m['msg'];
        if (player == null || msg is! Map<String, dynamic>) return;
        switch (msg['op']) {
          case 'INPUT':
            final data = msg['data'];
            if (_started && data is Map<String, dynamic>) _queue(player, data);
          case 'RESYNC':
            if (_started) _sendState(peer);
        }
    }
  }

  void _queue(int player, Map<String, dynamic> data) {
    _pending
        .putIfAbsent(sim.currentTick + delay, () => <List<Object>>[])
        .add(<Object>[player, data]);
  }

  void _sendState(int to) => _send(to, <String, dynamic>{
        'op': 'STATE',
        'state': encodeRtsState(sim),
      });

  /// Start the match: tell each guest its seat, then send the state.
  void start() {
    if (_started) return;
    _started = true;
    _seats.forEach((peer, player) {
      _send(peer, <String, dynamic>{'op': 'START', 'you': player});
    });
    _sendState(-1);
  }

  @override
  void submit(Map<String, dynamic> data) {
    if (_started) _queue(me, data);
  }

  @override
  void step() {
    if (!_started) return;
    final t = sim.currentTick + 1;
    final cmds = _pending.remove(t) ?? const <List<Object>>[];
    _send(-1, <String, dynamic>{
      'op': 'TURN',
      't': t,
      'c': cmds,
      if (_check != null) 'h': _check,
    });
    _check = null;
    for (final c in cmds) {
      sim.addCommandForTick(
          t,
          f3d.ScheduledCommand(
              tick: t, playerId: c[0] as int, data: c[1] as Map<String, dynamic>));
    }
    sim.step();
    if (t % checkEvery == 0) _check = <int>[t, rtsChecksum(sim)];
  }

  @override
  void close() {
    _sub.cancel();
    _downSub.cancel();
    _link.close();
  }
}

/// The joining side: follows the host's turns.
class RtsMatchGuest implements RtsMatch {
  RtsMatchGuest._(this._link, this.sim) {
    _sub = _link.incoming.listen(_onMessage);
    _downSub = _link.onDisconnected.listen((_) {
      _notice.value = 'Lost the connection to the relay';
      if (!_joined.isCompleted) {
        _joined.completeError(StateError('could not reach the relay'));
      }
    });
  }

  /// Join the match with [code] on the relay at [url]. Completes once the
  /// relay has let this device in (the host starts the match later; see
  /// [started]).
  static Future<RtsMatchGuest> join(
    String url,
    String code,
    RtsSimulation sim, {
    RtsConnect connect = rtsWsConnect,
  }) async {
    final room = code.trim().toUpperCase();
    final link = await connect('$url?room=${Uri.encodeQueryComponent(room)}');
    final guest = RtsMatchGuest._(link, sim);
    try {
      await guest._joined.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      guest.close();
      rethrow;
    }
    return guest;
  }

  /// At most this many turns are stepped in one engine tick when the guest
  /// has fallen behind the host.
  static const int maxCatchUp = 8;

  final f3d.NetworkTransport _link;
  @override
  final RtsSimulation sim;
  late final StreamSubscription<String> _sub;
  late final StreamSubscription<void> _downSub;
  final Completer<void> _joined = Completer<void>();
  final Completer<void> _ready = Completer<void>();
  final ValueNotifier<String?> _notice = ValueNotifier<String?>(null);

  /// Tick -> its turn message.
  final Map<int, Map<String, dynamic>> _turns = <int, Map<String, dynamic>>{};
  final Map<int, int> _checks = <int, int>{};
  bool _hasState = false;
  bool _resyncAsked = false;
  int _me = 1;

  /// Completes when the host has started the match and its state is here.
  Future<void> get started => _ready.future;

  /// How many times this guest has had to reload the host's state.
  int resyncs = 0;

  @override
  int get me => _me;

  @override
  ValueListenable<String?> get notice => _notice;

  void _onMessage(String raw) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['op']) {
      case 'JOINED':
        if (!_joined.isCompleted) _joined.complete();
      case 'ERROR' || 'REFUSED':
        final why = (m['error'] ?? m['why']) as String? ?? 'could not join';
        if (!_joined.isCompleted) {
          _joined.completeError(StateError(why));
        } else if (!_ready.isCompleted) {
          _ready.completeError(StateError(why));
        }
        _notice.value = why;
      case 'CLOSED':
        _notice.value = 'The host closed the match';
        if (!_ready.isCompleted) {
          _ready.completeError(StateError('the host closed the match'));
        }
      case 'START':
        _me = m['you'] as int;
      case 'STATE':
        decodeRtsState(sim, m['state'] as Map<String, dynamic>);
        _turns.removeWhere((t, _) => t <= sim.currentTick);
        _checks.clear();
        _hasState = true;
        _resyncAsked = false;
        if (!_ready.isCompleted) _ready.complete();
      case 'TURN':
        final t = m['t'] as int;
        if (!_hasState || t > sim.currentTick) _turns[t] = m;
    }
  }

  @override
  void submit(Map<String, dynamic> data) {
    _link.send(jsonEncode(<String, dynamic>{'op': 'INPUT', 'data': data}));
  }

  @override
  void step() {
    if (!_hasState) return;
    for (int n = 0; n < maxCatchUp; n++) {
      final t = sim.currentTick + 1;
      final turn = _turns.remove(t);
      if (turn == null) return;
      final h = turn['h'];
      if (h is List && h.length == 2) {
        final mine = _checks.remove(h[0] as int);
        if (mine != null && mine != h[1] && !_resyncAsked) {
          // Out of step with the host: fetch its state and carry on from it.
          _resyncAsked = true;
          resyncs++;
          _link.send(jsonEncode(<String, dynamic>{'op': 'RESYNC'}));
        }
      }
      for (final c in turn['c'] as List) {
        final cmd = c as List;
        sim.addCommandForTick(
            t,
            f3d.ScheduledCommand(
                tick: t,
                playerId: cmd[0] as int,
                data: cmd[1] as Map<String, dynamic>));
      }
      sim.step();
      if (t % RtsMatchHost.checkEvery == 0) _checks[t] = rtsChecksum(sim);
      // Step one turn per tick when keeping up; more when behind.
      if (_turns.length <= 2) return;
    }
  }

  @override
  void close() {
    _sub.cancel();
    _downSub.cancel();
    _link.close();
  }
}
