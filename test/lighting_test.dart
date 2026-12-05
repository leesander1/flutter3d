import 'dart:math' as math;

import 'package:test/test.dart';

import 'package:flutter3d_engine/flutter3d.dart';

void main() {
  group('Texture', () {
    test('checkerboard samples alternate between lit and dark', () {
      final t = Texture(checks: 2);
      // (0.1, 0.1) -> cell (0,0): same parity -> lit.
      final a = t.sample(0.1, 0.1);
      final b = t.sample(0.9, 0.9); // cell (1,1): same parity -> lit too
      final c = t.sample(0.6, 0.1); // cell (1,0): different parity -> dark
      expect(a.x, greaterThan(c.x));
      expect(b.x, greaterThan(c.x));
    });
  });

  group('shade', () {
    test('directional light brightens a face facing it', () {
      final light = Light.directional(direction: Vector3(0, 0, 1));
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      // Fully lit diffuse: color * ndotl * intensity = 1 * 1 = 1.
      expect(lit.x, closeTo(1.0, 0.01));
    });

    test('side face gets ambient only (no diffuse)', () {
      final light = Light.directional(direction: Vector3(0, 0, 1));
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(1, 0, 0), // perpendicular to light
        lights: <Light>[light],
        ambient: 0.25,
      );
      expect(lit.x, closeTo(0.25, 0.01));
    });

    test('point light falloff darkens far surfaces', () {
      // Surface is at origin; light sits above it (dir toward surface = +Z).
      final light = Light.point(position: Vector3(0, 0, 5), radius: 10);
      final near = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      expect(near.x, greaterThan(0.5));
    });

    test('textured material modulates the base color', () {
      final light = Light.directional(direction: Vector3(0, 0, 1));
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        material: Material(texture: Texture(checks: 2)),
        uv: Vector2(0.6, 0.1), // dark checker cell
        ambient: 0.0,
      );
      // Diffuse 1.0 * dark texel (0.35) => 0.35.
      expect(lit.x, closeTo(0.35, 0.05));
    });
  });

  group('LightingSystem', () {
    test('shades mesh colors in place via withColors', () {
      final world = World();
      final e = world.spawn();
      final mesh = cuboidMesh();
      // Sanity: vertex colors and computed normals must line up.
      expect(mesh.colors.length, mesh.positions.length);
      expect(mesh.computeNormals().length, mesh.colors.length);

      world.addComponent(e, MeshRender(mesh));
      world.addComponent(e, LightingComponent(<Light>[
        Light.directional(direction: Vector3(0, 0, 1)),
      ]));

      final sys = LightingSystem(ambient: 0.25);
      world.systems.add(sys);
      world.tick(1.0 / 60.0);

      final render = world.componentOf<MeshRender>(e)!;
      expect(render.mesh.colors.length, mesh.colors.length);
      // Every vertex color channel should stay in [0,1].
      for (final c in render.mesh.colors) {
        expect(c.x, inInclusiveRange(0.0, 1.0));
      }
    });
  });

  group('Spot Light', () {
    test('spot light illuminates surface within inner cone', () {
      // Spot light at (0,0,5) pointing down (-Z), 30-degree inner cone
      final light = Light.spot(
        position: Vector3(0, 0, 5),
        direction: Vector3(0, 0, -1),
        innerAngle: 0.52, // ~30 degrees
        outerAngle: 0.78, // ~45 degrees
        radius: 20.0,
      );
      // Surface at origin facing up (+Z), directly under spot
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      // Should get full illumination (inside inner cone, close distance)
      expect(lit.x, greaterThan(0.7));
    });

    test('spot light falls off smoothly between inner and outer cone', () {
      // Spot light at (0,0,5) pointing slightly off-center
      // Surface at origin; light direction tilted 35 degrees from -Z
      // Angle between light-to-surface (0,0,-1) and light.direction = 35 deg
      // 35 deg is between inner (30 deg) and outer (45 deg)
      final light = Light.spot(
        position: Vector3(0, 0, 5),
        direction: Vector3(math.sin(0.61), 0, -math.cos(0.61)).normalized(), // ~35 deg tilt
        innerAngle: 0.52, // ~30 degrees
        outerAngle: 0.78, // ~45 degrees
        radius: 20.0,
      );
      // Surface at origin, facing up
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      // Should get partial illumination (smoothstep between inner/outer cone)
      expect(lit.x, greaterThan(0.1));
      expect(lit.x, lessThan(0.7));
    });

    test('spot light produces zero illumination outside outer cone', () {
      // Spot light at (0,0,5) pointing away from surface
      // Surface at origin; light direction points away (positive Z)
      // Angle between light-to-surface (0,0,-1) and light.direction (0,0,1) = 180 deg
      // Way outside the 20 degree outer cone
      final light = Light.spot(
        position: Vector3(0, 0, 5),
        direction: Vector3(0, 0, 1), // Pointing AWAY from surface
        innerAngle: 0.17, // ~10 degrees
        outerAngle: 0.35, // ~20 degrees
        radius: 20.0,
      );
      // Surface at origin, facing up
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      // Should get no diffuse illumination (only ambient = 0)
      expect(lit.x, closeTo(0.0, 0.01));
    });

    test('spot light respects distance falloff (radius)', () {
      // Spot light at (0,0,20) pointing down, radius 15
      final light = Light.spot(
        position: Vector3(0, 0, 20),
        direction: Vector3(0, 0, -1),
        innerAngle: 0.52,
        outerAngle: 0.78,
        radius: 15.0,
      );
      // Surface at origin - distance 20 > radius 15, should be dark
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      expect(lit.x, closeTo(0.0, 0.01));
    });

    test('spot light with colored light tints surface', () {
      final light = Light.spot(
        position: Vector3(0, 0, 5),
        direction: Vector3(0, 0, -1),
        innerAngle: 0.52,
        outerAngle: 0.78,
        color: Vector4(1, 0, 0, 1), // Red light
        radius: 20.0,
      );
      final lit = shade(
        baseColor: Vector4(1, 1, 1, 1),
        normal: Vector3(0, 0, 1),
        lights: <Light>[light],
        ambient: 0.0,
      );
      // Red channel should be highest, green/blue near zero
      expect(lit.x, greaterThan(0.5));
      expect(lit.y, lessThan(0.1));
      expect(lit.z, lessThan(0.1));
    });

    test('spot light works in LightingSystem', () {
      final world = World();
      final e = world.spawn();
      final mesh = cuboidMesh();

      world.addComponent(e, MeshRender(mesh));
      world.addComponent(e, LightingComponent(<Light>[
        Light.spot(
          position: Vector3(0, 0, 5),
          direction: Vector3(0, 0, -1),
          innerAngle: 0.52,
          outerAngle: 0.78,
          radius: 20.0,
        ),
      ]));

      final sys = LightingSystem(ambient: 0.1);
      world.systems.add(sys);
      world.tick(1.0 / 60.0);

      final render = world.componentOf<MeshRender>(e)!;
      // Some vertices should be lit (those facing the spot)
      final maxColor = render.mesh.colors.map((c) => c.x).reduce(math.max);
      expect(maxColor, greaterThan(0.2));
    });
  });

  group('LightingUniforms', () {
    test('byteLength matches the documented 544-byte std140 layout', () {
      expect(LightingUniforms.byteLength, 32 + kMaxLightsPerDraw * 64);
      expect(LightingUniforms.byteLength, 544);
    });

    test('packs ambient, specular, and camera position at the head', () {
      final blob = LightingUniforms(
        cameraPosition: Vector3(1, 2, 3),
        ambient: 0.3,
        specular: 0.4,
      ).build();

      // u_ambientSpecular at offset 0: (ambient, specular, 0, 0)
      expect(blob.getFloat32(0), closeTo(0.3, 1e-6));
      expect(blob.getFloat32(4), closeTo(0.4, 1e-6));
      expect(blob.getFloat32(8), closeTo(0.0, 1e-6));
      // u_cameraPos at offset 16
      expect(blob.getFloat32(16), closeTo(1.0, 1e-6));
      expect(blob.getFloat32(20), closeTo(2.0, 1e-6));
      expect(blob.getFloat32(24), closeTo(3.0, 1e-6));
    });

    test('packs a directional light into one 64-byte slot', () {
      final light = Light.directional(
        direction: Vector3(0, 0, 1),
        color: Vector4(1, 0.5, 0, 1),
        intensity: 0.7,
      );
      final blob = LightingUniforms(lights: <Light>[light]).build();

      // data0: dir.xyz, w=isDirectional=1 at slot offset 0 (base=32)
      expect(blob.getFloat32(32 + 0), closeTo(0.0, 1e-6));
      expect(blob.getFloat32(32 + 4), closeTo(0.0, 1e-6));
      expect(blob.getFloat32(32 + 8), closeTo(1.0, 1e-6));
      expect(blob.getFloat32(32 + 12), closeTo(1.0, 1e-6));
      // data1: color.rgb, w=intensity at offset 16
      expect(blob.getFloat32(32 + 16), closeTo(1.0, 1e-6));
      expect(blob.getFloat32(32 + 20), closeTo(0.5, 1e-6));
      expect(blob.getFloat32(32 + 24), closeTo(0.0, 1e-6));
      expect(blob.getFloat32(32 + 28), closeTo(0.7, 1e-6));
      // data3.w=isSpot=0
      expect(blob.getFloat32(32 + 60), closeTo(0.0, 1e-6));
    });

    test('packs a point light with position, color, radius', () {
      final light = Light.point(
        position: Vector3(1, -2, 3),
        color: Vector4(0, 1, 0, 1),
        radius: 5.0,
        intensity: 0.5,
      );
      final blob = LightingUniforms(lights: <Light>[light]).build();

      // data0: pos.xyz, w=isDirectional=0
      expect(blob.getFloat32(32 + 0), closeTo(1.0, 1e-6));
      expect(blob.getFloat32(32 + 4), closeTo(-2.0, 1e-6));
      expect(blob.getFloat32(32 + 8), closeTo(3.0, 1e-6));
      expect(blob.getFloat32(32 + 12), closeTo(0.0, 1e-6));
      // data2: radius at offset 32
      expect(blob.getFloat32(32 + 32), closeTo(5.0, 1e-6));
    });

    test('packs a spot light with cone angles and spot direction', () {
      final light = Light.spot(
        position: Vector3(0, 0, 5),
        direction: Vector3(0, 0, -1),
        innerAngle: 0.52,
        outerAngle: 0.78,
        radius: 20.0,
      );
      final blob = LightingUniforms(lights: <Light>[light]).build();

      // data2: radius, innerAngle, outerAngle
      expect(blob.getFloat32(32 + 32), closeTo(20.0, 1e-6));
      expect(blob.getFloat32(32 + 36), closeTo(0.52, 1e-6));
      expect(blob.getFloat32(32 + 40), closeTo(0.78, 1e-6));
      // data3: spotDir.xyz, w=isSpot=1
      expect(blob.getFloat32(32 + 48), closeTo(0.0, 1e-6));
      expect(blob.getFloat32(32 + 52), closeTo(0.0, 1e-6));
      expect(blob.getFloat32(32 + 56), closeTo(-1.0, 1e-6));
      expect(blob.getFloat32(32 + 60), closeTo(1.0, 1e-6));
    });

    test('truncates more than 8 lights to kMaxLightsPerDraw', () {
      final lights = List<Light>.generate(12,
          (i) => Light.directional(direction: Vector3(0, 0, 1)));
      final u = LightingUniforms(lights: lights);
      expect(u.lights.length, kMaxLightsPerDraw);
      expect(u.lights.length, 8);
    });

    test('zeroes unused trailing light slots', () {
      final blob = LightingUniforms(lights: <Light>[
        Light.directional(direction: Vector3(0, 0, 1)),
      ]).build();
      // Second light slot starts at 32 + 64 = 96; must be fully zeroed.
      for (int i = 0; i < 64; i += 4) {
        expect(blob.getFloat32(96 + i), closeTo(0.0, 1e-6));
      }
    });
  });
}