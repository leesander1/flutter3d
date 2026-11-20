// scene.vert — vertex stage of the depth-buffered scene renderer
// (GpuSceneDevice on native targets). Mirrors the WGSL in
// lib/src/gpu_scene_device_web.dart; keep the two in step.
#version 320 es

precision highp float;

uniform FrameInfo {
  mat4 viewProj;
  vec4 camPos;      // xyz, w = ambient
  vec4 sky;
  vec4 ground;
  vec4 envSky;
  vec4 envHorizon;
  vec4 envGround;
  vec4 fogColor;    // rgb, w = on
  vec4 misc;        // fogStart, fogEnd, lightCount, 0
  vec4 shadow;      // planeY, opacity, 0, 0
  vec4 shadowDir;
  // (The rest of the frame block, lights and shadow maps, is only read by
  // the fragment stage. Leaving it out here keeps the vertex stage's
  // uniforms under impellerc's limit, with room for the skin.)
} frame;

uniform DrawInfo {
  mat4 model;
  vec4 n0;
  vec4 n1;
  vec4 n2;
  vec4 tint;
  vec4 surf;        // specular, shininess, emissive, reflectivity
  vec4 flags;       // unlit, shadow pass + 1, depth nudge, 0
  vec4 maps;        // normal-map strength, roughness map on, emissive strength, occlusion strength
  vec4 uvA;         // texture transform: u' = dot(uvA.xy, uv) + uvA.z
  vec4 uvB;         //                    v' = dot(uvB.xy, uv) + uvB.z
  vec4 morphW;      // weights of the four morph targets in a_morph0..2
  // (The rest of the draw block, the maps' own texture transforms, is
  // only read by the fragment stage.)
} draw;

uniform SkinInfo {
  mat4 joints[80]; // each joint's skin matrix (rest -> posed); kMaxGpuJoints
} skin;

in vec3 a_position;
in vec3 a_normal;
in vec4 a_color;
in vec2 a_uv;
in vec4 i_m0;
in vec4 i_m1;
in vec4 i_m2;
in vec4 i_m3;
in vec4 i_tint;
in vec4 a_joints;
in vec4 a_weights;
// Morph offsets of four targets as half floats (see packSceneMorph).
in uvec4 a_morph0;
in uvec4 a_morph1;
in uvec4 a_morph2;

out vec3 v_world;
out vec3 v_normal;
out vec4 v_color;
out float v_depth;
out vec2 v_uv;
out vec4 v_tint;

void main() {
  // Morph targets: add each target's offsets at its weight (all zero for
  // a draw without morphs).
  vec3 mp = a_position;
  vec3 mn = a_normal;
  if (dot(abs(draw.morphW), vec4(1.0)) > 0.0) {
    uint m[12] = uint[12](a_morph0.x, a_morph0.y, a_morph0.z, a_morph0.w, a_morph1.x, a_morph1.y,
        a_morph1.z, a_morph1.w, a_morph2.x, a_morph2.y, a_morph2.z, a_morph2.w);
    for (int k = 0; k < 4; k++) {
      vec2 h0 = unpackHalf2x16(m[k * 3]);
      vec2 h1 = unpackHalf2x16(m[k * 3 + 1]);
      vec2 h2 = unpackHalf2x16(m[k * 3 + 2]);
      mp += draw.morphW[k] * vec3(h0.x, h0.y, h1.x);
      mn += draw.morphW[k] * vec3(h1.y, h2.x, h2.y);
    }
  }
  // A skinned draw: bend the (blended) rest shape by its four joints'
  // matrices.
  vec3 bp = mp;
  vec3 bn = mn;
  if (draw.uvA.w > 0.5) {
    mat4 sm = skin.joints[int(a_joints.x)] * a_weights.x + skin.joints[int(a_joints.y)] * a_weights.y +
        skin.joints[int(a_joints.z)] * a_weights.z + skin.joints[int(a_joints.w)] * a_weights.w;
    bp = (sm * vec4(mp, 1.0)).xyz;
    bn = (sm * vec4(mn, 0.0)).xyz;
  }
  // The instance's transform first (identity for a plain draw), then the
  // draw's; its normal matrix is the cofactor of its 3x3.
  vec3 local = (mat4(i_m0, i_m1, i_m2, i_m3) * vec4(bp, 1.0)).xyz;
  float mirror = dot(i_m0.xyz, cross(i_m1.xyz, i_m2.xyz)) < 0.0 ? -1.0 : 1.0;
  vec3 ln = mat3(cross(i_m1.xyz, i_m2.xyz), cross(i_m2.xyz, i_m0.xyz), cross(i_m0.xyz, i_m1.xyz)) * bn * mirror;
  vec3 w = (draw.model * vec4(local, 1.0)).xyz;
  if (draw.flags.y > 0.5) {
    // One of several shadow passes: tilt the light a little, a different
    // way each pass, so the edge comes out soft.
    float k = draw.flags.y - 1.0;
    float ang = k * 2.39996;
    float rad = sqrt((k + 0.5) / max(frame.shadow.w, 1.0)) * frame.shadow.z;
    vec3 L = frame.shadowDir.xyz + vec3(cos(ang) * rad, 0.0, sin(ang) * rad);
    L.y = min(L.y, -0.05);
    float t = (w.y - frame.shadow.x) / -L.y;
    w = vec3(w.x + L.x * t, frame.shadow.x, w.z + L.z * t);
  }
  vec4 clip = frame.viewProj * vec4(w, 1.0);
  v_depth = clip.w;
  // The engine's projection maps depth to -1..1; the GPU wants 0..1.
  clip.z = (clip.z + clip.w) * 0.5 - draw.flags.z * clip.w;
  gl_Position = clip;
  v_world = w;
  v_normal = vec3(dot(draw.n0.xyz, ln), dot(draw.n1.xyz, ln), dot(draw.n2.xyz, ln));
  v_color = a_color;
  v_uv = a_uv;
  v_tint = i_tint;
}
