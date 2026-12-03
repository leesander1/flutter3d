#!/usr/bin/env bash
# Publish build/web to Cloudflare Pages (run tool/build.sh first).
# Needs a Cloudflare login: `npx wrangler login` once, or CLOUDFLARE_API_TOKEN
# and CLOUDFLARE_ACCOUNT_ID in the environment.
#
#   tool/deploy.sh [project-name]     # default project: flutter3d
set -euo pipefail
site="$(cd "$(dirname "$0")/.." && pwd)"
project="${1:-flutter3d}"
npx --yes wrangler@latest pages deploy "$site/build/web" --project-name "$project" --branch main
