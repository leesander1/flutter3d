// scene.frag — fragment stage of the depth-buffered scene renderer.
// Mirrors `fs` in lib/src/gpu_scene_device_web.dart.
#version 320 es

precision highp float;

uniform FrameInfo {
  mat4 viewProj;
  vec4 camPos;
  vec4 sky;
  vec4 ground;
  vec4 envSky;
  vec4 envHorizon;
  vec4 envGround;
  vec4 fogColor;
  vec4 misc;
  vec4 shadow;
  vec4 shadowDir;
  vec4 lights[32];
  mat4 cascades[4]; // each shadow cascade's light matrix
  vec4 shadowMap;   // on, map size per cascade, cascade count, darkness
  vec4 splits;      // each cascade's far distance from the camera
  vec4 offsets;     // each cascade's normal offset (world units)
} frame;

uniform DrawInfo {
  mat4 model;
  vec4 n0;
  vec4 n1;
  vec4 n2;
  vec4 tint;
  vec4 surf;
  vec4 flags;
  vec4 maps;        // normal-map strength, roughness map on, emissive strength, occlusion strength
  vec4 uvA;         // texture transform: u' = dot(uvA.xy, uv) + uvA.z
  vec4 uvB;         //                    v' = dot(uvB.xy, uv) + uvB.z
  vec4 morphW;      // (vertex stage) morph weights
  vec4 nUvA;        // the normal map's own transform (rows as uvA / uvB)
  vec4 nUvB;
  vec4 rUvA;        // the roughness map's
  vec4 rUvB;
  vec4 eUvA;        // the emissive map's
  vec4 eUvB;
  vec4 oUvA;        // the occlusion map's
  vec4 oUvB;
} draw;

in vec3 v_world;
in vec3 v_normal;
in vec4 v_color;
in float v_depth;
in vec2 v_uv;
in vec4 v_tint;

uniform sampler2D tex;
uniform sampler2D shadowTex;
uniform sampler2D normalTex;
uniform sampler2D roughTex;
uniform sampler2D emissiveTex;
uniform sampler2D occlusionTex;

out vec4 frag_color;

// How much direct light reaches a point: 1 in the open, less in shadow.
// Picks the shadow cascade by the point's distance from the camera, then
// averages a 3x3 neighbourhood of that cascade's part of the atlas.
float lightReaching(vec3 world, vec3 n, float viewDepth) {
  if (frame.shadowMap.x < 0.5) return 1.0;
  int count = int(frame.shadowMap.z);
  int k = 0;
  for (int i = 0; i < 3; i++) {
    if (k < count - 1 && viewDepth >= frame.splits[k]) k++;
  }
  if (viewDepth >= frame.splits[k]) return 1.0; // beyond the last cascade
  // Push the sample out along the normal, further where the surface turns
  // edge-on to the light (where a fixed offset leaves speckled acne).
  float cosL = clamp(dot(n, -frame.shadowDir.xyz), 0.0, 1.0);
  float slope = sqrt(1.0 - cosL * cosL);
  vec4 lp = frame.cascades[k] * vec4(world + n * (frame.offsets[k] * (1.0 + 2.0 * slope)), 1.0);
  vec2 uv = vec2(lp.x * 0.5 + 0.5, 0.5 - lp.y * 0.5);
  float depth = (lp.z + lp.w) * 0.5;
  if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0 || depth >= 1.0) return 1.0;
  float size = frame.shadowMap.y;
  vec2 atlas = vec2(size * float(count), size);
  vec2 cell = vec2(float(k) * size, 0.0);
  // A 3x3 texel average slid by the point's position between texels (4x4
  // tests, the outer ones weighted by how far in it is), so a shadow edge
  // blends smoothly instead of stepping texel by texel.
  vec2 t = uv * size - 0.5;
  vec2 at = floor(t);
  vec2 f = t - at;
  float lit = 0.0;
  for (int y = -1; y <= 2; y++) {
    float wy = y == -1 ? 1.0 - f.y : (y == 2 ? f.y : 1.0);
    for (int x = -1; x <= 2; x++) {
      float wx = x == -1 ? 1.0 - f.x : (x == 2 ? f.x : 1.0);
      vec2 p = clamp(at + vec2(float(x), float(y)), vec2(0.0), vec2(size - 1.0)) + cell;
      if (depth - 0.0015 <= texture(shadowTex, (p + 0.5) / atlas).r) lit += wx * wy;
    }
  }
  float shade = frame.shadowMap.w * (1.0 - lit / 9.0);
  // Fade out toward the edge of the outermost box, so a shadow crossing it
  // (a car driving out of range) dissolves instead of popping off.
  if (k == count - 1) {
    vec2 e = min(uv, 1.0 - uv);
    shade *= clamp(min(e.x, e.y) * 8.0, 0.0, 1.0);
  }
  return 1.0 - shade;
}

void main() {
  // Every map is sampled up front (as its WGSL twin must); the flags in
  // draw.maps say which ones to use.
  // Each map has its own texture transform (the surface's by default).
  vec2 uv = vec2(dot(draw.uvA.xy, v_uv) + draw.uvA.z, dot(draw.uvB.xy, v_uv) + draw.uvB.z);
  vec2 nUv = vec2(dot(draw.nUvA.xy, v_uv) + draw.nUvA.z, dot(draw.nUvB.xy, v_uv) + draw.nUvB.z);
  vec2 rUv = vec2(dot(draw.rUvA.xy, v_uv) + draw.rUvA.z, dot(draw.rUvB.xy, v_uv) + draw.rUvB.z);
  vec2 eUv = vec2(dot(draw.eUvA.xy, v_uv) + draw.eUvA.z, dot(draw.eUvB.xy, v_uv) + draw.eUvB.z);
  vec2 oUv = vec2(dot(draw.oUvA.xy, v_uv) + draw.oUvA.z, dot(draw.oUvB.xy, v_uv) + draw.oUvB.z);
  vec4 base = v_color * draw.tint * v_tint * texture(tex, uv);
  vec3 nm = texture(normalTex, nUv).xyz * 2.0 - 1.0;
  vec4 mr = texture(roughTex, rUv);
  vec3 em = texture(emissiveTex, eUv).rgb;
  float ao = mix(1.0, texture(occlusionTex, oUv).r, draw.maps.w);
  vec3 dp1 = dFdx(v_world);
  vec3 dp2 = dFdy(v_world);
  // The tangent frame follows the normal map's own coordinates.
  vec2 duv1 = dFdx(nUv);
  vec2 duv2 = dFdy(nUv);
  vec3 rgb = base.rgb;
  if (draw.flags.x < 0.5) {
    vec3 n = normalize(v_normal);
    if (!gl_FrontFacing) { n = -n; }
    if (draw.maps.x != 0.0) {
      // Tangent frame from screen-space derivatives (no tangent attribute
      // needed): t follows u, b follows v (which runs down the image).
      vec3 p2 = cross(dp2, n);
      vec3 p1 = cross(n, dp1);
      vec3 t = p2 * duv1.x + p1 * duv2.x;
      vec3 b = p2 * duv1.y + p1 * duv2.y;
      float len2 = max(dot(t, t), dot(b, b));
      if (len2 > 1e-20) {
        float kk = inversesqrt(len2);
        // Framebuffer y runs down the screen, which flips both derivative
        // axes: the true tangent is -t and the true bitangent (down the
        // image) is -b. The map's +x is right (+tangent) and its +y is up the
        // image (-bitangent), so: x -> -t, y -> +b.
        vec3 m = vec3(-nm.x * draw.maps.x, nm.y * draw.maps.x, max(nm.z, 0.05));
        n = normalize(t * kk * m.x + b * kk * m.y + n * m.z);
      }
    }
    float specK = draw.surf.x;
    float shininess = draw.surf.y;
    float reflectK = draw.surf.w;
    vec3 specTint = vec3(1.0);
    if (draw.maps.y > 0.5) {
      float r = mr.g;
      specK = specK * (1.0 - 0.85 * r);
      shininess = mix(shininess, 4.0, r);
      reflectK = reflectK * (1.0 - r);
      specTint = mix(vec3(1.0), base.rgb, mr.b);
    }
    vec3 v = normalize(frame.camPos.xyz - v_world);
    // Occlusion shades the light from all around (ambient, reflections).
    vec3 ambient = frame.camPos.w * mix(frame.ground.rgb, frame.sky.rgb, n.y * 0.5 + 0.5) * ao;
    // Cartoon shading: the sky lights it evenly (no gradient over the
    // form), and the lamps' light falls in flat bands.
    float bands = draw.n0.w;
    if (bands > 0.5) {
      ambient = frame.camPos.w * mix(frame.ground.rgb, frame.sky.rgb, 0.7) * ao;
    }
    vec3 diff = vec3(0.0);
    vec3 full = vec3(0.0); // all the lamps' light, as if square on
    vec3 spec = vec3(0.0);
    int count = int(frame.misc.z);
    for (int k = 0; k < 8; k++) {
      if (k >= count) break;
      vec4 l0 = frame.lights[k * 4];
      vec4 l1 = frame.lights[k * 4 + 1];
      vec4 l2 = frame.lights[k * 4 + 2];
      vec4 l3 = frame.lights[k * 4 + 3];
      vec3 dir = l0.xyz;
      float att = 1.0;
      if (l0.w > 0.5) {
        vec3 to = l0.xyz - v_world;
        float dist = length(to);
        dir = to / max(dist, 1e-6);
        if (l1.w > 0.0) {
          float t = clamp(dist / l1.w, 0.0, 1.0);
          float f = 1.0 - t * t;
          att = f * f;
        }
        if (l0.w > 1.5) {
          float c = -dot(dir, l3.xyz);
          att = att * smoothstep(l2.y, l2.x, c);
        }
      }
      float ndl = max(dot(n, dir), 0.0);
      diff += l1.rgb * (ndl * att);
      full += l1.rgb * att;
      if (ndl > 0.0 && specK > 0.0) {
        vec3 h = normalize(dir + v);
        spec += l1.rgb * (pow(max(dot(n, h), 0.0), shininess) * att * specK);
      }
    }
    // Shadow dims the light that comes straight from the lamps; ambient
    // and reflections stay.
    float reach = lightReaching(v_world, normalize(v_normal), v_depth);
    if (bands > 0.5) {
      // One set of bands for all the lamps together (as a drawing has one
      // light), shadow included.
      float x = dot(diff, vec3(1.0)) / max(dot(full, vec3(1.0)), 1e-4) * smoothstep(0.35, 0.65, reach) * bands;
      // The darkest band keeps 45% of the light, as a drawing's shading
      // only tones the colour down.
      diff = full * (0.45 + 0.55 * (min(floor(x), bands - 1.0) + smoothstep(0.4, 0.6, fract(x)) + step(bands, x)) / bands);
      reach = 1.0;
    }
    diff = ambient + diff * reach;
    spec = spec * reach;
    if (reflectK > 0.0) {
      float ndv = max(dot(n, v), 0.0);
      float ry = 2.0 * ndv * n.y - v.y;
      float f = 1.0 - ndv;
      float fres = reflectK * (0.25 + 0.75 * f * f * f);
      vec3 env = mix(frame.envHorizon.rgb, frame.envSky.rgb, clamp(ry, 0.0, 1.0));
      if (ry < 0.0) {
        env = mix(frame.envHorizon.rgb, frame.envGround.rgb, clamp(-ry, 0.0, 1.0));
      }
      spec += env * fres * ao;
    }
    float lit = 1.0 - draw.surf.z;
    rgb = base.rgb * (diff * lit + draw.surf.z) + spec * specTint * lit;
  } else {
    // Unlit surfaces (a painted floor, road markings) still take shadow.
    rgb = rgb * lightReaching(v_world, vec3(0.0, 1.0, 0.0), v_depth);
  }
  rgb += em * draw.maps.z;
  if (frame.fogColor.w > 0.5) {
    float f = clamp((v_depth - frame.misc.x) / (frame.misc.y - frame.misc.x), 0.0, 1.0);
    rgb = mix(rgb, frame.fogColor.rgb, f);
  }
  // Not clamped above: brighter than white survives into a post-effects
  // (high dynamic range) image; an ordinary target clamps on its own.
  rgb = max(rgb, vec3(0.0));
  frag_color = vec4(rgb * base.a, base.a);
  // A shadow catcher draws only the shadow on it (over what is behind).
  if (draw.uvB.w > 0.5) {
    frag_color = vec4(0.0, 0.0, 0.0, 1.0 - lightReaching(v_world, vec3(0.0, 1.0, 0.0), v_depth));
  }
}
