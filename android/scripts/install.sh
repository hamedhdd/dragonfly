#!/bin/bash
# Installs build/Dragonfly-dev.apk on the running emulator or phone, grants what a person would
# (microphone, notifications, Display over other apps) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."
adb="$HOME/.dragonfly-android/sdk/platform-tools/adb"; pkg=ir.silversky.dragonfly.dev
"$adb" install -r build/Dragonfly-dev.apk >/dev/null
"$adb" shell pm grant $pkg android.permission.RECORD_AUDIO
# Android 13+ only; older systems show notifications without asking.
[ "$("$adb" shell getprop ro.build.version.sdk | tr -d "\r")" -ge 33 ] && "$adb" shell pm grant $pkg android.permission.POST_NOTIFICATIONS
"$adb" shell appops set $pkg SYSTEM_ALERT_WINDOW allow
"$adb" shell am start -n $pkg/ir.silversky.dragonfly.MainActivity >/dev/null
echo "installed $pkg"
