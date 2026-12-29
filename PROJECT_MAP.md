# Dragonfly — Living Project Map (`PROJECT_MAP.md`)

> Native Windows (.NET 10 WPF) desktop translator, live bilingual subtitle engine, structured meeting notes generator, and Push-to-Talk interpreter supporting **English / Persian (`فارسی`, RTL) / French (`Français`)**, **Google Gemini 3**, **Zero-API-Key Offline Mode (`faster-whisper`)**, and **Studio + 100% Offline Neural TTS (`Gemini 3.8 TTS` + `Kokoro-82M ONNX` + `Piper ONNX`)**.

---

## 1. Directory Tree & Component Index

```text
dragonfly/
├── .github/
│   ├── release-notes-{mac,windows,linux,android}.md # Per-platform install snippets appended to GitHub releases
│   └── workflows/
│       ├── android.yml                     # Android CI workflow (:cli JVM unit tests, NDK, debug/release APKs)
│       ├── build.yml                       # macOS CI workflow (scripts/test.sh + Universal dmg/zip packaging)
│       ├── linux.yml                       # Linux CI workflow (Ubuntu 22.04/24.04 x86_64 + ARM64 native + GTK smoke test)
│       ├── windows.yml                     # Windows CI workflow (Dragonfly.Tests + Win x64/ARM64 publish)
│       └── release.yml                     # Tag-driven multi-platform Release builder (Windows, macOS, Linux, Android + checksums.txt; excludes iOS)
├── Package.swift                           # macOS Swift Package manifest (`Dragonfly`, `DragonflyIcon`, `DragonflyTests`)
├── Sources/
│   ├── Dragonfly/                          # macOS native SwiftUI/AppKit app (`ir.silversky.dragonfly`) & shared Apple core
│   └── DragonflyIcon/                      # Geometric Dragonfly icon asset renderer
├── Tests/DragonflyTests/                   # macOS Swift Testing suite (`@testable import Dragonfly`)
├── ios/                                    # iOS SwiftUI app + `DragonflyLive` Live Activity/Control Center extension
├── android/                                # Android Kotlin (`ir.silversky.dragonfly`) `:core`, `:cli`, `:app`, `:tools:player`
├── linux/                                  # Linux GTK4 + PipeWire/PulseAudio Python package (`linux/dragonfly/`, 347 unit tests)
├── server/                                 # Cloudflare Workers share backend (`silversky.ir/dragonfly` encrypted links)
├── site/                                   # Product landing site & changelog (`silversky.ir/dragonfly`)
├── docs/                                   # Platform architecture plans & `docs/icon.png` (512x512 Dragonfly emblem)
├── scripts/                                # Cross-platform build, packaging, release, localization (`strings.py`), & sample scripts
├── tools/                                  # macOS/iOS dev control (`lsctl.swift`), `macos-vm/vm.sh`, `audio-probe/`, `tools/README.md`
├── Resources/
│   ├── Info.plist / Dragonfly.entitlements # macOS app metadata (`ir.silversky.dragonfly`) & sandbox/audio entitlements
│   ├── dmg/ & sample/ & models/            # DMG layout assets, sample recording, CoreML WeSpeaker model
│   ├── en.lproj/Localizable.strings        # Shared English base strings
│   ├── en.lproj/Localizable.stringsdict    # Shared English plural rules
│   ├── fa.lproj/Localizable.strings        # Shared Persian (فارسی) UI strings
│   └── fr.lproj/Localizable.strings        # Shared French (Français) UI strings
├── windows/
│   ├── Directory.Build.props               # Shared .NET 10 settings (zero NuGet dependencies)
│   ├── README.md                           # Windows architecture & dev commands
│   ├── scripts/
│   │   ├── build.sh                        # Packaging script (Dragonfly-<v>-Windows-<arch>.exe)
│   │   ├── test.sh                         # Unit test runner script
│   │   ├── strings.py                      # Localization key completeness checker
│   │   └── dragonflyctl.ps1                # Named-pipe dev automation client (\\.\pipe\dragonfly-dev)
│   ├── src/Dragonfly.Core/                 # UI-free core engine (net10.0)
│   │   ├── AIProviders.cs                  # AIProvider catalog (Gemini, ParsPack AI Studio, Offline, OpenRouter, ZenMux, Custom) & AIConfig
│   │   ├── AICheck.cs                      # Step-by-step service health diagnostics (`Blocked`, `ApiDisabled`, proxy hints) & key prefix detection (`AQ.`, `AIza`, `sk-*`)
│   │   ├── AIClient.cs                     # OpenAI-compatible + Vertex AI Express (`AQ.`) + native Gemini TTS client, HTTP 403 classifier, DPAPI AIKey storage, priority gate
│   │   ├── ListenEngine.cs                 # Continuous segmentation, speaker clustering, sentence joining (`؟`), live notes trigger
│   │   ├── Translator.cs                   # Audio `Hear()` 3-line parser, text translation, `TranslateFixing`, Google GTX + Lingva fallback
│   │   ├── Speak.cs                        # `IOfflineVoiceCatalog`, `VoiceCatalog` (`cloud:`, `offline:`, `piper`, `system`), `SpeakEngine`, `PressSpeech`
│   │   ├── Notes.cs                        # Periodic & final structured `MeetingNotes` generator
│   │   ├── FolderExport.cs                 # Obsidian/Markdown auto-export (`dragonfly: 1` frontmatter, `.dragonfly-*.tmp` atomic writes)
│   │   ├── Share.cs                        # Ed25519-signed sharing (`X-Dragonfly-*` headers)
│   │   ├── UpdateChecker.cs                # GitHub Release updater (`Dragonfly-<v>-Windows-<arch>.exe`, SHA-256 verification)
│   │   ├── Setup.cs                        # Single-exe self-installer decision & shortcut metadata (`Dragonfly`)
│   │   ├── Support.cs                      # `Languages` (EN/FA/FR, script validation `InScript`, RTL detection `IsRtlText`), `Wav`, `Paths`
│   │   ├── Strings.cs                      # English-native localization loader (`en` default/fallback + `fa`/`fr` overlays, zero Chinese)
│   │   └── Settings.cs                     # JSON persistence (`settings.json`, default `AiProvider = "gemini"`, Windows `ListenSourceValue` defaults to `ListenSource.Both`)
│   ├── src/Dragonfly/                      # Native Windows WPF desktop app (net10.0-windows10.0.19041.0, pure C# UI)
│   │   ├── Assets/dragonfly.ico            # Multi-size (16–256px) transparent rounded-square Dragonfly icon
│   │   ├── App.cs                          # `Program`, `Controller` lifecycle (tray, hotkeys, `AI`, `PiperVoice`, `OfflineServerHost`), `DebugServer`
│   │   ├── OfflineBridge.cs                # SRP bridge: `OfflineTools` discovery, `PiperVoice : IOfflineVoiceCatalog`, `OfflineServerHost`
│   │   ├── Speaking.cs                     # `WindowsVoice` (OneCore), `PushToTalk` keyboard hook, `CableInstaller` (VB-Cable)
│   │   ├── Wasapi.cs / SystemAudioTap.cs   # Process loopback excluding Dragonfly, `MicSource`, `EchoMic` (Windows AEC), `DeviceSpeaker`
│   │   ├── Ui.cs / FixViews.cs             # Fluent palette, `Vazirmatn` font chain, automatic RTL `FlowDirection` on `TextBlock`/`TextBox`
│   │   ├── NotesWindow.cs                  # Non-activating (`WS_EX_NOACTIVATE`), capture-excluded (`WDA_EXCLUDEFROMCAPTURE`) floating panel/subtitles
│   │   ├── SettingsWindow.cs               # Settings pages (`ai`, `lang`, `words`, `listen`, `speak`, `end`, `privacy`, `about`)
│   │   ├── Onboarding.cs                   # 4-step wizard (`AIStep`: Gemini/ParsPack/Offline/OpenRouter/ZenMux, audio meter, sample, VB-Cable)
│   │   ├── MainWindow.cs                   # Meeting records archive, search, audio playback, export
│   │   ├── TrayFlyout.cs                   # Left-click system tray control panel
│   │   └── Strings/{en,fa,fr}.lproj/       # English-keyed Windows localization overlays (`Windows.strings`)
│   ├── src/Dragonfly.Cli/                  # Headless CLI (`dragonfly-cli`)
│   ├── tools/                              # Local zero-key offline Python bridge
│   │   ├── offline_server.py               # OpenAI-compatible local server (`127.0.0.1:18421/v1/`) using `tinyasr` / `faster-whisper` + translation + extractive notes
│   │   ├── tinyasr_backend.py              # `ctypes` C API v10 wrapper for `dkaraush/tinyasr` (`tinyasr-fa`, `tinyasr-en-fa` + `tinylid`)
│   │   ├── build_tinyasr.py                # Sparse-clones `tinyasr`, checks Rust >= 1.89, builds `tinyasr.dll`/`.so`/`.dylib`, downloads INT4 models
│   │   ├── test_tinyasr.py                 # End-to-end EN/FA verification for `tinyasr_backend.py` & `offline_server.handle_audio`
│   │   ├── piper_worker.py                 # Resident JSON-line stdin/stdout worker serving Kokoro-82M ONNX (EN/FR) & Piper ONNX (FA/EN/FR)
│   │   ├── requirements-offline.txt        # Python dependencies (`faster-whisper`, `kokoro-onnx`, `espeakng-loader`, `piper-tts`, `onnxruntime`, `numpy`)
│   │   ├── tinyasr/                        # Local `tinyasr.dll` & `fa.tzf`/`en-fa.tzf`/`silero_vad.onnx`/`tinylid.bin` (gitignored)
│   │   ├── kokoro/                         # Local Kokoro-82M ONNX weights (gitignored)
│   │   └── piper/models/                   # Local Piper `.onnx` + `.onnx.json` weights (gitignored)
│   └── tests/Dragonfly.Tests/Program.cs    # Self-contained unit test runner (231 tests)
├── PROJECT_MAP.md                          # This file
├── CHANGELOG.md                            # Structured release & feature changelog
└── README.md                               # Project documentation & quick start
```

---

## 2. Data & Audio Telemetry Flow

### A. Listening & Live Notes / Subtitles
1. **Capture**: `SystemAudioTap` (WASAPI process loopback excluding Dragonfly) and optional `MicSource` (hybrid room mic with `EchoFilter`) capture 16 kHz mono PCM.
2. **Segmentation & Speaker Diarization**: `Segmenter` slices speech turns; `WinVoiceprint` (embedded int8 WeSpeaker ResNet34-LM via Windows ML) computes speaker embeddings locally.
3. **Speech-to-Text + Translation (`Translator.Hear`)**:
   - **Google Gemini (`gemini`, default)**: Sends base64 WAV via `input_audio` to `https://generativelanguage.googleapis.com/v1beta/openai/chat/completions` (`gemini-3.5-flash-lite` default, plus `gemini-3.8-flash` / `gemini-3.1-flash-lite`, with Gemini 3-compatible `reasoning_effort`: `"minimal"` for `flash-lite`, `"low"` for `gemini-3.8-flash`).
   - **Offline (`offline`)**: `OfflineServerHost` auto-starts `windows/tools/offline_server.py` (`127.0.0.1:18421/v1/`); WAV is decoded directly via `wave` + `numpy` into 16 kHz float32 (bypassing PyAV), transcribed by `faster-whisper` (`int8` CPU + Silero VAD), translated via Google GTX -> Lingva fallback, and returned in the 3-line `LANG / ORIGINAL / TRANSLATION` format.
   - **OpenRouter / ZenMux / Custom**: Standard OpenAI-compatible multimodal audio + text endpoints.
4. **Validation & RTL Rendering**: `Languages.InScript` validates Persian/Latin/CJK output; `Ui.Text` and `FixViews.LineText` detect Persian/Arabic runes via `Languages.IsRtlText` and set `FlowDirection.RightToLeft` per line.
5. **Persistence & Export**: `SessionStore` writes JSON lines + `system.m4a` (Windows Media Foundation AAC) under `%APPDATA%\Dragonfly\Sessions\`; `FolderExporter` writes Obsidian-compatible Markdown (`dragonfly: 1`).

### B. Push-to-Talk Simultaneous Interpreting (`SpeakEngine`)
1. Hold talk key (default `Right Ctrl`, low-level keyboard hook in `PushToTalk`).
2. `EchoMic` (Windows Acoustic Echo Cancellation) records user speech; `PressSpeech.Measure` filters silent clicks/fillers (`en`, `fa`, `fr`, `zh`, `ja`, `ko`).
3. `Translator.Hear` transcribes and translates into the room's target language.
4. **Voice Synthesis Priority (`SpeakEngine.Voice`)**:
   - **Cloud Studio TTS**: Native **Google Gemini 3.8 Studio TTS** (`POST /v1beta/models/gemini-3.8-flash-tts:generateContent` with `responseModalities: ["AUDIO"]` -> 24 kHz PCM for `Kore`, `Aoede`, `Charon`, `Puck` across EN/FA/FR), or OpenRouter/ZenMux/Custom `/audio/speech` ->
   - **Local Offline Neural TTS (`PiperVoice : IOfflineVoiceCatalog`)**: Resident worker (`windows/tools/piper_worker.py`) serving **Kokoro-82M ONNX** (`af_heart`, `am_michael`, `bf_emma`, `bm_george`, `ff_siwis` at 24 kHz for EN/FR) and multi-voice **Piper ONNX** (`fa_IR-mana-medium`, `fa_IR-ganji-medium`, `fa_IR-amir-medium` for Persian) ->
   - **`WindowsVoice`** (Windows OneCore fallback).
5. `DeviceSpeaker` streams 16-bit mono PCM directly into VB-Cable (`CABLE Input`) so Zoom/Teams/Meet receive the translated voice via `CABLE Output`.

---

## 3. API & Local Endpoint Catalog

| Endpoint / Protocol | Host | Auth | Purpose & Response Schema |
|---|---|---|---|
| `GET /health` | `127.0.0.1:18421` (`offline_server.py`) | None | Liveness probe -> `{"status": "ok", "whisper_root": "...", "tinyasr_available": true, "tinyasr_root": "..."}` |
| `GET /v1/models` | `127.0.0.1:18421` (`offline_server.py`) | None | OpenAI model catalog (`offline-local`, `whisper-base`, `whisper-small`, `whisper-medium`, `tinyasr-en-fa`, `tinyasr-fa`) |
| `POST /v1/chat/completions` | `127.0.0.1:18421` (`offline_server.py`) | None | Handles `input_audio` (3-line `LANG`/`ORIGINAL`/`TRANSLATION`), subtitle translation, `TranslateFixing` JSON, and extractive `MeetingNotes` JSON |
| `POST /v1beta/openai/chat/completions` | `generativelanguage.googleapis.com` | `Bearer <AIza key>` | Google Gemini AI Studio OpenAI-compatible chat + audio endpoint (`reasoning_effort: "minimal"/"low"`) |
| `POST /v1/publishers/google/models/{model}:generateContent` | `aiplatform.googleapis.com` | `x-goog-api-key: <AQ. key>` | Vertex AI Express Mode native chat, audio (`inlineData`), and TTS endpoint (`GeminiNativeBody` / `FromGeminiNative`) |
| `POST /v1beta/models/{model}:generateContent` | `generativelanguage.googleapis.com` | `x-goog-api-key` | Native Gemini 3.8 Studio TTS (`responseModalities: ["AUDIO"]` -> 24 kHz PCM `inlineData`) |
| `GET /v1beta/openai/models` | `generativelanguage.googleapis.com` | `Bearer <AIza key>` | Gemini model catalog (`models/` prefix stripped in `AIProvider.Catalog` & `AICheck.ListedModels`) |
| `POST /v1/chat/completions` + `GET /v1/models` | `ai.parspack.com` | `Bearer <ParsPack key>` | ParsPack AI Studio OpenAI-compatible chat/audio & dynamic live model catalog (no VPN required) |
| Stdin/Stdout JSON-lines | `piper_worker.py` child process | Local IPC | `{"cmd":"list"}` / `{"cmd":"speak","text":"...","lang":"en","voice":"kokoro:af_heart"}` -> `{"ok":true,"rate":24000,"pcm_b64":"..."}` |
| Named Pipe `\\.\pipe\dragonfly-dev` | `DebugServer` (dev builds) | Local user | Dev automation commands (`state`, `provider`, `voice`, `feed`, `speak`, `show`, `quit`) |

---

## 4. Storage & Secret Schema Map

| Location | Format | Contents |
|---|---|---|
| `%APPDATA%\Dragonfly\settings.json` | JSON (`AppSettings`) | `aiProvider` (`gemini` default), `target`, `notesLanguage`, `uiLanguage`, `speakVoices`, `aiModels`, `aiHearModels`, `talkKey` (never stores API keys) |
| `%APPDATA%\Dragonfly\ai-key-<provider>` | `dpapi:<base64>` | Windows DPAPI current-user sealed API keys (`ai-key-gemini`, `ai-key-openrouter`, `ai-key-zenmux`, `ai-key-custom`, `ai-key-custom-notes`) |
| `%APPDATA%\Dragonfly\Sessions\<id>\` | `session.json` + `system.m4a` | Bilingual transcript lines, `MeetingNotes`, speaker clusters, optional AAC meeting recording |
| `%APPDATA%\Dragonfly\vocabulary.json` | JSON | User custom terminology & learned misheard-word rules |
| `windows/tools/kokoro/` or `%APPDATA%\Dragonfly\models\kokoro\` | `.onnx` + `.bin` | Offline Kokoro-82M ONNX studio voice weights (gitignored) |
| `windows/tools/piper/models/` or `%APPDATA%\Dragonfly\models\piper\` | `.onnx` + `.onnx.json` | Offline Piper neural voices (`fa_IR-mana-medium`, `fa_IR-ganji-medium`, `fa_IR-amir-medium`, `en_US-lessac-low`, `fr_FR-siwis-low`; gitignored) |
| `%APPDATA%\Dragonfly\models\whisper\` | CTranslate2 files | Cached `faster-whisper` models (`base` / `small` / `medium`; gitignored) |

---

## 5. Frontend / WPF View Catalog

| Window / Class | Key Views / Tabs / Controls | Notes |
|---|---|---|
| `MainWindow` | Recent sessions list, `notes` / `transcript` tabs, `Ctrl+F` search, audio player bar, export/share actions | Main archive window; inherits automatic RTL text direction via `Ui.Text` & `FixViews.LineText` |
| `NotesWindow` | `notes` floating panel (tabs: `notes`, `transcript`, live card, ending strip) & `subtitles` bottom bar | `WS_EX_NOACTIVATE` (never steals focus) + `WDA_EXCLUDEFROMCAPTURE` (hidden from screen share by default) |
| `SettingsWindow` | Categories: `ai` (Gemini recommended, Offline, OpenRouter, ZenMux, Custom), `lang` (`en`, `fa`, `fr` targets & UI), `words`, `listen`, `speak` (Gemini Studio / Kokoro / Piper / Windows voice picker & preview, VB-Cable), `end`, `privacy`, `about` | Uses `Palette.Font` (`Segoe UI Variable Text, Vazirmatn, Segoe UI, ...`) |
| `Onboarding` | 4-step wizard (`step 0`: unified AI Service selector for Gemini / Offline / OpenRouter / ZenMux, `step 1`: PC audio meter, `step 2`: sample meeting, `step 3`: VB-Cable & PTT test) + Done tray guide | Auto-detects `AQ.` / `AIza` Gemini keys and `sk-or-` / `sk-payg-` keys for one-click switch |
| `SpeakBar` | Floating dark pill during Push-to-Talk (`Recording` -> `Translating` -> `Speaking` / `Failed`) | Avoids overlapping `NotesBounds` |
| `TrayFlyout` | Quick Start/Stop listening, Mic toggle, View switcher, recent meetings, Settings | Left-click system tray icon with custom Dragonfly emblem |
