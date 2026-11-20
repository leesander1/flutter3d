// scene_depth.frag — the shadow-map pass: writes each fragment's depth as
// seen from the light into a one-channel float texture.
#version 320 es

precision highp float;

out vec4 frag_color;

void main() {
  frag_color = vec4(gl_FragCoord.z, 0.0, 0.0, 1.0);
}
