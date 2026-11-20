/// Deterministic Strategy Economy System (ECS).
///
/// Resource ticks run on strict schedules. To stay deterministic across
/// multiplayer engines, the checking mechanism hooks directly into the
/// [LockstepSimulation] step intervals — every `productionRateTicks` the
/// economy mints resources for each component.
library;

import 'ecs.dart';

/// Per-entity economy state: how often an entity produces and what it holds.
class EconomyComponent implements Component {
  EconomyComponent({required this.productionRateTicks});

  /// How many ticks must pass before this entity generates a resource.
  final int productionRateTicks;

  /// Running tick countdown to the next production.
  int tickTimer = 0;

  int accumulatedGold = 0;
  int foodProducedCount = 0;
}

/// The global player-owned resource inventory (starting capital).
class GlobalResourceInventory {
  GlobalResourceInventory({this.totalGold = 200, this.totalFood = 50});

  int totalGold;
  int totalFood;
}

/// Deterministic economy processor. Runs exactly once per simulation tick.
class DeterministicEconomySystem extends System {
  DeterministicEconomySystem();

  final Map<int, EconomyComponent> _components =
      <int, EconomyComponent>{};
  final GlobalResourceInventory playerInventory = GlobalResourceInventory();

  /// Attach an [EconomyComponent] to [entityId].
  void attach(World world, int entityId, EconomyComponent component) {
    world.addComponent(entityId, component);
    _components[entityId] = component;
  }

  /// Re-scan [world] and re-attach every entity carrying an
  /// [EconomyComponent]. Used after [loadSimulation] (which restores components
  /// directly into the world) so the tracking map is rebuilt and production
  /// resumes deterministically — on reconciled clients and migrated hosts alike.
  void reattachFromWorld(World world) {
    _components.clear();
    for (final entity in world.query<EconomyComponent>()) {
      final ec = world.componentOf<EconomyComponent>(entity);
      if (ec != null) _components[entity] = ec;
    }
  }

  /// Execute the exact tick window. Called by [World.tick] once per step.
  @override
  void update(World world, double dt) {
    for (final MapEntry<int, EconomyComponent> entry
        in _components.entries) {
      final int entityId = entry.key;
      final EconomyComponent economy = entry.value;

      economy.tickTimer++;
      if (economy.tickTimer >= economy.productionRateTicks) {
        economy.tickTimer = 0;

        // Minting building produces 5 gold securely.
        economy.accumulatedGold += 5;
        playerInventory.totalGold += 5;

        // Log the deterministic economy event.
        onProduction(entityId, economy);
      }
    }
  }

  /// Hook for game-specific production (logging, spawning resources, etc.).
  void onProduction(int entityId, EconomyComponent economy) {
    assert(() {
      // ignore: avoid_print
      print(
        'Economy Event: Entity ID $entityId successfully produced gold. '
        'New Balance: \$${playerInventory.totalGold}',
      );
      return true;
    }());
  }
}
