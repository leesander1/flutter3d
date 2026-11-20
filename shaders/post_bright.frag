// post_bright.frag — bloom's first step: what is brighter than the
// threshold (with a soft knee), averaged down to half size.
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
  vec2 t = post.texel.xy;
  vec3 c = (texture(src, v_uv + vec2(-t.x, -t.y)).rgb + texture(src, v_uv + vec2(t.x, -t.y)).rgb +
            texture(src, v_uv + vec2(-t.x, t.y)).rgb + texture(src, v_uv + vec2(t.x, t.y)).rgb) * 0.25;
  float bright = max(c.r, max(c.g, c.b));
  float knee = post.a.w * post.texel.z + 1e-4;
  float soft = clamp(bright - post.a.w + knee, 0.0, 2.0 * knee);
  soft = soft * soft / (4.0 * knee);
  float keep = max(soft, bright - post.a.w) / max(bright, 1e-4);
  frag_color = vec4(c * keep, 1.0);
}
