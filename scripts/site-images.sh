#!/usr/bin/env bash
# Renders Dragonfly Open Graph share cards (1200x630) with headless Chrome:
#   site/og.png (English), site/og-fa.png (Persian RTL), site/og-fr.png (French)
# Note: keeps the custom site/icon.png untouched.
set -euo pipefail
cd "$(dirname "$0")/.."

CHROME="${CHROME:-}"
if [ -z "$CHROME" ]; then
  for cand in \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
    "/usr/bin/google-chrome" \
    "/usr/bin/chromium" \
    "/c/Program Files/Google/Chrome/Application/chrome.exe"; do
    if [ -x "$cand" ]; then CHROME="$cand"; break; fi
  done
fi
[ -n "$CHROME" ] || { echo "Needs Google Chrome or Chromium (set CHROME=...)" >&2; exit 1; }

shot() {
  rm -f "$3"
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 "${@:4}" \
    --window-size="$2" --screenshot="$PWD/$3" "file://$PWD/$1${QUERY:-}" >/dev/null 2>&1 || true
  [ -s "$3" ] || { echo "Chrome wrote no $3" >&2; exit 1; }
}

for lang in en fa fr; do
  out="site/og.png"
  [ "$lang" = en ] || out="site/og-$lang.png"
  QUERY="?lang=$lang" shot scripts/site-og.html 1200,630 "$out" --virtual-time-budget=5000
done

echo "wrote site/og.png site/og-fa.png site/og-fr.png"
