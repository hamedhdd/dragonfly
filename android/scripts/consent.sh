#!/bin/bash
# Taps through Android's screen-capture consent dialog, as a person does once per listening
# session in Phone audio mode ("Next" first where Android asks one app or the whole screen).
set -euo pipefail
cd "$(dirname "$0")"
TAP_EXACT=1 ./tap.sh "Start now" "Share screen" "Start" "Next"
sleep 1
# A second step on some versions.
TAP_EXACT=1 ./tap.sh "Start now" "Share screen" 2>/dev/null || true
echo consented
