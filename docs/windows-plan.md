# Dragonfly Windows Architecture Plan

Status: Shipped and active on Windows 10 (2004+) and Windows 11 (x64 & ARM64). Includes WASAPI per-process loopback capture, live subtitles, non-activating capture-excluded notes window, push-to-talk interpreting via VB-Cable, multi-provider cloud AI (Google Gemini AI Studio & Vertex AI Express, ParsPack AI Studio, OpenRouter, ZenMux, Custom OpenAI-compatible), and 100% offline local Whisper + Kokoro-82M / Piper ONNX neural voices. See [windows/README.md](../windows/README.md) for build and test commands.

## Scope

Core capabilities on Windows:

- System tray icon and quick menu (start/stop listening, show notes, records, settings, quit).
- Always-on-top subtitle bar and live notes window: never steals focus and excluded from screen capture by default.
- Meeting records window: search, filters, bilingual transcript, structured notes, Markdown / Word / SRT export, and link sharing (`X-Dragonfly-*` signed API).
- Guided onboarding and settings: provider selector (Google Gemini, ParsPack AI Studio, Offline, OpenRouter, ZenMux, Custom), loopback audio check, sample meeting playback, and trilingual UI (`English`, `فارسی`, `Français`).

Minimum OS: **Windows 10 version 2004 (build 19041)**, which introduces per-process WASAPI loopback exclusion and `WDA_EXCLUDEFROMCAPTURE`. Distributed for x64 and ARM64.

## Key Architectural Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Repository layout | `windows/` alongside other platforms | Keeps prompt templates, `session.json` schema, and localization strings aligned across all ports. |
| Stack | C# / .NET 10 (LTS) + WPF, minimal external dependencies | Native support for non-activating layered windows and Win32 P/Invoke; cross-compilable via `dotnet` CLI. |
| Speech & AI providers | `AIProvider` registry + `AIClient` + local `OfflineServerHost` | Supports Google Gemini (`AIza` & Vertex Express `AQ.`), ParsPack AI Studio, OpenRouter, ZenMux, custom endpoints, and zero-key local `faster-whisper` (`127.0.0.1:18421/v1/`). |
| Neural TTS | Gemini 3.8 Studio TTS + Kokoro-82M ONNX + Persian Piper ONNX + Windows SAPI fallback | High-quality natural voices online and 100% offline for English, Persian, and French. |
| Session format | Compatible `session.json` schema across platforms | Portable records, shared fixtures, and consistent export formats (`dragonfly: 1` frontmatter). |

## Pipeline Architecture

```
WASAPI Process Loopback (excluding Dragonfly itself) / Room Microphone
  -> 48 kHz float -> 16 kHz mono Int16
  -> Segmenter (0.6 s silence split or 8 s max cut at quietest point)
  -> Audio transcription & translation
       - Cloud: Google Gemini (AI Studio / Vertex Express), ParsPack AI Studio, OpenRouter, ZenMux, Custom
       - Offline: Local HTTP bridge (faster-whisper CTranslate2 int8 + Silero VAD + GTX/Lingva fallback)
  -> HeardLine (src, dst, srcLang, dstLang, timestamps, speaker)
  -> Subtitle Bar & Notes Window <- NotesEngine (periodic live notes + final synthesis)
  -> SessionStore (session.json + system.m4a)
```

### Core Modules

Engine code lives in `windows/src/Dragonfly.Core/` (`net10.0`), and WPF UI lives in `windows/src/Dragonfly/`:

| File | Responsibility |
|---|---|
| `Core/Segmenter.cs` | Energy/VAD segmentation: splits on 0.6 s pause or cuts at quietest point before 8 s. |
| `Core/Audio.cs` | `IAudioSource`, `FileAudioSource` (tests & sample meeting), WAV framing. |
| `Core/ListenEngine.cs` | Parallel segment dispatch, ordered delivery, sentence merging, script/language validation (including Persian RTL). |
| `Core/AI.cs` | `AIProvider` definitions (Gemini, ParsPack, Offline, OpenRouter, ZenMux, Custom), `AIClient`, Vertex Express routing, HTTP 403 geo-block & API-disabled diagnostics, DPAPI key storage. |
| `Core/OfflineBridge.cs` | Lifecycle manager for local `offline_server.py` (Whisper) and `piper_worker.py` (Kokoro-82M / Piper ONNX). |
| `Core/Translator.cs` | Multimodal audio hearing (`Hear`), text translation, and filler/no-speech filtering across EN/FA/FR. |
| `Core/Speak.cs` | Push-to-talk interpreting, `IOfflineVoiceCatalog`, Gemini 3.8 TTS, Kokoro/Piper neural TTS, and VB-Cable routing. |
| `Core/Notes.cs` | Live and final structured meeting notes synthesis (summary, topics, conclusions, to-dos, glossary). |
| `Core/Share.cs` | Ed25519 device registration, `X-Dragonfly-*` signed share API, PBKDF2 password hashing, DPAPI-sealed share records. |
| `Core/SessionStore.cs`, `Models.cs`, `Json.cs` | Cross-platform `session.json` persistence, Markdown/SRT/folder export (`dragonfly: 1`). |
| `Core/Strings.cs` | English-keyed localization loader supporting `en`, `fa` (RTL), and `fr`. |
| `SystemAudioTap.cs` | WASAPI process loopback capture with automatic audio-service reconnect. |
| `NotesWindow.cs`, `MainWindow.cs`, `SettingsWindow.cs`, `Onboarding.cs` | WPF views, capture exclusion, per-line RTL rendering (`Vazirmatn` fallback). |
| `App.cs`, `Native.cs` | Entry point, tray controller, debug named pipe (`\\.\pipe\dragonfly-dev`), Win32 interop. |

## Window Behavior (No Focus Stealing & Capture Exclusion)

- Overlay windows apply `WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW`, `Topmost`, `ShowActivated = false`, and return `MA_NOACTIVATE` on `WM_MOUSEACTIVATE`.
- `SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)` hides the subtitle bar and notes window from screenshots and screen sharing by default; toggling visibility switches to `WDA_NONE` and shows a visible indicator.

## Meeting Records

- Storage path: `%APPDATA%\Dragonfly\Sessions\<yyyyMMdd-HHmmss>\` (`Dragonfly Dev` for debug builds).
- Files: `session.json` (sorted keys, ISO-8601 UTC timestamps) and `system.m4a` (encoded via Media Foundation AAC).
- Save debounce: 1.5 s; empty sessions are discarded on stop.

## Verification & Tooling

- Unit tests: `dotnet test windows/Dragonfly.slnx` covering segmentation, `session.json` round-trips, Vertex Express / ParsPack / Gemini routing, RTL script checks, folder export, and share signing.
- Local debug CLI: `dragonflyctl.ps1` over `\\.\pipe\dragonfly-dev`, logs written to `%TEMP%\dragonfly-dev-debug.log`.
- GitHub Releases publish `Dragonfly-<version>-Windows-x64.exe`, `Dragonfly-<version>-Windows-x64.zip`, and `checksums.txt` at `https://github.com/hamedhdd/dragonfly/releases/latest`.
