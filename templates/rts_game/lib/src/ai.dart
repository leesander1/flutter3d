/// RTS Game AI opponent — deterministic scripted + heuristic opponent.
///
/// The AI drives the *same* [f3d.ScheduledCommand] queue as a human: every
/// action it emits is scheduled at a future deterministic tick and executed by
/// [f3d.LockstepSimulation.onCommand] on all clients. Decisions are seeded so
/// identical seeds reproduce identical AI play across io/web/stub — no
/// platform float drift, no wall-clock input.
library;

import 'dart:math' as math;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'content.dart';
import 'fog.dart';
import 'sim.dart';
import 'commands.dart';

/// A deterministic seeded PRNG (xorshift32). Pure integer math so every
/// client + the authoritative server derive identical decisions.
class SeededRandom {
  SeededRandom(this._seed);
  int _seed;

  /// The current internal seed (for save/load determinism).
  int get seed => _seed;

  /// Restore the internal seed after a load so future draws replay exactly.
  void restoreSeed(int seed) {
    _seed = seed;
  }

  /// Next deterministic integer in [0, max).
  ///
  /// 32-bit xorshift: every intermediate fits in 32 bits, so native builds
  /// and web builds (where integers are JavaScript doubles) draw the exact
  /// same sequence.
  int nextInt(int max) {
    int x = _seed & 0xFFFFFFFF;
    if (x == 0) x = 0x9E3779B9;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    _seed = x & 0xFFFFFFFF;
    return _seed % max;
  }
}

  /// A single AI opponent seat. Owns its seed, its build queue, and its units.
  class RtsAI {
    RtsAI({
      required this.playerId,
      required this.seed,
      this.aggression = 0.5,
      this.attackAfterTick = 0,
      this.minWave = 1,
      this.fogGridSize = 0,
    }) : _rng = SeededRandom(seed);

    /// When > 0 the AI plays under fog of war on a map this many tiles wide:
    /// it only targets enemy buildings it has seen, only reacts to enemy units
    /// in sight, and scouts to find you. 0 = it sees everything (rules tests).
    final int fogGridSize;

    /// What this AI has seen (null when [fogGridSize] is 0).
    late final RtsFog? _fog = fogGridSize > 0
        ? RtsFog(viewer: playerId, gridSize: fogGridSize)
        : null;

    bool _knows(RtsBuilding b) {
      final f = _fog;
      return f == null ||
          f.isVisible(b.x, b.z) ||
          f.remembered.containsKey(b.x * fogGridSize + b.z);
    }

    bool _sees(RtsUnit u) =>
        _fog == null || _fog.isVisible(u.tileX ?? 0, u.tileZ ?? 0);

    /// Earliest tick the army may march on the enemy (it still defends home
    /// before then). 0 = from the start.
    final int attackAfterTick;

    /// Land soldiers the army gathers before it marches; it falls back home to
    /// regroup when a wave is cut below half of this.
    final int minWave;

    /// Whether an attack wave is under way.
    bool _waveOn = false;

    final int playerId;
    final int seed;
    final double aggression; // 0..1; higher = trains more military earlier

    final SeededRandom _rng;
    final List<int> _buildQueue = <int>[];
    int _buildCursor = 0;
    int _nextDecideTick = 10;

    /// Serializable snapshot of this seat's deterministic mutable state, so
    /// save/load resumes AI decisions identically (the RNG has already drawn,
    /// the build cursor has advanced).
    Map<String, dynamic> snapshot() => <String, dynamic>{
      'playerId': playerId,
      'seed': seed,
      'aggression': aggression,
      'rngSeed': _rng.seed,
      'buildQueue': List<int>.from(_buildQueue),
      'buildCursor': _buildCursor,
      'nextDecideTick': _nextDecideTick,
      'waveOn': _waveOn,
      if (_fog != null) 'fog': _fog.toJson(),
    };

    /// Restore this seat's mutable state from a [snapshot] (used after load).
    void restore(Map<String, dynamic> snap) {
      _rng.restoreSeed(snap['rngSeed'] as int);
      _buildQueue
        ..clear()
        ..addAll((snap['buildQueue'] as List).cast<int>());
      _buildCursor = snap['buildCursor'] as int;
      _nextDecideTick = snap['nextDecideTick'] as int;
      _waveOn = snap['waveOn'] as bool? ?? false;
      final fog = snap['fog'];
      if (_fog != null && fog is Map) _fog.restore(fog.cast<String, dynamic>());
    }

  /// Schedule a batch of AI actions for [playerId] at [tick].
  List<f3d.ScheduledCommand> decide(f3d.World world, int tick) {
    if (tick < _nextDecideTick) return const <f3d.ScheduledCommand>[];
    _nextDecideTick = tick + 20;
    _fog?.update(world);

    final player = _player(world, playerId);
    final out = <f3d.ScheduledCommand>[];
    if (player == null) return out;

    // --- Economy script: fill the build queue the first time. ---
    if (_buildQueue.isEmpty) {
      // Raw materials first: every later building costs wood, so a lumber
      // camp has to exist before the starting stock is spent, then stone and
      // gold, and only then food and housing.
      _buildQueue.addAll(<int>[
        BuildingKind.lumberCamp,
        BuildingKind.quarry,
        BuildingKind.mine,
        BuildingKind.farm,
        BuildingKind.house,
        BuildingKind.academy,
        BuildingKind.barracks,
      ]);
    }
    // --- Defense: once the barracks is queued, the AI also raises a wall so
    // it has a defensive structure to shelter behind (M23 uses M22's Wall),
    // funded by the quarry's stone income. A gate follows so the walled
    // perimeter still has a way through for the AI's own army (M33).
    if (_buildQueue.length == 7 && !_buildQueue.contains(BuildingKind.wall)) {
      _buildQueue.add(BuildingKind.wall);
    }
    if (_buildQueue.length == 8 && !_buildQueue.contains(BuildingKind.gate)) {
      _buildQueue.add(BuildingKind.gate);
    }
    // --- Siege: once the wall + gate are queued, a high-aggression AI also
    // raises a Siege Workshop so it can build catapults to breach enemy walls.
    // The mine funds tier-4 research (gold 80) and the catapult (gold 20).
    if (_buildQueue.length == 9 &&
        !_buildQueue.contains(BuildingKind.siegeWorkshop) &&
        aggression >= 0.6) {
      _buildQueue.add(BuildingKind.siegeWorkshop);
    }
    // --- Marble (M36): once the defense + siege line is queued, add a Marble
    // Quarry so the AI can afford the tier-5 Marble Wonders research (marble
    // 60). The quarry's marble income funds the late-game research sink after
    // the military line (tiers 3-4) completes.
    // (A cautious AI skips the Siege Workshop, so this keys off the gate
    // being queued, not an exact queue length.)
    if (_buildQueue.contains(BuildingKind.gate) &&
        (aggression < 0.6 || _buildQueue.contains(BuildingKind.siegeWorkshop)) &&
        !_buildQueue.contains(BuildingKind.marbleQuarry)) {
      _buildQueue.add(BuildingKind.marbleQuarry);
    }
    // --- Naval (M43): once the land economy + defense + research line is
    // queued, raise a Dock so the AI can train Triremes to sail along the
    // coast. A Dock needs no research gate.
    if (_buildQueue.contains(BuildingKind.marbleQuarry) &&
        _buildQueue.last == BuildingKind.marbleQuarry &&
        !_buildQueue.contains(BuildingKind.dock)) {
      _buildQueue.add(BuildingKind.dock);
    }

    // --- Gold balance: walls, gates and towers charge gold upkeep every
    // interval. Whenever upkeep would eat (nearly) all the mines' output, dig
    // another mine before anything else, or the treasury sits at zero and
    // research and the army both stall.
    // With villager work on, a producer yields per worker: count what is
    // actually worked, and add a building only once the existing ones are
    // fully staffed (more villagers fill free slots on their own).
    final crewed = GameContent.villagerWork;
    int goldIn = 0, goldOut = 0, mines = 0, foodIn = 0, farms = 0;
    var freeMine = false, freeFarm = false;
    // Harvesters per kind, and how many still have something in reach.
    final harvesters = <int, int>{}, live = <int, int>{};
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || b.owner != playerId) continue;
      final def = GameContent.building(b.kind);
      if (def == null) continue;
      if (GameContent.sourceOf(b.kind) != null) {
        harvesters[b.kind] = (harvesters[b.kind] ?? 0) + 1;
        if (!b.isComplete || !b.exhausted) {
          live[b.kind] = (live[b.kind] ?? 0) + 1;
        }
      }
      final hands = crewed ? math.min(b.crew, def.workers) : 1;
      final open = crewed &&
          !(b.isComplete && b.exhausted) &&
          (!b.isComplete || b.crew < def.workers);
      if (b.kind == BuildingKind.mine) {
        mines++;
        if (open) freeMine = true;
      }
      if (def.production == RtsResource.gold) goldIn += def.rate * hands;
      if (b.kind == BuildingKind.farm) {
        farms++;
        foodIn += def.rate * hands;
        if (open) freeFarm = true;
      }
      goldOut += def.upkeep;
    }
    final foodNeed = crewed
        ? (player.population + 2) ~/ RtsPopulationSystem.mealIntervals
        : player.population + 3;
    final mineDef = GameContent.building(BuildingKind.mine);
    if (mineDef != null &&
        mines > 0 &&
        mines < 5 &&
        !freeMine &&
        goldIn - goldOut < 2 &&
        player.canAfford(mineDef.cost)) {
      final spot = crewed
          ? _resourceSpot(world, playerId, TerrainType.ore)
          : _freeSpot(world, playerId);
      if (spot != null) {
        final (x, z) = spot;
        out.add(placeBuildingCmd(
          playerId: playerId,
          tick: tick + 2,
          kind: BuildingKind.mine,
          x: x,
          z: z,
        ));
        return out;
      }
    }

    // --- Depletion: once every camp, quarry or mine of a kind has used up
    // what was in reach, put a new one by the nearest resource left.
    if (crewed) {
      for (final MapEntry(key: kind, value: n) in harvesters.entries) {
        if (n >= 6 || (live[kind] ?? 0) > 0) continue;
        final def = GameContent.building(kind)!;
        if (!player.canAfford(def.cost)) continue;
        final spot =
            _resourceSpot(world, playerId, GameContent.sourceOf(kind)!);
        if (spot == null) continue;
        final (x, z) = spot;
        out.add(placeBuildingCmd(
            playerId: playerId, tick: tick + 2, kind: kind, x: x, z: z));
        return out;
      }
    }

    // --- Food balance: every citizen (each trained unit is one) eats a food
    // per interval, so add farms as the army grows instead of starving.
    final farmDef = GameContent.building(BuildingKind.farm);
    if (farmDef != null &&
        farms > 0 &&
        farms < 6 &&
        !freeFarm &&
        (!crewed || _buildCursor >= 1) &&
        foodIn < foodNeed &&
        player.canAfford(farmDef.cost)) {
      final spot = _freeSpot(world, playerId);
      if (spot != null) {
        final (x, z) = spot;
        out.add(placeBuildingCmd(
          playerId: playerId,
          tick: tick + 2,
          kind: BuildingKind.farm,
          x: x,
          z: z,
        ));
        return out;
      }
    }

    // --- Villagers: with villager work on, nothing is built or produced
    // without them, so keep enough to staff every work slot (plus one spare
    // for new construction), before spending on anything else.
    if (GameContent.villagerWork) {
      var villagers = 0, slots = 0;
      RtsBuilding? tc;
      for (final e in rtsActors(world)) {
        final u = world.componentOf<RtsUnit>(e);
        if (u != null && u.owner == playerId && u.kind == UnitKind.villager) {
          villagers++;
          continue;
        }
        final b = world.componentOf<RtsBuilding>(e);
        if (b == null || b.owner != playerId || !b.isComplete) continue;
        if (b.kind == BuildingKind.townCenter) tc ??= b;
        slots += GameContent.building(b.kind)?.workers ?? 0;
      }
      final villager = GameContent.unit(UnitKind.villager)!;
      if (tc != null &&
          villagers < math.min(slots + 1, 16) &&
          player.population < player.populationCap &&
          player.canAfford(villager.cost)) {
        out.add(trainUnitCmd(
          playerId: playerId,
          tick: tick + 2,
          kind: UnitKind.villager,
          x: tc.x,
          z: tc.z,
        ));
      }
    }

    // --- Research: queue the next tier when affordable. ---
    final nextTier = player.researchTier + 1;
    final researchDef = GameContent.researchDef(nextTier);
    // Research waits until the three raw-material producers are placed, so
    // it can't spend the stone and gold they need.
    if (researchDef != null &&
        _buildCursor >= 3 &&
        player.canAfford(researchDef.cost)) {
      out.add(researchCmd(
        playerId: playerId,
        tick: tick + 2,
        tier: nextTier,
      ));
    }

    // --- Buildings: advance the scripted queue when affordable. ---
    if (_buildCursor < _buildQueue.length) {
      final kind = _buildQueue[_buildCursor];
      final def = GameContent.building(kind);
      // Gate on research too: the sim rejects placements whose research tier
      // isn't met yet (e.g. the Siege Workshop at tier 3), so if we advanced
      // the cursor anyway the building would be silently skipped forever.
      // Stall at this entry until both the tier and the cost are satisfied.
      if (def != null && player.researchTier >= def.requiresResearch &&
          player.canAfford(def.cost)) {
        // A Dock must sit on the shoreline, so it searches the coast instead
        // of the tiles beside the town. With no legal site at all the AI
        // skips it rather than stalling the rest of the queue.
        final src = crewed ? GameContent.sourceOf(kind) : null;
        final spot = kind == BuildingKind.dock
            ? _dockSpot(world, playerId)
            : (src != null
                ? _resourceSpot(world, playerId, src)
                : _freeSpot(world, playerId));
        if (spot != null) {
          final (x, z) = spot;
          out.add(placeBuildingCmd(
            playerId: playerId,
            tick: tick + 2,
            kind: kind,
            x: x,
            z: z,
          ));
          _buildCursor++;
        } else if (kind == BuildingKind.dock || src != null) {
          // No shore (or none of the resource left): skip it, not stall.
          _buildCursor++;
        }
      }
    }

    // --- Military: train catapults when a siege workshop exists, research
    // tier 4 is reached, and it is affordable — catapults (attack 30) are the
    // only unit that can actually breach a defensive Wall (defense 20).
    final catapult = GameContent.unit(UnitKind.catapult);
    if (catapult != null && player.researchTier >= 4 &&
        player.canAfford(catapult.cost)) {
      final workshop = _findBuilding(world, playerId, BuildingKind.siegeWorkshop);
      if (workshop != null && workshop.isComplete && aggression >= 0.6) {
        out.add(trainUnitCmd(
          playerId: playerId,
          tick: tick + 2,
          kind: UnitKind.catapult,
          x: workshop.x,
          z: workshop.z,
        ));
      }
    }

    // --- Academy specialization (M42): once the AI owns a completed Academy
    // and has an unused specialization + the gold to pick one, choose between
    // Economy and Military. A high-aggression AI leans Military (its army is
    // the win condition), a low-aggression AI leans Economy (it outproduces).
    if (player.specialization == Specialization.none &&
        player.gold >= kSpecializeCost) {
      final academy = _findBuilding(world, playerId, BuildingKind.academy);
      if (academy != null && academy.isComplete) {
        final spec = _rng.nextInt(100) / 100.0 < aggression
            ? Specialization.military
            : Specialization.economy;
        out.add(specializeCmd(
          playerId: playerId,
          tick: tick + 2,
          spec: spec,
        ));
      }
    }

    // --- Naval (M43): train Triremes when a completed Dock exists and is
    // affordable. The trireme is the AI's naval unit, sailing its coastline.
    // A small fleet (up to 3) is enough to patrol and raid the shore; more
    // would starve the land army and research of gold.
    int fleet = 0;
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && u.owner == playerId && u.kind == UnitKind.trireme) {
        fleet++;
      }
    }
    final trireme = GameContent.unit(UnitKind.trireme);
    if (trireme != null && fleet < 3 && player.canAfford(trireme.cost)) {
      final dock = _findBuilding(world, playerId, BuildingKind.dock);
      if (dock != null && dock.isComplete) {
        out.add(trainUnitCmd(
          playerId: playerId,
          tick: tick + 2,
          kind: UnitKind.trireme,
          x: dock.x,
          z: dock.z,
        ));
      }
    }

    // --- Military: train hoplites when a barracks exists and is affordable. ---
    // The standing army is capped by research tier, so a rich AI still has
    // gold left to climb the tech tree instead of pouring it all into
    // hoplites.
    int army = 0;
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && u.owner == playerId && u.kind == UnitKind.hoplite) {
        army++;
      }
    }
    // Beyond its first guard, the AI also keeps back the gold its next
    // research tier costs: gold income is thin once walls charge upkeep, and
    // an army that eats the research budget never reaches siege weapons.
    int reserve = 0;
    if (army > 0) {
      for (final r in GameContent.research) {
        if (r.tier == player.researchTier + 1) {
          reserve = r.cost[RtsResource.gold] ?? 0;
        }
      }
    }
    final hoplite = GameContent.unit(UnitKind.hoplite);
    if (hoplite != null &&
        army < 3 + 2 * player.researchTier &&
        player.canAfford(hoplite.cost) &&
        player.gold - (hoplite.cost[RtsResource.gold] ?? 0) >= reserve) {
      final wantMilitary = _rng.nextInt(100) / 100.0 < aggression;
      if (wantMilitary) {
        final bar = _findBuilding(world, playerId, BuildingKind.barracks);
        if (bar != null && bar.isComplete) {
          out.add(trainUnitCmd(
            playerId: playerId,
            tick: tick + 2,
            kind: UnitKind.hoplite,
            x: bar.x,
            z: bar.z,
          ));
        }
      }
    }

    // --- Military behavior: retreat low-health units, else attack. ---
    // A badly hurt unit (hp <= 25% of its max) retreats toward its own
    // buildings instead of pressing the attack, so the AI's army survives;
    // healthy units converge on one shared target (nearest enemy Wall, else
    // nearest enemy building to the army's centroid) for a coordinated assault.
    if (player.alive) {
      // Gather this player's military units once.
      final units = <RtsUnit>[];
      for (final e in world.query<RtsUnit>()) {
        final u = world.componentOf<RtsUnit>(e);
        // Villagers keep to the economy; only soldiers and ships take orders.
        if (u != null && u.owner == playerId && u.kind != UnitKind.villager) {
          units.add(u);
        }
      }

      // Shared target: nearest enemy Wall, else nearest enemy building to the
      // army centroid (0,0 when no units yet).
      final (ax, az) = _armyCentroid(units);
      // Attack waves: march only once the gathering time has passed and the
      // army is big enough; regroup at home when a wave is cut in half.
      var soldiers = 0;
      for (final u in units) {
        if (!u.waterOnlyDef && u.kind != UnitKind.villager) soldiers++;
      }
      if (tick >= attackAfterTick && soldiers >= minWave) _waveOn = true;
      if (soldiers < (minWave + 1) ~/ 2) _waveOn = false;
      // The army's hardest hit decides what it can usefully besiege: a
      // structure whose defense soaks the whole blow (and repairs itself)
      // just pins the army in place, so those are left for siege engines.
      // Self-repairing fortifications (towers, walls, gates) heal faster
      // than infantry can chip them, so without a siege engine the army
      // counts only its infantry punch and ignores anything that repairs.
      int punch = 0;
      bool siege = false;
      for (final u in units) {
        if (u.attack > punch) punch = u.attack;
        if (_isSiege(u.kind)) siege = true;
      }
      if (!siege) punch = -punch;
      final shared = _nearestEnemyWall(world, playerId, ax, az, punch) ??
          _nearestEnemyBuilding(world, playerId, ax, az, punch: punch) ??
          _nearestEnemyBuilding(world, playerId, ax, az);

      // M30/M31 defensive interception: if an enemy unit closes on our own
      // defensive Wall (else barracks), healthy units move to intercept the
      // nearest threat instead of pressing the attack or staging. Melee units
      // fan out to distinct tiles around the threat (coordinated focus-fire)
      // while siege engines keep directed ATTACK orders.
      final threatEnt = _nearestEnemyUnit(world, playerId);
      final threat = threatEnt == null
          ? null
          : world.componentOf<RtsUnit>(threatEnt);
      RtsBuilding? anchor = _findBuilding(world, playerId, BuildingKind.wall);
      anchor ??= _findBuilding(world, playerId, BuildingKind.barracks);
      final intercept = threat != null && anchor != null
          ? ((threat.tileX ?? 0) - anchor.x).abs() +
                  ((threat.tileZ ?? 0) - anchor.z).abs() <=
              5
          : false;

      // Under fog with no enemy building known: explore. During a wave the
      // whole army searches; before that, one soldier scouts.
      final fog = _fog;
      final searching = fog != null && shared == null;
      var scouts = 0;

      var unitIndex = 0;
      for (final u in units) {
        final maxHp = GameContent.unit(u.kind)?.hp ?? 0;
        if (maxHp > 0 && u.hp <= maxHp ~/ 4) {
          final retreat = _nearestFriendlyBuilding(world, playerId, u);
          if (retreat != null) {
            out.add(moveUnitCmd(
              playerId: playerId,
              tick: tick + 2,
              unitId: _unitEntity(world, playerId, u)!,
              x: retreat.x,
              z: retreat.z,
            ));
            unitIndex++;
            continue;
          }
        }
        // M44 naval: a waterOnly ship can't board land units or march inland;
        // it sails offshore and sieges the nearest enemy coastal building
        // (terrain gating parks it on the adjacent coast tile).
        if (u.waterOnlyDef) {
          final coastal = _nearestCoastalEnemyBuilding(world, playerId, u);
          if (coastal != null) {
            out.add(moveUnitCmd(
              playerId: playerId,
              tick: tick + 2,
              unitId: _unitEntity(world, playerId, u)!,
              x: coastal.x,
              z: coastal.z,
            ));
          } else {
            // M48 naval patrol: with no enemy coastal target, the ship sails a
            // patrol lane along our own coastline (anchored on our Dock) so the
            // navy stays active defensively instead of idling in the harbor.
            final patrol = _patrolWaypoint(world, playerId);
            if (patrol != null) {
              out.add(moveUnitCmd(
                playerId: playerId,
                tick: tick + 2,
                unitId: _unitEntity(world, playerId, u)!,
                x: patrol.$1,
                z: patrol.$2,
              ));
            }
          }
          unitIndex++;
          continue;
        }
        if (intercept) {
          // Intercept the approaching enemy unit. Siege engines keep directed
          // ATTACK; melee units fan out to distinct tiles around the threat so
          // the defense focus-fires instead of stacking on one tile.
          if (_isSiege(u.kind)) {
            out.add(attackCmd(
              playerId: playerId,
              tick: tick + 2,
              attackerId: _unitEntity(world, playerId, u)!,
              targetId: threatEnt!,
            ));
          } else {
            final tile = _assaultTileAround(world, threatEnt!, unitIndex);
            out.add(moveUnitCmd(
              playerId: playerId,
              tick: tick + 2,
              unitId: _unitEntity(world, playerId, u)!,
              x: tile.$1,
              z: tile.$2,
            ));
          }
        } else if (shared != null && _waveOn) {
          if (_isSiege(u.kind)) {
            // Siege engines keep directed ATTACK orders: they breach from range.
            out.add(attackCmd(
              playerId: playerId,
              tick: tick + 2,
              attackerId: _unitEntity(world, playerId, u)!,
              targetId: shared,
            ));
          } else {
            // Melee units encircle the target: each deploys to a distinct tile
            // around the enemy building so they don't all pile onto one tile.
            final tile = _assaultTile(world, shared, unitIndex);
            out.add(moveUnitCmd(
              playerId: playerId,
              tick: tick + 2,
              unitId: _unitEntity(world, playerId, u)!,
              x: tile.$1,
              z: tile.$2,
            ));
          }
        } else if (threatEnt != null && _waveOn && !_isSiege(u.kind)) {
          // No enemy building in reach, but an enemy army is nearby (M37):
          // melee units directly engage the nearest enemy unit, fanning out to
          // distinct tiles around it so the assault is coordinated instead of
          // the army idling at its staging point. Siege engines stay back and
          // keep staging (they can't melee a moving unit efficiently).
          final tile = _assaultTileAround(world, threatEnt, unitIndex);
          out.add(moveUnitCmd(
            playerId: playerId,
            tick: tick + 2,
            unitId: _unitEntity(world, playerId, u)!,
            x: tile.$1,
            z: tile.$2,
          ));
        } else {
          // No enemy target yet: deploy to a staging tile anchored on our own
          // defensive Wall (else barracks), each unit on a distinct tile so the
          // army is positioned and ready instead of idling at the spawn point.
          final ux = u.tileX ?? 0, uz = u.tileZ ?? 0;
          final soldier = !u.waterOnlyDef && u.kind != UnitKind.villager;
          final goal = searching && soldier && (_waveOn || scouts == 0)
              ? fog.nearestUnexplored(ux, uz, (x, z) {
                  final t = _tile(world, x, z);
                  return t != null && t.terrain != TerrainType.coast;
                })
              : null;
          final deploy =
              goal ?? _deploymentTile(world, playerId, unitIndex);
          if (goal != null) scouts++;
          if (deploy != null) {
            final (sx, sz) = deploy;
            out.add(moveUnitCmd(
              playerId: playerId,
              tick: tick + 2,
              unitId: _unitEntity(world, playerId, u)!,
              x: sx,
              z: sz,
            ));
          }
        }
        unitIndex++;
      }
    }

    return out;
  }

  /// The average tile of all military units owned by [playerId], as (x, z).
  (int, int) _armyCentroid(List<RtsUnit> units) {
    if (units.isEmpty) return (0, 0);
    var sx = 0;
    var sz = 0;
    for (final u in units) {
      sx += u.tileX ?? 0;
      sz += u.tileZ ?? 0;
    }
    return (sx ~/ units.length, sz ~/ units.length);
  }

  /// The entity id of the first RtsUnit owned by [playerId], or null.
  int? _unitEntity(f3d.World world, int playerId, RtsUnit unit) {
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u != null && u.owner == playerId && identical(u, unit)) return e;
    }
    return null;
  }

  /// Whether an army can usefully attack [b]. [punch] is its strongest
  /// attack, negated when it has no siege engine (then self-repairing
  /// structures are off the list too).
  bool _canBesiege(RtsBuilding b, int punch) {
    final siege = punch >= 0;
    final hit = punch.abs();
    if (b.defense >= hit) return false;
    if (!siege && (GameContent.building(b.kind)?.repair ?? 0) > 0) {
      return false;
    }
    return true;
  }

  /// The entity id of an enemy building nearest to (x, z), or null.
  int? _nearestEnemyBuilding(f3d.World world, int playerId, int x, int z,
      {int? punch}) {
    // Water tiles: a land army can't stand on them, so a building ringed by
    // water (a dock out on the coast) is not something it can lay siege to.
    final water = <int>{};
    final land = <int>{};
    for (final e in world.entities) {
      final t = world.componentOf<RtsTile>(e);
      if (t == null) continue;
      (t.terrain == TerrainType.coast ? water : land).add(t.x * 100003 + t.z);
    }
    bool reachable(RtsBuilding b) {
      if (water.isEmpty) return true;
      for (int dx = -1; dx <= 1; dx++) {
        for (int dz = -1; dz <= 1; dz++) {
          if (dx == 0 && dz == 0) continue;
          // Needs a real land tile beside it (off-map doesn't count).
          if (land.contains((b.x + dx) * 100003 + b.z + dz)) return true;
        }
      }
      return false;
    }

    int? best;
    var bestDist = 1 << 30;
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || b.owner == playerId) continue;
      if (!_knows(b)) continue;
      if (!reachable(b)) continue;
      if (punch != null && !_canBesiege(b, punch)) continue;
      final d = (b.x - x).abs() + (b.z - z).abs();
      if (d < bestDist) {
        bestDist = d;
        best = e;
      }
    }
    return best;
  }

  /// An enemy building that a ship can reach — one sitting on or orthogonally
  /// adjacent to a coast tile — nearest to [unit]'s tile, or null. Ships are
  /// waterOnly and can't march inland, so they need a coastal target to siege.
  RtsBuilding? _nearestCoastalEnemyBuilding(
      f3d.World world, int playerId, RtsUnit unit) {
    final ux = unit.tileX ?? 0;
    final uz = unit.tileZ ?? 0;
    RtsBuilding? best;
    var bestDist = 1 << 30;
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || b.owner == playerId) continue;
      if (!_knows(b)) continue;
      if (!_coastal(world, b.x, b.z)) continue;
      final d = (b.x - ux).abs() + (b.z - uz).abs();
      if (d < bestDist) {
        bestDist = d;
        best = b;
      }
    }
    return best;
  }

  /// M48 patrol waypoint: a coast tile next to our own Dock (else the nearest
  /// friendly coastal building) for a ship to sail to when no enemy coastal
  /// target exists. Returns (x, z), or null when no friendly anchor is found.
  (int, int)? _patrolWaypoint(f3d.World world, int playerId) {
    final dock = _findBuilding(world, playerId, BuildingKind.dock);
    final anchor = dock ?? _firstFriendlyBuilding(world, playerId);
    if (anchor == null) return null;
    // The four orthogonal neighbors of the anchor: pick the first coast tile.
    const offsets = <(int, int)>[
      (1, 0), (0, 1), (-1, 0), (0, -1),
    ];
    for (final (ox, oz) in offsets) {
      final x = anchor.x + ox;
      final z = anchor.z + oz;
      final t = _tile(world, x, z);
      if (t != null && t.terrain == TerrainType.coast) return (x, z);
    }
    // Fall back to the anchor tile itself if it already sits on coast.
    if (_coastal(world, anchor.x, anchor.z)) return (anchor.x, anchor.z);
    return null;
  }

  /// True when tile (x, z) is coast, or orthogonally adjacent to a coast tile
  /// (so a ship offshore can siege it).
  bool _coastal(f3d.World world, int x, int z) {
    final t = _tile(world, x, z);
    if (t != null && t.terrain == TerrainType.coast) return true;
    const offsets = <(int, int)>[
      (1, 0), (0, 1), (-1, 0), (0, -1),
    ];
    for (final (ox, oz) in offsets) {
      final n = _tile(world, x + ox, z + oz);
      if (n != null && n.terrain == TerrainType.coast) return true;
    }
    return false;
  }

  /// The entity id of the nearest enemy defensive perimeter piece — a Wall
  /// or a Gate (M33) — to (x, z), or null. Gates are the enemy's passable
  /// weak point, so the AI treats them like walls worth breaching.
  int? _nearestEnemyWall(f3d.World world, int playerId, int x, int z,
      [int? punch]) {
    int? best;
    var bestDist = 1 << 30;
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || b.owner == playerId) continue;
      if (!_knows(b)) continue;
      final isPerimeter = b.kind == BuildingKind.wall ||
          b.kind == BuildingKind.gate;
      if (!isPerimeter) continue;
      if (punch != null && !_canBesiege(b, punch)) continue;
      final d = (b.x - x).abs() + (b.z - z).abs();
      if (d < bestDist) {
        bestDist = d;
        best = e;
      }
    }
    return best;
  }

  /// The building owned by [playerId] nearest to [unit]'s tile, or null.
  RtsBuilding? _nearestFriendlyBuilding(
      f3d.World world, int playerId, RtsUnit unit) {
    final ux = unit.tileX ?? 0;
    final uz = unit.tileZ ?? 0;
    RtsBuilding? best;
    var bestDist = 1 << 30;
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || b.owner != playerId) continue;
      final d = (b.x - ux).abs() + (b.z - uz).abs();
      if (d < bestDist) {
        bestDist = d;
        best = b;
      }
    }
    return best;
  }

  /// The entity id of the nearest enemy RtsUnit, or null when none exist.
  int? _nearestEnemyUnit(f3d.World world, int playerId) {
    int? best;
    var bestDist = 1 << 30;
    for (final e in world.query<RtsUnit>()) {
      final u = world.componentOf<RtsUnit>(e);
      if (u == null || u.owner == playerId) continue;
      if (!_sees(u)) continue;
      final d = (u.tileX ?? 0).abs() + (u.tileZ ?? 0).abs();
      if (d < bestDist) {
        bestDist = d;
        best = e;
      }
    }
    return best;
  }

  /// A free tile near the player's existing buildings (deterministic).
  /// Where to put a [kind] producer that harvests [src] terrain: a free
  /// land tile close to the nearest stocked [src] tile (nearest to the
  /// player's town), preferring plain ground so the building doesn't sit on
  /// the resource. Null when the map has none of it left. Deterministic.
  (int, int)? _resourceSpot(f3d.World world, int playerId, TerrainType src) {
    int? hx, hz;
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e)!;
      if (b.owner != playerId) continue;
      if (hx == null || b.kind == BuildingKind.townCenter) {
        hx = b.x;
        hz = b.z;
        if (b.kind == BuildingKind.townCenter) break;
      }
    }
    if (hx == null) return null;
    int d(int x, int z) => math.max((x - hx!).abs(), (z - hz!).abs());
    RtsTile? res;
    for (final e in world.query<RtsTile>()) {
      final t = world.componentOf<RtsTile>(e)!;
      if (t.terrain != src || t.stock <= 0 || t.occupant != null) continue;
      if (res == null ||
          d(t.x, t.z) < d(res.x, res.z) ||
          (d(t.x, t.z) == d(res.x, res.z) &&
              (t.x < res.x || (t.x == res.x && t.z < res.z)))) {
        res = t;
      }
    }
    if (res == null) return null;
    (int, int)? best;
    var bestScore = 1 << 30;
    for (int r = 1; r <= 2; r++) {
      for (int x = res.x - r; x <= res.x + r; x++) {
        for (int z = res.z - r; z <= res.z + r; z++) {
          final t = _tile(world, x, z);
          if (t == null || t.occupant != null) continue;
          if (t.terrain == TerrainType.coast) continue;
          final plain = t.stock == 0 ? 0 : 100;
          final score = plain + r * 10 + d(x, z);
          if (score < bestScore) {
            bestScore = score;
            best = (x, z);
          }
        }
      }
    }
    return best;
  }

  (int, int)? _freeSpot(f3d.World world, int playerId) {
    // Prefer tiles adjacent to the first player building.
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b == null || b.owner != playerId) continue;
      final candidates = <(int, int)>[
        (b.x + 1, b.z),
        (b.x, b.z + 1),
        (b.x - 1, b.z),
        (b.x, b.z - 1),
      ];
      for (final c in candidates) {
        final (cx, cz) = c;
        final tile = _tile(world, cx, cz);
        // A coordinate with no tile yet is free: building placement lazily
        // creates the grass tile via _tileOrCreate, matching sim semantics.
        if (tile == null || tile.occupant == null) {
          return c;
        }
      }
    }
    // Fallback: deterministic ring around origin.
    for (int r = 1; r < 6; r++) {
      for (int dx = -r; dx <= r; dx++) {
        for (int dz = -r; dz <= r; dz++) {
          if (dx.abs() != r && dz.abs() != r) continue;
          final tile = _tile(world, dx, dz);
          if (tile == null || tile.occupant == null) {
            return (dx, dz);
          }
        }
      }
    }
    return null;
  }

  /// The free, legal Dock site (see [rtsDockSiteOk]) nearest to any of
  /// [playerId]'s buildings, or null when the map has none. Ties break on
  /// (x, z) so every peer picks the same tile.
  (int, int)? _dockSpot(f3d.World world, int playerId) {
    final own = <(int, int)>[];
    final tiles = <RtsTile>[];
    for (final e in world.entities) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == playerId) own.add((b.x, b.z));
      final t = world.componentOf<RtsTile>(e);
      if (t != null) tiles.add(t);
    }
    if (own.isEmpty) return null;
    (int, int)? best;
    int bestD = 1 << 30;
    for (final t in tiles) {
      if (t.occupant != null) continue;
      if (!rtsDockSiteOk(world, t.x, t.z)) continue;
      int d = 1 << 30;
      for (final (bx, bz) in own) {
        final dd = (bx - t.x).abs() + (bz - t.z).abs();
        if (dd < d) d = dd;
      }
      final better = d < bestD ||
          (d == bestD &&
              best != null &&
              (t.x < best.$1 || (t.x == best.$1 && t.z < best.$2)));
      if (better) {
        bestD = d;
        best = (t.x, t.z);
      }
    }
    return best;
  }

  /// The first completed building of [kind] owned by [playerId], or null.
  RtsBuilding? _findBuilding(f3d.World world, int playerId, int kind) {
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == playerId && b.kind == kind && b.isComplete) {
        return b;
      }
    }
    return null;
  }

  /// The first building owned by [playerId], or null.
  RtsBuilding? _firstFriendlyBuilding(f3d.World world, int playerId) {
    for (final e in world.query<RtsBuilding>()) {
      final b = world.componentOf<RtsBuilding>(e);
      if (b != null && b.owner == playerId) return b;
    }
    return null;
  }

  /// True when [kind] is a siege unit (catapult) that keeps a directed ATTACK
  /// order instead of encircling the target tile.
  bool _isSiege(int kind) => kind == UnitKind.catapult;

  /// A distinct assault tile for the [unitIndex]-th attacker around the enemy
  /// building [targetEnt], so melee units fan out to encircle it instead of
  /// piling onto the exact same adjacent tile. Cycles the 4 cardinal neighbors.
  (int, int) _assaultTile(f3d.World world, int targetEnt, int unitIndex) {
    final b = world.componentOf<RtsBuilding>(targetEnt);
    if (b == null) return (0, 0);
    const offsets = <(int, int)>[
      (1, 0), (0, 1), (-1, 0), (0, -1),
    ];
    final (ox, oz) = offsets[unitIndex % offsets.length];
    return (b.x + ox, b.z + oz);
  }

  /// A distinct assault tile for the [unitIndex]-th attacker around the enemy
  /// entity [targetEnt] (either a building or a unit), so melee units fan out
  /// to encircle it instead of piling onto the exact same tile. Cycles the 4
  /// cardinal neighbors.
  (int, int) _assaultTileAround(f3d.World world, int targetEnt, int unitIndex) {
    final b = world.componentOf<RtsBuilding>(targetEnt);
    final u = world.componentOf<RtsUnit>(targetEnt);
    int tx;
    int tz;
    if (b != null) {
      tx = b.x;
      tz = b.z;
    } else if (u != null) {
      tx = u.tileX ?? 0;
      tz = u.tileZ ?? 0;
    } else {
      return (0, 0);
    }
    const offsets = <(int, int)>[
      (1, 0), (0, 1), (-1, 0), (0, -1),
    ];
    final (ox, oz) = offsets[unitIndex % offsets.length];
    return (tx + ox, tz + oz);
  }

  /// A distinct staging tile for the [unitIndex]-th unit, anchored on the AI's
  /// defensive Wall (else barracks, else first building). Idle units deploy to
  /// a ready line around the anchor instead of idling at the spawn point.
  /// Deterministic: same world + index always picks the same tile.
  (int, int)? _deploymentTile(f3d.World world, int playerId, int unitIndex) {
    RtsBuilding? anchor = _findBuilding(world, playerId, BuildingKind.wall);
    anchor ??= _findBuilding(world, playerId, BuildingKind.barracks);
    anchor ??= _firstFriendlyBuilding(world, playerId);
    if (anchor == null) return null;

    // A small deterministic ring around the anchor; distinct per unit so the
    // deployed line spreads out rather than stacking on one tile.
    const offsets = <(int, int)>[
      (1, 0), (0, 1), (-1, 0), (0, -1),
      (2, 0), (0, 2), (-2, 0), (0, -2),
    ];
    final off = offsets[unitIndex % offsets.length];
    final x = anchor.x + off.$1;
    final z = anchor.z + off.$2;
    final tile = _tile(world, x, z);
    // Prefer a free tile; fall back to the anchor tile itself (still deployed).
    if (tile == null || tile.occupant == null) return (x, z);
    return (anchor.x, anchor.z);
  }
}

// --- helpers --------------------------------------------------------------

RtsPlayer? _player(f3d.World world, int playerId) {
  for (final e in world.query<RtsPlayer>()) {
    final p = world.componentOf<RtsPlayer>(e);
    if (p != null && p.id == playerId) return p;
  }
  return null;
}

RtsTile? _tile(f3d.World world, int x, int z) => rtsTileAt(world, x, z);
