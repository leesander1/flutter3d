// post_ao.frag — screen-space ambient occlusion from the depth image: how
// much nearby geometry stands over each point (Alchemy-style, 12 samples on
// a spiral, turned per pixel).
#version 320 es

precision highp float;

uniform PostInfo {
  vec4 a;     // exposure, tone mapping (0 none, 1 Reinhard, 2 ACES), bloom strength, bloom threshold
  vec4 b;     // saturation, contrast, vignette, ambient occlusion strength
  vec4 c;     // tint rgb, ambient occlusion radius (world units)
  vec4 proj;  // projection x and y scale, near, far
  vec4 texel; // 1 / source width, 1 / source height, soft knee, 0
} post;

uniform sampler2D depthTex;

in vec2 v_uv;
out vec4 frag_color;

// Where the pixel at uv is, in view space (z is the positive distance).
vec3 viewAt(vec2 uv) {
  float d = texture(depthTex, uv).r;
  float ndc = d * 2.0 - 1.0;
  float n = post.proj.z, f = post.proj.w;
  float z = 2.0 * n * f / ((f + n) - ndc * (f - n));
  return vec3((uv.x * 2.0 - 1.0) * z / post.proj.x, (1.0 - uv.y * 2.0) * z / post.proj.y, z);
}

void main() {
  float d = texture(depthTex, v_uv).r;
  if (d >= 0.9999) {
    frag_color = vec4(1.0);
    return;
  }
  vec3 p = viewAt(v_uv);
  // The surface's normal, turned to face the camera (z grows away from it).
  vec3 n = normalize(cross(dFdx(p), dFdy(p)));
  if (n.z > 0.0) n = -n;
  float radius = post.c.w;
  // The radius on screen, in uv units.
  vec2 r = vec2(radius * post.proj.x, radius * post.proj.y) * 0.5 / p.z;
  float spin = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) * 6.2831853;
  float sum = 0.0;
  for (int i = 0; i < 12; i++) {
    float k = (float(i) + 0.5) / 12.0;
    float ang = spin + float(i) * 2.3999632;
    vec3 q = viewAt(v_uv + vec2(cos(ang), sin(ang)) * r * k);
    // Geometry standing over the surface (along its normal) occludes it;
    // far-off samples (a depth jump) fade out.
    vec3 v = q - p;
    float range = smoothstep(0.0, 1.0, radius / max(abs(q.z - p.z), 1e-4));
    sum += max(0.0, dot(v, n) - 0.002 * p.z) / (dot(v, v) + 0.01 * radius * radius) * range;
  }
  float ao = max(0.0, 1.0 - 2.0 * sum / 12.0 * radius);
  frag_color = vec4(ao, ao, ao, 1.0);
}
