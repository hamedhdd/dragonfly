# Dragonfly Linux Architecture Plan

Status: Native Linux desktop app implemented and verified on Ubuntu 22.04 / 24.04 LTS (GNOME, PipeWire / PulseAudio). Includes live subtitles, non-focus-stealing notes window, push-to-talk / toggle interpreting via a virtual `Dragonfly Microphone`, local C voiceprint speaker identification, and full meeting record compatibility. See [linux/README.md](../linux/README.md) for commands.

## Scope & Target Environment

Officially supported target: **Ubuntu 22.04 / 24.04 LTS Desktop (GNOME, Wayland or X11, PipeWire or PulseAudio)**. Other distributions with GTK 3, PyGObject, and `libpulse` can also run it.

Core capabilities:

- System tray (AppIndicator) or header bar controls on trayless GNOME desktops.
- Always-on-top, non-activating subtitle bar and live notes window.
- Meeting records window: list, bilingual transcript, structured notes, Markdown export, rename, delete, and post-meeting note generation.
- Guided onboarding and settings: AI provider setup (Google Gemini, ParsPack AI Studio, OpenRouter, ZenMux, Custom, or local server), system audio level test, sample meeting, and interpreting.
- Automatic meeting end detection (`core/meeting_end.py`) via active `pactl` microphone streams or extended silence.

## Key Architectural Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Repository layout | `linux/` in main repository | Keeps prompts, `session.json` schema, and localization strings synchronized across platforms. |
| Native stack | Python 3 + PyGObject + GTK 3 + `ctypes` (`libpulse-simple`, `libayatana-appindicator3`) | Uses packages preinstalled on Ubuntu Desktop with zero external pip dependencies or heavyweight cross-platform runtimes. |
| GTK 3 vs. GTK 4 | GTK 3 | GTK 3 exposes `set_keep_above` and `set_accept_focus` directly and supports AppIndicator trays. |
| Wayland strategy | Run via XWayland (`GDK_BACKEND=x11` when `DISPLAY` is available) | Mutter honors always-on-top and non-focus-stealing `NOTIFICATION` window hints on XWayland surfaces. |
| AI providers | Google Gemini (AI Studio & Vertex Express), ParsPack AI Studio, OpenRouter, ZenMux, Custom | Flexible provider support; API keys stored at `~/.config/dragonfly/api-key` with `0600` permissions. |
| Session records | `~/.local/share/dragonfly/Sessions/<yyyyMMdd-HHmmss>/session.json` | Byte-compatible with macOS, Windows, and Android (`dragonfly-dev` for development). |
| Packaging | `.tar.gz` + `install.sh` (installs to `~/.local` without `sudo`), plus `.deb` package | Clean dependency declarations without shipping a duplicate GNOME runtime. |

## Screen Sharing Limitation on Linux

Neither Wayland (`xdg-desktop-portal`) nor standard X11 provides an API to exclude a single window from full-screen capture. Dragonfly Linux communicates this clearly:

- The notes window always displays a subtle indicator that it is visible during full-screen sharing.
- Settings notes that users should close or minimize the notes window before sharing their entire screen.

## Pipeline Architecture

```
PulseAudio / PipeWire (@DEFAULT_MONITOR@, 16 kHz mono s16)
  -> ListenEngine queue -> Segmenter (0.6 s silence or 8 s max)
  -> AI Provider (Gemini / ParsPack / OpenRouter / ZenMux / Custom)
  -> HeardLine -> SessionStore (session.json) / NotesEngine (45 s cadence)
  -> GTK main loop (GLib.idle_add) -> Tray, Notes Window / Subtitle Bar, Records Window
```

### Interpreting (`Dragonfly Microphone`)

- Creates a virtual null sink (`dragonfly_room`) and remapped source (`dragonfly_mic`, labeled **Dragonfly Microphone**) so meeting apps using the default microphone work automatically.
- Restores the user's original default microphone (`~/.local/state/dragonfly/real-mic`) cleanly on disable, quit, signal termination, or next startup after a crash.
- Toggled via the notes window mic button, tray menu, or GNOME shortcut `Super+Shift+S` (`dragonfly --speak`).
- Echo suppression drops microphone segments overlapping heavily with loud system playback unless "Wearing headphones" is enabled.

### Local Speaker Identification

- Runs a standalone C ResNet34 inference module (`linux/native/voiceprint.c`: Kaldi fbank, tiled im2col + GEMM, pthreads up to 4 threads, fp16 weights, NEON / SSE / AVX2 vectorization) producing 256-dimensional embeddings matching macOS Core ML cosine similarity (`1.0000`).
- Runs concurrently with transcription so subtitle latency is unaffected.

## Operational Notes & Edge Cases

- **Output device switching**: PipeWire migrates monitor streams automatically; on PulseAudio 22.04, Dragonfly polls the default sink every 3 seconds and reconnects seamlessly on change.
- **Audio service restart / suspend**: Automatically reconnects within 20 seconds when `pipewire-pulse` restarts or the laptop wakes from sleep.
- **Long meetings**: Incremental row updates and batched transcript rendering keep 1,500-line meetings opening in ~15 ms with ~7% single-core CPU usage.
- **Keyboard shortcuts**: `Ctrl+F` search, `Ctrl+,` settings, `Ctrl+Q` quit, `Super+Shift+C` toggle listening (`dragonfly --toggle`).
