import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('MotionSystem', () {
    test('tween eases a value and finishes exactly on the end', () {
      final world = World();
      final m = MotionSystem();
      double v = 0;
      var done = false;
      m.tween(10, 20, 1, (x) => v = x, ease: Ease.linear, onDone: () => done = true);
      m.update(world, 0.25);
      expect(v, closeTo(12.5, 1e-9));
      m.update(world, 0.5);
      expect(v, closeTo(17.5, 1e-9));
      expect(done, isFalse);
      m.update(world, 0.5);
      expect(v, 20);
      expect(done, isTrue);
      expect(m.activeCount, 0);
    });

    test('delay, loop with yoyo, and cancel', () {
      final world = World();
      final m = MotionSystem();
      double v = -1;
      final motion = m.tween(0, 1, 1, (x) => v = x, ease: Ease.linear, delay: 0.5, loop: true, yoyo: true);
      m.update(world, 0.4);
      expect(v, -1); // still waiting
      m.update(world, 0.35); // 0.25 in
      expect(v, closeTo(0.25, 1e-9));
      m.update(world, 1.0); // 1.25 in: on the way back
      expect(v, closeTo(0.75, 1e-9));
      motion.cancel();
      m.update(world, 0.1);
      expect(m.activeCount, 0);
    });

    test('moveTo, rotateTo and scaleTo animate a Transform', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform(position: Vector3(1, 0, 0)));
      final m = MotionSystem();
      m.moveTo(world, e, Vector3(5, 0, 0), 2, ease: Ease.linear);
      m.scaleTo(world, e, Vector3.all(3), 2, ease: Ease.linear);
      m.rotateTo(world, e, Quaternion.axisAngle(Vector3(0, 1, 0), 1.0), 2, ease: Ease.linear);
      m.update(world, 1);
      final t = world.componentOf<Transform>(e)!;
      expect(t.position.x, closeTo(3, 1e-6));
      expect(t.scale.y, closeTo(2, 1e-6));
      expect(t.rotation.radians, closeTo(0.5, 1e-4));
      m.update(world, 1);
      expect(t.position.x, closeTo(5, 1e-6));
    });

    test('sequence runs steps in order and carries leftover time', () {
      final world = World();
      final m = MotionSystem();
      final log = <String>[];
      double a = 0, b = 0;
      m.sequence(<Motion Function()>[
        () => Motion(duration: 1, ease: Ease.linear, onUpdate: (t) => a = t, onDone: () => log.add('a')),
        () => Motion(duration: 1, ease: Ease.linear, onUpdate: (t) => b = t, onDone: () => log.add('b')),
      ], onDone: () => log.add('end'));
      m.update(world, 1.5);
      expect(a, 1);
      expect(b, closeTo(0.5, 1e-9)); // the half second left over went here
      expect(log, <String>['a']);
      m.update(world, 0.6);
      expect(log, <String>['a', 'b', 'end']);
    });

    test('easing curves start at 0 and end at 1', () {
      for (final ease in <EasingFunction>[
        Ease.linear, Ease.inQuad, Ease.outQuad, Ease.inOutQuad, Ease.inCubic, Ease.outCubic,
        Ease.inOutCubic, Ease.outBack, Ease.outElastic, Ease.outBounce,
      ]) {
        expect(ease(0), closeTo(0, 1e-9));
        expect(ease(1), closeTo(1, 1e-9));
      }
      expect(Ease.outBack(0.7), greaterThan(1)); // overshoots
    });
  });

  group('particles', () {
    test('emit at the rate, move, age out, and build a fan of quads', () {
      final world = World();
      final e = world.spawn();
      world.addComponent(e, Transform(position: Vector3(10, 0, 0)));
      final emitter = ParticleEmitter(
          rate: 10, lifetime: 1, velocity: Vector3(0, 2, 0), spread: Vector3.zero(), drag: 0, seed: 3);
      world.addComponent(e, emitter);
      final system = ParticleSystem();
      for (int i = 0; i < 5; i++) {
        system.update(world, 0.1);
      }
      expect(emitter.count, 5);
      // The quads are on a separate entity, in world space.
      final drawn = world.query<MeshRender>().single;
      final mesh = world.componentOf<MeshRender>(drawn)!.mesh;
      expect(mesh.vertexCount, 5 * 12); // four triangles per particle
      expect(world.componentOf<Surface>(drawn)!.texture, isNotNull);
      expect(world.componentOf<Surface>(drawn)!.unlit, isTrue);
      // Every particle rose from x = 10.
      for (final p in mesh.positions) {
        expect(p.x, closeTo(10, 0.45)); // within half a particle width
        expect(p.y, greaterThan(-0.2));
      }
      // Stop emitting: they all die within their lifetime.
      emitter.emitting = false;
      for (int i = 0; i < 12; i++) {
        system.update(world, 0.1);
      }
      expect(emitter.count, 0);
      expect(world.componentOf<MeshRender>(drawn)!.mesh.vertexCount, 0);
    });

    test('the same seed gives the same particles; bursts respect the cap', () {
      List<double> run() {
        final world = World();
        final e = world.spawn();
        world.addComponent(e, Transform());
        final em = ParticleEmitter(rate: 30, seed: 9);
        world.addComponent(e, em);
        final s = ParticleSystem();
        for (int i = 0; i < 20; i++) {
          s.update(world, 0.05);
        }
        final mesh = world.componentOf<MeshRender>(world.query<MeshRender>().single)!.mesh;
        return <double>[for (final p in mesh.positions) ...<double>[p.x, p.y, p.z]];
      }

      expect(run(), run());
      final em = ParticleEmitter(maxParticles: 8)..burst(50, Vector3.zero());
      expect(em.count, 8);
    });
  });
}
