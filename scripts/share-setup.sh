#!/usr/bin/env bash
# One-time setup of the Dragonfly share service in Cloudflare (after `wrangler login`):
# creates the D1 database, R2 bucket, and Worker secrets, then writes database_id into server/wrangler.jsonc.
#
#   GEMINI_API_KEY=... scripts/share-setup.sh
#   (or ZENMUX_API_KEY=... / OPENROUTER_API_KEY=... / PARSPACK_API_KEY=...)
#
# Then run scripts/deploy-site.sh to deploy the website and share service together.
set -euo pipefail
cd "$(dirname "$0")/../server"

if [ -z "${GEMINI_API_KEY:-}${ZENMUX_API_KEY:-}${OPENROUTER_API_KEY:-}${PARSPACK_API_KEY:-}" ]; then
  echo "Set at least one review provider key (GEMINI_API_KEY, ZENMUX_API_KEY, OPENROUTER_API_KEY, or PARSPACK_API_KEY)." >&2
  exit 1
fi

if grep -q '"database_id": "00000000-0000-0000-0000-000000000000"' wrangler.jsonc; then
  id=$(wrangler d1 create dragonfly-share 2>&1 | grep -Eo '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1)
  [ -n "$id" ] || { echo "could not create the D1 database" >&2; exit 1; }
  python3 -c "p='wrangler.jsonc'; s=open(p,encoding='utf-8').read().replace('00000000-0000-0000-0000-000000000000', '$id', 1); open(p,'w',encoding='utf-8').write(s)"
  echo "D1 dragonfly-share: $id (written to server/wrangler.jsonc)"
fi

wrangler r2 bucket create dragonfly-share 2>/dev/null || echo "R2 bucket dragonfly-share already exists"

for var in GEMINI_API_KEY ZENMUX_API_KEY OPENROUTER_API_KEY PARSPACK_API_KEY; do
  if [ -n "${!var:-}" ]; then
    printf '%s' "${!var}" | wrangler secret put "$var"
  fi
done

# Salts the daily hash of visitors' addresses used for rate limits; never needs to be stored elsewhere.
head -c 32 /dev/urandom | base64 | tr -d '\n' | wrangler secret put IP_SALT
echo "Done. Deploy with scripts/deploy-site.sh"
