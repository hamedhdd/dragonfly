#!/bin/bash
# Builds the onboarding sample, Resources/sample/sample.m4a: a short meeting voiced by Gemini TTS
# with the Gemini key in Application Support. The app plays it through afplay so its own system-audio
# capture hears it (the app excludes its own process).
#
#   scripts/make-sample.sh       # the English meeting (app + website)
#   scripts/make-sample.sh speak # the website's interpreting line as the room hears it: site/audio/speak-en.m4a
set -euo pipefail
cd "$(dirname "$0")/.."
KEY_FILE="$HOME/Library/Application Support/Dragonfly/ai-key-gemini"
[ -f "$KEY_FILE" ] || KEY_FILE="$HOME/Library/Application Support/Dragonfly Dev/ai-key-gemini"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

say() { # out voice text
  python3 -I - "$1" "$2" "$3" "$KEY_FILE" <<'PY'
import sys, json, base64, urllib.request
out, voice, text, key_file = sys.argv[1:]
key = open(key_file).read().strip()
body = {
    "contents": [{"parts": [{"text": text}]}],
    "generationConfig": {
        "responseModalities": ["AUDIO"],
        "speechConfig": {"voiceConfig": {"prebuiltVoiceConfig": {"voiceName": voice}}},
    },
}
url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash-tts:generateContent"
req = urllib.request.Request(url, data=json.dumps(body).encode(),
                             headers={"x-goog-api-key": key, "Content-Type": "application/json"})
with urllib.request.urlopen(req, timeout=60) as r:
    obj = json.load(r)
b64 = obj["candidates"][0]["content"]["parts"][0]["inlineData"]["data"]
open(out, "wb").write(base64.b64decode(b64))
PY
}
TRIM="silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse"
PCM="-f s16le -ar 24000 -ac 1"
if [ "${1:-}" = speak ]; then
  mkdir -p site/audio
  say "$T/en.pcm" Aoede "I'll send the final draft to design today."
  ffmpeg -y -loglevel error $PCM -i "$T/en.pcm" -af "$TRIM,loudnorm=I=-16:TP=-1.5,aresample=22050" -c:a aac -b:a 64k "site/audio/speak-en.m4a"
  ffprobe -v error -show_entries format=duration -of csv=p=0 "site/audio/speak-en.m4a"
  exit 0
fi
OUT=Resources/sample/sample.m4a
say "$T/1.pcm" Kore "Okay, so where are we on the launch?"
say "$T/2.pcm" Charon "Uh, I think we can ship March third, if design signs off by Friday."
say "$T/3.pcm" Kore "Great, let's lock that in."
mkdir -p "$(dirname "$OUT")"

ffmpeg -y -loglevel error $PCM -i "$T/1.pcm" $PCM -i "$T/2.pcm" $PCM -i "$T/3.pcm" -filter_complex \
  "[0]$TRIM,adelay=250,apad=pad_dur=0.22[a];[1]$TRIM,apad=pad_dur=0.2[b];[2]$TRIM,apad=pad_dur=0.35[c];[a][b][c]concat=n=3:v=0:a=1,loudnorm=I=-16:TP=-1.5,aresample=22050" \
  -c:a aac -b:a 64k "$OUT"
ffmpeg -i "$OUT" -af silencedetect=n=-40dB:d=0.12 -f null - 2>&1 | grep -o 'silence_[a-z]*: [0-9.]*' || true
ls -la "$OUT"
