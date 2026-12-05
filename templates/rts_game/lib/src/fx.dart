/// RTS Game game-feel layer: purely visual state that rides on top of the
/// deterministic simulation.
///
/// [RtsFx] diffs the world once per rendered frame and turns what changed
/// into motion and particles:
///   * units glide between tiles with a walking bob instead of jumping,
///   * an attack is a short lunge toward the nearest enemy, a hit flashes the
///     victim red and floats a damage number,
///   * placing a building kicks up dust, construction puffs while it rises,
///     completion pops the model and throws gold sparkles,
///   * deaths and razed buildings leave a dust cloud and rubble.
/// It also emits [FxCue]s (sound cues) which the game screen plays.
///
/// Nothing here feeds back into the sim, so lockstep determinism is untouched.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';
import 'sim.dart';

/// A sound/feedback cue raised by [RtsFx]: [name] at tile (x, z) caused by
/// [owner]'s asset.
class FxCue {
  const FxCue(this.name, this.x, this.z, this.owner);
  final String name;
  final double x, z;
  final int owner;
}

/// Sound cue names emitted by [RtsFx] (and by the game screen).
abstract final class Sfx {
  static const place = 'place';
  static const hammer = 'hammer';
  static const complete = 'complete';
  static const train = 'train';
  static const clash = 'clash';
  static const bow = 'bow';
  static const catapult = 'catapult';
  static const hit = 'hit';
  static const death = 'death';
  static const thud = 'thud';
  static const collapse = 'collapse';
  static const research = 'research';
  static const click = 'click';
  static const victory = 'victory';
  static const defeat = 'defeat';
  static const all = <String>[
    place, hammer, complete, train, clash, bow, catapult, hit, death, thud,
    collapse, research, click, victory, defeat,
  ];
}

/// Where and how to draw a unit this frame.
class UnitPose {
  UnitPose(this.x, this.z, this.yaw, this.lift, this.flash);
  final double x, z, yaw, lift, flash;
}

class _UnitVis {
  _UnitVis(this.x, this.z, this.u);
  double x, z;
  RtsUnit u;
  int hp = 0, cooldown = 0, tx = 0, tz = 0, owner = 0;
  double phase = 0, moving = 0;
  double lunge = 0, ldx = 0, ldz = 0;
  double flash = 0;
  double yaw = 0;
  double work = 0; // seconds to the next tool swing
  bool seen = true;
}

class _BldVis {
  _BldVis(this.b);
  RtsBuilding b;
  int hp = 0, owner = 0, kind = 0, x = 0, z = 0;
  bool complete = false;
  double pop = 0, dust = 0, hammer = 0;
  bool seen = true;
}

class _Particle {
  _Particle(this.x, this.y, this.z, this.vx, this.vy, this.vz, this.life,
      this.color, this.size, this.kind,
      [this.text]);
  double x, y, z, vx, vy, vz, age = 0;
  final double life, size;
  final int color;
  final int kind; // 0 dust, 1 spark, 2 text, 3 rubble chunk
  final String? text;
  TextPainter? painter;
}

/// The visual effects state for one renderer (see the library doc).
class RtsFx {
  final Map<int, _UnitVis> _units = <int, _UnitVis>{};
  final Map<int, _BldVis> _blds = <int, _BldVis>{};
  final List<_Particle> _parts = <_Particle>[];
  final math.Random _rng = math.Random(7);
  final Map<int, RtsBuilding> _jobs = <int, RtsBuilding>{};
  double _time = -1;
  double _dt = 0;
  bool _primed = false;

  /// Cues raised since the last [takeCues].
  final List<FxCue> cues = <FxCue>[];

  /// Seconds the last frame advanced (0 for a static render).
  double get dt => _dt;

  /// Drain the pending sound cues.
  List<FxCue> takeCues() {
    final out = List<FxCue>.of(cues);
    cues.clear();
    return out;
  }

  int get particleCount => _parts.length;

  /// Tiles per second a unit walks, matched to the sim's step pace so the
  /// glide reaches each tile just as the next step starts.
  double get _walkSpeed {
    final secs = GameContent.ticksPerStep / 20.0;
    return 1.08 / secs;
  }

  /// Diff [world] against last frame at clock [time] (seconds).
  void begin(f3d.World world, double time) {
    _dt = _time < 0 ? 0 : (time - _time).clamp(0.0, 0.1);
    _time = time;
    for (final v in _units.values) {
      v.seen = false;
    }
    for (final v in _blds.values) {
      v.seen = false;
    }

    final enemies = <(double, double, int)>[];
    _jobs.clear();
    for (final e in rtsActors(world)) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null) {
        _jobs[e] = b;
        enemies.add((b.x + 0.5, b.z + 0.5, b.owner));
        _diffBuilding(e, b);
        continue;
      }
      final u = world.componentOf<RtsUnit>(e);
      if (u != null) {
        enemies.add(((u.tileX ?? 0) + 0.5, (u.tileZ ?? 0) + 0.5, u.owner));
      }
    }
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null) _diffUnit(e, u, enemies);
    }

    // Gone since last frame.
    _units.removeWhere((e, v) {
      if (v.seen) return false;
      if (_primed) {
        _burst(v.x, 0.25, v.z, 7, 0xFFB8A27E, 0.16, 0.7);
        _burst(v.x, 0.3, v.z, 4, 0xFF8A2A1E, 0.05, 0.5, kind: 1);
        _cue(Sfx.death, v.x, v.z, v.owner);
      }
      return true;
    });
    _blds.removeWhere((e, v) {
      if (v.seen) return false;
      if (_primed) {
        final cx = v.x + 0.5, cz = v.z + 0.5;
        _burst(cx, 0.4, cz, 16, 0xFFB9A58A, 0.3, 1.4, spread: 0.45);
        _burst(cx, 0.5, cz, 9, 0xFF8C7D6B, 0.07, 1.1, kind: 3, spread: 0.4);
        _cue(Sfx.collapse, cx, cz, v.owner);
      }
      return true;
    });

    // Advance particles.
    for (final p in _parts) {
      p.age += _dt;
      p.x += p.vx * _dt;
      p.y += p.vy * _dt;
      p.z += p.vz * _dt;
      switch (p.kind) {
        case 0: // dust: drifts up and slows
          p.vx *= 1 - 1.8 * _dt;
          p.vz *= 1 - 1.8 * _dt;
          p.vy *= 1 - 1.2 * _dt;
        case 1 || 3: // sparks and rubble fall
          p.vy -= 3.2 * _dt;
          if (p.y < 0.02) {
            p.y = 0.02;
            p.vy = -p.vy * 0.3;
            p.vx *= 0.6;
            p.vz *= 0.6;
          }
        default:
          break;
      }
    }
    _parts.removeWhere((p) => p.age >= p.life);
    _primed = true;
  }

  void _cue(String name, double x, double z, int owner) {
    if (!_primed) return;
    cues.add(FxCue(name, x, z, owner));
  }

  void _diffBuilding(int e, RtsBuilding b) {
    var v = _blds[e];
    final cx = b.x + 0.5, cz = b.z + 0.5;
    if (v == null || !identical(v.b, b)) {
      v = _BldVis(b)
        ..hp = b.hp
        ..complete = b.isComplete
        ..owner = b.owner
        ..kind = b.kind
        ..x = b.x
        ..z = b.z;
      _blds[e] = v;
      if (_primed && !b.isComplete) {
        _burst(cx, 0.05, cz, 10, 0xFFC9B48E, 0.22, 0.9, spread: 0.45);
        _cue(Sfx.place, cx, cz, b.owner);
      }
    }
    v.seen = true;
    v.owner = b.owner;
    if (!v.complete && b.isComplete) {
      v.pop = 1;
      _burst(cx, 0.6, cz, 18, 0xFFFFD66B, 0.05, 1.1, kind: 1, spread: 0.35,
          up: 1.6);
      _burst(cx, 0.05, cz, 6, 0xFFD7C7A3, 0.2, 0.8, spread: 0.45);
      _cue(Sfx.complete, cx, cz, b.owner);
    }
    if (!b.isComplete) {
      v.dust -= _dt;
      if (v.dust <= 0 && _dt > 0) {
        v.dust = 0.35 + _rng.nextDouble() * 0.3;
        _burst(b.x + 0.15 + _rng.nextDouble() * 0.7, 0.1,
            b.z + 0.15 + _rng.nextDouble() * 0.7, 2, 0xFFCDBB97, 0.13, 0.8);
      }
      v.hammer -= _dt;
      if (v.hammer <= 0 && _dt > 0) {
        v.hammer = 0.8 + _rng.nextDouble() * 0.5;
        _cue(Sfx.hammer, cx, cz, b.owner);
      }
    }
    if (b.hp < v.hp && b.isComplete) {
      _burst(cx, 0.5, cz, 5, 0xFFBFA987, 0.16, 0.7, spread: 0.4);
      _burst(cx, 0.6, cz, 3, 0xFF8E7D66, 0.05, 0.6, kind: 3, spread: 0.3);
      _cue(Sfx.thud, cx, cz, b.owner);
    }
    v.complete = b.isComplete;
    v.hp = b.hp;
    v.pop = math.max(0, v.pop - _dt / 0.5);
  }

  void _diffUnit(int e, RtsUnit u, List<(double, double, int)> others) {
    final tx = u.tileX ?? 0, tz = u.tileZ ?? 0;
    var v = _units[e];
    if (v == null || !identical(v.u, u)) {
      v = _UnitVis(tx + 0.5, tz + 0.5, u)
        ..hp = u.hp
        ..cooldown = u.attackCooldown
        ..tx = tx
        ..tz = tz
        ..yaw = 0.5 + (e % 5) * 0.2;
      _units[e] = v;
      if (_primed) {
        _burst(tx + 0.5, 0.05, tz + 0.5, 6, 0xFFD8C8A2, 0.15, 0.7);
        _cue(Sfx.train, tx + 0.5, tz + 0.5, u.owner);
      }
    }
    v.seen = true;
    v.owner = u.owner;
    if (u.attackCooldown > v.cooldown) {
      // Just struck: lunge at the nearest enemy.
      double best = 9, bx = 0, bz = 1;
      for (final (ox, oz, ow) in others) {
        if (ow == u.owner) continue;
        final dx = ox - v.x, dz = oz - v.z;
        final d = dx * dx + dz * dz;
        if (d < best && d > 1e-4) {
          best = d;
          bx = dx;
          bz = dz;
        }
      }
      final len = math.sqrt(bx * bx + bz * bz);
      v.ldx = bx / len;
      v.ldz = bz / len;
      v.lunge = 1;
      v.yaw = math.atan2(v.ldx, v.ldz);
      _cue(
          u.kind == UnitKind.archer
              ? Sfx.bow
              : (u.kind == UnitKind.catapult ? Sfx.catapult : Sfx.clash),
          v.x,
          v.z,
          u.owner);
    }
    if (u.hp < v.hp) {
      v.flash = 1;
      final dmg = v.hp - u.hp;
      _parts.add(_Particle(v.x, 0.95, v.z, 0, 0.55, 0, 0.9, 0xFFFF5A44, 0.0, 2,
          '-$dmg'));
      _burst(v.x, 0.45, v.z, 4, 0xFFFFE08A, 0.035, 0.35, kind: 1, up: 1.0);
      _cue(Sfx.hit, v.x, v.z, u.owner);
    }
    // A villager on site swings its tool at what it works: the tree or
    // outcrop a woodcutter or miner harvests, else the building itself.
    final job = u.job == null ? null : _jobs[u.job];
    final wx = u.srcX ?? job?.x, wz = u.srcZ ?? job?.z;
    if (job != null &&
        wx != null &&
        wz != null &&
        u.destX == null &&
        (wx - tx).abs() <= 1 &&
        (wz - tz).abs() <= 1) {
      v.work -= _dt;
      if (v.work <= 0 && _dt > 0) {
        v.work = 0.75 + _rng.nextDouble() * 0.2;
        final dx = wx + 0.5 - v.x, dz = wz + 0.5 - v.z;
        final len = math.sqrt(dx * dx + dz * dz);
        if (len > 1e-3) {
          v.ldx = dx / len * 0.6;
          v.ldz = dz / len * 0.6;
          v.yaw = math.atan2(dx, dz);
        }
        v.lunge = 1;
        _burst(v.x + v.ldx * 0.5, 0.2, v.z + v.ldz * 0.5, 2,
            u.srcX != null ? _harvestChip(job) : _chipColor(job),
            0.04, 0.45, kind: 1, up: 0.9);
      }
    } else {
      v.work = 0;
    }
    v.hp = u.hp;
    v.cooldown = u.attackCooldown;
    v.tx = tx;
    v.tz = tz;
    v.lunge = math.max(0, v.lunge - _dt / 0.3);
    v.flash = math.max(0, v.flash - _dt / 0.3);
  }

  /// Colour of the chips a woodcutter or miner knocks off the tree or
  /// outcrop it harvests for [b].
  static int _harvestChip(RtsBuilding b) =>
      switch (GameContent.sourceOf(b.kind)) {
        TerrainType.forest => 0xFFC8955A, // wood chips
        TerrainType.ore => 0xFFB98A5E,
        TerrainType.marble => 0xFFF1EEE6,
        _ => 0xFFA9A9A3, // stone
      };

  /// Colour of the chips a villager knocks off [b] while working it.
  static int _chipColor(RtsBuilding b) {
    if (!b.isComplete) return 0xFFD9C49A; // fresh timber and plaster
    return switch (GameContent.building(b.kind)?.production) {
      RtsResource.wood => 0xFFB07A44,
      RtsResource.stone => 0xFFA9A9A3,
      RtsResource.marble => 0xFFF1EEE6,
      RtsResource.gold => 0xFFFFD45A,
      _ => 0xFF9BB45A, // food: chaff from the field
    };
  }

  /// The visual pose of unit entity [e] whose sim target spot is (tx, tz).
  /// Called by the renderer after [begin].
  UnitPose pose(int e, double tx, double tz) {
    final v = _units[e];
    if (v == null) return UnitPose(tx, tz, 0, 0, 0);
    final dx = tx - v.x, dz = tz - v.z;
    final d = math.sqrt(dx * dx + dz * dz);
    if (_dt == 0 || d > 3.0) {
      // A static render, or a jump too far to walk (load, teleport): snap.
      v.x = tx;
      v.z = tz;
      v.moving = 0;
    } else if (d > 1e-3) {
      final step = _walkSpeed * _dt;
      if (step >= d) {
        v.x = tx;
        v.z = tz;
      } else {
        v.x += dx / d * step;
        v.z += dz / d * step;
      }
      if (d > 0.08) {
        v.yaw = math.atan2(dx, dz);
        v.moving = 1;
      }
    } else {
      v.moving = math.max(0, v.moving - _dt * 6);
    }
    if (v.moving > 0) {
      v.phase += _dt * 13;
    } else {
      v.phase = 0;
    }
    final l = math.sin(v.lunge * math.pi) * 0.2;
    // Snap facing to 16 directions so the picture cache stays bounded.
    const step16 = math.pi / 8;
    final yaw = (v.yaw / step16).round() * step16;
    final lift = v.moving * (math.sin(v.phase).abs() * 0.05) +
        math.sin(v.lunge * math.pi) * 0.04;
    return UnitPose(v.x + v.ldx * l, v.z + v.ldz * l, yaw, lift, v.flash);
  }

  /// Visual position of unit [e] (for health bars), or null when unknown.
  (double, double)? unitAt(int e) {
    final v = _units[e];
    return v == null ? null : (v.x, v.z);
  }

  /// Scale bounce for building entity [e] just after it completes.
  double buildingPop(int e) {
    final p = _blds[e]?.pop ?? 0;
    if (p <= 0) return 1;
    return 1 + math.sin((1 - p) * math.pi) * 0.09;
  }

  void _burst(double x, double y, double z, int n, int color, double size,
      double life,
      {int kind = 0, double spread = 0.25, double up = 0.45}) {
    if (_dt == 0 && _primed == false) return;
    for (int i = 0; i < n; i++) {
      final a = _rng.nextDouble() * math.pi * 2;
      final r = _rng.nextDouble();
      final sp = kind == 0 ? 0.35 : 1.1;
      _parts.add(_Particle(
        x + math.cos(a) * spread * r * 0.6,
        y,
        z + math.sin(a) * spread * r * 0.6,
        math.cos(a) * sp * (0.4 + r),
        up * (0.5 + _rng.nextDouble()),
        math.sin(a) * sp * (0.4 + r),
        life * (0.7 + _rng.nextDouble() * 0.6),
        color,
        size * (0.7 + _rng.nextDouble() * 0.6),
        kind,
      ));
    }
  }

  /// Draw the particles. [project] maps a world point to screen space and
  /// [tile] is the on-screen width of one tile; particles where [hidden] says
  /// so (fog of war) are skipped.
  void paint(ui.Canvas canvas, Offset Function(double, double, double) project,
      double tile, {bool Function(double x, double z)? hidden}) {
    if (_parts.isEmpty) return;
    final paint = ui.Paint();
    for (final p in _parts) {
      if (hidden != null && hidden(p.x, p.z)) continue;
      final t = p.age / p.life;
      final o = project(p.x, p.y, p.z);
      switch (p.kind) {
        case 0:
          final a = (1 - t) * 0.55;
          paint.color = Color(p.color).withValues(alpha: a);
          canvas.drawCircle(o, p.size * tile * (0.6 + t * 0.9), paint);
        case 1:
          paint.color = Color(p.color).withValues(alpha: 1 - t * t);
          canvas.drawCircle(o, math.max(1.0, p.size * tile * 0.5), paint);
        case 3:
          paint.color = Color(p.color).withValues(alpha: 1 - t * t * t);
          final s = math.max(1.5, p.size * tile * 0.5);
          canvas.drawRect(Rect.fromCenter(center: o, width: s, height: s), paint);
        case 2:
          p.painter ??= TextPainter(
            text: TextSpan(
              text: p.text,
              style: TextStyle(
                color: Color(p.color),
                fontSize: math.max(10.0, tile * 0.3),
                fontWeight: FontWeight.w700,
                shadows: const <Shadow>[
                  Shadow(color: Color(0xCC000000), blurRadius: 2),
                ],
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          final tp = p.painter!;
          canvas.saveLayer(
              null, ui.Paint()..color = Color.fromRGBO(0, 0, 0, 1 - t * t));
          tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
          canvas.restore();
      }
    }
  }
}
