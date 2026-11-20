/// Entity Component System (ECS) — the heart of game logic.
///
/// * [Entity] is just an id (Player, Enemy, Rock).
/// * [Component] holds pure data (Position3D, Health, MeshRender).
/// * [System] processes data (MovementSystem updates positions; a RenderSystem
///   draws them). Dart's strong typing keeps this fast and allocation-light.
library;

typedef Entity = int;

/// Base class for all components. Components are plain data bags.
abstract class Component {
  const Component();
}

/// A lightweight component keyed by runtime type.
///
/// A bag owned by a [World] reports every add and remove to it, so the
/// world's per-type index ([World.query]) stays right even when a component
/// is added through the bag rather than through the world.
class ComponentBag {
  ComponentBag();

  ComponentBag._owned(this._world, this._entity);

  final Map<Type, Component> _data = <Type, Component>{};
  World? _world;
  Entity _entity = -1;

  void add(Component component) {
    final type = component.runtimeType;
    _data[type] = component;
    _world?._indexed(type, _entity);
  }

  void remove<T extends Component>() {
    if (_data.remove(T) != null) _world?._unindexed(T, _entity);
  }

  T? get<T extends Component>() =>
      _data[T] as T?;

  bool has<T extends Component>() => _data.containsKey(T);
}

/// The entities that hold one component type.
class _TypeIndex {
  /// Insertion-ordered, so it is already sorted while [ascending] holds.
  final Set<Entity> members = <Entity>{};
  List<Entity>? sorted;
  bool ascending = true;
  Entity highest = -1;
  int version = 0;

  void add(Entity e) {
    version++;
    if (!members.add(e)) return; // replaced in place: same members
    if (e < highest) {
      ascending = false;
    } else {
      highest = e;
    }
    sorted = null;
  }

  void remove(Entity e) {
    if (!members.remove(e)) return;
    version++;
    sorted = null;
    if (members.isEmpty) reset();
  }

  void reset() {
    members.clear();
    sorted = null;
    ascending = true;
    highest = -1;
  }

  List<Entity> list() {
    final cached = sorted;
    if (cached != null) return cached;
    final out = members.toList(growable: false);
    if (!ascending) out.sort();
    return sorted = out;
  }
}

/// A system that runs every tick. Declare which component types it needs.
abstract class System {
  const System();

  /// Called once per frame with the world and frame delta seconds.
  void update(World world, double dt);
}

/// The world owns all entities, their component bags, and the systems.
class World {
  World();

  final Map<Entity, ComponentBag> _entities = <Entity, ComponentBag>{};
  final List<System> systems = <System>[];
  final Map<Type, _TypeIndex> _indexes = <Type, _TypeIndex>{};
  Entity _nextId = 0;
  int _version = 0;

  /// Bumped whenever an entity is spawned or despawned or a component is
  /// added or removed, so callers can cache queries over [entities] and know
  /// when to rebuild them.
  int get version => _version;

  /// Spawn a new entity and return its id.
  Entity spawn() {
    final id = _nextId++;
    _entities[id] = ComponentBag._owned(this, id);
    _version++;
    return id;
  }

  /// The next id [spawn] would assign (used by save/load to resume
  /// deterministically).
  int get nextId => _nextId;

  /// Reset the entity id counter to [nextId] (used by save/load).
  void resetEntityCounter(int nextId) {
    _nextId = nextId;
  }

  void despawn(Entity entity) {
    final bag = _entities.remove(entity);
    if (bag == null) return;
    for (final type in bag._data.keys) {
      _indexes[type]?.remove(entity);
    }
    bag._world = null;
    _version++;
  }

  /// Remove every entity and reset the id counter (used by save/load).
  void clear() {
    for (final bag in _entities.values) {
      bag._world = null;
    }
    _entities.clear();
    for (final index in _indexes.values) {
      index
        ..reset()
        ..version += 1;
    }
    _nextId = 0;
    _version++;
  }

  void addComponent(Entity entity, Component component) {
    _entities[entity]!.add(component);
  }

  void removeComponent<T extends Component>(Entity entity) {
    _entities[entity]!.remove<T>();
  }

  void _indexed(Type type, Entity entity) {
    (_indexes[type] ??= _TypeIndex()).add(entity);
    _version++;
  }

  void _unindexed(Type type, Entity entity) {
    _indexes[type]?.remove(entity);
    _version++;
  }

  /// The entities that hold a [T], in ascending id order.
  ///
  /// This is the fast way to write a system: it visits only the entities
  /// that matter instead of testing every entity in the world, and the order
  /// is the same on every peer (and after a save and load), which lockstep
  /// needs. The list is cached until a [T] is next added or removed and must
  /// not be modified; adding or removing a [T] while iterating is safe (the
  /// loop keeps the list it started with, so check [componentOf] for entities
  /// that may have gone).
  List<Entity> query<T extends Component>() =>
      _indexes[T]?.list() ?? const <Entity>[];

  /// How many entities hold a [T].
  int count<T extends Component>() => _indexes[T]?.members.length ?? 0;

  /// Bumped whenever a [T] is added, replaced or removed (including by
  /// [despawn] and [clear]): a cheap way to keep a cache built from the [T]s
  /// fresh without watching every other change in the world.
  int versionOf<T extends Component>() => _indexes[T]?.version ?? 0;

  ComponentBag? bagOf(Entity entity) => _entities[entity];

  T? componentOf<T extends Component>(Entity entity) =>
      _entities[entity]?.get<T>();

  /// Iterate over every live entity id.
  Iterable<Entity> get entities => _entities.keys;

  /// Run all systems once with [dt] seconds of simulated time.
  void tick(double dt) {
    for (final system in systems) {
      system.update(this, dt);
    }
  }
}
