# Dragonfly Android Architecture Plan

Status: Core JVM engine (`android/core`) and native Android View app (`android/app`) implemented and validated on Android 10–16 emulators. See [android/README.md](../android/README.md) for SDK setup, build, and verification commands.

## Capabilities & Platform Boundaries

Android 10 (API 29) introduced `AudioPlaybackCapture`, which captures playback from apps that opt in (video players, livestreams, podcasts, and browsers). **Android blocks capturing audio from phone calls and meeting apps (Zoom, Teams, Meet, WhatsApp)** and does not expose a virtual microphone for call injection. Dragonfly Android therefore provides two capture modes:

| Source | Best For | System Requirement |
|---|---|---|
| Device audio playback | Foreign-language videos, livestreams, lectures, podcasts | Per-session `MediaProjection` confirmation (captures audio only, never video frames). |
| Microphone (In person) | In-person rooms, face-to-face conversations, speakerphone calls | `RECORD_AUDIO` permission. |

Core features:

- Ongoing notification showing live status, duration, and Stop action.
- Floating overlay window: live notes card, compact dark subtitle bar, or collapsible floating dot; non-focusable and protected with `FLAG_SECURE` by default so it stays out of screenshots and screen recordings.
- Face-to-face interpreting: hold to speak, release to translate and play through the device speaker while pausing self-capture to avoid feedback loops.
- Meeting records: searchable list grouped by date, bilingual transcript, structured notes, Markdown share export, rename, and delete.
- Local speaker diarization via embedded C voiceprint inference (`linux/native/voiceprint.c` compiled with NDK).
- Minimum SDK: **Android 10 (API 29)**, target API 36.

## Key Architectural Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Repository layout | `android/` in main repository | Keeps prompts, `session.json` schema, and localization strings synchronized across platforms. |
| Stack | Kotlin + platform Android Views (no heavy third-party UI frameworks) | Small APK footprint, fast cold start, zero extraneous runtime dependencies. |
| Core module | `android/core` pure JVM library | Enables fast unit tests and CLI verification on desktop without booting an emulator. |
| JSON serialization | Custom sorted-key JSON codec (`Json.kt`) | Produces byte-compatible `session.json` files interoperable with macOS, Windows, and Linux. |
| Speech & AI providers | Google Gemini (AI Studio & Vertex Express), ParsPack AI Studio, OpenRouter, ZenMux, Custom | Flexible cloud providers with no vendor lock-in; API keys encrypted via Android Keystore AES-GCM (`keystore:` prefix). |
| Application ID | `ir.silversky.dragonfly` (`ir.silversky.dragonfly.dev` for debug) | Keeps release and development session databases cleanly isolated. |

## UI Mapping Across Platforms

| macOS | Windows | Android |
|---|---|---|
| Menu bar popover | System tray | Ongoing notification + Home screen Start button |
| Floating notes / subtitles (`sharingType = .none`) | `WS_EX_NOACTIVATE` + `WDA_EXCLUDEFROMCAPTURE` | `TYPE_APPLICATION_OVERLAY` + `FLAG_NOT_FOCUSABLE` + `FLAG_SECURE` |
| Records window | `MainWindow` | `MainActivity` + `ListeningActivity` + `RecordsActivity` / `RecordActivity` |
| Settings & Onboarding | `SettingsWindow` & `Onboarding` | `SettingsActivity` & `OnboardingActivity` |
| Debug CLI | `dragonflyctl.ps1` | Broadcast receiver + `scripts/dragonflyctl.sh` (`adb shell am broadcast`) |

## Architecture

```
MediaProjection -> AudioPlaybackCapture (excluding Dragonfly)  \
Microphone AudioRecord (VOICE_RECOGNITION)                      +-> 16 kHz mono Int16 -> ListenEngine queue
Audio file (sample meeting / debug feed)                       /
  -> Segmenter (0.6 s pause or 8 s max) -> AI Provider (Gemini / ParsPack / OpenRouter / ZenMux / Custom)
  -> HeardLine -> SessionStore / NotesEngine (45 s cadence)
  -> ListenService (foreground service: mediaProjection or microphone) -> Notification, Overlay, UI
```

## Android-Specific Considerations

- **Android 14+ Foreground Services**: Must declare `mediaProjection` and `microphone` service types with matching `FOREGROUND_SERVICE_*` permissions; start the foreground service before calling `getMediaProjection()`.
- **Overlay Permissions (Android 11–15+)**: Sideloaded APKs require unlocking Restricted Settings (`App info -> Allow restricted settings`) before enabling "Display over other apps"; Xiaomi/Redmi/POCO devices additionally require enabling background pop-up windows. Onboarding guides users through each variant.
- **Unrecordable Call Apps**: If 20 seconds elapse with silence during playback capture, Dragonfly prompts the user to switch to **In person** mode with speakerphone.
- **Background Survival**: Runs as a foreground service with 1.5 s debounced session saves so battery-aggressive OEMs never lose completed transcript lines.

## Storage & Verification

- Session path: `filesDir/Sessions/<yyyyMMdd-HHmmss>/session.json` (byte-compatible with desktop Dragonfly).
- Tooling: `android/scripts/test.sh` for JVM unit tests, `android/scripts/build.sh` for APK builds, and `android/scripts/install.sh` for emulator/device testing.
