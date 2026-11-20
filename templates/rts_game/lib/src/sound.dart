/// RTS Game sound effects: plays the cues raised by [RtsFx] (and the game
/// screen) from `assets/sfx/<name>.wav`.
///
/// The `.wav` files are generated from code by the shared `sfxgen` tool
/// `go run . -all -dir <rts_game>/assets/sfx` from that folder.
///
/// Playback is off unless [RtsSound.enabled] is set, which the app does in
/// `main()`, so widget tests never touch the audio plugin.
library;

import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

import 'fx.dart';

class RtsSound {
  RtsSound._();

  /// The shared instance.
  static final RtsSound instance = RtsSound._();

  /// Global switch: the app turns sound on at startup; tests leave it off.
  static bool enabled = false;

  /// Player-facing mute toggle (the HUD speaker button).
  bool muted = false;

  final Map<String, AudioPool> _pools = <String, AudioPool>{};
  final Map<String, int> _lastMs = <String, int>{};
  final Stopwatch _clock = Stopwatch()..start();
  bool _loading = false;

  // Base volume per cue, so the frequent ones (hammering, hits) sit under the
  // rare ones (completion, fanfares).
  static const Map<String, double> _volume = <String, double>{
    Sfx.hammer: 0.35,
    Sfx.hit: 0.45,
    Sfx.clash: 0.4,
    Sfx.bow: 0.45,
    Sfx.place: 0.6,
    Sfx.click: 0.5,
    Sfx.thud: 0.55,
    Sfx.death: 0.5,
  };

  // Shortest gap between two plays of the same cue, so a big battle doesn't
  // stack thirty clashes into one burst of noise.
  static const Map<String, int> _gapMs = <String, int>{
    Sfx.hammer: 220,
    Sfx.hit: 90,
    Sfx.clash: 110,
    Sfx.bow: 120,
    Sfx.thud: 160,
    Sfx.death: 150,
    Sfx.collapse: 400,
  };

  /// Preload every cue (safe to call more than once).
  Future<void> load() async {
    if (!enabled || _loading) return;
    _loading = true;
    for (final name in Sfx.all) {
      try {
        _pools[name] = await AudioPool.createFromAsset(
          path: 'sfx/$name.wav',
          maxPlayers: 4,
        );
      } catch (_) {
        // A missing or unsupported asset just stays silent.
      }
    }
  }

  /// Play cue [name], scaled by [gain] (0..1).
  void play(String name, {double gain = 1}) {
    if (!enabled || muted) return;
    final pool = _pools[name];
    if (pool == null) return;
    final now = _clock.elapsedMilliseconds;
    final last = _lastMs[name];
    if (last != null && now - last < (_gapMs[name] ?? 60)) return;
    _lastMs[name] = now;
    final v = ((_volume[name] ?? 0.8) * gain).clamp(0.0, 1.0);
    unawaited(pool.start(volume: v).then((_) {}, onError: (_) {}));
  }
}
