#!/usr/bin/env bash
# Revokes a shared Dragonfly meeting immediately: the link returns 410 and the R2 JSON object is purged.
# Pass --device to also ban the device that created the share.
#   scripts/share-revoke.sh <share id> [--device]
set -euo pipefail
cd "$(dirname "$0")/../server"
id="${1:?share id (the part after /s/)}"
[[ "$id" =~ ^[A-Za-z0-9_-]{22}$ ]] || { echo "not a share id: $id" >&2; exit 1; }
now=$(date +%s)
wrangler d1 execute dragonfly-share --remote --command \
  "UPDATE shares SET revoked_at = $now, revoked_by = 'admin' WHERE id = '$id' AND revoked_at IS NULL"
wrangler r2 object delete "dragonfly-share/shares/$id.json" --remote
wrangler d1 execute dragonfly-share --remote --command "UPDATE shares SET purged_at = $now WHERE id = '$id'"
if [ "${2:-}" = "--device" ]; then
  wrangler d1 execute dragonfly-share --remote --command \
    "UPDATE devices SET banned_at = $now WHERE id = (SELECT device_id FROM shares WHERE id = '$id')"
fi
echo "Revoked $id"
