import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  test('two separate colliding pairs each report a collision in the same tick', () {
    final world = World();
    final events = <ContactEvent>[];
    world.systems.add(PhysicsSystem(gravity: Vector3.zero(), onCollide: events.add)..enableGroundPlane = false);
    void body(Vector3 at, Vector3 v) {
      final e = world.spawn();
      world.addComponent(e, RigidBody(position: at, size: Vector3.all(1))..velocity = v);
    }

    // Pair one near x = 0, pair two far away at x = 50; both already overlap.
    body(Vector3(0, 5, 0), Vector3(1, 0, 0));
    body(Vector3(0.8, 5, 0), Vector3(-1, 0, 0));
    body(Vector3(50, 5, 0), Vector3(1, 0, 0));
    body(Vector3(50.8, 5, 0), Vector3(-1, 0, 0));
    world.tick(1 / 60);
    expect(events.length, 2);
  });

  test('a joint between one pair does not stop other pairs colliding', () {
    final world = World();
    final events = <ContactEvent>[];
    world.systems.add(PhysicsSystem(gravity: Vector3.zero(), onCollide: events.add)..enableGroundPlane = false);
    int body(Vector3 at) {
      final e = world.spawn();
      world.addComponent(e, RigidBody(position: at, size: Vector3.all(1)));
      return e;
    }

    final a = body(Vector3(0, 5, 0)), b = body(Vector3(3, 5, 0));
    world.addComponent(world.spawn(), DistanceJoint(a, b, 3));
    body(Vector3(50, 5, 0));
    body(Vector3(50.8, 5, 0));
    world.tick(1 / 60);
    expect(events.length, 1);
  });
}
