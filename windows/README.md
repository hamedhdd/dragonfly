# Dragonfly for Windows

Native Windows (.NET 10 WPF, zero NuGet dependencies) desktop application for real-time bilingual meeting subtitles, structured notes, on-device speaker diarization, and Push-to-Talk simultaneous interpreting.

## Architecture Overview

- **Audio Capture**: WASAPI process loopback excluding Dragonfly itself (Windows 10 build 19041+), plus optional room microphone (`MicSource` + `EchoFilter`) for hybrid meetings and `EchoMic` (Windows Acoustic Echo Cancellation) for Push-to-Talk.
- **AI Providers (`AIProviders.cs`)**:
  - **Google Gemini (`gemini`, default)**: Routes `AIza…` AI Studio keys to `generativelanguage.googleapis.com/v1beta/openai/` and `AQ.…` Vertex AI Express Mode keys automatically to `aiplatform.googleapis.com/v1/publishers/google/models/{model}:generateContent` with `x-goog-api-key`, plus native Gemini 3.8 Studio TTS (`gemini-3.8-flash-tts`). Distinguishes HTTP 403 regional geo-blocks (`Reason.Blocked`) and disabled GCP APIs (`Reason.ApiDisabled`) from invalid keys.
  - **ParsPack AI Studio (`parspack`)**: Direct OpenAI-compatible gateway (`https://ai.parspack.com/v1/`, docs `https://docs.parspack.com/ai-studio/api-keys/`) with dynamic `/v1/models` discovery (both Text and Hear pickers) and automatic live-catalog model recommendations.
  - **Offline (`offline`, zero API key)**: Local OpenAI-compatible HTTP bridge (`windows/tools/offline_server.py` on `127.0.0.1:18421/v1/`) using `faster-whisper` (`int8` CPU + Silero VAD), translation fallback, and offline extractive meeting notes.
  - **OpenRouter (`openrouter`)**, **ZenMux (`zenmux`)**, and **Custom (`custom`)**: Any OpenAI-compatible remote or local/LAN server (Ollama, vLLM, SGLang, etc.).
- **Interpreting Voices (`SpeakEngine` + `OfflineBridge.cs`)**:
  - Priority: Selected cloud studio voice (e.g., Gemini `Kore` / `Aoede` / `Charon` / `Puck`) -> Resident offline neural TTS (`windows/tools/piper_worker.py` serving **Kokoro-82M ONNX** for EN/FR and multi-voice **Piper ONNX** for Persian `Mana`/`Ganji`/`Amir`) -> Windows OneCore fallback.
  - Outputs 16-bit mono PCM directly to **VB-Cable (`CABLE Input`)**.
- **On-Device Speaker Diarization**: Bundled int8 WeSpeaker ResNet34-LM (`Assets/voiceprint.onnx`, CC BY 4.0) running locally on Windows ML.
- **Folder Export & Share**: Automatic Obsidian/Markdown export (`Documents\Dragonfly` or vault `Dragonfly/` folder with `dragonfly: 1` frontmatter) and Ed25519-signed sharing (`X-Dragonfly-*` headers).

## Layout

| Path | Responsibility |
|---|---|
| `src/Dragonfly.Core` | UI-free core engines (`net10.0`): AI client, providers, health check, listen/speak/notes engines, speaker clustering, session store, folder export |
| `src/Dragonfly` | Native WPF desktop UI (`Dragonfly.exe`): tray flyout, capture-excluded floating notes/subtitles window, archive window, settings, onboarding, WASAPI & offline bridges |
| `src/Dragonfly.Cli` | Headless CLI (`dragonfly-cli`) to run `listen`, `check`, `speak`, `hear`, `segments`, `roundtrip` from WAV files |
| `tests/Dragonfly.Tests` | Self-contained unit test suite (220 tests, mock HTTP handlers, zero network) |
| `tools/` | Python offline bridge (`offline_server.py`, `piper_worker.py`, `requirements-offline.txt`) |
| `scripts/` | Build, test, localization audit (`strings.py`), and dev pipe helper (`dragonflyctl.ps1`) |

## Commands (Windows PowerShell)

```powershell
# Run unit tests
dotnet run --project windows/tests/Dragonfly.Tests/Dragonfly.Tests.csproj -c Release

# Build Dragonfly.exe
dotnet build windows/src/Dragonfly/Dragonfly.csproj -c Release -r win-x64 -p:SelfContained=false -p:PublishSingleFile=false

# Build headless CLI
dotnet build windows/src/Dragonfly.Cli/Dragonfly.Cli.csproj -c Release

# Launch dev build (separate %APPDATA%\Dragonfly Dev + \\.\pipe\dragonfly-dev)
& "windows\src\Dragonfly\bin\Release\net10.0-windows10.0.19041.0\win-x64\Dragonfly.exe" --dev

# Drive a running dev build over the named pipe
powershell -ExecutionPolicy Bypass -File windows\scripts\dragonflyctl.ps1 state
powershell -ExecutionPolicy Bypass -File windows\scripts\dragonflyctl.ps1 provider gemini
powershell -ExecutionPolicy Bypass -File windows\scripts\dragonflyctl.ps1 provider offline

# Audit localization keys
python windows/scripts/strings.py
```
