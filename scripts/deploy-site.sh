#!/usr/bin/env bash
# Builds the Dragonfly website and deploys it together with the share service Worker ("dragonfly-site",
# server/wrangler.jsonc) for https://silversky.ir/dragonfly/. Static assets live in build/site;
# /s/* and /api/* run server/src. Run `wrangler login` and `scripts/share-setup.sh` once first.
set -euo pipefail
cd "$(dirname "$0")/.."

SITE_URL="${SITE_URL:-https://silversky.ir/dragonfly/}" python3 scripts/site.py
if grep -q '"database_id": "00000000-0000-0000-0000-000000000000"' server/wrangler.jsonc; then
  echo "server/wrangler.jsonc has no database_id yet: run scripts/share-setup.sh first." >&2
  exit 1
fi
(cd server && wrangler d1 migrations apply dragonfly-share --remote && wrangler deploy)
LIVE_URL="${SITE_URL:-https://silversky.ir/dragonfly/}"
curl -fsS -o /dev/null "${LIVE_URL}?deployed=$(date +%s)" && echo "Live: ${LIVE_URL}"
curl -fsS "${LIVE_URL%/}/api/v1/config" && echo
