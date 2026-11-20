/// Frame-time probe for tuning the renderer, off unless the page URL has
/// `?perf` (web) or [RtsPerf.enabled] is set.
///
/// Each frame the renderer reports how long its stages took ([lap]); every
/// [_every] frames the averages are printed (the browser console on web),
/// next to Flutter's own build and raster times for the same frames.
library;


import 'package:flutter/scheduler.dart';

class RtsPerf {
  RtsPerf._();

  /// Whether timing is on.
  static bool enabled = Uri.base.queryParameters.containsKey('perf');

  static const int _every = 30;
  static final Stopwatch _sw = Stopwatch();
  static final Map<String, double> _sum = <String, double>{};
  static int _frames = 0;
  static double _build = 0, _raster = 0;
  static int _timed = 0;
  static bool _hooked = false;

  /// Start timing a frame.
  static void start() {
    if (!enabled) return;
    if (!_hooked) {
      _hooked = true;
      SchedulerBinding.instance.addTimingsCallback(_timings);
    }
    _sw
      ..reset()
      ..start();
  }

  /// Close stage [name]: the time since the last lap (or [start]).
  static void lap(String name) {
    if (!enabled) return;
    final ms = _sw.elapsedMicroseconds / 1000.0;
    _sum[name] = (_sum[name] ?? 0) + ms;
    _sw
      ..reset()
      ..start();
  }

  /// Add [ms] spent stepping the simulation (timed by the caller).
  static void sim(double ms) {
    if (!enabled) return;
    _sum['sim'] = (_sum['sim'] ?? 0) + ms;
  }

  /// Finish a frame; prints the averages every few frames.
  static void end() {
    if (!enabled) return;
    _frames++;
    if (_frames < _every) return;
    final total = _sum.values.fold<double>(0, (a, b) => a + b) / _frames;
    final parts = _sum.entries
        .map((e) => '${e.key} ${(e.value / _frames).toStringAsFixed(1)}')
        .join(' · ');
    final fl = _timed == 0
        ? ''
        : ' | flutter build ${(_build / _timed).toStringAsFixed(1)} '
            'raster ${(_raster / _timed).toStringAsFixed(1)}';
    // ignore: avoid_print
    print('[perf] paint ${total.toStringAsFixed(1)} ms = $parts$fl');
    _sum.clear();
    _frames = 0;
    _build = _raster = 0;
    _timed = 0;
  }

  static void _timings(List<FrameTiming> ts) {
    for (final t in ts) {
      _build += t.buildDuration.inMicroseconds / 1000.0;
      _raster += t.rasterDuration.inMicroseconds / 1000.0;
      _timed++;
    }
  }
}
