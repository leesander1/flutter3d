#!/usr/bin/env bash
# Build the whole site into build/web: the Flutter app, the API reference
# (dart doc) at /api/. Deep links are handled by wrangler.jsonc.
#
#   tool/build.sh            # then serve build/web, or tool/deploy.sh
set -euo pipefail
site="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$site/.." && pwd)"
flutter="${FLUTTER:-flutter}"
# Flutter's own dart by default: another one earlier on PATH may not match it.
dart="${DART:-$(dirname "$(command -v "$flutter")")/dart}"

"$site/tool/sync.sh"
cd "$site"
"$flutter" pub get
"$flutter" build web --release --no-web-resources-cdn

# The API reference, generated from the engine's doc comments.
cd "$repo"
"$flutter" pub get >/dev/null
"$dart" doc --output "$site/build/web/api"
# The API index is the README, whose images are relative (docs/media/...).
mkdir -p "$site/build/web/api/docs"
cp -R "$repo/docs/media" "$site/build/web/api/docs/"

echo "built $site/build/web"
