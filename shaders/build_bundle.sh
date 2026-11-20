#!/bin/sh
# build_bundle.sh — Compile the engine's GLSL shaders into a Flutter GPU shader
# bundle (IPSB flatbuffer) that `gpu.ShaderLibrary.fromAsset` can load.
#
# The stock Flutter build (`flutter_tools` ShaderCompiler) compiles declared
# shaders as standalone fragment-stage runtime effects and never emits an IPSB
# bundle, so the native GPU RenderDevice needs this offline impellerc step to
# produce one. Output is written to shaders/scene.ipsb so it ships as a
# declared Flutter asset (see pubspec `assets:`).
#
# Usage: shaders/build_bundle.sh   (run from the repo root, or anywhere — it
# resolves paths relative to the script).
#
# Requires: Flutter SDK with Impeller (impellerc in cache/artifacts).

set -e

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

# Find impellerc: prefer IMPELLERC env, then Flutter SDK cache, then PATH.
find_impellerc() {
  if [ -n "${IMPELLERC:-}" ] && command -v "$IMPELLERC" >/dev/null 2>&1; then
    echo "$IMPELLERC"
    return 0
  fi
  # Try to locate via `flutter --version` -> SDK root
  if command -v flutter >/dev/null 2>&1; then
    local sdk_root="$(flutter sdk-path 2>/dev/null || dirname "$(dirname "$(command -v flutter)")")"
    local candidates=""
    case "$(uname -s)" in
      Darwin)
        candidates="$sdk_root/bin/cache/artifacts/engine/darwin-x64/impellerc
$sdk_root/bin/cache/artifacts/engine/darwin-arm64/impellerc"
        ;;
      Linux)
        candidates="$sdk_root/bin/cache/artifacts/engine/linux-x64/impellerc
$sdk_root/bin/cache/artifacts/engine/linux-arm64/impellerc"
        ;;
      *)
        candidates=""
        ;;
    esac
    for c in $candidates; do
      if [ -x "$c" ]; then
        echo "$c"
        return 0
      fi
    done
  fi
  # Fallback to PATH
  if command -v impellerc >/dev/null 2>&1; then
    echo "impellerc"
    return 0
  fi
  return 1
}

IMPELLERC="$(find_impellerc)"
if [ -z "$IMPELLERC" ]; then
  echo "error: impellerc not found." >&2
  echo "  - Set IMPELLERC=/path/to/impellerc, or" >&2
  echo "  - Ensure Flutter SDK with Impeller is installed (flutter --version)" >&2
  exit 1
fi

OUT_DIR="$ROOT/shaders"
mkdir -p "$OUT_DIR"

# Bundle spec is INLINE JSON: shader name -> {file, type}. "vertex"/"fragment"
# are the valid type strings impellerc's SourceTypeFromString accepts. The
# scene.* shaders are the depth-buffered scene renderer (GpuSceneDevice).
SPEC='{"SceneVertexShader":{"file":"'"$HERE"'/scene.vert","type":"vertex"},"SceneFragmentShader":{"file":"'"$HERE"'/scene.frag","type":"fragment"},"SceneShadowFragmentShader":{"file":"'"$HERE"'/scene_shadow.frag","type":"fragment"},"SceneDepthFragmentShader":{"file":"'"$HERE"'/scene_depth.frag","type":"fragment"},"PostVertexShader":{"file":"'"$HERE"'/post.vert","type":"vertex"},"PostBrightFragmentShader":{"file":"'"$HERE"'/post_bright.frag","type":"fragment"},"PostDownFragmentShader":{"file":"'"$HERE"'/post_down.frag","type":"fragment"},"PostUpFragmentShader":{"file":"'"$HERE"'/post_up.frag","type":"fragment"},"PostAoFragmentShader":{"file":"'"$HERE"'/post_ao.frag","type":"fragment"},"PostBlurFragmentShader":{"file":"'"$HERE"'/post_blur.frag","type":"fragment"},"PostFinalFragmentShader":{"file":"'"$HERE"'/post_final.frag","type":"fragment"}}'

echo "impellerc: $IMPELLERC"
echo "bundle spec: $SPEC"
echo "output: $OUT_DIR/scene.ipsb"

"$IMPELLERC" \
  --opengl-es \
  --sksl \
  --sl="$OUT_DIR/scene.sksl" \
  --shader-bundle="$SPEC"

# impellerc writes the IPSB flatbuffer to the --sl file when --shader-bundle
# is given; give it the canonical .ipsb name for asset loading.
mv "$OUT_DIR/scene.sksl" "$OUT_DIR/scene.ipsb"

echo "done: $OUT_DIR/scene.ipsb"