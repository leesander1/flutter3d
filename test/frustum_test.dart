import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('Frustum', () {
    // A camera looking down -Z from +5 with a 60° fov gives a view-projection
    // matrix. We verify extraction + sphere/AABB tests against it.
    Camera camera() => Camera(
        position: Vector3(0, 0, 5),
        lookAt: Vector3(0, 0, 0),
        fovDegrees: 60,
        near: 0.1,
        far: 10.0);

    test('fromMatrix extracts 6 planes', () {
      final frustum = Frustum.fromMatrix(camera().viewProjection(1.0));
      expect(frustum, isNotNull);
      expect(frustum.left, isA<Plane>());
      expect(frustum.right, isA<Plane>());
      expect(frustum.bottom, isA<Plane>());
      expect(frustum.top, isA<Plane>());
      expect(frustum.near, isA<Plane>());
      expect(frustum.far, isA<Plane>());
    });

    test('sphere directly in front of camera is visible', () {
      final frustum = Frustum.fromMatrix(camera().viewProjection(1.0));
      // Point on the view axis, well inside near/far.
      expect(frustum.intersectsSphere(Vector3(0, 0, 0), 0.5), isTrue);
    });

    test('sphere behind the camera is culled', () {
      final frustum = Frustum.fromMatrix(camera().viewProjection(1.0));
      // Behind the camera (z > +5 toward +Z) and far to one side.
      expect(frustum.intersectsSphere(Vector3(0, 0, 9), 0.5), isFalse);
    });

    test('sphere off to the left is culled', () {
      final frustum = Frustum.fromMatrix(camera().viewProjection(1.0));
      expect(frustum.intersectsSphere(Vector3(-20, 0, 0), 0.5), isFalse);
    });

    test('aabb straddling a plane is not culled (conservative)', () {
      final frustum = Frustum.fromMatrix(camera().viewProjection(1.0));
      // A big box that straddles the origin — positive-vertex test keeps it.
      expect(frustum.intersectsAabb(Vector3(-1, -1, -1), Vector3(1, 1, 1)),
          isTrue);
    });

    test('aabb fully outside is culled', () {
      final frustum = Frustum.fromMatrix(camera().viewProjection(1.0));
      expect(frustum.intersectsAabb(Vector3(50, 50, 50), Vector3(60, 60, 60)),
          isFalse);
    });
  });

  group('FrustumCullingSystem', () {
    test('marks visible entities and culls invisible ones', () {
      final world = World();
      final system = FrustumCullingSystem();
      world.systems.add(system);

      final camera = Camera(
          position: Vector3(0, 0, 5),
          lookAt: Vector3(0, 0, 0),
          fovDegrees: 60,
          near: 0.1,
          far: 10.0);
      system.frustum = Frustum.fromMatrix(camera.viewProjection(1.0));

      // In-view entity.
      final inView = world.spawn();
      world.addComponent(inView, BoundingVolume(
          center: Vector3(0, 0, 0), radius: 0.5));

      // Out-of-view entity.
      final outView = world.spawn();
      world.addComponent(outView, BoundingVolume(
          center: Vector3(-20, 0, 0), radius: 0.5));

      world.tick(1.0 / 20.0);

      expect(world.componentOf<Visible>(inView), isNotNull,
          reason: 'in-view entity should be marked visible');
      expect(world.componentOf<Visible>(outView), isNull,
          reason: 'out-of-view entity should be culled');
    });

    test('entity without a bounding volume defaults to visible', () {
      final world = World();
      final system = FrustumCullingSystem();
      world.systems.add(system);
      final camera = Camera(
          position: Vector3(0, 0, 5),
          lookAt: Vector3(0, 0, 0),
          fovDegrees: 60,
          near: 0.1,
          far: 10.0);
      system.frustum = Frustum.fromMatrix(camera.viewProjection(1.0));

      final e = world.spawn(); // no BoundingVolume
      world.tick(1.0 / 20.0);
      expect(world.componentOf<Visible>(e), isNotNull);
    });

    test('no frustum set -> leaves entities alone', () {
      final world = World();
      final system = FrustumCullingSystem(); // frustum null
      world.systems.add(system);
      final e = world.spawn();
      world.addComponent(e, BoundingVolume(
          center: Vector3(-20, 0, 0), radius: 0.5));
      world.tick(1.0 / 20.0);
      expect(world.componentOf<Visible>(e), isNull);
    });
  });
}
