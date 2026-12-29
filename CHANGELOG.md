# Changelog

All notable changes to **Dragonfly** are documented in this file following [Keep a Changelog](https://keepachangelog.com/) conventions.

## [1.11.0] — 2026-12-29

### Added
- **TinyASR Offline Persian & Bilingual EN-FA Speech Recognition**:
  - Added [`windows/tools/tinyasr_backend.py`](windows/tools/tinyasr_backend.py) (`ctypes` C API v10 wrapper for `dkaraush/tinyasr`, Apache-2.0, with `tinylid` language identification and thread-safe `TinyAsrPool`).
  - Added [`windows/tools/build_tinyasr.py`](windows/tools/build_tinyasr.py) (sparse-clones `src` + `include` from `dkaraush/tinyasr`, compiles `tinyasr.dll` / `libtinyasr.{so,dylib}` with Rust >= 1.89, and downloads INT4 `fa.tzf`, `en-fa.tzf`, `silero_vad.onnx`, and `tinylid.bin` models into gitignored `windows/tools/tinyasr/`).
  - Added [`windows/tools/test_tinyasr.py`](windows/tools/test_tinyasr.py) end-to-end verification script testing `tinyasr-en-fa` + `tinylid`, `tinyasr-fa`, and `offline_server.handle_audio`.
  - Wired `tinyasr-en-fa` (~36 MB) and `tinyasr-fa` (~34 MB) into `windows/tools/offline_server.py` (`MODELS_CATALOG`, `handle_audio` with graceful Whisper fallback, and `/health` reporting `tinyasr_available` / `tinyasr_root`).
  - Exposed `tinyasr-en-fa` and `tinyasr-fa` in `AIProvider.Offline.HearModels` across **Windows**, **macOS**, **Linux**, and **Android**.
- **Long-Meeting Draft Notes & Rewrite Workflow (all 4 platforms)**:
  - Added post-meeting draft-note banners (`"Meeting ended; draft notes saved"`, `"Draft notes · full notes not yet written"`, `"Writing full notes…"`) with one-click **Write Full Notes**, **Rewrite Notes**, **Add Key**, and dev-only **Copy Record ID** actions.
  - Added `"Add Key"`, `"Why"`, and the 6 new notes/draft keys to `Resources/{en,fa,fr}.lproj/Localizable.strings`.
  - Added `reconcile` in `LiveFixes` across all 4 platforms to narrow core spans and drop resolved fixes.
  - Added `SpeakerID` / `Speakers` centroid adaptation guards, expanded `sample()` (first 120 + last 280 lines), and `isSelfGreeting` / `is_self_greeting` filtering.

### Changed
- **Meeting Notes Stability & Quality (all 4 platforms)**:
  - Capped live notes batches (`LIVE_BATCH = 60`) with exponential backoff (`retry_after` / `live_end`) for long meetings.
  - Enforced shortened topic titles (`TOPIC_TITLE_LIMIT = 48`) with tooltips, monotonic merge/carry-time bounds, fishbone branch cap (5) and empty-question validation (`"Why"`), conclusion/todo timestamp jump buttons, and `distinct_dst` (`dst != src`) gating for applied-fix chips.
- **Speaker Clustering Tuning (all 4 platforms)**:
  - Tuned `VoiceClusterer` thresholds (`JOIN = 0.56`, `START_NEW = 0.52`, `ADAPT_SECONDS = 1.5`, `ADAPT_SIMILARITY = 0.64`) with guarded centroid updates.

### Fixed
- **macOS Memory Leak (`Recognition.swift`)**: Added `finalize(through:)` to `RecordHearing` and `RecordTrack` and called it safely inside `TeeStream` to prevent unbounded audio buffer growth (~12 GB on long meetings).
- **Windows Room-Mic Hallucination & Prompt-Echo Filter (`Translator.cs`)**: Dropped stray noise words (`so`, `just`, `you`, `the`, `and`, `but`, `click`) and echoed prompt fragments in `ParseHeard`.
- **Windows TTS Idle Timeout & Empty-Stream Retry (`AIClient.cs`, `Speak.cs`)**: Added per-chunk SSE idle timeout (`SpeechIdle = 20`), raised `AIException(Kind.Parse)` with diagnostics on empty audio streams, and retried voice synthesis up to 2 attempts in `SpeakEngine.Voice`.
- **Upstream Test Alignment**: Ported long-meeting, live-fix reconcile, speaker, room-mic hallucination, and TTS retry unit tests across Windows (`231 passed`), Linux (`357 passed`), macOS, and Android.

## [1.10.3] — 2026-12-12

### Changed
- **Windows Default Microphone Capture**:
  - Updated `AppSettings.ListenSourceValue` in `windows/src/Dragonfly.Core/Settings.cs` to default to `ListenSource.Both` on Windows so starting listening automatically enables both PC audio (`SystemAudioTap`) and the room microphone (`StartRoomSide`), while still letting users toggle the microphone off at any time and falling back gracefully to PC audio alone if no microphone is present or permission is denied.

## [1.10.2] — 2026-11-29

### Added
- **Repository Star History**: Added Star History chart comparison for `serveroshq/pane` and `hamedhdd/dragonfly` in `README.md` before the License section using the official `/chart` endpoint with URL-encoded parameters (`%2C`) for GitHub dark/light mode compatibility.
- **Multi-Platform GitHub Actions CI & Releases (Windows, macOS, Linux, Android — excluding iOS)**:
  - Added `.github/workflows/build.yml` (macOS CI: Swift unit tests + Apple Silicon & Intel `.dmg`/`.zip` packaging on `macos-26`).
  - Added `.github/workflows/linux.yml` (Linux CI: `ubuntu-22.04` x86_64 & `ubuntu-22.04-arm` aarch64 native `libdragonfly-voice-*.so` compilation, tarball packaging, installation check, voiceprint unit tests, and `xvfb-run` + PulseAudio smoke tests across Ubuntu 22.04 / 24.04).
  - Added `.github/workflows/android.yml` (Android CI: JDK 21 + Gradle 9.8.2 `:cli:installDist` JVM tests, NDK build, `:app:assembleDebug` + `:app:assembleRelease`).
  - Upgraded `.github/workflows/release.yml` to build and publish all 4 non-iOS platforms (`Dragonfly-<v>-Windows-x64.exe`, `Dragonfly-<v>-Windows-ARM64.exe`, `Dragonfly-<v>-macOS-AppleSilicon.{dmg,zip}`, `Dragonfly-<v>-macOS-Intel.{dmg,zip}`, `Dragonfly-<v>-Linux.tar.gz`, `Dragonfly-<v>-Android.apk`, and unified `checksums.txt`) with optional macOS Developer ID notarization and Android keystore secrets (falling back cleanly to ad-hoc macOS signing and a CI-generated Android release keystore when secrets are not set).
  - Added clean English platform release-note templates (`.github/release-notes-{mac,windows,linux,android}.md`).
- **Full Multi-Platform Dragonfly Integration**:
  - Integrated and unified **macOS** (`Sources/Dragonfly/`, `Tests/DragonflyTests/`, `Package.swift`), **iOS** (`ios/`, `ios/LiveActivity/`), **Android** (`android/`), **Linux** (`linux/`), **Cloudflare Share Server** (`server/`), **Product Website** (`site/`), **Architecture Docs** (`docs/`), and **Dev Scripts/Tools** (`scripts/`, `tools/`) alongside **Windows** (`windows/`) in the `hamedhdd/dragonfly` monorepo.

### Fixed
- Escaped `%2\$lld` positional format placeholders in `AiServiceActivity.kt` and `FixViews.kt` for `:app:compileReleaseKotlin`.
- Aligned macOS (`Tests/DragonflyTests/`) and Android (`android/cli/`) unit tests with Dragonfly's English UI keys, `en`/`fa` follow-system defaults, `input_audio` payloads, and `0.2s` Gemini gate spacing, and updated `AICheck.listedModels` in `android/core` to deduplicate `models/` prefixes cleanly.
- Removed dead `VoiceRecorder` test in `Tests/DragonflyTests/SpeakMicTests.swift`, added nested `AICheck` type imports and `Fake` respond-lambda disambiguation in `android/cli/` tests, and enabled `buildFeatures { buildConfig = true }` with dynamic `VERSION`-based `versionCode` in `android/app/build.gradle.kts`.
- Fixed remaining macOS Swift compile references (`uiIsChinese` layout flags, `trace.aiQueue`, optional `aiProvider` unwrap) and wired `android/app/build.gradle.kts` `copyStrings` asset output into `preBuild` with uncompressed `voiceprint.bin` assets.
- Removed stale `zh-Hans.lproj` copy in `scripts/build.sh` and missing `scripts/check-agents.py` check in `scripts/test.sh` so macOS CI packaging and tests run cleanly.
- Updated `scripts/release_notes.sh` `awk` parser to match Keep a Changelog `[version]` headings (`## [1.10.2] — ...`).
- Enforced LF (`\n`) line endings in `.gitattributes` for `*.sh`, `*.py`, `linux/bin/dragonfly`, and `linux/scripts/dragonflyctl`, and marked all POSIX scripts executable (`100755`) in Git.

### Changed
- **Unified AI Provider & API Client Refactor (`AIClient` / `AIProvider`)**:
  - Migrated macOS, iOS, Android, Linux, Windows, Scripts, and Tools from legacy third-party naming (`LingClient` / `LingError` / `LingKey`) to unified `AIClient` / `AIError` / `AIKey` supporting **Google Gemini** (default, including Vertex AI Express `AQ.…` routing and Gemini 3.8 Studio TTS), **ParsPack AI Studio**, **Offline mode**, **OpenRouter**, **ZenMux**, and **Custom** endpoints.
  - Updated bundle identifiers, URL schemes, notification channels, share domains, and release feeds across every platform to `ir.silversky.dragonfly`, `dragonfly://`, `silversky.ir/dragonfly`, and `hamedhdd/dragonfly`.
  - Updated macOS/iOS Swift views, Siri App Intents, LiveActivity (`DragonflyLive`), `ios/shared-sources.txt`, `android/app/src/main/strings/en.lproj/Android.strings`, `android/cli/` tests (`Tests.kt`, `FixTests.kt`), and `tools/README.md` to use clean English source UI strings and logs (removing all UI/log Chinese text while preserving linguistic ASR/CJK data-format compatibility).
  - Updated root `scripts/` (`build.sh`, `package.sh`, `make-sample.sh`, `polish-copy.py`, `release*.sh`, `strings.py`, `vad-clips.py`) and `tools/` (`lsctl.swift`, `macos-vm/vm.sh`, `audio-probe/*`) for Dragonfly and Google Gemini TTS.

### Removed
- Removed all legacy `Cicada`, `Ling`, `Ming`, `wquguru`, `indaloop`, and voice-cloning (`VoiceReference` / `VoiceReferenceTests.swift` / `OwnVoiceSheet`) code and branding across all platforms.

## [1.10.1] — 2026-11-28

### Added
- **Standalone GitHub Repository, Website & Windows Release**:
  - Published standalone repository `https://github.com/hamedhdd/dragonfly`, updated project website to `https://silversky.ir/dragonfly`, added clickable **Website** link in **Settings › About**, and published GitHub Release `v1.10.1` (`Dragonfly-1.10.1-Windows-x64.exe`, `Dragonfly-1.10.1-Windows-x64.zip`, `checksums.txt`).
- **ParsPack AI Studio Built-In Provider (`AIProvider.ParsPack`)**:
  - Added **ParsPack AI Studio** (`parspack`, `https://ai.parspack.com/v1/`, portal `https://docs.parspack.com/ai-studio/api-keys/`) to `AIProvider.All`, Onboarding Step 0, and **Settings › AI Service**, accepting any non-empty API key prefix.
  - Updated `AIProvider.Catalog` so OpenAI-compatible `/v1/models` responses that omit `input_modalities` populate both Text and Hear model dropdowns dynamically (prioritizing audio-capable model names), and updated `AIClient.Recommended` to fall back to live catalog model IDs when a restricted API key does not include the default model.
- **Vertex AI Express Mode (`AQ.…` Key Routing) & Accurate HTTP 403 Diagnostics**:
  - Added automatic Vertex AI Express Mode routing in `AIClient` (`IsVertexExpress`, `GeminiNativeBody`, `FromGeminiNative`) so Google Cloud `AQ.…` keys under Google Gemini call `https://aiplatform.googleapis.com/v1/publishers/google/models/{model}:generateContent` using the `x-goog-api-key` header (supporting chat, JSON mode, inline `audio/wav` hearing, and TTS).
  - Added `AIClient.ClassifyForbidden` plus `AICheck.Reason.Blocked` and `AICheck.Reason.ApiDisabled`: non-JSON HTML 403 geo-blocks or `"User location is not supported"` responses are now classified at `StepId.Reach` (`Reason.Blocked`, triggering proxy probing, auto-recheck on VPN/proxy change, and actionable guidance) instead of falsely reporting a valid key as invalid; Google Cloud `SERVICE_DISABLED` 403 responses are classified as `Reason.ApiDisabled` with a direct link to Google Cloud Console.
- **Full Dragonfly Rebrand & Custom Geometric Icon**:
  - Generated a new stylized faceted coral-orange (`#E8552B`) to teal-cyan (`#14B8A6`) dragonfly emblem on a deep slate (`#15171C`) rounded-square tile, exported to `docs/icon.png` (512×512 PNG) and `windows/src/Dragonfly/Assets/dragonfly.ico` (multi-size 16–256px ICO).
  - Renamed all Windows projects, assemblies, namespaces, executables, installers, shortcuts, registry keys, AppData folders, debug pipes (`\\.\pipe\dragonfly-dev`), environment variables (`DRAGONFLY_*`), Markdown export frontmatter (`dragonfly: 1`), and share headers (`X-Dragonfly-*`) to **Dragonfly** (`Dragonfly.Core`, `Dragonfly`, `Dragonfly.Cli`, `Dragonfly.Tests`, `dragonflyctl.ps1`).
- **Trilingual English, Persian (`فارسی`, `fa`) & French (`Français`, `fr`) Support**:
  - Added Persian (`fa`) and promoted `en`, `fa`, `fr` to the top of source and target language menus in `Support.cs`.
  - Added Persian/Arabic script validation (`InScript`, `WrittenIn`), Persian question mark (`؟`) sentence splitting (`ListenEngine.Continues`), and Persian/French no-speech & filler filtering (`Translator.cs`, `Speak.cs`).
  - Added automatic per-line **RTL (`FlowDirection.RightToLeft`)** rendering in `Ui.Text` and `FixViews.LineText`/`Editor` with `Vazirmatn` font fallback in `Palette.Font`.
  - Added Persian (`fa.lproj`) and French (`fr.lproj`) UI localizations selectable in **Settings › Language › App language**.
- **Google Gemini 3 Direct AI Provider (`AIProvider.Gemini`, Default & Recommended)**:
  - Connects directly to `https://generativelanguage.googleapis.com/v1beta/openai/` using active multimodal Gemini 3 models (`gemini-3.5-flash-lite` default, `gemini-3.8-flash`, `gemini-3.1-flash-lite`) with Gemini 3-compatible `reasoning_effort` (`"minimal"` for `flash-lite`, `"low"` for `gemini-3.8-flash`) and transparent migration from deprecated `gemini-2.5-*` models.
  - Accepts all Google Gemini key formats (`AQ.…` auth keys and legacy `AIza…` keys), detects both in `AICheck.Owner` for one-click service switching, and strips Google's `models/` catalog prefix.
- **Zero-API-Key Offline Mode (`AIProvider.Offline`)**:
  - Added local OpenAI-compatible HTTP bridge (`windows/tools/offline_server.py` on `127.0.0.1:18421/v1/`) powered by `faster-whisper` (`CTranslate2` `int8` CPU + Silero VAD, direct `wave` + `numpy` WAV decoding bypassing PyAV 16+) with Google GTX -> Lingva translation fallback and offline extractive `MeetingNotes` JSON.
  - Added `OfflineServerHost` in `OfflineBridge.cs` to auto-start and cleanly stop the local bridge when Offline mode is active.
- **Studio & Upgraded 100% Offline Neural TTS (`Gemini 3.8 TTS` + `Kokoro-82M ONNX` + Multi-Voice Persian Piper)**:
  - Enabled native **Google Gemini 3.8 Studio TTS** (`gemini-3.8-flash-tts` / `gemini-3.8-flash-lite-tts` via `POST /v1beta/models/{model}:generateContent` with `responseModalities: ["AUDIO"]` and `x-goog-api-key`) offering `Kore`, `Aoede`, `Charon`, and `Puck` natively in English, Persian, and French.
  - Added `IOfflineVoiceCatalog` (`Speak.cs`) and upgraded `windows/tools/piper_worker.py` + `OfflineBridge.cs` to serve **Kokoro-82M ONNX** (`af_heart`, `am_michael`, `bf_emma`, `bm_george`, `ff_siwis` at 24 kHz for EN/FR) alongside multiple Persian Piper voices (`fa_IR-mana-medium`, `fa_IR-ganji-medium`, `fa_IR-amir-medium`) selectable directly in **Settings › Interpreting**, with automatic cloud-to-offline-to-Windows fallback.

### Changed
- **Removed All Chinese Text Across App, Logs, UI & Localization Fallbacks**:
  - Migrated all 680+ UI localization keys in `windows/src/` from Chinese to native English keys; re-keyed `Resources/{en,fa,fr}.lproj/Localizable.strings`, `Resources/en.lproj/Localizable.stringsdict`, and `windows/src/Dragonfly/Strings/{en,fa,fr}.lproj/Windows.strings` to English keys (with Persian & French translations for ParsPack AI Studio, RegionBlocked, and ApiDisabled).
  - Changed `Strings.cs` default/fallback language to English (`en` / `en-US`), limited embedded UI resources in `Dragonfly.csproj` and **Settings › Language › App language** to `Follow system`, `English`, `فارسی`, and `Français`, and converted default session titles (`Meeting ...`), meeting app labels, speaker prompt labels, CLI output, and all source comments to clean English (keeping backward compatibility for reading older saved records).
- Unified Onboarding Step 0 (`Onboarding.AIStep`) around a clean segmented provider selector (**Google Gemini** | **ParsPack AI Studio** | **Offline** | **OpenRouter** | **ZenMux**) with **Google Gemini** as default/recommended in Settings › AI Service.
- Switched OpenRouter and ZenMux default text models to `google/gemini-3.5-flash-lite`.
- Updated `Translator.cs` to fall back to Lingva (`lingva.ml`) if Google GTX rate-limits (`429`) in production while keeping mock-handler isolation in unit tests.
- Updated `.gitignore` to exclude local Kokoro/Piper `.onnx`/`.bin` weights, Whisper caches, and `windows/tools/.venv/`.

### Removed
- Completely removed legacy third-party provider and voice-cloning modules (`VoiceClone.cs`, `VoiceCloneDialog.cs`, `windows/spike/ming_asr.py`, and all associated provider/model/URL/UI references).
- Removed strict `AIza` prefix lock on Google Gemini key inputs so `AQ.…` keys work seamlessly.
