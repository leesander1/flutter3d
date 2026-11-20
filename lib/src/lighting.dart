/// Lighting + material model for CPU-side shading.
///
/// The engine's GPU upload path is `position + color` (see `mesh.dart`), and
/// custom vertex/fragment shaders cannot be compiled through the standard
/// Flutter build pipeline. So shading here is a *deterministic CPU-side* model:
/// a [LightingSystem] walks [MeshRender] entities each tick, samples their
/// [Material] (base color + optional procedural [Texture]) and [Light] sources,
/// and writes a shaded per-vertex color list that the render device uploads as
/// plain `position + color` — identical to the existing interleaved path.
///
/// The shading math is pure Dart (no Flutter/GPU dependency), so it is
/// deterministic across io/web/stub targets and fully unit-testable: [shade]
/// takes a base color, a unit normal, and a light list, and returns the lit
/// color (Lambert diffuse + Phong specular + ambient).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'mesh.dart';
import 'model_loader.dart' show MeshRender;
import 'transform.dart';

/// A color texture sampled by (u, v) in [0,1]x[0,1].
///
/// Procedural (no assets, no IO) so it is deterministic and portable across
/// io/web/stub targets. The default is a checkerboard that gives any mesh an
/// obvious "textured" look.
class Texture {
  Texture({this.checks = 4});

  /// Number of checkerboard cells along each axis.
  final int checks;

  /// Default GPU upload resolution for [buildGpuData].
  static const int kGpuResolution = 8;

  /// Sample the texture at [u], [v] and return an rgba color.
  Vector4 sample(double u, double v) {
    final x = (u * checks).floor() % 2;
    final y = (v * checks).floor() % 2;
    final on = x == y;
    return on ? Vector4(0.9, 0.9, 0.9, 1.0) : Vector4(0.35, 0.35, 0.35, 1.0);
  }

  /// Build an RGBA8 (0..255) byte array for GPU texture upload.
  ///
  /// Samples the procedural checkerboard at [resolution]x[resolution] texels,
  /// returning `resolution * resolution * 4` bytes in tightly-packed RGBA order
  /// (R, G, B, A per texel). This is the CPU-side source for a GPU `Texture`
  /// that the WebGPU backend uploads via `writeTexture`.
  Uint8List buildGpuData({int resolution = kGpuResolution}) {
    final out = Uint8List(resolution * resolution * 4);
    int o = 0;
    for (int v = 0; v < resolution; v++) {
      for (int u = 0; u < resolution; u++) {
        final c = sample(u / resolution, v / resolution);
        out[o++] = (c.x * 255).round().clamp(0, 255);
        out[o++] = (c.y * 255).round().clamp(0, 255);
        out[o++] = (c.z * 255).round().clamp(0, 255);
        out[o++] = 255; // alpha
      }
    }
    return out;
  }
}

/// A surface material: base color + optional [Texture] + specular strength.
class Material {
  Material({Vector4? color, this.texture, this.specular = 0.2})
      : color = color ?? Vector4(1, 1, 1, 1);

  /// Flat base color (used when no [texture] is present).
  final Vector4 color;

  /// Optional texture sampled by UV to modulate the base color.
  final Texture? texture;

  /// Specular intensity for Phong highlights.
  final double specular;
}

/// A light source.
class Light {
  Light.directional({required this.direction, Vector4? color, this.intensity = 1.0})
      : isDirectional = true,
        color = color ?? Vector4(1, 1, 1, 1),
        position = Vector3.zero(),
        radius = 0,
        innerAngle = 0,
        outerAngle = 0;

  Light.point({required this.position, Vector4? color, this.intensity = 1.0, this.radius = 10.0})
      : isDirectional = false,
        color = color ?? Vector4(1, 1, 1, 1),
        direction = Vector3.zero(),
        innerAngle = 0,
        outerAngle = 0;

  /// Whether this is a directional (vs point/spot) light.
  final bool isDirectional;

  /// Direction (directional lights point *from* the surface toward the light).
  final Vector3 direction;

  /// Position (point/spot lights).
  final Vector3 position;

  /// Light color (rgb, alpha ignored).
  final Vector4 color;

  /// Intensity multiplier.
  final double intensity;

  /// Falloff radius for point/spot lights (0 = no falloff).
  final double radius;

  /// Inner cone angle (radians) for spot lights. 0 = not a spot light.
  final double innerAngle;

  /// Outer cone angle (radians) for spot lights. 0 = not a spot light.
  final double outerAngle;

  /// Creates a spot light.
  ///
  /// [position] is the light position.
  /// [direction] is the direction the spot light points (from light toward surface).
  /// [innerAngle] is the inner cone angle in radians (full intensity).
  /// [outerAngle] is the outer cone angle in radians (falloff to zero).
  /// Must have [innerAngle] < [outerAngle] <= π/2.
  Light.spot({
    required this.position,
    required Vector3 direction,
    required double innerAngle,
    required double outerAngle,
    Vector4? color,
    this.intensity = 1.0,
    this.radius = 10.0,
  })  : assert(innerAngle >= 0 && innerAngle < outerAngle && outerAngle <= math.pi / 2),
        isDirectional = false,
        direction = direction.normalized(),
        color = color ?? Vector4(1, 1, 1, 1),
        innerAngle = innerAngle,
        outerAngle = outerAngle;

  /// Whether this is a spot light (has cone angles).
  bool get isSpot => innerAngle > 0 && outerAngle > 0;
}

/// An ECS component carrying the light list for a [World]. Attach to any
/// entity (or use [LightingSystem.lights] directly).
class LightingComponent implements Component {
  LightingComponent(this.lights);

  final List<Light> lights;
}

/// Maximum number of lights a single [LightingUniforms] blob can carry.
///
/// The std140/WGSL uniform block reserves a fixed-size `Light[8]` array so the
/// host blob and both shader backends (io `lit.vert`/`lit.frag` and webgpu
/// WGSL) stay in lockstep. Truncate longer lists at draw time.
const int kMaxLightsPerDraw = 8;

/// Packs a [Light] list + camera/ambient/specular into a fixed-size std140
/// uniform blob for the engine's GPU lighting shaders (`lit.vert`/`lit.frag`
/// on io, WGSL on webgpu). Pure Dart, so the layout is deterministic across
/// io/web/stub targets and fully unit-testable.
///
/// ## Layout (544 bytes, std140 / WGSL-aligned)
///
/// ```
/// struct Lighting {
///   vec4 u_ambientSpecular; // offset   0: (ambient, specular, 0, 0)
///   vec4 u_cameraPos;       // offset  16: (camera.x, camera.y, camera.z, 0)
///   Light u_lights[8];      // offset  32: array of 8 lights, stride 64
/// };
///
/// struct Light {            // 64 bytes, tightly packed vec4s
///   vec4 u_data0; // offset  0: dir.xyz (directional) OR pos.xyz (point/spot); w=isDirectional
///   vec4 u_data1; // offset 16: color.rgb; w=intensity
///   vec4 u_data2; // offset 32: radius, innerAngle, outerAngle, 0
///   vec4 u_data3; // offset 48: spotDir.xyz (spot only); w=isSpot
/// };
/// ```
///
/// Total = 32 + 8 * 64 = 544 bytes. Each `Light` is four 16-byte `vec4`s so
/// there is no padding and both GLSL (std140) and WGSL (vec4f align/size 16)
/// agree on a 64-byte stride.
class LightingUniforms {
  LightingUniforms({
    this._lights = const <Light>[],
    Vector3? cameraPosition,
    this.ambient = 0.25,
    this.specular = 0.2,
  })  : cameraPosition = cameraPosition ?? Vector3.zero();

  final List<Light> _lights;

  /// Camera position in world space (for specular half-vector lighting).
  final Vector3 cameraPosition;

  /// Flat ambient factor in [0, 1].
  final double ambient;

  /// Phong specular strength.
  final double specular;

  /// The effective light list actually packed by [build] (truncated to
  /// [kMaxLightsPerDraw]).
  List<Light> get lights =>
      _lights.length > kMaxLightsPerDraw
          ? _lights.take(kMaxLightsPerDraw).toList()
          : List<Light>.of(_lights);

  /// Size in bytes of [build] output.
  static const int byteLength = 32 + kMaxLightsPerDraw * 64;

  /// Pack the light list + camera/ambient/specular into a [ByteData] blob.
  ///
  /// Truncates to [kMaxLightsPerDraw]; extra lights are ignored so the fixed
  /// uniform array never overflows.
  ByteData build() {
    final data = ByteData(byteLength);
    final n = _lights.length > kMaxLightsPerDraw ? kMaxLightsPerDraw : _lights.length;

    data.setFloat32(0, ambient);
    data.setFloat32(4, specular);
    data.setFloat32(8, 0);
    data.setFloat32(12, 0);

    data.setFloat32(16, cameraPosition.x);
    data.setFloat32(20, cameraPosition.y);
    data.setFloat32(24, cameraPosition.z);
    data.setFloat32(28, 0);

    for (int i = 0; i < n; i++) {
      final light = _lights[i];
      final base = 32 + i * 64;
      if (light.isDirectional) {
        data.setFloat32(base + 0, light.direction.x);
        data.setFloat32(base + 4, light.direction.y);
        data.setFloat32(base + 8, light.direction.z);
        data.setFloat32(base + 12, 1); // isDirectional
        // data3.xyz unused for directional; w = isSpot = 0
        data.setFloat32(base + 48, 0);
        data.setFloat32(base + 52, 0);
        data.setFloat32(base + 56, 0);
        data.setFloat32(base + 60, 0);
      } else {
        data.setFloat32(base + 0, light.position.x);
        data.setFloat32(base + 4, light.position.y);
        data.setFloat32(base + 8, light.position.z);
        data.setFloat32(base + 12, 0); // not directional
      }

      data.setFloat32(base + 16, light.color.x);
      data.setFloat32(base + 20, light.color.y);
      data.setFloat32(base + 24, light.color.z);
      data.setFloat32(base + 28, light.intensity);

      data.setFloat32(base + 32, light.radius);
      data.setFloat32(base + 36, light.innerAngle);
      data.setFloat32(base + 40, light.outerAngle);
      data.setFloat32(base + 44, 0);

      if (light.isSpot) {
        data.setFloat32(base + 48, light.direction.x);
        data.setFloat32(base + 52, light.direction.y);
        data.setFloat32(base + 56, light.direction.z);
        data.setFloat32(base + 60, 1); // isSpot
      } else {
        data.setFloat32(base + 48, 0);
        data.setFloat32(base + 52, 0);
        data.setFloat32(base + 56, 0);
        data.setFloat32(base + 60, 0);
      }
    }

    // Zero any remaining light slots so stale values never leak in.
    for (int i = n; i < kMaxLightsPerDraw; i++) {
      final base = 32 + i * 64;
      for (int o = 0; o < 64; o += 4) {
        data.setFloat32(base + o, 0);
      }
    }
    return data;
  }
}

/// A pure shading function: base color -> lit color.
///
/// Applies Lambert diffuse for each light, optionally Phong specular from
/// [view] (the direction from surface toward the viewer), and clamps to [0,1].
/// [normal] must be unit length. [uv] samples [material.texture] (if any)
/// before lighting. [ambient] is the flat ambient factor in [0,1].
/// [position] is the surface point in the lights' space; point and spot
/// lights measure distance and direction from it.
///
/// A directional light's `direction` points from the surface toward the
/// light. The GPU shaders (`lit.frag`, WGSL) and the canvas device use the
/// same convention.
Vector4 shade({
  required Vector4 baseColor,
  required Vector3 normal,
  required List<Light> lights,
  Vector3? view,
  Material? material,
  Vector2? uv,
  double ambient = 0.25,
  Vector3? position,
}) {
  // Where the surface is, for point and spot lights (origin when not given).
  final at = position ?? Vector3.zero();
  // Texture sample modulates the base color.
  var color = baseColor;
  if (material?.texture != null && uv != null) {
    final t = material!.texture!.sample(uv.x, uv.y);
    color = Vector4(color.x * t.x, color.y * t.y, color.z * t.z, color.w);
  }

  var diffuse = Vector3.zero();
  var specular = Vector3.zero();

  for (final light in lights) {
    final li = light.intensity;
    final lightColor = Vector3(light.color.x, light.color.y, light.color.z);

    Vector3 dir;
    var attenuation = 1.0;
    if (light.isDirectional) {
      dir = light.direction.normalized();
    } else if (light.isSpot) {
      // Spot light: direction is from light toward surface.
      // Surface is treated at origin; light position is the spot position.
      final toLight = light.position - at;
      final dist = toLight.length;
      dir = dist > 1e-9 ? toLight / dist : Vector3.zero();
      // Distance attenuation
      if (light.radius > 0) {
        attenuation = _falloff(dist, light.radius);
      }
      // Cone attenuation (smooth step between inner and outer angle)
      final cosInner = math.cos(light.innerAngle);
      final cosOuter = math.cos(light.outerAngle);
      final ndotlSpot = (-dir).dot(light.direction); // direction from light to surface
      if (ndotlSpot < cosOuter) {
        attenuation = 0; // Outside outer cone
      } else if (ndotlSpot < cosInner) {
        // Smoothstep between inner and outer cone
        final t = (ndotlSpot - cosOuter) / (cosInner - cosOuter);
        attenuation *= t * t * (3.0 - 2.0 * t);
      }
      // Inside inner cone: attenuation unchanged (1.0)
    } else {
      // Point light
      // Surface is treated as at the origin; the caller supplies a world
      // position via [position] if needed (see LightingSystem).
      final toLight = light.position - at;
      final dist = toLight.length;
      dir = dist > 1e-9 ? toLight / dist : Vector3.zero();
      if (light.radius > 0) {
        attenuation = _falloff(dist, light.radius);
      }
    }

    final ndotl = normal.dot(dir);
    if (ndotl > 0) {
      diffuse += lightColor * (li * ndotl * attenuation);
    }

    if (view != null && ndotl > 0) {
      final half = (dir + view.normalized()).normalized();
      final ndoth = normal.dot(half);
      if (ndoth > 0) {
        final s = math.pow(ndoth, 32).toDouble() * attenuation * (material?.specular ?? 0.0);
        specular += lightColor * (li * s);
      }
    }
  }

  // Lit result = baseColor * diffuse + specular + ambient.
  final r = color.x * diffuse.x + specular.x + ambient * color.x;
  final g = color.y * diffuse.y + specular.y + ambient * color.y;
  final b = color.z * diffuse.z + specular.z + ambient * color.z;

  return Vector4(_clamp(r), _clamp(g), _clamp(b), color.w);
}

/// Falloff factor for a point light at [dist] with [radius].
double _falloff(double dist, double radius) {
  if (dist >= radius) return 0;
  final t = dist / radius;
  final f = 1.0 - t * t;
  return f * f;
}

double _clamp(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

/// An ECS system that shades every [MeshRender] entity each tick.
///
/// Collects [Light] sources from any [LightingComponent] on the world's
/// entities (or falls back to [lights] if set directly), then shades each
/// mesh's per-vertex colors in place so the render device uploads the lit
/// `position + color` list — no shader pipeline required.
class LightingSystem extends System {
  LightingSystem({List<Light>? lights, this.ambient = 0.25})
      : lights = lights ?? <Light>[];

  /// Lights used when no [LightingComponent] is present on the world.
  final List<Light> lights;

  /// Ambient factor in [0,1].
  final double ambient;

  /// What was shaded for each entity last time, so an unchanged mesh under
  /// unchanged lights keeps its shaded copy (render devices cache uploads by
  /// mesh identity, so a new copy every tick meant a new upload every tick).
  final Map<Entity, _Shaded> _cache = <Entity, _Shaded>{};

  /// The mesh an entity had before this system shaded it.
  Mesh sourceOf(Entity e, Mesh current) {
    final c = _cache[e];
    return c != null && identical(c.shaded, current) ? c.source : current;
  }

  static int _lightsKey(List<Light> lights, double ambient) {
    var h = ambient.hashCode;
    for (final l in lights) {
      h = Object.hash(h, l.isDirectional, l.intensity, l.radius, l.innerAngle,
          l.outerAngle, l.direction.x, l.direction.y, l.direction.z,
          l.position.x, l.position.y, l.position.z, l.color.x, l.color.y,
          l.color.z);
    }
    return h;
  }

  @override
  void update(World world, double dt) {
    // Gather lights from any LightingComponent on the world.
    final lightList = <Light>[];
    for (final e in world.query<LightingComponent>()) {
      final lc = world.componentOf<LightingComponent>(e);
      if (lc != null) lightList.addAll(lc.lights);
    }
    final lights = lightList.isEmpty ? this.lights : lightList;
    if (lights.isEmpty) return;

    final view = Vector3(0, 0, 1); // top-down-ish viewer.
    final material = Material(specular: 0.2);
    final key = _lightsKey(lights, ambient);
    final needsPosition = lights.any((l) => !l.isDirectional);

    final entities = world.query<MeshRender>();
    if (_cache.length > entities.length) {
      _cache.removeWhere((e, _) => world.componentOf<MeshRender>(e) == null);
    }
    for (final e in entities) {
      final render = world.componentOf<MeshRender>(e);
      if (render == null) continue;
      // Always shade from the unshaded source: shading last tick's output
      // again would compound the lighting every tick.
      final cached = _cache[e];
      final mesh = cached != null && identical(cached.shaded, render.mesh)
          ? cached.source
          : render.mesh;
      // Point and spot lights depend on where the entity is.
      Vector3? offset;
      if (needsPosition) {
        offset = world.componentOf<Transform>(e)?.position;
      }
      final where = offset == null ? 0 : Object.hash(offset.x, offset.y, offset.z);
      if (cached != null &&
          identical(cached.source, mesh) &&
          cached.key == key &&
          cached.where == where) {
        render.mesh = cached.shaded;
        continue;
      }
      final normals = mesh.computeNormals();

      final n = mesh.colors.length;
      final shaded = <Vector4>[];
      for (int i = 0; i < n; i++) {
        final normal = normals[i];
        final base = mesh.colors[i];
        final uv = mesh.uvs != null && i < mesh.uvs!.length ? mesh.uvs![i] : null;
        shaded.add(shade(
          baseColor: base,
          normal: normal,
          lights: lights,
          view: view,
          material: material,
          uv: uv,
          ambient: ambient,
          position: needsPosition
              ? (offset == null ? mesh.positions[i] : mesh.positions[i] + offset)
              : null,
        ));
      }
      // Swap in a shaded copy without mutating the source mesh.
      final out = mesh.withColors(shaded);
      _cache[e] = _Shaded(mesh, out, key, where);
      render.mesh = out;
    }
  }
}

class _Shaded {
  _Shaded(this.source, this.shaded, this.key, this.where);
  final Mesh source, shaded;
  final int key, where;
}
