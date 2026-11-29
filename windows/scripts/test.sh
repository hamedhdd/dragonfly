#!/bin/bash
# Unit tests for the Windows engines (no network, no Windows needed).
set -euo pipefail
cd "$(dirname "$0")/.."
# A failed build must fail here, or the last good binary's results would be reported.
if ! out=$(scripts/dotnet.sh build tests/Dragonfly.Tests -o build/tests -v quiet -nologo 2>&1); then
  echo "$out" | grep -E ' error ' | sort -u >&2
  exit 1
fi
echo "$out" | grep -E 'warning CS' | sort -u || true
DOTNET_ROOT="${DOTNET_ROOT:-$HOME/.dotnet}" build/tests/Dragonfly.Tests
