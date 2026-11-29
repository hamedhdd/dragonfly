# Dragonfly iPhone & iPad Architecture Plan

Status: Core Swift modules shared cleanly with macOS; iOS Simulator and TestFlight companion architecture defined for iOS / iPadOS 26+.

## Product Scope on iOS / iPadOS

iOS does not allow third-party apps to capture audio from other apps or inject virtual microphones into third-party calls. Dragonfly for iOS is therefore designed as a dedicated companion for **in-person meetings, audio/video file import, and portable meeting records**:

- Room capture through the device microphone with live bilingual subtitles and structured AI notes.
- Face-to-face interpreting: hold to speak and play translated speech out of the speaker while pausing capture.
- Audio and video file import (Files, Photos, or "Open in Dragonfly") with background processing via `BGContinuedProcessingTask`.
- Meeting records: full-text search, bilingual transcript, notes, original audio playback, and export to Markdown, Word (`.docx`), and SRT.
- Live Activities, Dynamic Island controls, and App Intents for Action Button, Control Center, and Siri.

Out of scope for v1: capturing other apps' audio via ReplayKit broadcast extensions, injecting audio into calls, or automatic hang-up detection (meetings auto-end after 10 minutes of silence).

## Key Architectural Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Minimum OS | iOS / iPadOS 26 | Uses on-device `SpeechAnalyzer` and Apple Translation directly without maintaining legacy `SFSpeechRecognizer` fallbacks. |
| Code sharing | File-level sharing (`ios/shared-sources.txt`) compiled with `ios/Sources` | Keeps prompt templates, `session.json` serialization, and speaker clustering identical to macOS without refactoring internal visibility across a separate package. |
| UI | SwiftUI (3-column `NavigationSplitView` on iPad) | Native iOS/iPadOS ergonomics sharing color tokens and typography with macOS. |
| Localization | Shared English-keyed `.strings` tables (`en`, `fa` RTL, `fr`) | Single source of truth across macOS and iOS builds. |
| AI provider keys | App sandbox secret file with `completeFileProtectionUntilFirstUserAuthentication`, excluded from backups | Supports lock-screen background recording and Action Button launches while protecting credentials at rest. |
| Sync | Planned via iCloud Drive sharing the same `session.json` format | Byte-identical format allows zero-conversion sync across Apple devices. |

## Shared vs. Platform Modules

Conditional compilation uses `#if os(macOS)` for AppKit/CoreAudio APIs and `#if !DRAGONFLY_IOS` for macOS-only application logic.

- **Shared with macOS**: `AI.swift`, `Notes.swift`, `HeardText.swift`, `MeetingEnd.swift`, `Localization.swift`, `Translator.swift`, `SessionStore.swift`, `SpeakerID.swift`, `Diagnostics.swift`, `AudioFiles.swift`, `RecordList.swift`, `Voices.swift`.
- **iOS-specific**:
  - `RoomListen.swift`: `AVAudioSession` (`.playAndRecord`, `.measurement`) + `AVAudioEngine` feeding shared recognition and translation.
  - `FaceToFace.swift`: Push-to-talk translation and speaker playback (Google Gemini 3.8 TTS, cloud provider TTS, or system voice).
  - `AppModel.swift` & `Views/`: iOS/iPadOS UI screens and state coordination.
  - `LiveActivity/` & `Intents.swift`: Dynamic Island, Lock Screen controls, and App Intents.

## Background Execution & Permissions

- Enables `audio` background mode during active listening so lock-screen recording continues uninterrupted.
- Uses `BGContinuedProcessingTask` for long file imports so users can switch apps while transcription finishes.
- Requests Microphone and Speech Recognition permissions only when first needed; declining still permits browsing and exporting existing records.

## Key Risks & Verification

1. **Memory pressure on older iPhones**: Running on-device `SpeechAnalyzer`, speaker voiceprint inference, and audio encoding concurrently must be profiled on physical hardware; disable speaker ID by default if memory thresholds are tight.
2. **App Store Review**: Clearly document microphone and speech recognition usage strings; all cloud AI keys (Google Gemini, ParsPack AI Studio, OpenRouter, ZenMux) are user-supplied (BYOK) with no in-app purchase gating.
3. **Device verification**: Validate real microphones, lock-screen backgrounding, Dynamic Island interactions, hardware keyboard shortcuts, and TestFlight distribution on physical devices.
