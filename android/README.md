# Dragonfly for Android

Dragonfly for Android turns your phone's internal audio (or nearby speech via microphone in In-person mode) into live bilingual subtitles and real-time meeting notes saved in the same JSON format as Dragonfly for Windows, Linux, macOS, and iOS. In In-person mode, hold the speak button to translate your reply and read it aloud in the other person's language.

- **Audio sources**: Phone internal audio (`AudioPlaybackCapture`, Android 10+, excluding Dragonfly itself; calling/meeting apps block capture) or In-person microphone.
- **AI services**: Segmented audio goes to the selected provider's hearing model (`gemini` / Google Gemini direct API with AI Studio `AIza` or Vertex AI Express `AQ.` keys, `parspack` / ParsPack AI Studio, `offline` local Whisper server on `127.0.0.1:18421`, `openrouter`, `zenmux`, or any OpenAI-compatible `custom` endpoint).
- **Floating overlay**: Live notes card or subtitle bar (`FLAG_NOT_FOCUSABLE`, `FLAG_SECURE` hidden from screenshots and screen shares by default).
- **Speaker identification**: Runs on-device via `linux/native/voiceprint.c` compiled with the Android NDK to `libdragonfly-voice.so` (`arm64-v8a`, `armeabi-v7a`, `x86_64`) using `linux/models/voiceprint.bin` (WeSpeaker ResNet34-LM, CC BY 4.0).
- **Zero third-party UI libraries**: Pure Kotlin standard library + Android framework + custom C JNI library.

## Modules

| Path | Purpose |
|---|---|
| `core` | Pure-JVM engines (compiles and runs unit tests without the Android SDK) |
| `cli` | Unit tests and local CLI runner for WAV files and session round-trip checks |
| `app` | Android app: foreground service, overlay window, meeting records, settings, onboarding |
| `tools/player` | Test-only WAV player (`USAGE_MEDIA`) for verifying `AudioPlaybackCapture` |

## Commands

```bash
scripts/install-sdk.sh     # One-time SDK, JDK 21, Gradle, NDK, and emulator under ~/.dragonfly-android
scripts/test.sh            # Run pure-JVM unit tests (no emulator required)
scripts/build.sh           # Build build/Dragonfly-dev.apk (or RELEASE=1 for signed release APK)
python3 scripts/strings.py # Verify EN/FA/FR localizations against Resources/*.lproj and Android.strings
```
