// scene_shadow.frag — flat shadow color for casters flattened onto the
// ground plane by scene.vert.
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

out vec4 frag_color;

void main() {
  frag_color = vec4(0.0, 0.0, 0.0, frame.shadow.y / max(frame.shadow.w, 1.0));
}
