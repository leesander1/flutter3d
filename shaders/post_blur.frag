// post_blur.frag — smooth the ambient occlusion (a 4x4 box).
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

void main() {
  float s = 0.0;
  for (int y = -2; y < 2; y++) {
    for (int x = -2; x < 2; x++) {
      s += texture(src, v_uv + (vec2(float(x), float(y)) + 0.5) * post.texel.xy).r;
    }
  }
  s /= 16.0;
  frag_color = vec4(s, s, s, 1.0);
}
