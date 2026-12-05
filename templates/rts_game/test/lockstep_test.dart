/// Live PvP lockstep: a host and a guest over an in-memory stand-in for the
/// Go relay (same wire protocol as `relay/main.go`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:flutter_test/flutter_test.dart';
import 'package:rts_game/src/commands.dart';
import 'package:rts_game/src/content.dart';
import 'package:rts_game/src/game.dart';
import 'package:rts_game/src/lockstep.dart';
import 'package:rts_game/src/net.dart';
import 'package:rts_game/src/pvp_screen.dart';
import 'package:rts_game/src/sim.dart';

class _End implements f3d.NetworkTransport {
  _End(this.onSend);
  final void Function(String) onSend;
  final StreamController<String> _in = StreamController<String>.broadcast();
  final StreamController<void> _down = StreamController<void>.broadcast();
  void deliver(String m) => _in.add(m);
  @override
  Stream<String> get incoming => _in.stream;
  @override
  Stream<void> get onDisconnected => _down.stream;
  @override
  void send(String message) => onSend(message);
  @override
  Future<void> reconnect() async {}
  @override
  void close() {}
}

/// One room's worth of the relay: forwards like the Go server does.
class _Relay {
  _End? host;
  final Map<int, _End> guests = <int, _End>{};
  int bytesToGuests = 0;

  Future<f3d.NetworkTransport> connect(String url) async {
    final q = Uri.parse(url).queryParameters;
    if (q.containsKey('create')) {
      host = _End((raw) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final msg = jsonEncode(m['msg']);
        final to = m['to'] as int;
        for (final e in guests.entries) {
          if (to < 0 || to == e.key) {
            bytesToGuests += msg.length;
            e.value.deliver(msg);
          }
        }
      });
      Timer.run(
          () => host!.deliver(jsonEncode({'op': 'ROOM', 'code': 'ABCD'})));
      return host!;
    }
    final id = guests.length + 1;
    late final _End g;
    g = _End((raw) => host!.deliver('{"op":"FROM","peer":$id,"msg":$raw}'));
    if (q['room'] != 'ABCD') {
      Timer.run(() => g.deliver(
          jsonEncode({'op': 'ERROR', 'error': 'no match with code ${q['room']}'})));
      return g;
    }
    guests[id] = g;
    Timer.run(() {
      g.deliver(jsonEncode({'op': 'JOINED', 'peer': id}));
      host!.deliver(jsonEncode({'op': 'PEER', 'peer': id}));
    });
    return g;
  }
}

int? _townCenter(RtsMatch m, int owner) {
  for (final e in m.sim.world.query<RtsBuilding>()) {
    final b = m.sim.world.componentOf<RtsBuilding>(e)!;
    if (b.owner == owner && b.kind == BuildingKind.townCenter) return e;
  }
  return null;
}

void main() {
  setUp(() {
    GameContent.villagerWork = true;
    GameContent.ticksPerStep = 6;
    GameContent.buildTimeScale = 6;
  });
  tearDown(() {
    GameContent.villagerWork = false;
    GameContent.ticksPerStep = 1;
    GameContent.buildTimeScale = 1;
  });

  Future<(RtsMatchHost, RtsMatchGuest, _Relay)> startMatch() async {
    final relay = _Relay();
    final host = await RtsMatchHost.create(
        'ws://relay/ws', buildSimulation(RtsMode.pvp),
        connect: relay.connect);
    expect(host.code, 'ABCD');
    final guest = await RtsMatchGuest.join(
        'ws://relay/ws', 'abcd', buildSimulation(RtsMode.pvp),
        connect: relay.connect);
    await pumpEventQueue();
    expect(host.guests.value, 1);
    host.start();
    await guest.started;
    return (host, guest, relay);
  }

  Future<void> play(RtsMatchHost host, RtsMatchGuest guest, int ticks) async {
    for (int i = 0; i < ticks; i++) {
      host.step();
      await pumpEventQueue(times: 2);
      guest.step();
    }
  }

  test('a wrong code is refused', () async {
    final relay = _Relay();
    await RtsMatchHost.create('ws://relay/ws', buildSimulation(RtsMode.pvp),
        connect: relay.connect);
    expect(
        RtsMatchGuest.join('ws://relay/ws', 'ZZZZ', buildSimulation(RtsMode.pvp),
            connect: relay.connect),
        throwsA(isA<StateError>()));
  });

  test('host and guest play the same game, each as their own player', () async {
    final (host, guest, relay) = await startMatch();
    expect(host.me, 0);
    expect(guest.me, 1);
    expect(guest.sim.currentTick, host.sim.currentTick);

    // Each side orders its own villager somewhere; the guest's order goes
    // through the host, and the guest cannot move the host's units.
    int villagerOf(int owner) => host.sim.world.query<RtsUnit>().firstWhere(
        (e) => host.sim.world.componentOf<RtsUnit>(e)!.owner == owner &&
            host.sim.world.componentOf<RtsUnit>(e)!.kind == UnitKind.villager);
    final mine = villagerOf(0), theirs = villagerOf(1);
    host.submit({'type': Cmd.moveUnit, 'unitId': mine, 'x': 20, 'z': 40});
    guest.submit({'type': Cmd.moveUnit, 'unitId': theirs, 'x': 44, 'z': 40});
    guest.submit({'type': Cmd.moveUnit, 'unitId': mine, 'x': 0, 'z': 0});
    final before = relay.bytesToGuests;
    await play(host, guest, 400);

    expect(guest.sim.currentTick, host.sim.currentTick);
    expect(rtsChecksum(guest.sim), rtsChecksum(host.sim));
    expect(guest.resyncs, 0);
    final hm = host.sim.world.componentOf<RtsUnit>(mine)!;
    final ht = host.sim.world.componentOf<RtsUnit>(theirs)!;
    expect((hm.tileX, hm.tileZ), (20, 40));
    expect((ht.tileX, ht.tileZ), (44, 40));
    expect(_townCenter(guest, 1), isNotNull);
    // Only commands cross the wire once the match is running.
    expect((relay.bytesToGuests - before) / 400, lessThan(200));
  });

  test('a guest that drifts out of step reloads the host state', () async {
    final (host, guest, _) = await startMatch();
    await play(host, guest, 20);
    // Corrupt the guest's copy.
    for (final e in guest.sim.world.query<RtsPlayer>()) {
      guest.sim.world.componentOf<RtsPlayer>(e)!.food += 500;
    }
    await play(host, guest, 3 * RtsMatchHost.checkEvery);
    expect(guest.resyncs, 1);
    expect(rtsChecksum(guest.sim), rtsChecksum(host.sim));
  });

  testWidgets('the PvP screen creates a match and shows its code',
      (WidgetTester tester) async {
    final relay = _Relay();
    await tester.pumpWidget(
        MaterialApp(home: RtsPvpScreen(connect: relay.connect)));
    await tester.tap(find.byKey(const ValueKey<String>('create-match')));
    // The stand-in relay answers on the test's (fake) clock.
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text('ABCD'), findsOneWidget);
    expect(find.text('Waiting for an opponent…'), findsOneWidget);

    // An opponent joins: the host can start.
    unawaited(RtsMatchGuest.join(
        'ws://relay/ws', 'ABCD', buildSimulation(RtsMode.pvp),
        connect: relay.connect));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text('Opponent joined'), findsOneWidget);
  });
}
