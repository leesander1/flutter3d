import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  /// A box lying flat on a slope that rises along +x at [degrees].
  (World, RigidBody) onSlope(double degrees, double friction) {
    final angle = degrees * math.pi / 180;
    final slope = math.tan(angle);
    final world = World()
      ..systems.add(PhysicsSystem(friction: friction)..groundHeight = (x, z) => x * slope);
    final e = world.spawn();
    // Tilted to match the slope, its centre half a unit above the surface.
    final b = RigidBody(
      position: Vector3(-0.5 * math.sin(angle), 0.5 * math.cos(angle), 0),
      rotation: Quaternion.axisAngle(Vector3(0, 0, 1), angle),
      size: Vector3.all(1),
    )..friction = friction;
    world.addComponent(e, b);
    return (world, b);
  }

  test('friction holds a box on a gentle slope (mu above tan of the angle)', () {
    final (world, b) = onSlope(15, 0.8); // tan 15 deg = 0.27
    for (int i = 0; i < 240; i++) {
      world.tick(1 / 60);
    }
    expect((b.position.x + 0.5 * math.sin(15 * math.pi / 180)).abs(), lessThan(0.02));
  });

  test('a box slides down a slope steeper than its friction holds', () {
    final (world, b) = onSlope(35, 0.2); // tan 35 deg = 0.7
    for (int i = 0; i < 120; i++) {
      world.tick(1 / 60);
    }
    expect(b.position.x, lessThan(-1)); // downhill is -x
    // It stays on the surface rather than sinking into or floating off it.
    final ground = b.position.x * math.tan(35 * math.pi / 180);
    expect(b.aabb().min.y, greaterThan(ground - 0.6));
  });

  test('a ball dropped on a hill comes to rest on top of the ground', () {
    double hill(double x, double z) => 2 * math.exp(-(x * x + z * z) / 8);
    final world = World()..systems.add(PhysicsSystem()..groundHeight = hill);
    final e = world.spawn();
    final ball = RigidBody(position: Vector3(0, 8, 0), radius: 0.5);
    world.addComponent(e, ball);
    var lowest = double.infinity;
    for (int i = 0; i < 300; i++) {
      world.tick(1 / 60);
      lowest = math.min(lowest, ball.position.y - 0.5 - hill(ball.position.x, ball.position.z));
    }
    // Never more than a hair inside the hill, and it lands on the summit.
    expect(lowest, greaterThan(-0.05));
    expect(ball.position.y, closeTo(2.5, 0.1));
  });

  test('without a height function the flat ground plane behaves as before', () {
    final world = World()..systems.add(PhysicsSystem());
    final e = world.spawn();
    final b = RigidBody(position: Vector3(0, 3, 0), size: Vector3.all(1));
    world.addComponent(e, b);
    for (int i = 0; i < 240; i++) {
      world.tick(1 / 60);
    }
    expect(b.position.y, closeTo(0.5, 1e-6));
  });
}
