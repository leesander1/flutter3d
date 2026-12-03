#!/usr/bin/env bash
# Copy the repository's docs, their images and the example sources into the
# site's assets (assets/ is generated: edit the originals, not these).
#
#   README.md, CHANGELOG.md, docs/*.md -> assets/docs/
#   docs/media/*                       -> assets/media/
#   lib/examples/*.dart                -> assets/examples/  (shown beside each live example)
set -euo pipefail
site="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$site/.." && pwd)"
rm -rf "$site/assets"
mkdir -p "$site/assets/docs" "$site/assets/media" "$site/assets/examples"
cp "$repo/README.md" "$repo/CHANGELOG.md" "$repo"/docs/*.md "$site/assets/docs/"
cp "$repo"/docs/media/* "$site/assets/media/"
cp "$site"/lib/examples/*.dart "$site/assets/examples/"
echo "synced $(ls "$site/assets/docs" | wc -l | tr -d ' ') docs, $(ls "$site/assets/media" | wc -l | tr -d ' ') images, $(ls "$site/assets/examples" | wc -l | tr -d ' ') examples"
