#!/usr/bin/env bash
# Publish build/web to Cloudflare (run tool/build.sh first). wrangler.jsonc
# names the project (flutter3d) and sets single-page-app routing.
# Needs a Cloudflare login: `npx wrangler login` once, or CLOUDFLARE_API_TOKEN
# and CLOUDFLARE_ACCOUNT_ID in the environment.
set -euo pipefail
cd "$(dirname "$0")/.."
npx --yes wrangler@latest deploy
