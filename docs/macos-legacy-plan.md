# Dragonfly macOS 14 / 15 Compatibility Plan

Status: Implemented and verified on macOS 14.5 and macOS 26. Minimum supported system is **macOS 14.4** in a single universal macOS binary that dynamically selects the appropriate speech recognition engine at runtime.

## Single-Binary Strategy

Unlike the Windows, Linux, and Android ports, macOS 14.4–15 support ships inside the exact same macOS app binary as macOS 26: `Package.swift` and `Info.plist` set the minimum deployment target to 14.4 while runtime availability checks select the modern or legacy engines cleanly.

## API Availability Matrix

| API | Minimum macOS | Compatibility Strategy |
|---|---|---|
| `SpeechAnalyzer`, `SpeechTranscriber`, `AnalyzerInput`, `AssetInventory` | 26 | Wrapped behind `Recognition.swift` protocol (`RecognitionStream`). |
| `TranslationSession(installedSource:target:)` | 26 | On-device translation available on macOS 26+; macOS 14–15 route through configured AI provider (Google Gemini, ParsPack, OpenRouter, ZenMux) or fallback translator. |
| `onScrollGeometryChange`, `pointerStyle` | 15 | `Compat.swift` fallback on macOS 14 (`NSCursor` for link hover). |
| `AVAudioFile.close()` | 15 | Scope-based file closing on macOS 14. |
| Core Audio Process Tap | 14.2 | Minimum set to 14.4, where the dedicated "System Audio Recording Only" privacy toggle was introduced. |

## Implementation Overview

- **`Recognition.swift`** exposes `RecognitionStream` with three implementations:
  - `Analyzer` (macOS 26+): wraps `SpeechAnalyzer` for streaming on-device recognition.
  - `LegacyStream` (macOS 14.4–15): wraps on-device `SFSpeechRecognizer` (`requiresOnDeviceRecognition = true`), closing utterances on 0.7 s silence, explicit finalize, or 45 s cap.
  - `DeferredStream`: buffers microphone audio while push-to-talk initializes so initial syllables are never clipped.
- `AudioRouter.attach(stream)` feeds `ListenEngine`, `SpeakEngine`, `LanguageDetector`, `VirtualMic`, and `FileImport` uniformly.
- Development override: `DRAGONFLY_RECOGNIZER=legacy` forces the macOS 14–15 recognizer path on macOS 26 for regression testing.

## Key Platform Findings & Mitigations

1. **Dictation Requirement on macOS 14–15**: On-device `SFSpeechRecognizer` requires macOS Dictation (`System Settings -> Keyboard -> Dictation`) to be enabled with the desired languages downloaded. Onboarding and status prompts guide users directly to Keyboard settings when unavailable.
2. **Single Concurrent Recognizer Limit**: Running two `SFSpeechRecognizer` tasks simultaneously causes error `1110` ("No speech detected"). Dragonfly serializes language detection probes, push-to-talk turns, and background file imports around active meeting capture (buffering up to 6 seconds during transitions).
3. **Output Devices With Built-In Microphones**: Aggregate devices built from USB headsets or VM audio cards include input channels ahead of the process tap. `SystemAudioTap` applies `kAudioOutputUnitProperty_ChannelMap` to skip non-tap input channels cleanly.
4. **TCC System Audio Permission Pre-Check**: Because Core Audio taps open silently when denied, Dragonfly uses TCC preflight checks to detect denied permission accurately and guide users to `Screen & System Audio Recording -> System Audio Recording Only`.
5. **macOS 14 `AVSpeechSynthesizer` Completion**: `AVSpeechSynthesizer.write` on macOS 14.5 does not emit a trailing empty PCM buffer; `SpeechWriter` completes cleanly on either an empty buffer or the delegate's `didFinish` callback.
6. **Updater Minimum OS Guard**: Before installing an update, `Updater` inspects `LSMinimumSystemVersion` in the incoming release so older Macs never self-update into an incompatible build.
7. **Compact Display Support (1024×768)**: The menu bar panel scrolls smoothly whenever screen height is below its expanded height.

## Known Limitations on macOS 14–15

- On-device recognition supports only languages installed under macOS Dictation; automatic language switching requires at least two installed dictation languages.
- System-level offline Apple Translation requires macOS 26; macOS 14–15 use the user's configured AI provider or fallback translation.
- Intel Macs lack Apple Silicon on-device speech models and rely on a configured AI provider (Google Gemini, ParsPack AI Studio, OpenRouter, ZenMux, or Custom server) for speech recognition.
