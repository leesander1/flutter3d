// post_up.frag — double the size with a tent filter; added onto the level
// above (additive blending).
#version 320 es

precision highp float;

uniform PostInfo {
  vec4 a;     // exposure, tone mapping (0 none, 1 Reinhard, 2 ACES), bloom strength, bloom threshold
  vec4 b;     // saturation, contrast, vignette, ambient occlusion strength
  vec4 c;     // tint rgb, ambient occlusion radius (world units)
  vec4 proj;  // projection x and y scale, near, far
  vec4 texel; // 1 / source width, 1 / source height, soft knee, 0
} post;

uniform sampler2D src;

in vec2 v_uv;
out vec4 frag_color;

vec3 at(vec2 o) { return texture(src, v_uv + o * post.texel.xy).rgb; }

void main() {
  vec3 c = at(vec2(0.0)) * 4.0;
  c += (at(vec2(-1.0, 0.0)) + at(vec2(1.0, 0.0)) + at(vec2(0.0, -1.0)) + at(vec2(0.0, 1.0))) * 2.0;
  c += at(vec2(-1.0, -1.0)) + at(vec2(1.0, -1.0)) + at(vec2(-1.0, 1.0)) + at(vec2(1.0, 1.0));
  frag_color = vec4(c / 16.0, 1.0);
}
