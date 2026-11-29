#!/bin/bash
# Builds the Android app on the Mac: build/Dragonfly-dev.apk (ir.silversky.dragonfly.dev, with the debug
# receiver), or with RELEASE=1 build/Dragonfly-<version>-Android.apk signed with the release key
# (scripts/keystore.sh; build/Dragonfly-unsigned.apk when there is none). Also regenerates the
# onboarding sample from the Mac app's. The launcher icon is vector (res/drawable/ic_launcher_*.xml).
set -euo pipefail
cd "$(dirname "$0")/.."
root=..
# The sample meeting as 16 kHz WAV: the file source and MediaPlayer both read it.
afconvert -f WAVE -d LEI16@16000 -c 1 "$root/Resources/sample/sample.m4a" app/src/main/assets/sample.wav
mkdir -p build
if [ "${RELEASE:-}" = 1 ]; then
  ks="${DRAGONFLY_KEYSTORE:-$HOME/.dragonfly-android/release.jks}"
  if [ -f "$ks" ]; then
    export DRAGONFLY_KEYSTORE="$ks"
    [ -n "${DRAGONFLY_KEYSTORE_PASSWORD:-}" ] || DRAGONFLY_KEYSTORE_PASSWORD=$(security find-generic-password -s dragonfly-android-release -w)
    export DRAGONFLY_KEYSTORE_PASSWORD
    scripts/gradle.sh :app:assembleRelease
    out="build/Dragonfly-$(tr -d '[:space:]' < "$root/VERSION")-Android.apk"
    cp app/build/outputs/apk/release/app-release.apk "$out"
    scripts/check-release.sh "$out"
    echo "$out ($(du -h "$out" | cut -f1))"
  else
    echo "no release key ($ks): building unsigned; scripts/keystore.sh makes one" >&2
    scripts/gradle.sh :app:assembleRelease
    cp app/build/outputs/apk/release/app-release-unsigned.apk build/Dragonfly-unsigned.apk && echo "build/Dragonfly-unsigned.apk ($(du -h build/Dragonfly-unsigned.apk | cut -f1))"
  fi
else
  scripts/gradle.sh :app:assembleDebug
  cp app/build/outputs/apk/debug/app-debug.apk build/Dragonfly-dev.apk && echo "build/Dragonfly-dev.apk ($(du -h build/Dragonfly-dev.apk | cut -f1))"
fi
