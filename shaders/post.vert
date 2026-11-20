// post.vert — full-screen triangle for the post-processing passes.
#version 320 es

precision highp float;

in vec2 a_pos;

out vec2 v_uv;

void main() {
  // Clip -1..1 to texture 0..1, v running down (render-target convention).
  v_uv = vec2(a_pos.x * 0.5 + 0.5, 0.5 - a_pos.y * 0.5);
  gl_Position = vec4(a_pos, 0.0, 1.0);
}
