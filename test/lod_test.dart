import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

class _Recorder implements DrawTarget {
  List<DrawCommand> commands = <DrawCommand>[];
  @override
  void drawCommands(List<DrawCommand> c) => commands = List<DrawCommand>.of(c);
  @override
  int get lastDrawCount => commands.length;
}

Mesh _ball() => (MeshBuilder()..sphere(Vector3.zero(), 1, segments: 48, rings: 32)).build();

int _tris(Mesh m) => (m.indexData?.length ?? m.vertexCount) ~/ 3;

void main() {
  test('simplifyMesh keeps the shape with far fewer triangles', () {
    final ball = _ball();
    for (final ratio in <double>[0.5, 0.2, 0.05]) {
      final s = simplifyMesh(ball, ratio);
      final want = _tris(ball) * ratio;
      expect(_tris(s), inInclusiveRange((want * 0.6).round(), (want * 1.4).round()), reason: 'ratio $ratio');
      // Still a ball of radius about 1: every vertex near the surface.
      for (final p in s.positions) {
        expect(p.length, closeTo(1, ratio < 0.1 ? 0.2 : 0.08));
      }
      // No triangle turned inside out.
      final idx = s.indexData!, pos = s.positions;
      var inward = 0;
      for (int t = 0; t < idx.length ~/ 3; t++) {
        final a = pos[idx[t * 3]], b = pos[idx[t * 3 + 1]], c = pos[idx[t * 3 + 2]];
        if ((b - a).cross(c - a).dot(a + b + c) <= 0) inward++;
      }
      expect(inward, 0, reason: 'ratio $ratio');
    }
    expect(identical(simplifyMesh(ball, 1), ball), isTrue);
  });

  test('levels switch with distance, with a band against flicker', () {
    final lod = LevelOfDetail(<LodLevel>[
      LodLevel(_ball(), 10),
      LodLevel(simplifyMesh(_ball(), 0.2), 30),
    ], hysteresis: 0.1);
    expect(lod.levelFor(5, 0), 0);
    expect(lod.levelFor(10.5, 0), 0, reason: 'inside the band past 10');
    expect(lod.levelFor(11.5, 0), 1);
    expect(lod.levelFor(9.5, 1), 1, reason: 'inside the band below 10');
    expect(lod.levelFor(8.5, 1), 0);
    expect(lod.levelFor(40, 1), -1, reason: 'past the last level');
    expect(lod.levelFor(28, -1), -1, reason: 'band before reappearing');
    expect(lod.levelFor(25, -1), 1);
    expect(() => LevelOfDetail(<LodLevel>[const LodLevel(null, 5), const LodLevel(null, 5)]), throwsArgumentError);
  });

  test('the render system draws the level for the distance and nothing past the last', () {
    final world = World();
    final ball = _ball();
    final e = world.spawn();
    world
      ..addComponent(e, Transform(position: Vector3(0, 0, -20)))
      ..addComponent(e, MeshRender(ball))
      ..addComponent(e, LevelOfDetail.generate(ball, distances: <double>[10, 50], ratios: <double>[1, 0.1]));
    final rec = _Recorder();
    final sys = RenderSystem(device: rec)..lodFrom = Vector3.zero();
    sys.update(world, 0);
    expect(_tris(rec.commands.single.mesh), lessThan(_tris(ball) ~/ 5));
    sys
      ..lodFrom = Vector3(0, 0, -15)
      ..update(world, 0);
    expect(identical(rec.commands.single.mesh, ball), isTrue);
    sys
      ..lodFrom = Vector3(0, 0, 100)
      ..update(world, 0);
    expect(rec.commands, isEmpty);
    expect(sys.lodHiddenCount, 1);
    // A bias above 1 switches sooner.
    sys
      ..lodFrom = Vector3(0, 0, -12)
      ..lodBias = 3
      ..update(world, 0);
    expect(identical(rec.commands.single.mesh, ball), isFalse);
  });

  test('an instanced batch splits into one draw per level, copy by copy', () {
    final world = World();
    final ball = _ball();
    final batch = InstancedMesh(ball);
    for (int i = 0; i < 10; i++) {
      batch.addAt(Vector3(0, 0, -i * 10.0)); // 0, 10, ... 90 away
    }
    final e = world.spawn();
    world
      ..addComponent(e, batch)
      ..addComponent(e, LevelOfDetail.generate(ball, distances: <double>[25, 65], ratios: <double>[1, 0.1], hysteresis: 0));
    final rec = _Recorder();
    final sys = RenderSystem(device: rec)..lodFrom = Vector3.zero();
    sys.update(world, 0);
    expect(rec.commands, hasLength(2));
    expect(rec.commands.map((c) => c.instances!.count).toList(), <int>[3, 4]); // 0..20, 30..60
    expect(sys.lodHiddenCount, 3); // 70..90
    final versions = rec.commands.map((c) => c.instances!.version).toList();
    // Nothing moved: the level batches are left alone (no re-upload).
    sys.update(world, 0);
    expect(rec.commands.map((c) => c.instances!.version).toList(), versions);
    // Walk forward: copies move to finer levels.
    sys
      ..lodFrom = Vector3(0, 0, -60)
      ..update(world, 0);
    final counts = <int>[for (final c in rec.commands) c.instances!.count];
    expect(counts.fold<int>(0, (a, b) => a + b), 10);
    expect(rec.commands.first.instances!.count, 5); // 40..80
  });
}
