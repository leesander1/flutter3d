/// RTS Game UI layer — HUD, build menu, minimap overlay, and game-loop wiring.
///
/// M5: the Flutter widget layer on top of the deterministic simulation. The
/// HUD reports the human player's resources, population, research tier, and
/// victory line; the build menu opens a list of Greek buildings to place; a
/// minimap overlay is painted by the renderer. Human actions are issued as
/// [f3d.ScheduledCommand]s scheduled a fixed number of ticks ahead (lockstep
/// safe) via [RtsSimulation.addCommandForTick].
library;

import 'package:material_ui/material_ui.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'commands.dart';
import 'content.dart';
import 'greek.dart';
import 'sim.dart';

/// Ticks of input latency the UI applies to every human command. Matches the
/// engine's default latency buffer (4 ticks ≈ 200ms at 20 tps), so local
/// prediction and the authoritative server agree.
const int kInputLatencyTicks = 4;

/// The RTS Game HUD. Reads [RtsPlayer] state directly and renders it.
class RtsHud extends StatelessWidget {
  const RtsHud({
    super.key,
    required this.player,
    this.villagers = 0,
    this.idleVillagers = 0,
    this.panelKey,
  });

  final RtsPlayer player;

  /// Key on the panel itself, so the screen can measure it and keep the
  /// right-hand menus clear of it on a narrow phone.
  final Key? panelKey;

  /// The player's villagers, and how many of them have no work.
  final int villagers, idleVillagers;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      top: 16,
      child: Container(
        key: panelKey,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xCC11161E),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _row('Population', '${player.population}/${player.populationCap}'),
            if (villagers > 0)
              _row(
                'Villagers',
                idleVillagers > 0
                    ? '$villagers ($idleVillagers idle)'
                    : '$villagers',
              ),
            _row('Food', '${player.food}'),
            _row('Wood', '${player.wood}'),
            _row('Stone', '${player.stone}'),
            _row('Marble', '${player.marble}'),
            _row('Gold', '${player.gold}'),
            if (player.income > 0) _row('Income', '${player.income}/interval'),
            _row('Research', 'Tier ${player.researchTier}'),
            if (player.specialization != Specialization.none)
              _row('Spec', _specName(player.specialization)),
            if (player.kills > 0) _row('Kills', '${player.kills}'),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '$label:',
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  String _specName(int spec) {
    switch (spec) {
      case Specialization.economy:
        return 'Economy';
      case Specialization.military:
        return 'Military';
      default:
        return 'None';
    }
  }
}

/// Human-readable label for a specialization id (matches [Specialization]).
String rtsSpecName(int spec) {
  switch (spec) {
    case Specialization.economy:
      return 'Economy';
    case Specialization.military:
      return 'Military';
    default:
      return 'None';
  }
}

/// A compact on-screen event log (game-feel feedback). [events] is a list of
/// short strings (newest first); the most recent is rendered larger.
class RtsEventLog extends StatelessWidget {
  const RtsEventLog({super.key, required this.events});

  final List<String> events;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) return const SizedBox.shrink();
    // Above the minimap, which docks in the bottom-left corner.
    return Positioned(
      left: 16,
      bottom: 200,
      child: Container(
        width: 220,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xCC11161E),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (var i = 0; i < events.length && i < 6; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  events[i],
                  style: TextStyle(
                    fontSize: i == 0 ? 13 : 11,
                    fontWeight: i == 0 ? FontWeight.bold : FontWeight.normal,
                    color: i == 0 ? Colors.white : Colors.white60,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The RTS Game build menu. Shows each Greek building as a row with its cost and
/// whether the human can afford it; tapping issues a PLACE_BUILDING command at
/// the selected tile.
class RtsBuildMenu extends StatelessWidget {
  const RtsBuildMenu({
    super.key,
    this.onClose,
    required this.player,
    required this.onPlace,
  });

  final RtsPlayer player;
  final void Function(int kind) onPlace;

  /// Closes the menu (the header's close button); null hides the button.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (final def in GameContent.buildings) {
      final researched = player.researchTier >= def.requiresResearch;
      final affordable = researched && player.canAfford(def.cost);
      final subtitle = !researched
          ? 'Requires research Tier ${def.requiresResearch}'
          : _costText(def.cost);
      // A Material ancestor so the tile's ink and colour paint.
      items.add(
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            dense: true,
            title: Text(def.name),
            subtitle: Text(subtitle),
            enabled: affordable,
            trailing: const Icon(Icons.add_circle_outline),
            onTap: affordable ? () => onPlace(def.kind) : null,
          ),
        ),
      );
    }
    return RtsMenuFrame(
      title: 'Build',
      width: 240,
      onClose: onClose,
      children: items,
    );
  }

  String _costText(Map<RtsResource, int> cost) {
    final parts = <String>[];
    for (final e in cost.entries) {
      parts.add('${e.key.name} ${e.value}');
    }
    return parts.join(', ');
  }
}

/// The RTS Game research menu. Shows each research tier with its cost and whether
/// the human can afford it; tapping issues a RESEARCH command.
class RtsResearchMenu extends StatelessWidget {
  const RtsResearchMenu({
    super.key,
    this.onClose,
    required this.player,
    required this.onResearch,
  });

  final RtsPlayer player;
  final void Function(int tier) onResearch;

  /// Closes the menu (the header's close button); null hides the button.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (final def in GameContent.research) {
      final done = player.researchTier >= def.tier;
      final affordable = player.canAfford(def.cost);
      // A Material ancestor so the tile's ink and colour paint.
      items.add(
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            dense: true,
            title: Text(def.name),
            subtitle: Text(
              done
                  ? 'Researched'
                  : (_costText(def.cost) +
                        (affordable ? '' : ' (cannot afford)')),
            ),
            enabled: !done && affordable,
            trailing: done
                ? const Icon(Icons.check)
                : const Icon(Icons.science),
            onTap: (!done && affordable) ? () => onResearch(def.tier) : null,
          ),
        ),
      );
    }
    return RtsMenuFrame(
      title: 'Research',
      width: 240,
      onClose: onClose,
      children: items,
    );
  }

  String _costText(Map<RtsResource, int> cost) {
    final parts = <String>[];
    for (final e in cost.entries) {
      parts.add('${e.key.name} ${e.value}');
    }
    return parts.join(', ');
  }
}

/// Wires human UI actions onto the lockstep queue. [sim] is the running
/// [f3d.LockstepSimulation]; every command is scheduled `kInputLatencyTicks`
/// ahead so it executes deterministically on every client + server.
class RtsActionBus {
  RtsActionBus({required this.sim, required this.humanPlayerId});

  final f3d.LockstepSimulation sim;
  final int humanPlayerId;

  /// Place building [kind] at tile (x, z) for the human player.
  void placeBuilding(int kind, int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      placeBuildingCmd(
        playerId: humanPlayerId,
        tick: tick,
        kind: kind,
        x: x,
        z: z,
      ),
    );
  }

  /// Demolish the human player's building at tile (x, z).
  void destroyBuilding(int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      destroyCmd(playerId: humanPlayerId, tick: tick, x: x, z: z),
    );
  }

  /// Train unit [kind] at tile (x, z) for the human player.
  void trainUnit(int kind, int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      trainUnitCmd(playerId: humanPlayerId, tick: tick, kind: kind, x: x, z: z),
    );
  }

  /// Send villager [unitId] to build or work the building at tile (x, z).
  void work(int unitId, int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      workCmd(playerId: humanPlayerId, tick: tick, unitId: unitId, x: x, z: z),
    );
  }

  /// Order unit [unitId] to move toward tile (x, z).
  /// Order [attackerId] to fight [targetId] (an enemy unit or building).
  void attack(int attackerId, int targetId) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      attackCmd(
        playerId: humanPlayerId,
        tick: tick,
        attackerId: attackerId,
        targetId: targetId,
      ),
    );
  }

  void moveUnit(int unitId, int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      moveUnitCmd(
        playerId: humanPlayerId,
        tick: tick,
        unitId: unitId,
        x: x,
        z: z,
      ),
    );
  }

  /// Begin research [tier] for the human player.
  void research(int tier) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      researchCmd(playerId: humanPlayerId, tick: tick, tier: tier),
    );
  }

  /// Garrison friendly unit [unitId] into the building at tile (x, z).
  void garrisonUnit(int unitId, int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      garrisonCmd(
        playerId: humanPlayerId,
        tick: tick,
        unitId: unitId,
        x: x,
        z: z,
      ),
    );
  }

  /// Ungarrison friendly unit [unitId] from the building at tile (x, z).
  void ungarrisonUnit(int unitId, int x, int z) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      ungarrisonCmd(
        playerId: humanPlayerId,
        tick: tick,
        unitId: unitId,
        x: x,
        z: z,
      ),
    );
  }

  /// Convert [amount] of resource [from] into [to] at the human's Market.
  void trade(RtsResource from, RtsResource to, int amount) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      tradeCmd(
        playerId: humanPlayerId,
        tick: tick,
        from: from,
        to: to,
        amount: amount,
      ),
    );
  }

  /// Pick Academy specialization [spec] for the human player (M42).
  void specialize(int spec) {
    final tick = sim.currentTick + kInputLatencyTicks;
    sim.addCommandForTick(
      tick,
      specializeCmd(playerId: humanPlayerId, tick: tick, spec: spec),
    );
  }
}

/// The RTS Game trade menu. Shows each resource pair a player can convert at a
/// completed Market with its lossy exchange cost (`amount * [kTradeRate]` of
/// the source per [amount] of the target); tapping issues a TRADE command.
class RtsTradeMenu extends StatelessWidget {
  const RtsTradeMenu({
    super.key,
    this.onClose,
    required this.player,
    required this.hasMarket,
    required this.onTrade,
  });

  final RtsPlayer player;
  final bool hasMarket;
  final void Function(RtsResource from, RtsResource to, int amount) onTrade;

  static const int _kAmount = 10;

  /// Closes the menu (the header's close button); null hides the button.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    const resources = RtsResource.values;
    final items = <Widget>[];
    for (final from in resources) {
      for (final to in resources) {
        if (from == to) continue;
        const cost = _kAmount * kTradeRate;
        final affordable = player.resource(from) >= cost;
        items.add(
          Material(
            color: Colors.transparent,
            child: ListTile(
              dense: true,
              title: Text('${from.name} -> ${to.name}'),
              subtitle: Text(
                '$cost ${from.name} -> $_kAmount ${to.name}'
                '${hasMarket ? '' : ' (no Market)'}',
              ),
              enabled: hasMarket && affordable,
              trailing: const Icon(Icons.swap_horiz),
              onTap: (hasMarket && affordable)
                  ? () => onTrade(from, to, _kAmount)
                  : null,
            ),
          ),
        );
      }
    }
    return RtsMenuFrame(
      title: 'Trade',
      width: 260,
      onClose: onClose,
      children: items,
    );
  }
}

/// The RTS Game specialization menu (M42). Shows the two Academy specializations
/// a player can pick at a completed Academy — Economy (+1 production rate) and
/// Military (+1 attack) — with affordability; tapping issues a SPECIALIZE
/// command scheduled [kInputLatencyTicks] ahead (lockstep safe).
class RtsSpecializeMenu extends StatelessWidget {
  const RtsSpecializeMenu({
    super.key,
    this.onClose,
    required this.player,
    required this.hasAcademy,
    required this.onSpecialize,
  });

  final RtsPlayer player;
  final bool hasAcademy;
  final void Function(int spec) onSpecialize;

  /// Closes the menu (the header's close button); null hides the button.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    final specs = <(int, String, String)>[
      (Specialization.economy, 'Economy', '+1 production rate'),
      (Specialization.military, 'Military', '+1 attack'),
    ];
    for (final (id, name, desc) in specs) {
      final affordable = hasAcademy && player.gold >= kSpecializeCost;
      final alreadyUsed = player.specialization != Specialization.none;
      final enabled = affordable && !alreadyUsed;
      items.add(
        Material(
          color: Colors.transparent,
          child: ListTile(
            dense: true,
            title: Text(name),
            subtitle: Text(
              desc +
                  (affordable
                      ? ''
                      : ' (need Academy + $kSpecializeCost gold)'),
            ),
            trailing: alreadyUsed
                ? const Icon(Icons.check)
                : const Icon(Icons.school),
            enabled: enabled,
            onTap: enabled ? () => onSpecialize(id) : null,
          ),
        ),
      );
    }
    return RtsMenuFrame(
      title: 'Specialization',
      width: 260,
      onClose: onClose,
      children: items,
    );
  }
}

/// The panel every side menu sits in: off-white marble framed by Greek key
/// friezes, a carved stone title, a close button, and the menu's rows
/// (scrolling when they don't fit).
class RtsMenuFrame extends StatelessWidget {
  const RtsMenuFrame({
    super.key,
    required this.title,
    required this.width,
    required this.children,
    this.onClose,
  });

  /// Carved into the header; empty for no header.
  final String title;
  final double width;
  final List<Widget> children;

  /// Called by the close button; null hides it.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    // Dark ink on marble, terracotta icons, faded rows when disabled.
    final theme = base.copyWith(
      colorScheme: base.colorScheme.copyWith(
        brightness: Brightness.light,
        surface: RtsMarble.marble,
        onSurface: RtsMarble.ink,
        onSurfaceVariant: RtsMarble.inkSoft,
        primary: RtsMarble.terracotta,
      ),
      disabledColor: RtsMarble.inkFaint,
      listTileTheme: const ListTileThemeData(
        textColor: RtsMarble.ink,
        iconColor: RtsMarble.terracotta,
      ),
      iconTheme: const IconThemeData(color: RtsMarble.ink),
    );
    return Theme(
      data: theme,
      child: Container(
        width: width,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[RtsMarble.marble, RtsMarble.marbleShade],
          ),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: const Color(0xFFCDBB9C)),
          boxShadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: RtsMarble.ink),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const GreekKeyBand(height: 12),
              if (title.isNotEmpty || onClose != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 2, 2),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: GreekInscription(
                            title.toUpperCase(),
                            height: 20,
                          ),
                        ),
                      ),
                      if (onClose != null)
                        IconButton(
                          tooltip: 'Close',
                          icon: const Icon(Icons.close, color: RtsMarble.ink),
                          onPressed: onClose,
                        ),
                    ],
                  ),
                ),
              Flexible(child: ListView(shrinkWrap: true, children: children)),
              const GreekKeyBand(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
