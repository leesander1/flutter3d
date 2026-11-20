// post_final.frag — the composite: scene + bloom, ambient occlusion,
// exposure, tone mapping, grading and vignette, into the output image.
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
uniform sampler2D bloomTex;
uniform sampler2D aoTex;

in vec2 v_uv;
out vec4 frag_color;

vec3 aces(vec3 x) {
  // Narkowicz's fit of the ACES filmic curve.
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

void main() {
  vec4 scene = texture(src, v_uv);
  vec3 bloom = texture(bloomTex, v_uv).rgb * post.a.z;
  float ao = mix(1.0, texture(aoTex, v_uv).r, post.b.w);
  vec3 rgb = (scene.rgb * ao + bloom) * post.a.x;
  if (post.a.y > 1.5) {
    rgb = aces(rgb);
  } else if (post.a.y > 0.5) {
    rgb = rgb / (1.0 + rgb);
  }
  rgb *= post.c.rgb;
  float l = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  rgb = mix(vec3(l), rgb, post.b.x);
  rgb = (rgb - 0.5) * post.b.y + 0.5;
  vec2 q = v_uv - 0.5;
  rgb *= 1.0 - post.b.z * smoothstep(0.2, 0.8, dot(q, q) * 2.0);
  // Bloom also lights up see-through background (the page behind).
  // (Its brightest channel, so a coloured glow keeps its colour.)
  float alpha = clamp(scene.a + max(bloom.r, max(bloom.g, bloom.b)), 0.0, 1.0);
  // Premultiplied out: colour never above alpha.
  frag_color = vec4(min(clamp(rgb, 0.0, 1.0), vec3(alpha)), alpha);
}
