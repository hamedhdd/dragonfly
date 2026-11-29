# Dragonfly for Linux

Dragonfly turns computer audio into live bilingual subtitles and structured meeting notes, saved in the exact same JSON and Markdown formats as macOS, Windows, iOS, and Android. With voice interpretation enabled, what you speak into your microphone is translated and routed into your call through the **Dragonfly Microphone** virtual source.

## Architecture

- **UI & Audio Capture**: Python 3 + PyGObject + GTK 3 (`dragonfly/app`), capturing system audio via PulseAudio / PipeWire (`libpulse-simple` monitor stream — no extra screen-recording permission needed).
- **AI Providers (`dragonfly/core/providers.py`)**:
  - **Google Gemini** Direct API (default): supports both AI Studio (`AIza...`) keys and Vertex AI Express Mode (`AQ....`) keys, plus Gemini TTS voices (`Kore`, `Aoede`, `Charon`, `Puck`) for interpreting.
  - **ParsPack AI Studio** ([API keys guide](https://docs.parspack.com/ai-studio/api-keys/)): OpenAI-compatible gateway (`https://ai.parspack.com/v1/`).
  - **Offline mode**: zero-API-key local Whisper + translation server on `http://127.0.0.1:18421/v1/`.
  - **OpenRouter**, **ZenMux**, and **Other (OpenAI-compatible)** custom servers (local network plain HTTP supported, optional separate hear/notes endpoints).
- **Notes Floating Window**: XWayland `notification` window type keeps the floating notes/subtitles overlay on top without stealing focus from your call or editor. Note that Linux window servers cannot exclude XWayland windows from full-screen captures, so the window carries a "Visible in screen shares" indicator.
- **Voice Interpreting & Echo Control**: Creates a virtual microphone (`Dragonfly Microphone` via `module-null-sink` + `module-remap-source`) and optionally loads WebRTC echo cancellation (`Dragonfly · Echo Cancellation`) when speaking without headphones.
- **Speaker Identification**: Local WeSpeaker ResNet34-LM voiceprint embeddings compiled from C (`native/voiceprint.c` -> `libdragonfly-voice-<arch>.so`, `models/voiceprint.bin`), grouped locally without sending audio signatures to any server.
- **Localization**: Trilingual UI (**English**, **Persian / فارسی** with RTL support, **French / Français**) powered by `Resources/{en,fa,fr}.lproj/Localizable.strings` + `linux/strings/{en,fa,fr}.lproj/Linux.strings`.
- **Supported Systems**: Ubuntu 22.04 / 24.04 Desktop (`x86_64` and `arm64`).

## Layout

| Path | Purpose |
|---|---|
| `dragonfly/core` | UI-free engine modules (Python standard library only, testable on macOS/Windows/Linux) |
| `dragonfly/app` | GTK 3 application: tray indicator, floating notes/subtitle bar, meeting archive, settings, onboarding |
| `native/` | Pure-C voiceprint ResNet inference (`voiceprint.c`) and `build.sh` |
| `models/` | Half-precision speaker embedding weights (`voiceprint.bin`) |
| `cli.py` | End-to-end WAV pipeline CLI (`listen`, `speak`, `roundtrip`) |
| `tests/` | Unit tests (`unittest`) |
| `packaging/` | Desktop entry (`ir.silversky.dragonfly.desktop`) and `install.sh` |
| `strings/` | Linux-specific localized strings (`en`, `fa`, `fr`) |
| `vm/` | Ubuntu GNOME testing VM utilities (QEMU) |

## Development Commands

```bash
scripts/test.sh               # Unit tests, strings check, syntax compilation check
scripts/build.sh              # Build build/dragonfly-linux/ and build/dragonfly-linux-<version>.tar.gz
python3 scripts/strings.py    # Verify EN/FA/FR localization key coverage
python3 cli.py listen ../windows/spike/clips/en.wav --target fr --notes
python3 cli.py speak sample.wav --from en --to fr --out /tmp/out.wav
```

## User Installation & Updates

```bash
tar xzf Dragonfly-<version>-Linux.tar.gz && dragonfly-linux/install.sh
```

Installs into `~/.local` without `sudo`. Checks GitHub Releases (`https://api.github.com/repos/hamedhdd/dragonfly/releases?per_page=20`), verifies SHA-256 checksums, and swaps updates cleanly after ongoing meetings finish (`DRAGONFLY_UPDATE_FEED` overrides the feed URL for testing).
