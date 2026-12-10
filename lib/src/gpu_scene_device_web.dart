/// WebGPU scene device — the depth-buffered renderer behind [Scene3DView]
/// on the web.
///
/// It draws the same [DrawCommand] list as the canvas device, with the same
/// look (hemisphere ambient, directional / point / spot lights, Blinn-Phong
/// highlights, environment reflection, emissive, fog, planar shadows), but
/// per pixel and with a real depth buffer, so geometry may intersect freely
/// and no triangle sorting is needed. 4x multisampled.
///
/// Every draw has its own slot in one uniform buffer (bound with a dynamic
/// offset), so each object keeps its own transform. Opaque geometry is drawn
/// first with depth writes; see-through geometry after it, back to front,
/// without. Shadows are the casters flattened onto the ground plane, with
/// the stencil buffer keeping overlapping casters from darkening twice.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' show Vector3;

import 'canvas_render_device.dart';
import 'frustum.dart';
import 'gpu_scene_common.dart';
import 'image_texture.dart';
import 'instancing.dart';
import 'mesh.dart';
import 'render_system.dart';
import 'morph.dart' show MorphMesh;
import 'post_effects.dart';
import 'skinning.dart' show SkinnedMesh;
import 'surface.dart';

/// The post-processing passes (see post_effects.dart); the GLSL twins are
/// shaders/post_*.frag.
const String _postWgsl = r'''
struct Post {
  a: vec4f,     // exposure, tone mapping (0 none, 1 Reinhard, 2 ACES), bloom strength, bloom threshold
  b: vec4f,     // saturation, contrast, vignette, ambient occlusion strength
  c: vec4f,     // tint rgb, ambient occlusion radius
  proj: vec4f,  // projection x and y scale, near, far
  texel: vec4f, // 1 / source width, 1 / source height, soft knee, 0
};
@group(0) @binding(0) var<uniform> post: Post;
@group(0) @binding(1) var src: texture_2d<f32>;
@group(0) @binding(2) var smp: sampler;
@group(0) @binding(3) var src2: texture_2d<f32>;  // bloom (final)
@group(0) @binding(4) var src3: texture_2d<f32>;  // ambient occlusion (final)
@group(0) @binding(5) var depthTex: texture_2d<f32>; // depth (occlusion pass)

struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };

@vertex
fn vs(@builtin(vertex_index) i: u32) -> VOut {
  let p = vec2f(select(-1.0, 3.0, i == 1u), select(-1.0, 3.0, i == 2u));
  var o: VOut;
  o.pos = vec4f(p, 0.0, 1.0);
  o.uv = vec2f(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
  return o;
}

fn at(uv: vec2f, o: vec2f) -> vec3f { return textureSampleLevel(src, smp, uv + o * post.texel.xy, 0.0).rgb; }

@fragment
fn fsBright(i: VOut) -> @location(0) vec4f {
  let t = post.texel.xy;
  let c = (at(i.uv, vec2f(-1.0, -1.0)) + at(i.uv, vec2f(1.0, -1.0)) + at(i.uv, vec2f(-1.0, 1.0)) + at(i.uv, vec2f(1.0, 1.0))) * 0.25;
  let bright = max(c.r, max(c.g, c.b));
  let knee = post.a.w * post.texel.z + 1e-4;
  var soft = clamp(bright - post.a.w + knee, 0.0, 2.0 * knee);
  soft = soft * soft / (4.0 * knee);
  let keep = max(soft, bright - post.a.w) / max(bright, 1e-4);
  return vec4f(c * keep, 1.0);
}

@fragment
fn fsDown(i: VOut) -> @location(0) vec4f {
  var c = at(i.uv, vec2f(0.0)) * 0.125;
  c += (at(i.uv, vec2f(-1.0, -1.0)) + at(i.uv, vec2f(1.0, -1.0)) + at(i.uv, vec2f(-1.0, 1.0)) + at(i.uv, vec2f(1.0, 1.0))) * 0.125;
  c += (at(i.uv, vec2f(-2.0, -2.0)) + at(i.uv, vec2f(2.0, -2.0)) + at(i.uv, vec2f(-2.0, 2.0)) + at(i.uv, vec2f(2.0, 2.0))) * 0.03125;
  c += (at(i.uv, vec2f(0.0, -2.0)) + at(i.uv, vec2f(0.0, 2.0)) + at(i.uv, vec2f(-2.0, 0.0)) + at(i.uv, vec2f(2.0, 0.0))) * 0.0625;
  return vec4f(c, 1.0);
}

@fragment
fn fsUp(i: VOut) -> @location(0) vec4f {
  var c = at(i.uv, vec2f(0.0)) * 4.0;
  c += (at(i.uv, vec2f(-1.0, 0.0)) + at(i.uv, vec2f(1.0, 0.0)) + at(i.uv, vec2f(0.0, -1.0)) + at(i.uv, vec2f(0.0, 1.0))) * 2.0;
  c += at(i.uv, vec2f(-1.0, -1.0)) + at(i.uv, vec2f(1.0, -1.0)) + at(i.uv, vec2f(-1.0, 1.0)) + at(i.uv, vec2f(1.0, 1.0));
  return vec4f(c / 16.0, 1.0);
}

fn viewAt(uv: vec2f) -> vec3f {
  let size = vec2f(textureDimensions(depthTex));
  let d = textureLoad(depthTex, vec2i(clamp(uv, vec2f(0.0), vec2f(0.9999)) * size), 0).r;
  let ndc = d * 2.0 - 1.0;
  let n = post.proj.z;
  let f = post.proj.w;
  let z = 2.0 * n * f / ((f + n) - ndc * (f - n));
  return vec3f((uv.x * 2.0 - 1.0) * z / post.proj.x, (1.0 - uv.y * 2.0) * z / post.proj.y, z);
}

@fragment
fn fsAo(i: VOut) -> @location(0) vec4f {
  let size = vec2f(textureDimensions(depthTex));
  let d = textureLoad(depthTex, vec2i(i.uv * size), 0).r;
  let p = viewAt(i.uv);
  // The surface's normal, turned to face the camera (z grows away from it).
  var n = normalize(cross(dpdx(p), dpdy(p)));
  if (n.z > 0.0) { n = -n; }
  let radius = post.c.w;
  let r = vec2f(radius * post.proj.x, radius * post.proj.y) * 0.5 / p.z;
  let spin = fract(52.9829189 * fract(dot(i.pos.xy, vec2f(0.06711056, 0.00583715)))) * 6.2831853;
  var sum = 0.0;
  for (var k = 0; k < 12; k++) {
    let t = (f32(k) + 0.5) / 12.0;
    let ang = spin + f32(k) * 2.3999632;
    let q = viewAt(i.uv + vec2f(cos(ang), sin(ang)) * r * t);
    let v = q - p;
    let range = smoothstep(0.0, 1.0, radius / max(abs(q.z - p.z), 1e-4));
    sum += max(0.0, dot(v, n) - 0.002 * p.z) / (dot(v, v) + 0.01 * radius * radius) * range;
  }
  let ao = select(max(0.0, 1.0 - 2.0 * sum / 12.0 * radius), 1.0, d >= 0.9999);
  return vec4f(ao, ao, ao, 1.0);
}

@fragment
fn fsBlur(i: VOut) -> @location(0) vec4f {
  var s = 0.0;
  for (var y = -2; y < 2; y++) {
    for (var x = -2; x < 2; x++) {
      s += textureSampleLevel(src, smp, i.uv + (vec2f(f32(x), f32(y)) + 0.5) * post.texel.xy, 0.0).r;
    }
  }
  s /= 16.0;
  return vec4f(s, s, s, 1.0);
}

fn aces(x: vec3f) -> vec3f {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), vec3f(0.0), vec3f(1.0));
}

@fragment
fn fsFinal(i: VOut) -> @location(0) vec4f {
  let scene = textureSampleLevel(src, smp, i.uv, 0.0);
  let bloom = textureSampleLevel(src2, smp, i.uv, 0.0).rgb * post.a.z;
  let ao = mix(1.0, textureSampleLevel(src3, smp, i.uv, 0.0).r, post.b.w);
  var rgb = (scene.rgb * ao + bloom) * post.a.x;
  if (post.a.y > 1.5) {
    rgb = aces(rgb);
  } else if (post.a.y > 0.5) {
    rgb = rgb / (1.0 + rgb);
  }
  rgb *= post.c.rgb;
  let l = dot(rgb, vec3f(0.2126, 0.7152, 0.0722));
  rgb = mix(vec3f(l), rgb, post.b.x);
  rgb = (rgb - 0.5) * post.b.y + 0.5;
  let q = i.uv - 0.5;
  rgb *= 1.0 - post.b.z * smoothstep(0.2, 0.8, dot(q, q) * 2.0);
  // Bloom also lights up see-through background (the page behind).
  // (Its brightest channel, so a coloured glow keeps its colour.)
  let alpha = clamp(scene.a + max(bloom.r, max(bloom.g, bloom.b)), 0.0, 1.0);
  // Premultiplied out: colour never above alpha.
  return vec4f(min(clamp(rgb, vec3f(0.0), vec3f(1.0)), vec3f(alpha)), alpha);
}
''';

const String _wgsl = r'''
struct Frame {
  viewProj: mat4x4f,
  camPos: vec4f,      // xyz, w = ambient
  sky: vec4f,
  ground: vec4f,
  envSky: vec4f,
  envHorizon: vec4f,
  envGround: vec4f,
  fogColor: vec4f,    // rgb, w = on
  misc: vec4f,        // fogStart, fogEnd, lightCount, 0
  shadow: vec4f,      // planeY, opacity, spread, passes
  shadowDir: vec4f,
  lights: array<vec4f, 32>,
  cascades: array<mat4x4f, 4>, // each shadow cascade's light matrix
  shadowMap: vec4f,   // on, map size per cascade, cascade count, darkness
  splits: vec4f,      // each cascade's far distance from the camera
  offsets: vec4f,     // each cascade's normal offset (world units)
};
struct Draw {
  model: mat4x4f,
  n0: vec4f,
  n1: vec4f,
  n2: vec4f,
  tint: vec4f,
  surf: vec4f,        // specular, shininess, emissive, reflectivity
  flags: vec4f,       // unlit, shadow pass + 1 (0 = not a shadow), depth nudge, 0
  maps: vec4f,        // normal-map strength, roughness map on, emissive strength, occlusion strength
  uvA: vec4f,         // texture transform: u' = dot(uvA.xy, uv) + uvA.z
  uvB: vec4f,         //                    v' = dot(uvB.xy, uv) + uvB.z
  morphW: vec4f,      // weights of the four morph targets in m0..m2
  nUvA: vec4f,        // the normal map's own transform (rows as uvA / uvB)
  nUvB: vec4f,
  rUvA: vec4f,        // the roughness map's
  rUvB: vec4f,
  eUvA: vec4f,        // the emissive map's
  eUvB: vec4f,
  oUvA: vec4f,        // the occlusion map's
  oUvB: vec4f,
};
@group(0) @binding(0) var<uniform> frame: Frame;
@group(0) @binding(1) var shadowTex: texture_2d<f32>;
@group(1) @binding(0) var<uniform> draw: Draw;
struct Skin {
  joints: array<mat4x4f, 80>, // each joint's skin matrix (rest -> posed); kMaxGpuJoints
};
@group(1) @binding(1) var<uniform> skin: Skin;
@group(2) @binding(0) var tex: texture_2d<f32>;
@group(2) @binding(1) var smp: sampler;
@group(2) @binding(2) var normalTex: texture_2d<f32>;
@group(2) @binding(3) var roughTex: texture_2d<f32>;
@group(2) @binding(4) var emissiveTex: texture_2d<f32>;
@group(2) @binding(5) var occlusionTex: texture_2d<f32>;
// Each map's own wrap modes (glTF samplers); smp is the base texture's.
@group(2) @binding(6) var nSmp: sampler;
@group(2) @binding(7) var rSmp: sampler;
@group(2) @binding(8) var eSmp: sampler;
@group(2) @binding(9) var oSmp: sampler;

struct VOut {
  @builtin(position) clip: vec4f,
  @location(0) world: vec3f,
  @location(1) normal: vec3f,
  @location(2) color: vec4f,
  @location(3) depth: f32,
  @location(4) uv: vec2f,
  @location(5) tint: vec4f,
};

@vertex
fn vs(@location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) col: vec4f,
      @location(3) uv: vec2f, @location(4) m0: vec4f, @location(5) m1: vec4f,
      @location(6) m2: vec4f, @location(7) m3: vec4f, @location(8) itint: vec4f,
      @location(9) sj: vec4f, @location(10) sw: vec4f,
      @location(11) mo0: vec4u, @location(12) mo1: vec4u, @location(13) mo2: vec4u) -> VOut {
  var o: VOut;
  // Morph targets: add each target's offsets (half floats, see
  // packSceneMorph) at its weight; all zero for a draw without morphs.
  var mp = pos;
  var mn = nrm;
  if (dot(abs(draw.morphW), vec4f(1.0)) > 0.0) {
    var m = array<u32, 12>(mo0.x, mo0.y, mo0.z, mo0.w, mo1.x, mo1.y, mo1.z, mo1.w, mo2.x, mo2.y, mo2.z, mo2.w);
    for (var k = 0u; k < 4u; k++) {
      let h0 = unpack2x16float(m[k * 3u]);
      let h1 = unpack2x16float(m[k * 3u + 1u]);
      let h2 = unpack2x16float(m[k * 3u + 2u]);
      mp += draw.morphW[k] * vec3f(h0.x, h0.y, h1.x);
      mn += draw.morphW[k] * vec3f(h1.y, h2.x, h2.y);
    }
  }
  // A skinned draw: bend the (blended) rest shape by its four joints'
  // matrices.
  var bp = mp;
  var bn = mn;
  if (draw.uvA.w > 0.5) {
    let sm = skin.joints[u32(sj.x)] * sw.x + skin.joints[u32(sj.y)] * sw.y +
        skin.joints[u32(sj.z)] * sw.z + skin.joints[u32(sj.w)] * sw.w;
    bp = (sm * vec4f(mp, 1.0)).xyz;
    bn = (sm * vec4f(mn, 0.0)).xyz;
  }
  // The instance's transform comes first (identity for a plain draw), then
  // the draw's. Its normal matrix is the cofactor of its 3x3, right for any
  // scale; a mirrored copy flips it back.
  let local = (mat4x4f(m0, m1, m2, m3) * vec4f(bp, 1.0)).xyz;
  let mirror = select(1.0, -1.0, dot(m0.xyz, cross(m1.xyz, m2.xyz)) < 0.0);
  let ln = mat3x3f(cross(m1.xyz, m2.xyz), cross(m2.xyz, m0.xyz), cross(m0.xyz, m1.xyz)) * bn * mirror;
  var w = (draw.model * vec4f(local, 1.0)).xyz;
  if (draw.flags.y > 0.5) {
    // One of several shadow passes: tilt the light a little, a different
    // way each pass (points on a spiral), so the edge comes out soft and
    // softer the higher the caster is above the ground.
    let k = draw.flags.y - 1.0;
    let ang = k * 2.39996;
    let rad = sqrt((k + 0.5) / max(frame.shadow.w, 1.0)) * frame.shadow.z;
    var L = frame.shadowDir.xyz + vec3f(cos(ang) * rad, 0.0, sin(ang) * rad);
    L.y = min(L.y, -0.05);
    let t = (w.y - frame.shadow.x) / -L.y;
    w = vec3f(w.x + L.x * t, frame.shadow.x, w.z + L.z * t);
  }
  var clip = frame.viewProj * vec4f(w, 1.0);
  o.depth = clip.w;
  // The engine's projection maps depth to -1..1; WebGPU wants 0..1.
  clip.z = (clip.z + clip.w) * 0.5 - draw.flags.z * clip.w;
  o.clip = clip;
  o.world = w;
  o.normal = vec3f(dot(draw.n0.xyz, ln), dot(draw.n1.xyz, ln), dot(draw.n2.xyz, ln));
  o.color = col;
  o.uv = uv;
  o.tint = itint;
  return o;
}

// How much direct light reaches a point: 1 in the open, less in shadow.
// Picks the shadow cascade by the point's distance from the camera
// ([viewDepth]), looks the point up in that cascade's part of the shadow
// atlas (depth seen from the light) and averages a 3x3 neighbourhood for a
// soft edge.
fn lightReaching(world: vec3f, n: vec3f, viewDepth: f32) -> f32 {
  if (frame.shadowMap.x < 0.5) { return 1.0; }
  let count = i32(frame.shadowMap.z);
  var k = 0;
  loop {
    if (k >= count - 1 || viewDepth < frame.splits[k]) { break; }
    k++;
  }
  if (viewDepth >= frame.splits[k]) { return 1.0; } // beyond the last cascade
  // Push the sample out along the normal, further where the surface turns
  // edge-on to the light (where a fixed offset leaves speckled acne).
  let cosL = clamp(dot(n, -frame.shadowDir.xyz), 0.0, 1.0);
  let slope = sqrt(1.0 - cosL * cosL);
  let lp = frame.cascades[k] * vec4f(world + n * (frame.offsets[k] * (1.0 + 2.0 * slope)), 1.0);
  let uv = vec2f(lp.x * 0.5 + 0.5, 0.5 - lp.y * 0.5);
  let depth = (lp.z + lp.w) * 0.5;
  if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0 || depth >= 1.0) { return 1.0; }
  let size = frame.shadowMap.y;
  // A 3x3 texel average slid by the point's position between texels (4x4
  // tests, the outer ones weighted by how far in it is), so a shadow edge
  // blends smoothly instead of stepping texel by texel.
  let t = uv * size - 0.5;
  let fl = floor(t);
  let f = t - fl;
  let at = vec2i(fl);
  let top = i32(size) - 1;
  let cell = vec2i(k * i32(size), 0);
  var lit = 0.0;
  for (var y = -1; y <= 2; y++) {
    var wy = 1.0;
    if (y == -1) { wy = 1.0 - f.y; } else if (y == 2) { wy = f.y; }
    for (var x = -1; x <= 2; x++) {
      var wx = 1.0;
      if (x == -1) { wx = 1.0 - f.x; } else if (x == 2) { wx = f.x; }
      let p = clamp(at + vec2i(x, y), vec2i(0), vec2i(top)) + cell;
      if (depth - 0.0015 <= textureLoad(shadowTex, p, 0).r) { lit += wx * wy; }
    }
  }
  var shade = frame.shadowMap.w * (1.0 - lit / 9.0);
  // Fade out toward the edge of the outermost box, so a shadow crossing it
  // (a car driving out of range) dissolves instead of popping off.
  if (k == count - 1) {
    let e = min(uv, vec2f(1.0) - uv);
    shade *= clamp(min(e.x, e.y) * 8.0, 0.0, 1.0);
  }
  return 1.0 - shade;
}

@fragment
fn fsDepth(i: VOut) -> @location(0) vec4f {
  return vec4f(i.clip.z, 0.0, 0.0, 1.0);
}

@fragment
fn fs(i: VOut, @builtin(front_facing) front: bool) -> @location(0) vec4f {
  // Every map is sampled up front (derivatives and implicit-LOD sampling
  // must stay in uniform control flow); the flags in draw.maps say which
  // ones to use.
  // Each map has its own texture transform (the surface's by default).
  let uv = vec2f(dot(draw.uvA.xy, i.uv) + draw.uvA.z, dot(draw.uvB.xy, i.uv) + draw.uvB.z);
  let nUv = vec2f(dot(draw.nUvA.xy, i.uv) + draw.nUvA.z, dot(draw.nUvB.xy, i.uv) + draw.nUvB.z);
  let rUv = vec2f(dot(draw.rUvA.xy, i.uv) + draw.rUvA.z, dot(draw.rUvB.xy, i.uv) + draw.rUvB.z);
  let eUv = vec2f(dot(draw.eUvA.xy, i.uv) + draw.eUvA.z, dot(draw.eUvB.xy, i.uv) + draw.eUvB.z);
  let oUv = vec2f(dot(draw.oUvA.xy, i.uv) + draw.oUvA.z, dot(draw.oUvB.xy, i.uv) + draw.oUvB.z);
  let base = i.color * draw.tint * i.tint * textureSample(tex, smp, uv);
  let nm = textureSample(normalTex, nSmp, nUv).xyz * 2.0 - 1.0;
  let mr = textureSample(roughTex, rSmp, rUv);
  let em = textureSample(emissiveTex, eSmp, eUv).rgb;
  let ao = mix(1.0, textureSample(occlusionTex, oSmp, oUv).r, draw.maps.w);
  let dp1 = dpdx(i.world);
  let dp2 = dpdy(i.world);
  // The tangent frame follows the normal map's own coordinates.
  let duv1 = dpdx(nUv);
  let duv2 = dpdy(nUv);
  var rgb = base.rgb;
  if (draw.flags.x < 0.5) {
    var n = normalize(i.normal);
    if (!front) { n = -n; }
    if (draw.maps.x != 0.0) {
      // Tangent frame from screen-space derivatives (no tangent attribute
      // needed): t follows u, b follows v (which runs down the image).
      let p2 = cross(dp2, n);
      let p1 = cross(n, dp1);
      let t = p2 * duv1.x + p1 * duv2.x;
      let b = p2 * duv1.y + p1 * duv2.y;
      let len2 = max(dot(t, t), dot(b, b));
      if (len2 > 1e-20) {
        let kk = inverseSqrt(len2);
        // Framebuffer y runs down the screen, which flips both derivative
        // axes: the true tangent is -t and the true bitangent (down the
        // image) is -b. The map's +x is right (+tangent) and its +y is up the
        // image (-bitangent), so: x -> -t, y -> +b.
        let m = vec3f(-nm.x * draw.maps.x, nm.y * draw.maps.x, max(nm.z, 0.05));
        n = normalize(t * kk * m.x + b * kk * m.y + n * m.z);
      }
    }
    var specK = draw.surf.x;
    var shininess = draw.surf.y;
    var reflectK = draw.surf.w;
    var specTint = vec3f(1.0);
    if (draw.maps.y > 0.5) {
      let r = mr.g;
      specK = specK * (1.0 - 0.85 * r);
      shininess = mix(shininess, 4.0, r);
      reflectK = reflectK * (1.0 - r);
      specTint = mix(vec3f(1.0), base.rgb, mr.b);
    }
    let v = normalize(frame.camPos.xyz - i.world);
    // Occlusion shades the light from all around (ambient, reflections).
    var ambient = frame.camPos.w * mix(frame.ground.rgb, frame.sky.rgb, n.y * 0.5 + 0.5) * ao;
    // Cartoon shading: the sky lights it evenly (no gradient over the
    // form), and the lamps' light falls in flat bands.
    let bands = draw.n0.w;
    if (bands > 0.5) {
      ambient = frame.camPos.w * mix(frame.ground.rgb, frame.sky.rgb, 0.7) * ao;
    }
    var diff = vec3f(0.0);
    var full = vec3f(0.0); // all the lamps' light, as if square on
    var spec = vec3f(0.0);
    let count = i32(frame.misc.z);
    for (var k = 0; k < count; k++) {
      let l0 = frame.lights[k * 4];
      let l1 = frame.lights[k * 4 + 1];
      let l2 = frame.lights[k * 4 + 2];
      let l3 = frame.lights[k * 4 + 3];
      var dir = l0.xyz;
      var att = 1.0;
      if (l0.w > 0.5) {
        let to = l0.xyz - i.world;
        let dist = length(to);
        dir = to / max(dist, 1e-6);
        if (l1.w > 0.0) {
          let t = clamp(dist / l1.w, 0.0, 1.0);
          let f = 1.0 - t * t;
          att = f * f;
        }
        if (l0.w > 1.5) {
          let c = -dot(dir, l3.xyz);
          att = att * smoothstep(l2.y, l2.x, c);
        }
      }
      let ndl = max(dot(n, dir), 0.0);
      diff += l1.rgb * (ndl * att);
      full += l1.rgb * att;
      if (ndl > 0.0 && specK > 0.0) {
        let h = normalize(dir + v);
        spec += l1.rgb * (pow(max(dot(n, h), 0.0), shininess) * att * specK);
      }
    }
    // Shadow dims the light that comes straight from the lamps; ambient
    // and reflections stay.
    var reach = lightReaching(i.world, normalize(i.normal), i.depth);
    if (bands > 0.5) {
      // One set of bands for all the lamps together (as a drawing has one
      // light), shadow included.
      let x = dot(diff, vec3f(1.0)) / max(dot(full, vec3f(1.0)), 1e-4) * smoothstep(0.35, 0.65, reach) * bands;
      // The darkest band keeps 45% of the light, as a drawing's shading
      // only tones the colour down.
      diff = full * (0.45 + 0.55 * (min(floor(x), bands - 1.0) + smoothstep(0.4, 0.6, fract(x)) + step(bands, x)) / bands);
      reach = 1.0;
    }
    diff = ambient + diff * reach;
    spec = spec * reach;
    if (reflectK > 0.0) {
      let ndv = max(dot(n, v), 0.0);
      let ry = 2.0 * ndv * n.y - v.y;
      let f = 1.0 - ndv;
      let fres = reflectK * (0.25 + 0.75 * f * f * f);
      var env = mix(frame.envHorizon.rgb, frame.envSky.rgb, clamp(ry, 0.0, 1.0));
      if (ry < 0.0) {
        env = mix(frame.envHorizon.rgb, frame.envGround.rgb, clamp(-ry, 0.0, 1.0));
      }
      spec += env * fres * ao;
    }
    let lit = 1.0 - draw.surf.z;
    rgb = base.rgb * (diff * lit + draw.surf.z) + spec * specTint * lit;
  } else {
    // Unlit surfaces (a painted floor, road markings) still take shadow.
    rgb = rgb * lightReaching(i.world, vec3f(0.0, 1.0, 0.0), i.depth);
  }
  rgb += em * draw.maps.z;
  if (frame.fogColor.w > 0.5) {
    let f = clamp((i.depth - frame.misc.x) / (frame.misc.y - frame.misc.x), 0.0, 1.0);
    rgb = mix(rgb, frame.fogColor.rgb, f);
  }
  // Not clamped above: brighter than white survives into a post-effects
  // (high dynamic range) image; an ordinary target clamps on its own.
  rgb = max(rgb, vec3f(0.0));
  // A shadow catcher draws only the shadow on it (over what is behind).
  if (draw.uvB.w > 0.5) {
    return vec4f(0.0, 0.0, 0.0, 1.0 - lightReaching(i.world, vec3f(0.0, 1.0, 0.0), i.depth));
  }
  return vec4f(rgb * base.a, base.a);
}

@fragment
fn fsShadow() -> @location(0) vec4f {
  return vec4f(0.0, 0.0, 0.0, frame.shadow.y / max(frame.shadow.w, 1.0));
}
''';

const int _frameFloats = kSceneFrameFloats;
const int _drawStride = 512; // bytes: one draw's uniform slot (256-aligned, >= kSceneDrawBytes)
const int _drawFloats = _drawStride ~/ 4;
const int _vertexFloats = kSceneVertexFloats;

JSObject _js(Map<String, Object?> map) => map.jsify()! as JSObject;

class _GpuMesh {
  _GpuMesh(this.buffer, this.vertexCount, this.seeThrough, this.center, this.radius);
  final JSObject buffer;
  final int vertexCount;

  /// Any vertex alpha below 1.
  final bool seeThrough;

  /// Local bounding sphere (for culling).
  final Vector3 center;
  final double radius;
}

class _Item {
  _Item(this.cmd, this.mesh, this.slot, this.key, this.instances, this.count, [this.sphere]);
  final DrawCommand cmd;

  /// Byte offset of this draw's skin matrices (0: not skinned), and its
  /// joints-and-weights vertex buffer.
  int skinOffset = 0;
  JSObject? skinVerts;

  /// A morphed draw's packed target offsets (null: zeros).
  JSObject? morphVerts;

  /// Where it draws, in world space (shadow casters, for cascade culling).
  final SceneSphere? sphere;
  final _GpuMesh mesh;
  final int slot;
  final double key;

  /// Per-copy data and how many copies (one identity copy for a plain draw).
  final JSObject instances;
  final int count;
}

/// A skin's joints and weights on the GPU, for a mesh of [vertices].
class _GpuSkin {
  _GpuSkin(this.buffer, this.vertices);
  final JSObject buffer;
  final int vertices;
}

/// The main pass's pipelines for one target format.
class _MainPipelines {
  _MainPipelines(this.opaque, this.opaqueBoth, this.blend, this.blendBoth, this.shadows);
  final JSObject opaque, opaqueBoth, blend, blendBoth;
  final List<JSObject> shadows;
}

/// A morph's packed target offsets on the GPU, for one set of targets.
class _GpuMorph {
  _GpuMorph(this.buffer, this.vertices, this.version);
  final JSObject buffer;
  final int vertices, version;
}

/// An [InstancedMesh]'s data on the GPU.
class _GpuInstances {
  _GpuInstances(this.buffer, this.capacity);
  final JSObject buffer;
  final int capacity;
  int version = -1;
}

/// Draws [DrawCommand]s with WebGPU into an HTML canvas.
class GpuSceneDevice {
  GpuSceneDevice._(this._canvas, this._device, this._context, this._format);

  final JSObject _canvas, _device, _context;
  final String _format;
  late final JSObject _queue = _device.getProperty<JSObject>('queue'.toJS);

  late final JSObject _frameBuffer, _drawLayout, _textureLayout;
  late JSObject _frameGroup;
  late final JSObject _white;
  late final ImageTexture _whiteTexture;
  final Expando<JSObject> _textures = Expando<JSObject>('sceneGpuTexture');
  final Map<(ImageTexture?, ImageTexture?, ImageTexture?, ImageTexture?, ImageTexture?), JSObject>
      _surfaceGroups = <(ImageTexture?, ImageTexture?, ImageTexture?, ImageTexture?, ImageTexture?), JSObject>{};
  final Map<(TextureWrap, TextureWrap), JSObject> _samplers = <(TextureWrap, TextureWrap), JSObject>{};
  JSObject? _drawBuffer, _drawGroup;
  int _drawCapacity = 0;
  Float32List _drawData = Float32List(0);
  final Float32List _frameData = Float32List(_frameFloats);

  late final JSObject _opaque, _opaqueBoth, _blend, _blendBoth, _depthOnly;
  late final JSObject _frameLayout;

  /// One frame block (buffer and bind group) per shadow cascade's pass.
  final List<JSObject> _lightFrameBuffers = <JSObject>[], _lightFrameGroups = <JSObject>[];
  final Float32List _lightFrameData = Float32List(_frameFloats);
  JSObject? _shadowColor, _shadowDepth;
  int _shadowSize = 0, _shadowCount = 0;

  /// (Re)make the shadow atlas ([count] maps of [size] pixels square, side
  /// by side) and the frame bind group that samples it.
  void _ensureShadowMap(int size, [int count = 1]) {
    if (size == _shadowSize && count == _shadowCount) return;
    _shadowSize = size;
    _shadowCount = count;
    _shadowColor?.callMethod<JSAny?>('destroy'.toJS);
    _shadowDepth?.callMethod<JSAny?>('destroy'.toJS);
    final color = _shadowColor = _create('createTexture', <String, Object?>{
      'size': <int>[size * count, size],
      'format': 'r32float',
      'usage': 0x10 | 0x04,
    });
    _shadowDepth = _create('createTexture', <String, Object?>{
      'size': <int>[size * count, size],
      'format': 'depth24plus-stencil8',
      'usage': 0x10,
    });
    _frameGroup = _device.callMethod<JSObject>(
        'createBindGroup'.toJS,
        _js(<String, Object?>{})
          ..setProperty('layout'.toJS, _frameLayout)
          ..setProperty(
              'entries'.toJS,
              <JSObject>[
                _js(<String, Object?>{'binding': 0})
                  ..setProperty('resource'.toJS,
                      _js(<String, Object?>{})..setProperty('buffer'.toJS, _frameBuffer)),
                _js(<String, Object?>{'binding': 1})
                  ..setProperty('resource'.toJS, color.callMethod<JSObject>('createView'.toJS)),
              ].toJS));
  }

  /// One shadow pipeline per pass, each testing and setting its own
  /// stencil bit so a pixel takes each pass's shadow once.
  final List<JSObject> _shadowPasses = <JSObject>[];
  JSObject? _color, _depth;
  int _width = 0, _height = 0;
  final Expando<_GpuMesh> _meshes = Expando<_GpuMesh>('sceneGpuMesh');
  bool _lost = false;

  /// Triangles submitted by the last [render] (shadow copies not counted).
  int trianglesDrawn = 0;

  /// Draws skipped by the last [render] for being off screen (shadow
  /// casters among them still go into the shadow map).
  int drawsCulled = 0;

  /// Copies of instanced batches skipped by the last [render] for being off
  /// screen (they still cast shadows).
  int copiesCulled = 0;

  final Expando<_GpuInstances> _visibleBuffers = Expando<_GpuInstances>('sceneGpuVisible');

  /// [v]'s packed copies on the GPU, uploaded when they change.
  JSObject _visibleBufferOf(SceneVisibleCopies v) {
    var b = _visibleBuffers[v];
    final capacity = v.data.length ~/ kInstanceFloats;
    if (b == null || b.capacity < v.count) {
      b?.buffer.callMethod<JSAny?>('destroy'.toJS);
      b = _visibleBuffers[v] = _GpuInstances(
          _create('createBuffer', <String, Object?>{'size': capacity * kInstanceFloats * 4, 'usage': 0x20 | 0x8}),
          capacity);
    }
    if (b.version != v.version) {
      _queue.callMethodVarArgs<JSAny?>('writeBuffer'.toJS, <JSAny?>[
        b.buffer, 0.toJS, v.data.toJS, 0.toJS, (v.count * kInstanceFloats).toJS,
      ]);
      b.version = v.version;
    }
    return b.buffer;
  }

  /// Whether the browser exposes WebGPU.
  static bool get isSupported {
    final nav = globalContext.getProperty<JSObject?>('navigator'.toJS);
    return nav != null && nav.has('gpu');
  }

  /// This device draws into an HTML canvas that the view hosts.
  static bool get usesHtmlCanvas => true;

  /// Always null here: the frame goes straight to the canvas.
  Object? get image => null;

  /// Create a device drawing into [canvasElement] (an `HTMLCanvasElement`).
  /// Returns null when WebGPU is missing or refuses an adapter.
  static Future<GpuSceneDevice?> create([Object? canvasElement]) async {
    if (!isSupported || canvasElement == null) return null;
    try {
      final canvas = canvasElement as JSObject;
      final gpu = globalContext
          .getProperty<JSObject>('navigator'.toJS)
          .getProperty<JSObject>('gpu'.toJS);
      final adapter = await gpu
          .callMethod<JSPromise<JSObject?>>('requestAdapter'.toJS)
          .toDart;
      if (adapter == null) return null;
      final device = await adapter
          .callMethod<JSPromise<JSObject?>>('requestDevice'.toJS)
          .toDart;
      if (device == null) return null;
      final context =
          canvas.callMethod<JSObject?>('getContext'.toJS, 'webgpu'.toJS);
      if (context == null) return null;
      final format = gpu
          .callMethod<JSString>('getPreferredCanvasFormat'.toJS)
          .toDart;
      context.callMethod<JSAny?>(
          'configure'.toJS,
          _js(<String, Object?>{'format': format, 'alphaMode': 'premultiplied'})
            ..setProperty('device'.toJS, device));
      final self = GpuSceneDevice._(canvas, device, context, format);
      self._build();
      device.getProperty<JSPromise<JSAny?>>('lost'.toJS).toDart.then((_) {
        self._lost = true;
      });
      return self;
    } catch (_) {
      return null;
    }
  }

  /// False once the browser has taken the device away (the view then falls
  /// back to the canvas device).
  /// Why the last [create] failed, for diagnostics.
  static String? lastError;

  bool get isAlive => !_lost;

  JSObject _create(String method, Map<String, Object?> desc,
      [void Function(JSObject d)? patch]) {
    final d = _js(desc);
    patch?.call(d);
    return _device.callMethod<JSObject>(method.toJS, d);
  }

  void _build() {
    final module = _create('createShaderModule', <String, Object?>{'code': _wgsl});
    const frameEntry = <String, Object?>{
      'binding': 0,
      'visibility': 3,
      'buffer': <String, Object?>{'type': 'uniform'},
    };
    _frameLayout = _create('createBindGroupLayout', <String, Object?>{
      'entries': <Object?>[
        frameEntry,
        <String, Object?>{
          'binding': 1,
          'visibility': 2,
          'texture': <String, Object?>{'sampleType': 'unfilterable-float'},
        },
      ],
    });
    final frameLayout = _frameLayout;
    // The shadow-map pass cannot have the map bound while it draws into it.
    final lightFrameLayout = _create('createBindGroupLayout', <String, Object?>{
      'entries': <Object?>[frameEntry],
    });
    _drawLayout = _create('createBindGroupLayout', <String, Object?>{
      'entries': <Object?>[
        <String, Object?>{
          'binding': 0,
          'visibility': 3,
          'buffer': <String, Object?>{
            'type': 'uniform',
            'hasDynamicOffset': true,
            'minBindingSize': kSceneDrawBytes,
          },
        },
        <String, Object?>{
          'binding': 1,
          'visibility': 1,
          'buffer': <String, Object?>{
            'type': 'uniform',
            'hasDynamicOffset': true,
            'minBindingSize': kSceneSkinBytes,
          },
        },
      ],
    });
    _textureLayout = _create('createBindGroupLayout', <String, Object?>{
      'entries': <Object?>[
        <String, Object?>{'binding': 0, 'visibility': 2, 'texture': <String, Object?>{}},
        <String, Object?>{'binding': 1, 'visibility': 2, 'sampler': <String, Object?>{}},
        <String, Object?>{'binding': 2, 'visibility': 2, 'texture': <String, Object?>{}},
        <String, Object?>{'binding': 3, 'visibility': 2, 'texture': <String, Object?>{}},
        <String, Object?>{'binding': 4, 'visibility': 2, 'texture': <String, Object?>{}},
        <String, Object?>{'binding': 5, 'visibility': 2, 'texture': <String, Object?>{}},
        for (int b = 6; b <= 9; b++) <String, Object?>{'binding': b, 'visibility': 2, 'sampler': <String, Object?>{}},
      ],
    });
    final layout = _device.callMethod<JSObject>(
        'createPipelineLayout'.toJS,
        _js(<String, Object?>{})
          ..setProperty('bindGroupLayouts'.toJS,
              <JSObject>[frameLayout, _drawLayout, _textureLayout].toJS));
    _whiteTexture = ImageTexture(1, 1, Uint8List.fromList(<int>[255, 255, 255, 255]));
    _white = _surfaceGroup(null, null, null, null);

    _frameBuffer = _create('createBuffer',
        <String, Object?>{'size': _frameFloats * 4, 'usage': 0x40 | 0x8});
    for (int k = 0; k < kMaxShadowCascades; k++) {
      final buffer = _create('createBuffer',
          <String, Object?>{'size': _frameFloats * 4, 'usage': 0x40 | 0x8});
      _lightFrameBuffers.add(buffer);
      _lightFrameGroups.add(_device.callMethod<JSObject>(
          'createBindGroup'.toJS,
          _js(<String, Object?>{})
            ..setProperty('layout'.toJS, lightFrameLayout)
            ..setProperty(
                'entries'.toJS,
                <JSObject>[
                  _js(<String, Object?>{'binding': 0})
                    ..setProperty('resource'.toJS,
                        _js(<String, Object?>{})..setProperty('buffer'.toJS, buffer)),
                ].toJS)));
    }
    final lightLayout = _device.callMethod<JSObject>(
        'createPipelineLayout'.toJS,
        _js(<String, Object?>{})
          ..setProperty('bindGroupLayouts'.toJS,
              <JSObject>[lightFrameLayout, _drawLayout, _textureLayout].toJS));
    _ensureShadowMap(1);

    JSObject pipeline({
      required String fragment,
      required bool depthWrite,
      required String cull,
      int? stencilBit,
      bool shadowMap = false,
      String? format,
    }) {
      final stencil = stencilBit != null;
      final face = <String, Object?>{
        'compare': stencil ? 'not-equal' : 'always',
        'passOp': stencil ? 'replace' : 'keep',
      };
      final d = _js(<String, Object?>{
        'primitive': <String, Object?>{'topology': 'triangle-list', 'cullMode': cull},
        'multisample': <String, Object?>{'count': shadowMap ? 1 : 4},
        'depthStencil': <String, Object?>{
          'format': 'depth24plus-stencil8',
          'depthWriteEnabled': depthWrite,
          'depthCompare': 'less-equal',
          'stencilFront': face,
          'stencilBack': face,
          'stencilReadMask': stencilBit ?? 0xFF,
          'stencilWriteMask': stencilBit ?? 0xFF,
        },
      });
      d.setProperty('layout'.toJS, shadowMap ? lightLayout : layout);
      d.setProperty(
          'vertex'.toJS,
          _js(<String, Object?>{
            'entryPoint': 'vs',
            'buffers': <Object?>[
              <String, Object?>{
                'arrayStride': _vertexFloats * 4,
                'attributes': <Object?>[
                  <String, Object?>{'shaderLocation': 0, 'offset': 0, 'format': 'float32x3'},
                  <String, Object?>{'shaderLocation': 1, 'offset': 12, 'format': 'float32x3'},
                  <String, Object?>{'shaderLocation': 2, 'offset': 24, 'format': 'float32x4'},
                  <String, Object?>{'shaderLocation': 3, 'offset': 40, 'format': 'float32x2'},
                ],
              },
              // Per copy: a 4x4 transform and a tint (InstancedMesh).
              <String, Object?>{
                'arrayStride': kInstanceFloats * 4,
                'stepMode': 'instance',
                'attributes': <Object?>[
                  for (int k = 0; k < 5; k++)
                    <String, Object?>{'shaderLocation': 4 + k, 'offset': k * 16, 'format': 'float32x4'},
                ],
              },
              // Per vertex of a skinned mesh: four joints and four weights.
              <String, Object?>{
                'arrayStride': kSceneSkinFloats * 4,
                'attributes': <Object?>[
                  <String, Object?>{'shaderLocation': 9, 'offset': 0, 'format': 'float32x4'},
                  <String, Object?>{'shaderLocation': 10, 'offset': 16, 'format': 'float32x4'},
                ],
              },
              // Per vertex of a morphed mesh: four targets' offsets as half floats.
              <String, Object?>{
                'arrayStride': kSceneMorphWords * 4,
                'attributes': <Object?>[
                  for (int k = 0; k < 3; k++)
                    <String, Object?>{'shaderLocation': 11 + k, 'offset': k * 16, 'format': 'uint32x4'},
                ],
              },
            ],
          })
            ..setProperty('module'.toJS, module));
      // Colors leave the shader premultiplied, for a canvas that composites
      // over the page.
      const blend = <String, Object?>{
        'srcFactor': 'one',
        'dstFactor': 'one-minus-src-alpha',
        'operation': 'add',
      };
      d.setProperty(
          'fragment'.toJS,
          _js(<String, Object?>{
            'entryPoint': fragment,
            'targets': <Object?>[
              shadowMap
                  ? <String, Object?>{'format': 'r32float'}
                  : <String, Object?>{
                      'format': format ?? _format,
                      'blend': <String, Object?>{'color': blend, 'alpha': blend},
                    },
            ],
          })
            ..setProperty('module'.toJS, module));
      return _device.callMethod<JSObject>('createRenderPipeline'.toJS, d);
    }

    _depthOnly = pipeline(
        fragment: 'fsDepth', depthWrite: true, cull: 'none', shadowMap: true);
    _opaque = pipeline(fragment: 'fs', depthWrite: true, cull: 'back');
    _opaqueBoth = pipeline(fragment: 'fs', depthWrite: true, cull: 'none');
    _blend = pipeline(fragment: 'fs', depthWrite: false, cull: 'back');
    _blendBoth = pipeline(fragment: 'fs', depthWrite: false, cull: 'none');
    for (int k = 0; k < 8; k++) {
      _shadowPasses.add(pipeline(
          fragment: 'fsShadow', depthWrite: false, cull: 'none', stencilBit: 1 << k));
    }
    // The same drawing into a high-dynamic-range image, for post effects;
    // made the first time they are on.
    _hdrPipelines = () => _MainPipelines(
          pipeline(fragment: 'fs', depthWrite: true, cull: 'back', format: 'rgba16float'),
          pipeline(fragment: 'fs', depthWrite: true, cull: 'none', format: 'rgba16float'),
          pipeline(fragment: 'fs', depthWrite: false, cull: 'back', format: 'rgba16float'),
          pipeline(fragment: 'fs', depthWrite: false, cull: 'none', format: 'rgba16float'),
          <JSObject>[
            for (int k = 0; k < 8; k++)
              pipeline(fragment: 'fsShadow', depthWrite: false, cull: 'none', stencilBit: 1 << k, format: 'rgba16float'),
          ],
        );
    _depthFrameBuffer = _create('createBuffer', <String, Object?>{'size': _frameFloats * 4, 'usage': 0x40 | 0x8});
    _depthFrameGroup = _device.callMethod<JSObject>(
        'createBindGroup'.toJS,
        _js(<String, Object?>{})
          ..setProperty('layout'.toJS, lightFrameLayout)
          ..setProperty(
              'entries'.toJS,
              <JSObject>[
                _js(<String, Object?>{'binding': 0})
                  ..setProperty('resource'.toJS, _js(<String, Object?>{})..setProperty('buffer'.toJS, _depthFrameBuffer)),
              ].toJS));
  }

  // --- Post-processing (see post_effects.dart).

  late final _MainPipelines Function() _hdrPipelines;
  _MainPipelines? _hdrSet;
  late final JSObject _depthFrameBuffer, _depthFrameGroup;
  JSObject? _hdrMsaa, _hdr, _aoDepth, _aoDepthStencil, _aoA, _aoB;
  final List<JSObject> _bloom = <JSObject>[];
  final List<(int, int)> _bloomSizes = <(int, int)>[];
  int _postW = 0, _postH = 0;
  static const int _bloomLevels = 5;

  late final JSObject _postModule = _create('createShaderModule', <String, Object?>{'code': _postWgsl});
  late final JSObject _postLayout = _create('createBindGroupLayout', <String, Object?>{
    'entries': <Object?>[
      <String, Object?>{
        'binding': 0,
        'visibility': 2,
        'buffer': <String, Object?>{'type': 'uniform', 'hasDynamicOffset': true, 'minBindingSize': 80},
      },
      <String, Object?>{'binding': 1, 'visibility': 2, 'texture': <String, Object?>{}},
      <String, Object?>{'binding': 2, 'visibility': 2, 'sampler': <String, Object?>{}},
      <String, Object?>{'binding': 3, 'visibility': 2, 'texture': <String, Object?>{}},
      <String, Object?>{'binding': 4, 'visibility': 2, 'texture': <String, Object?>{}},
      <String, Object?>{
        'binding': 5,
        'visibility': 2,
        'texture': <String, Object?>{'sampleType': 'unfilterable-float'},
      },
    ],
  });
  late final JSObject _postSampler = _create('createSampler', <String, Object?>{
    'magFilter': 'linear',
    'minFilter': 'linear',
    'addressModeU': 'clamp-to-edge',
    'addressModeV': 'clamp-to-edge',
  });
  // One 256-byte uniform slot per pass in a frame.
  static const int _postSlots = 24;
  late final JSObject _postUniforms =
      _create('createBuffer', <String, Object?>{'size': _postSlots * 256, 'usage': 0x40 | 0x8});
  final Float32List _postData = Float32List(_postSlots * 64);
  late final JSObject _blackView = _view(ImageTexture(1, 1, Uint8List.fromList(<int>[0, 0, 0, 255])));
  late final JSObject _dummyDepth = _create('createTexture', <String, Object?>{
    'size': <int>[1, 1],
    'format': 'r32float',
    'usage': 0x04 | 0x10,
  });
  final Map<String, JSObject> _postPipelines = <String, JSObject>{};

  JSObject _postPipeline(String entry, String format, {bool add = false}) =>
      _postPipelines['$entry/$format/$add'] ??= _device.callMethod<JSObject>(
          'createRenderPipeline'.toJS,
          _js(<String, Object?>{
            'primitive': <String, Object?>{'topology': 'triangle-list'},
          })
            ..setProperty(
                'layout'.toJS,
                _device.callMethod<JSObject>('createPipelineLayout'.toJS,
                    _js(<String, Object?>{})..setProperty('bindGroupLayouts'.toJS, <JSObject>[_postLayout].toJS)))
            ..setProperty('vertex'.toJS, _js(<String, Object?>{'entryPoint': 'vs'})..setProperty('module'.toJS, _postModule))
            ..setProperty(
                'fragment'.toJS,
                _js(<String, Object?>{
                  'entryPoint': entry,
                  'targets': <Object?>[
                    <String, Object?>{
                      'format': format,
                      if (add)
                        'blend': <String, Object?>{
                          'color': <String, Object?>{'srcFactor': 'one', 'dstFactor': 'one', 'operation': 'add'},
                          'alpha': <String, Object?>{'srcFactor': 'one', 'dstFactor': 'one', 'operation': 'add'},
                        },
                    },
                  ],
                })
                  ..setProperty('module'.toJS, _postModule)));

  JSObject _texture2d(int w, int h, String format, {int usage = 0x10 | 0x04, int samples = 1}) =>
      _create('createTexture', <String, Object?>{
        'size': <int>[w, h],
        'format': format,
        'usage': usage,
        'sampleCount': samples,
      });

  void _ensurePostTargets(int w, int h) {
    if (w == _postW && h == _postH && _hdr != null) return;
    _postW = w;
    _postH = h;
    for (final t in <JSObject?>[_hdrMsaa, _hdr, _aoDepth, _aoDepthStencil, _aoA, _aoB, ..._bloom]) {
      t?.callMethod<JSAny?>('destroy'.toJS);
    }
    _hdrMsaa = _texture2d(w, h, 'rgba16float', usage: 0x10, samples: 4);
    _hdr = _texture2d(w, h, 'rgba16float');
    _bloom.clear();
    _bloomSizes.clear();
    for (int i = 0; i < _bloomLevels; i++) {
      final bw = math.max(1, w >> (i + 1)), bh = math.max(1, h >> (i + 1));
      _bloom.add(_texture2d(bw, bh, 'rgba16float'));
      _bloomSizes.add((bw, bh));
    }
    _aoDepth = _texture2d(w, h, 'r32float');
    _aoDepthStencil = _texture2d(w, h, 'depth24plus-stencil8', usage: 0x10);
    final hw = math.max(1, w >> 1), hh = math.max(1, h >> 1);
    _aoA = _texture2d(hw, hh, 'rgba16float');
    _aoB = _texture2d(hw, hh, 'rgba16float');
  }

  JSObject _viewOf(JSObject t) => t.callMethod<JSObject>('createView'.toJS);

  /// One full-screen pass ([entry] of the post shaders) into [target].
  void _fullScreen(JSObject encoder, int slot, String entry, JSObject target, String format,
      {JSObject? src, JSObject? src2, JSObject? src3, JSObject? depth, bool add = false}) {
    final group = _device.callMethod<JSObject>(
        'createBindGroup'.toJS,
        _js(<String, Object?>{})
          ..setProperty('layout'.toJS, _postLayout)
          ..setProperty(
              'entries'.toJS,
              <JSObject>[
                _js(<String, Object?>{'binding': 0})
                  ..setProperty('resource'.toJS,
                      _js(<String, Object?>{'offset': 0, 'size': 80})..setProperty('buffer'.toJS, _postUniforms)),
                _js(<String, Object?>{'binding': 1})..setProperty('resource'.toJS, src ?? _blackView),
                _js(<String, Object?>{'binding': 2})..setProperty('resource'.toJS, _postSampler),
                _js(<String, Object?>{'binding': 3})..setProperty('resource'.toJS, src2 ?? _blackView),
                _js(<String, Object?>{'binding': 4})..setProperty('resource'.toJS, src3 ?? _view(_whiteTexture)),
                _js(<String, Object?>{'binding': 5})..setProperty('resource'.toJS, depth ?? _viewOf(_dummyDepth)),
              ].toJS));
    final pass = encoder.callMethod<JSObject>(
        'beginRenderPass'.toJS,
        _js(<String, Object?>{})
          ..setProperty(
              'colorAttachments'.toJS,
              <JSObject>[
                _js(<String, Object?>{
                  'clearValue': <String, Object?>{'r': 0, 'g': 0, 'b': 0, 'a': 0},
                  'loadOp': add ? 'load' : 'clear',
                  'storeOp': 'store',
                })
                  ..setProperty('view'.toJS, target),
              ].toJS));
    pass
      ..callMethod<JSAny?>('setPipeline'.toJS, _postPipeline(entry, format, add: add))
      ..callMethod<JSAny?>('setBindGroup'.toJS, 0.toJS, group, <JSNumber>[(slot * 256).toJS].toJS)
      ..callMethod<JSAny?>('draw'.toJS, 3.toJS)
      ..callMethod<JSAny?>('end'.toJS);
  }

  /// The post passes after the main pass, ending in [output] (the canvas).
  void _postProcess(PostEffects post, CanvasRenderDevice settings, JSObject encoder, List<_Item> solid,
      JSObject output, int w, int h) {
    final p = settings.projectionInfo;
    var slot = 0;
    int info(double texelW, double texelH) {
      final o = slot * 64;
      _postData.setAll(o, <double>[
        post.exposure, post.toneMapping.index.toDouble(), post.bloom, post.bloomThreshold,
        post.saturation, post.contrast, post.vignette, post.ambientOcclusion.clamp(0.0, 1.0),
        post.tint.x, post.tint.y, post.tint.z, post.ambientOcclusionRadius,
        p.x, p.y, p.z, p.w,
        texelW, texelH, post.bloomKnee, 0,
      ]);
      return slot++;
    }

    JSObject? aoView;
    if (post.ambientOcclusion > 0) {
      // The solid geometry's depth as the camera sees it.
      _queue.callMethod<JSAny?>('writeBuffer'.toJS, _depthFrameBuffer, 0.toJS, _frameData.toJS);
      final dp = encoder.callMethod<JSObject>(
          'beginRenderPass'.toJS,
          _js(<String, Object?>{})
            ..setProperty(
                'colorAttachments'.toJS,
                <JSObject>[
                  _js(<String, Object?>{
                    'clearValue': <String, Object?>{'r': 1, 'g': 0, 'b': 0, 'a': 1},
                    'loadOp': 'clear',
                    'storeOp': 'store',
                  })
                    ..setProperty('view'.toJS, _viewOf(_aoDepth!)),
                ].toJS)
            ..setProperty(
                'depthStencilAttachment'.toJS,
                _js(<String, Object?>{
                  'depthClearValue': 1,
                  'depthLoadOp': 'clear',
                  'depthStoreOp': 'discard',
                  'stencilClearValue': 0,
                  'stencilLoadOp': 'clear',
                  'stencilStoreOp': 'discard',
                })
                  ..setProperty('view'.toJS, _viewOf(_aoDepthStencil!))));
      dp
        ..callMethod<JSAny?>('setPipeline'.toJS, _depthOnly)
        ..callMethod<JSAny?>('setBindGroup'.toJS, 0.toJS, _depthFrameGroup)
        ..callMethod<JSAny?>('setBindGroup'.toJS, 2.toJS, _white);
      for (final it in solid) {
        dp
          ..callMethod<JSAny?>('setBindGroup'.toJS, 1.toJS, _drawGroup!,
              <JSNumber>[(it.slot * _drawStride).toJS, it.skinOffset.toJS].toJS)
          ..callMethod<JSAny?>('setVertexBuffer'.toJS, 0.toJS, it.mesh.buffer)
          ..callMethod<JSAny?>('setVertexBuffer'.toJS, 1.toJS, it.instances)
          ..callMethod<JSAny?>('setVertexBuffer'.toJS, 2.toJS, it.skinVerts ?? _zeros(it.mesh.vertexCount))
          ..callMethod<JSAny?>('setVertexBuffer'.toJS, 3.toJS, it.morphVerts ?? _morphZeros(it.mesh.vertexCount))
          ..callMethod<JSAny?>('draw'.toJS, it.mesh.vertexCount.toJS, it.count.toJS);
      }
      dp.callMethod<JSAny?>('end'.toJS);
      _fullScreen(encoder, info(1 / w, 1 / h), 'fsAo', _viewOf(_aoA!), 'rgba16float', depth: _viewOf(_aoDepth!));
      _fullScreen(encoder, info(2 / w, 2 / h), 'fsBlur', _viewOf(_aoB!), 'rgba16float', src: _viewOf(_aoA!));
      aoView = _viewOf(_aoB!);
    }

    JSObject? bloomView;
    if (post.bloom > 0) {
      _fullScreen(encoder, info(1 / w, 1 / h), 'fsBright', _viewOf(_bloom[0]), 'rgba16float', src: _viewOf(_hdr!));
      for (int i = 0; i + 1 < _bloom.length; i++) {
        final (bw, bh) = _bloomSizes[i];
        _fullScreen(encoder, info(1 / bw, 1 / bh), 'fsDown', _viewOf(_bloom[i + 1]), 'rgba16float',
            src: _viewOf(_bloom[i]));
      }
      for (int i = _bloom.length - 2; i >= 0; i--) {
        final (bw, bh) = _bloomSizes[i + 1];
        _fullScreen(encoder, info(1 / bw, 1 / bh), 'fsUp', _viewOf(_bloom[i]), 'rgba16float',
            src: _viewOf(_bloom[i + 1]), add: true);
      }
      bloomView = _viewOf(_bloom[0]);
    }
    _fullScreen(encoder, info(1 / w, 1 / h), 'fsFinal', output, _format,
        src: _viewOf(_hdr!), src2: bloomView, src3: aoView);
    _queue.callMethodVarArgs<JSAny?>(
        'writeBuffer'.toJS, <JSAny?>[_postUniforms, 0.toJS, _postData.toJS, 0.toJS, (slot * 64).toJS]);
  }

  void _resize(int width, int height) {
    if (width == _width && height == _height && _color != null) return;
    _width = width;
    _height = height;
    _canvas
      ..setProperty('width'.toJS, width.toJS)
      ..setProperty('height'.toJS, height.toJS);
    _color?.callMethod<JSAny?>('destroy'.toJS);
    _depth?.callMethod<JSAny?>('destroy'.toJS);
    JSObject texture(String format) => _create('createTexture', <String, Object?>{
          'size': <int>[width, height],
          'sampleCount': 4,
          'format': format,
          'usage': 0x10,
        });
    _color = texture(_format);
    _depth = texture('depth24plus-stencil8');
  }

  void _ensureDrawSlots(int count) {
    if (count <= _drawCapacity) return;
    _drawCapacity = math.max(count, math.max(64, _drawCapacity * 2));
    _drawData = Float32List(_drawCapacity * _drawFloats);
    _drawBuffer?.callMethod<JSAny?>('destroy'.toJS);
    _drawBuffer = _create('createBuffer',
        <String, Object?>{'size': _drawCapacity * _drawStride, 'usage': 0x40 | 0x8});
    _rebuildDrawGroup();
  }

  // Skin matrices: one block of kSceneSkinBytes per skinned draw's skin,
  // block 0 left for draws without a skin.
  JSObject? _skinBuffer;
  int _skinCapacity = 0;
  Float32List _skinData = Float32List(0);
  final Expando<_GpuSkin> _skinVerts = Expando<_GpuSkin>('sceneGpuSkin');
  JSObject? _zeroSkin;
  int _zeroSkinVerts = 0;

  void _ensureSkinSlots(int count) {
    if (count <= _skinCapacity && _skinBuffer != null) return;
    _skinCapacity = math.max(count, math.max(4, _skinCapacity * 2));
    _skinData = Float32List(_skinCapacity * kSceneSkinBytes ~/ 4);
    _skinBuffer?.callMethod<JSAny?>('destroy'.toJS);
    _skinBuffer = _create('createBuffer',
        <String, Object?>{'size': _skinCapacity * kSceneSkinBytes, 'usage': 0x40 | 0x8});
    _rebuildDrawGroup();
  }

  void _rebuildDrawGroup() {
    final draw = _drawBuffer, skin = _skinBuffer;
    if (draw == null || skin == null) return;
    _drawGroup = _device.callMethod<JSObject>(
        'createBindGroup'.toJS,
        _js(<String, Object?>{})
          ..setProperty('layout'.toJS, _drawLayout)
          ..setProperty(
              'entries'.toJS,
              <JSObject>[
                _js(<String, Object?>{'binding': 0})
                  ..setProperty('resource'.toJS,
                      _js(<String, Object?>{'offset': 0, 'size': kSceneDrawBytes})..setProperty('buffer'.toJS, draw)),
                _js(<String, Object?>{'binding': 1})
                  ..setProperty('resource'.toJS,
                      _js(<String, Object?>{'offset': 0, 'size': kSceneSkinBytes})..setProperty('buffer'.toJS, skin)),
              ].toJS));
  }

  // GPU morphs: each MorphMesh's packed offsets, re-packed when its set of
  // targets changes; unmorphed draws read zeros.
  final Expando<_GpuMorph> _morphVerts = Expando<_GpuMorph>('sceneGpuMorph');
  JSObject? _zeroMorph;
  int _zeroMorphVerts = 0;

  JSObject _morphZeros(int vertices) {
    if (_zeroMorph == null || vertices > _zeroMorphVerts) {
      _zeroMorph?.callMethod<JSAny?>('destroy'.toJS);
      _zeroMorphVerts = math.max(vertices, math.max(1024, _zeroMorphVerts * 2));
      _zeroMorph = _create('createBuffer', <String, Object?>{
        'size': _zeroMorphVerts * kSceneMorphWords * 4,
        'usage': 0x20 | 0x8,
      }); // new buffers start zeroed
    }
    return _zeroMorph!;
  }

  JSObject _morphVertsOf(MorphMesh morph, int vertices) {
    var g = _morphVerts[morph];
    if (g == null || g.vertices != vertices || g.version != morph.targetsVersion) {
      g?.buffer.callMethod<JSAny?>('destroy'.toJS);
      final data = packSceneMorph(morph);
      final buffer = _create('createBuffer', <String, Object?>{
        'size': math.max(4, data.lengthInBytes),
        'usage': 0x20 | 0x8,
      });
      if (data.isNotEmpty) _queue.callMethod<JSAny?>('writeBuffer'.toJS, buffer, 0.toJS, data.toJS);
      g = _morphVerts[morph] = _GpuMorph(buffer, vertices, morph.targetsVersion);
    }
    return g.buffer;
  }

  /// Zeros to bind as the skin vertex buffer of a draw that has none.
  JSObject _zeros(int vertices) {
    if (_zeroSkin == null || vertices > _zeroSkinVerts) {
      _zeroSkin?.callMethod<JSAny?>('destroy'.toJS);
      _zeroSkinVerts = math.max(vertices, math.max(1024, _zeroSkinVerts * 2));
      _zeroSkin = _create('createBuffer', <String, Object?>{
        'size': _zeroSkinVerts * kSceneSkinFloats * 4,
        'usage': 0x20 | 0x8,
      }); // new buffers start zeroed
    }
    return _zeroSkin!;
  }

  /// [cmd]'s skin's joints and weights on the GPU (uploaded once per skin
  /// and mesh layout).
  JSObject _skinVertsOf(DrawCommand cmd, int vertices) {
    final skin = cmd.skin!;
    // Keyed by the weights list, so skins sharing one (several players
    // drawn from one mesh) share one upload.
    var g = _skinVerts[skin.weights];
    if (g == null || g.vertices != vertices) {
      g?.buffer.callMethod<JSAny?>('destroy'.toJS);
      final data = packSceneSkin(cmd.mesh, skin);
      final buffer = _create('createBuffer', <String, Object?>{
        'size': math.max(4, data.lengthInBytes),
        'usage': 0x20 | 0x8,
      });
      if (data.isNotEmpty) _queue.callMethod<JSAny?>('writeBuffer'.toJS, buffer, 0.toJS, data.toJS);
      g = _skinVerts[skin.weights] = _GpuSkin(buffer, vertices);
    }
    return g.buffer;
  }


  _GpuMesh _upload(Mesh mesh) {
    final v = packSceneVertices(mesh);
    final buffer = _create('createBuffer', <String, Object?>{
      'size': math.max(4, v.data.lengthInBytes),
      'usage': 0x20 | 0x8,
    });
    if (v.count > 0) {
      _queue.callMethod<JSAny?>('writeBuffer'.toJS, buffer, 0.toJS, v.data.toJS);
    }
    return _GpuMesh(buffer, v.count, v.seeThrough, v.center, v.radius);
  }

  /// Upload [texture] with its mip chain (once); returns a view of it.
  JSObject _view(ImageTexture texture) {
    final cached = _textures[texture];
    if (cached != null) return cached;
    final mips = buildMipChain(texture);
    final gpuTexture = _create('createTexture', <String, Object?>{
      'size': <int>[texture.width, texture.height],
      'format': 'rgba8unorm',
      'mipLevelCount': mips.length,
      'usage': 0x04 | 0x02,
    });
    for (int i = 0; i < mips.length; i++) {
      final m = mips[i];
      _queue.callMethodVarArgs<JSAny?>('writeTexture'.toJS, <JSAny?>[
        _js(<String, Object?>{'mipLevel': i})..setProperty('texture'.toJS, gpuTexture),
        m.pixels.toJS,
        _js(<String, Object?>{'bytesPerRow': m.width * 4, 'rowsPerImage': m.height}),
        _js(<String, Object?>{'width': m.width, 'height': m.height}),
      ]);
    }
    return _textures[texture] = gpuTexture.callMethod<JSObject>('createView'.toJS);
  }

  static String _address(TextureWrap w) => switch (w) {
        TextureWrap.repeat => 'repeat',
        TextureWrap.clamp => 'clamp-to-edge',
        TextureWrap.mirror => 'mirror-repeat',
      };

  /// Trilinear, wrapping as [m] says (a missing map: clamp).
  JSObject _sampler(ImageTexture? m) {
    final key = (m?.wrapU ?? TextureWrap.clamp, m?.wrapV ?? TextureWrap.clamp);
    return _samplers[key] ??= _create('createSampler', <String, Object?>{
      'magFilter': 'linear',
      'minFilter': 'linear',
      'mipmapFilter': 'linear',
      'addressModeU': _address(key.$1),
      'addressModeV': _address(key.$2),
    });
  }

  /// The bind group for one combination of a surface's maps (missing ones
  /// are a white pixel, and the draw block's flags say to ignore them).
  JSObject _surfaceGroup(ImageTexture? color, ImageTexture? normal,
      ImageTexture? rough, ImageTexture? emissive, [ImageTexture? occlusion]) {
    final key = (color, normal, rough, emissive, occlusion);
    final cached = _surfaceGroups[key];
    if (cached != null) return cached;
    JSObject entry(int binding, JSObject resource) =>
        _js(<String, Object?>{'binding': binding})..setProperty('resource'.toJS, resource);
    return _surfaceGroups[key] = _device.callMethod<JSObject>(
        'createBindGroup'.toJS,
        _js(<String, Object?>{})
          ..setProperty('layout'.toJS, _textureLayout)
          ..setProperty(
              'entries'.toJS,
              <JSObject>[
                entry(0, _view(color ?? _whiteTexture)),
                entry(1, _sampler(color)),
                entry(2, _view(normal ?? _whiteTexture)),
                entry(3, _view(rough ?? _whiteTexture)),
                entry(4, _view(emissive ?? _whiteTexture)),
                entry(5, _view(occlusion ?? _whiteTexture)),
                entry(6, _sampler(normal)),
                entry(7, _sampler(rough)),
                entry(8, _sampler(emissive)),
                entry(9, _sampler(occlusion)),
              ].toJS));
  }

  final Expando<_GpuInstances> _instanceBuffers = Expando<_GpuInstances>('sceneGpuInstances');
  JSObject? _single;

  /// The per-copy buffer for [cmd] and the copy count, uploading an
  /// [InstancedMesh] again only when it changed.
  (JSObject, int) _instancesOf(DrawCommand cmd) {
    final batch = cmd.instances;
    if (batch == null) {
      var single = _single;
      if (single == null) {
        single = _single = _create('createBuffer',
            <String, Object?>{'size': kSingleInstance.lengthInBytes, 'usage': 0x20 | 0x8});
        _queue.callMethod<JSAny?>('writeBuffer'.toJS, single, 0.toJS, kSingleInstance.toJS);
      }
      return (single, 1);
    }
    var gpu = _instanceBuffers[batch];
    final capacity = batch.data.length ~/ kInstanceFloats;
    if (gpu == null || gpu.capacity < batch.count) {
      gpu?.buffer.callMethod<JSAny?>('destroy'.toJS);
      gpu = _instanceBuffers[batch] = _GpuInstances(
          _create('createBuffer', <String, Object?>{'size': capacity * kInstanceFloats * 4, 'usage': 0x20 | 0x8}),
          capacity);
    }
    if (gpu.version != batch.version) {
      _queue.callMethodVarArgs<JSAny?>('writeBuffer'.toJS, <JSAny?>[
        gpu.buffer, 0.toJS, batch.data.toJS, 0.toJS, (batch.count * kInstanceFloats).toJS,
      ]);
      gpu.version = batch.version;
    }
    return (gpu.buffer, batch.count);
  }

  int _writeDraw(int slot, DrawCommand cmd, Surface s, {int? shadowPass}) {
    writeSceneDraw(_drawData, slot * _drawFloats, cmd, s, shadowPass: shadowPass);
    return slot;
  }

  /// Draw [commands] at [width] x [height] device pixels. Lighting
  /// environment, fog and shadow settings are read from [settings] (the
  /// scene's canvas device), so one scene looks the same on either device.
  void render(List<DrawCommand> commands, CanvasRenderDevice settings,
      int width, int height) {
    if (_lost || width <= 0 || height <= 0) return;
    _resize(width, height);

    // --- Frame uniforms.
    final f = _frameData;
    packSceneFrame(f, commands, settings);
    final vp = settings.viewProjection.storage;
    final plane = settings.shadowPlaneY;
    _queue.callMethod<JSAny?>('writeBuffer'.toJS, _frameBuffer, 0.toJS, f.toJS);

    // --- Sort the draws into passes and fill their uniform slots.
    final solid = <_Item>[], under = <_Item>[], over = <_Item>[];
    // Shadow-map casters, on screen or not (an object just out of view can
    // still throw its shadow into it).
    final casters = <_Item>[];
    final view = Frustum.fromMatrix(settings.viewProjection);
    final passes = plane == null ? 0 : sceneShadowPasses(settings);
    final shadows = List<List<_Item>>.generate(passes, (_) => <_Item>[]);
    _ensureDrawSlots(commands.length * (1 + passes));
    // Skin matrices: a block per skin this frame (block 0: no skin).
    final skinSlots = <SkinnedMesh, int>{};
    for (final cmd in commands) {
      final skin = cmd.skin;
      if (skin != null && skin.skinMatrices != null) skinSlots.putIfAbsent(skin, () => skinSlots.length + 1);
    }
    _ensureSkinSlots(skinSlots.length + 1);
    if (skinSlots.isNotEmpty) {
      const blockFloats = kSceneSkinBytes ~/ 4;
      skinSlots.forEach((skin, k) {
        final m = skin.skinMatrices!;
        _skinData.setRange(k * blockFloats, k * blockFloats + math.min(m.length, blockFloats), m);
      });
      _queue.callMethodVarArgs<JSAny?>('writeBuffer'.toJS, <JSAny?>[
        _skinBuffer!, 0.toJS, _skinData.toJS, 0.toJS, ((skinSlots.length + 1) * blockFloats).toJS,
      ]);
    }
    var slot = 0;
    trianglesDrawn = 0;
    var culled = 0, copies = 0;
    for (final cmd in commands) {
      final mesh = _meshes[cmd.mesh] ??= _upload(cmd.mesh);
      if (mesh.vertexCount == 0) continue;
      final s = cmd.surface ?? Surface.standard;
      final (instances, count) = _instancesOf(cmd);
      final sphere = sceneDrawSphere(cmd, mesh.center, mesh.radius);
      final slotNow = _writeDraw(slot++, cmd, s);
      final skinSlot = cmd.skin == null ? null : skinSlots[cmd.skin!];
      final skinOffset = skinSlot == null ? 0 : skinSlot * kSceneSkinBytes;
      final skinVerts = skinSlot == null ? null : _skinVertsOf(cmd, mesh.vertexCount);
      final morph = cmd.morph;
      final morphVerts = morph == null ? null : _morphVertsOf(morph, mesh.vertexCount);
      _Item tag(_Item it) => it
        ..skinOffset = skinOffset
        ..skinVerts = skinVerts
        ..morphVerts = morphVerts;
      if (settings.shadowMaps && s.castsShadow && !s.shadowCatcher && !mesh.seeThrough && cmd.tint.w >= 0.999) {
        casters.add(tag(_Item(cmd, mesh, slotNow, 0, instances, count, sphere)));
      }
      if (s.castsShadow && !s.shadowCatcher && !mesh.seeThrough) {
        for (int k = 0; k < passes; k++) {
          shadows[k].add(tag(_Item(cmd, mesh, _writeDraw(slot++, cmd, s, shadowPass: k), 0, instances, count)));
        }
      }
      // Off screen: nothing more to draw.
      if (!view.intersectsSphere(sphere.center, sphere.radius)) {
        culled++;
        continue;
      }
      // An instanced batch draws only its copies on screen (its shadows,
      // above, keep them all).
      var (shown, shownCount) = (instances, count);
      final visible = sceneVisibleCopies(cmd, mesh.center, mesh.radius, view);
      if (visible != null) {
        copies += count - visible.count;
        if (visible.count == 0) {
          culled++;
          continue;
        }
        (shown, shownCount) = (_visibleBufferOf(visible), visible.count);
      }
      trianglesDrawn += shownCount * (mesh.vertexCount ~/ 3);
      final item = tag(_Item(cmd, mesh, slotNow, 0, shown, shownCount));
      if (mesh.seeThrough || cmd.tint.w < 0.999) {
        // Back to front within a layer: distance of the mesh's middle.
        final c = cmd.model.transformed3(mesh.center);
        final depth = vp[3] * c.x + vp[7] * c.y + vp[11] * c.z + vp[15];
        final keyed = tag(_Item(cmd, mesh, item.slot, s.layer * 1e6 - depth, shown, shownCount));
        (s.layer < 0 ? under : over).add(keyed);
      } else {
        solid.add(item);
      }
    }
    drawsCulled = culled;
    copiesCulled = copies;
    // Size the zero skin buffer now: growing it mid-pass would destroy a
    // buffer the pass already uses.
    var most = 0;
    for (final cmd in commands) {
      final m = _meshes[cmd.mesh];
      if (m != null && m.vertexCount > most) most = m.vertexCount;
    }
    _zeros(most);
    _morphZeros(most);
    under.sort((a, b) => a.key.compareTo(b.key));
    over.sort((a, b) => a.key.compareTo(b.key));
    if (slot > 0) {
      _queue.callMethodVarArgs<JSAny?>('writeBuffer'.toJS, <JSAny?>[
        _drawBuffer!, 0.toJS, _drawData.toJS, 0.toJS, (slot * _drawFloats).toJS,
      ]);
    }

    final encoder = _device.callMethod<JSObject>('createCommandEncoder'.toJS);

    // --- Shadow map: the solid casters' depth as the light sees it.
    if (settings.shadowMaps) {
      // One map per cascade, side by side in one atlas, each drawn from
      // its own light frame into its own viewport.
      final cascades = sceneCascadeCount(f);
      final size = settings.shadowMapSize;
      _ensureShadowMap(size, cascades);
      for (int k = 0; k < cascades; k++) {
        packSceneLightFrame(f, _lightFrameData, k);
        _queue.callMethod<JSAny?>(
            'writeBuffer'.toJS, _lightFrameBuffers[k], 0.toJS, _lightFrameData.toJS);
      }
      final shadowPass = encoder.callMethod<JSObject>(
          'beginRenderPass'.toJS,
          _js(<String, Object?>{})
            ..setProperty(
                'colorAttachments'.toJS,
                <JSObject>[
                  _js(<String, Object?>{
                    'clearValue': <String, Object?>{'r': 1, 'g': 0, 'b': 0, 'a': 1},
                    'loadOp': 'clear',
                    'storeOp': 'store',
                  })
                    ..setProperty('view'.toJS, _shadowColor!.callMethod<JSObject>('createView'.toJS)),
                ].toJS)
            ..setProperty(
                'depthStencilAttachment'.toJS,
                _js(<String, Object?>{
                  'depthClearValue': 1,
                  'depthLoadOp': 'clear',
                  'depthStoreOp': 'discard',
                  'stencilClearValue': 0,
                  'stencilLoadOp': 'clear',
                  'stencilStoreOp': 'discard',
                })
                  ..setProperty('view'.toJS, _shadowDepth!.callMethod<JSObject>('createView'.toJS))));
      shadowPass
        ..callMethod<JSAny?>('setBindGroup'.toJS, 2.toJS, _white)
        ..callMethod<JSAny?>('setPipeline'.toJS, _depthOnly);
      for (int k = 0; k < cascades; k++) {
        shadowPass
          ..callMethodVarArgs<JSAny?>('setViewport'.toJS, <JSAny?>[
            (k * size).toJS, 0.toJS, size.toJS, size.toJS, 0.toJS, 1.toJS,
          ])
          ..callMethod<JSAny?>('setBindGroup'.toJS, 0.toJS, _lightFrameGroups[k]);
        for (final it in casters) {
          if (!sceneSphereInCascade(f, k, it.sphere!)) continue;
          shadowPass
            ..callMethod<JSAny?>('setBindGroup'.toJS, 1.toJS, _drawGroup!,
                <JSNumber>[(it.slot * _drawStride).toJS, it.skinOffset.toJS].toJS)
            ..callMethod<JSAny?>('setVertexBuffer'.toJS, 0.toJS, it.mesh.buffer)
            ..callMethod<JSAny?>('setVertexBuffer'.toJS, 1.toJS, it.instances)
            ..callMethod<JSAny?>('setVertexBuffer'.toJS, 2.toJS, it.skinVerts ?? _zeros(it.mesh.vertexCount))
            ..callMethod<JSAny?>('setVertexBuffer'.toJS, 3.toJS, it.morphVerts ?? _morphZeros(it.mesh.vertexCount))
            ..callMethod<JSAny?>('draw'.toJS, it.mesh.vertexCount.toJS, it.count.toJS);
        }
      }
      shadowPass.callMethod<JSAny?>('end'.toJS);
    }

    // --- One multisampled pass, resolved into the canvas (or, with post
    // effects, into a high-dynamic-range image the post passes finish).
    final post = settings.postEffects;
    if (post != null) _ensurePostTargets(width, height);
    final set = post == null ? null : (_hdrSet ??= _hdrPipelines());
    final canvasView = _context
        .callMethod<JSObject>('getCurrentTexture'.toJS)
        .callMethod<JSObject>('createView'.toJS);
    final target = post == null ? canvasView : _viewOf(_hdr!);
    final colorAttachment = _js(<String, Object?>{
      'clearValue': <String, Object?>{'r': 0, 'g': 0, 'b': 0, 'a': 0},
      'loadOp': 'clear',
      'storeOp': 'discard',
    })
      ..setProperty('view'.toJS, (post == null ? _color! : _hdrMsaa!).callMethod<JSObject>('createView'.toJS))
      ..setProperty('resolveTarget'.toJS, target);
    final depthAttachment = _js(<String, Object?>{
      'depthClearValue': 1,
      'depthLoadOp': 'clear',
      'depthStoreOp': 'discard',
      'stencilClearValue': 0,
      'stencilLoadOp': 'clear',
      'stencilStoreOp': 'discard',
    })
      ..setProperty('view'.toJS, _depth!.callMethod<JSObject>('createView'.toJS));
    final pass = encoder.callMethod<JSObject>(
        'beginRenderPass'.toJS,
        _js(<String, Object?>{})
          ..setProperty('colorAttachments'.toJS, <JSObject>[colorAttachment].toJS)
          ..setProperty('depthStencilAttachment'.toJS, depthAttachment));
    pass.callMethod<JSAny?>('setBindGroup'.toJS, 0.toJS, _frameGroup);

    JSObject? bound;
    void drawAll(List<_Item> items, JSObject cullPipeline, JSObject bothPipeline) {
      for (final it in items) {
        final s = it.cmd.surface ?? Surface.standard;
        final mirrored = _drawData[it.slot * _drawFloats + 39] > 0.5;
        final p = (s.doubleSided || mirrored) ? bothPipeline : cullPipeline;
        if (!identical(p, bound)) {
          pass.callMethod<JSAny?>('setPipeline'.toJS, p);
          bound = p;
        }
        pass.callMethod<JSAny?>('setBindGroup'.toJS, 1.toJS, _drawGroup!,
            <JSNumber>[(it.slot * _drawStride).toJS, it.skinOffset.toJS].toJS);
        pass.callMethod<JSAny?>('setBindGroup'.toJS, 2.toJS,
            _surfaceGroup(s.texture, s.normalMap, s.roughnessMap, s.emissiveMap, s.occlusionMap));
        pass.callMethod<JSAny?>('setVertexBuffer'.toJS, 0.toJS, it.mesh.buffer);
        pass.callMethod<JSAny?>('setVertexBuffer'.toJS, 1.toJS, it.instances);
        pass.callMethod<JSAny?>('setVertexBuffer'.toJS, 2.toJS, it.skinVerts ?? _zeros(it.mesh.vertexCount));
        pass.callMethod<JSAny?>('setVertexBuffer'.toJS, 3.toJS, it.morphVerts ?? _morphZeros(it.mesh.vertexCount));
        pass.callMethod<JSAny?>('draw'.toJS, it.mesh.vertexCount.toJS, it.count.toJS);
      }
    }

    drawAll(solid, set?.opaque ?? _opaque, set?.opaqueBoth ?? _opaqueBoth);
    drawAll(under, set?.blend ?? _blend, set?.blendBoth ?? _blendBoth);
    for (int k = 0; k < passes; k++) {
      pass.callMethod<JSAny?>('setStencilReference'.toJS, (1 << k).toJS);
      final sp = set?.shadows[k] ?? _shadowPasses[k];
      drawAll(shadows[k], sp, sp);
    }
    drawAll(over, set?.blend ?? _blend, set?.blendBoth ?? _blendBoth);
    pass.callMethod<JSAny?>('end'.toJS);
    if (post != null) _postProcess(post, settings, encoder, solid, canvasView, width, height);
    _queue.callMethod<JSAny?>('submit'.toJS,
        <JSObject>[encoder.callMethod<JSObject>('finish'.toJS)].toJS);
  }

  void dispose() {
    _lost = true;
    _color?.callMethod<JSAny?>('destroy'.toJS);
    _depth?.callMethod<JSAny?>('destroy'.toJS);
    _drawBuffer?.callMethod<JSAny?>('destroy'.toJS);
    _frameBuffer.callMethod<JSAny?>('destroy'.toJS);
    _device.callMethod<JSAny?>('destroy'.toJS);
  }
}
