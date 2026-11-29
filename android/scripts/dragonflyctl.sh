#!/bin/bash
# Drives the dev build in the emulator or a phone (adb): scripts/dragonflyctl.sh state | start mic |
# feed en.wav | sample | view subtitles | capture on | stop | … (see DebugReceiver.kt). Prints the
# app's one-line JSON reply. `push <file>` copies a file into the app's files/ for feed and import;
# `key` copies the Mac app's Gemini key in (never printed), `aikey <file>` another service's; `log`
# prints the debug log.
set -euo pipefail
adb="$HOME/.dragonfly-android/sdk/platform-tools/adb"
pkg=ir.silversky.dragonfly.dev
case "${1:-state}" in
  push)
    "$adb" push "$2" /data/local/tmp/dragonfly-push >/dev/null
    "$adb" shell "run-as $pkg sh -c 'cat /data/local/tmp/dragonfly-push > files/$(basename "$2")'; rm /data/local/tmp/dragonfly-push"
    echo "files/$(basename "$2")"; exit 0 ;;
  key)
    f="${DRAGONFLY_KEY_FILE:-$HOME/Library/Application Support/Dragonfly Dev/ai-key-gemini}"
    [ -f "$f" ] || f="$HOME/Library/Application Support/Dragonfly/ai-key-gemini"
    "$adb" shell "run-as $pkg sh -c 'mkdir -p files && cat > files/ai-key-gemini && chmod 600 files/ai-key-gemini'" < "$f"
    set -- key reload ;;
  aikey)
    # Another service's key from the Mac app (`aikey ai-key-zenmux`, after `provider zenmux`): the
    # app seals it as the current service's key and deletes the plain copy. Never printed.
    f="${DRAGONFLY_KEY_FILE:-$HOME/Library/Application Support/Dragonfly Dev/$2}"
    "$adb" shell "run-as $pkg sh -c 'cat > files/key-import'" < "$f"
    set -- key import key-import ;;
  log) exec "$adb" shell "run-as $pkg cat cache/dragonfly-dev-debug.log" ;;
esac
send() { "$adb" shell am broadcast -a ir.silversky.dragonfly.dev.DEBUG -p "$pkg" -f 0x20 --es cmd "'$*'" 2>&1; }
out=$(send "$@"); printf "%s" "$out" | grep -q "data=" || { sleep 2; out=$(send "$@"); }
data=$(printf '%s' "$out" | sed -n 's/.*data="\(.*\)"$/\1/p' | tr -d '\r')
[ -n "$data" ] && echo "$data" || { echo "$out" >&2; exit 1; }
