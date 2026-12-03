#!/usr/bin/env bash
# Build the whole site into build/web: the Flutter app, the API reference
# (dart doc) at /api/, and the host's rewrite rules.
#
#   tool/build.sh            # then serve build/web, or tool/deploy.sh
set -euo pipefail
site="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$site/.." && pwd)"
flutter="${FLUTTER:-flutter}"
dart="${DART:-dart}"

"$site/tool/sync.sh"
cd "$site"
"$flutter" pub get
"$flutter" build web --release --no-web-resources-cdn

# The API reference, generated from the engine's doc comments.
cd "$repo"
"$flutter" pub get >/dev/null
"$dart" doc --output "$site/build/web/api"

# Every path without a file of its own is the app (/docs/physics and the
# like). Cloudflare Pages serves real files first, so /api/ still works.
printf '/* /index.html 200\n' > "$site/build/web/_redirects"
echo "built $site/build/web"
