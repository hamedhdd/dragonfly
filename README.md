<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Dragonfly icon">
</p>

<h1 align="center">Dragonfly</h1>

<p align="center">
  Every call. Every stream. No language barrier.<br>
  Real-time bilingual subtitles, structured meeting notes, and simultaneous Push-to-Talk interpreting for Windows — powered by <strong>Google Gemini</strong>, <strong>ParsPack AI Studio</strong>, or <strong>100% Offline Local Whisper + Kokoro / Piper Neural Voices</strong>.<br><br>
  <a href="https://silversky.ir/dragonfly"><strong>silversky.ir/dragonfly</strong></a> ·
  <a href="https://github.com/hamedhdd/dragonfly/releases/latest"><strong>Download Latest Release</strong></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Windows-10%202004%2B-15171C" alt="Windows 10 2004+">
  <img src="https://img.shields.io/badge/.NET-10.0%20WPF-E8552B" alt=".NET 10 WPF">
  <img src="https://img.shields.io/badge/Languages-EN%20·%20فارسی%20(RTL)%20·%20FR-14B8A6" alt="English, Persian RTL, French">
  <img src="https://img.shields.io/badge/license-Apache--2.0-blue" alt="Apache-2.0">
</p>

---

## Highlights

- **Trilingual Native Experience (EN · فارسی · FR)**:
  - English (native source language — zero Chinese text in app, logs, or UI), Persian (`فارسی`, `fa`, automatic per-line **RTL** layout with `Vazirmatn` font chain), and French (`Français`, `fr`) across live listening, subtitles, meeting notes, Push-to-Talk interpreting, and UI localization (`en`, `fa`, `fr`).
- **Multi-Provider AI ("Google Gemini, ParsPack AI Studio, or 100% Offline Zero-Key")**:
  - **Google Gemini (`gemini`, default & recommended)**: Direct OpenAI-compatible AI Studio (`AIza…` keys on `generativelanguage.googleapis.com`) AND native **Vertex AI Express Mode** (`AQ.…` keys routed automatically to `aiplatform.googleapis.com/v1/publishers/google/models/{model}:generateContent` with `x-goog-api-key`), plus accurate HTTP 403 classification distinguishing regional/network blocks (`Blocked`) and disabled Google Cloud project APIs (`ApiDisabled`) from invalid keys.
  - **ParsPack AI Studio (`parspack`)**: Built-in Iranian OpenAI-compatible gateway (`https://ai.parspack.com/v1/`, [API key docs](https://docs.parspack.com/ai-studio/api-keys/)) with dynamic `/v1/models` discovery (no VPN required) and offline Kokoro/Piper interpreting voices.
  - **Offline Mode (`offline`, zero API key)**: Local OpenAI-compatible bridge (`windows/tools/offline_server.py` on `127.0.0.1:18421/v1/`) powered by `faster-whisper` (`CTranslate2` `int8` CPU + Silero VAD), automatic translation fallback, and offline extractive meeting notes.
  - **Additional Providers**: OpenRouter, ZenMux, and any Custom OpenAI-compatible gateway (Ollama, vLLM, SGLang, LAN servers).
- **Studio & Offline Neural Interpreting Voices**:
  - **Google Gemini 3.8 Studio TTS** (`gemini-3.8-flash-tts` — `Kore`, `Aoede`, `Charon`, `Puck` natively in English, Persian, and French).
  - **Kokoro-82M ONNX (Offline 24 kHz)** for natural English (`Heart`, `Michael`, `Emma`, `George`) and French (`Siwis`) voices.
  - **Piper ONNX Multi-Voice (Offline)** for Persian (`Mana`, `Ganji`, `Amir`) plus English & French fallbacks, served via a single warm hidden Python worker (`windows/tools/piper_worker.py`).
  - Speaks directly into **VB-Cable (`CABLE Input`)** so Zoom, Microsoft Teams, Google Meet, Discord, or any meeting app hears your translated voice via `CABLE Output`.
- **Silent, Private Desktop Architecture**:
  - **WASAPI Process Loopback** captures system audio while excluding Dragonfly itself (no bots join your meeting).
  - **Capture-Excluded Notes & Subtitles** (`WDA_EXCLUDEFROMCAPTURE` + `WS_EX_NOACTIVATE`) never steal focus or appear in screen sharing by default.
  - **On-Device Speaker Diarization** via bundled int8 WeSpeaker ResNet34-LM (`voiceprint.onnx`) running locally on Windows ML.
  - **Local-First Storage & Encryption**: API keys are DPAPI-sealed per Windows user (`%APPDATA%\Dragonfly\ai-key-<provider>`); meetings save as JSON + AAC recordings (`system.m4a`) with optional auto-export to Obsidian/Markdown folders.

---

## Quick Start (Windows)

### Prerequisites
- Windows 10 (build 19041 / 2004+) or Windows 11 (x64 / ARM64)
- [.NET 10 SDK](https://dotnet.microsoft.com/) (zero NuGet packages required)
- Optional (for Offline Whisper + Kokoro/Piper neural TTS): Python 3.11+ virtual environment with `windows/tools/requirements-offline.txt`

### Build, Test & Launch

```powershell
# 1. Run the full unit test suite (no network required)
dotnet run --project windows/tests/Dragonfly.Tests/Dragonfly.Tests.csproj -c Release

# 2. Build the native Windows WPF application
dotnet build windows/src/Dragonfly/Dragonfly.csproj -c Release -r win-x64 -p:SelfContained=false -p:PublishSingleFile=false

# 3. Launch Dragonfly (dev profile with debug pipe & separate %APPDATA%\Dragonfly Dev)
& "windows\src\Dragonfly\bin\Release\net10.0-windows10.0.19041.0\win-x64\Dragonfly.exe" --dev
```

### Offline Python Environment Setup (Optional)

```powershell
python -m venv windows/tools/.venv
& windows\tools\.venv\Scripts\pip.exe install -r windows/tools/requirements-offline.txt
```

Place offline voice weights in:
- **Kokoro-82M ONNX** (EN/FR): `windows/tools/kokoro/kokoro-v1.0.onnx` + `voices-v1.0.bin`
- **Piper ONNX** (FA/EN/FR): `windows/tools/piper/models/*.onnx` + `*.onnx.json`

---

## Documentation

- [`PROJECT_MAP.md`](PROJECT_MAP.md) — Directory tree, audio/AI data flow, API endpoints, storage schema, and WPF view catalog.
- [`CHANGELOG.md`](CHANGELOG.md) — Structured release and feature history.
- [`windows/README.md`](windows/README.md) — Windows architecture, CLI runner (`dragonfly-cli`), and debugging (`dragonflyctl.ps1`).

## License

Licensed under [Apache-2.0](LICENSE). The bundled speaker voiceprint model uses WeSpeaker ResNet34-LM trained on VoxCeleb (CC BY 4.0).
