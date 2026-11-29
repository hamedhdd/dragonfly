# Dragonfly roadmap

In rough order, and subject to change. Tell us what you need in [GitHub Issues](https://github.com/hamedhdd/dragonfly/issues).

## Next

- **Recording what you say.** Capture your own microphone alongside system audio throughout a meeting, with echo cancellation when you are not wearing headphones, so your proposals and commitments appear in transcripts and notes automatically.
- **Code signing for Windows and macOS.** Proper Authenticode and Developer ID notarization so first launch opens without SmartScreen or Gatekeeper warnings.
- **Cross-platform speaker recognition.** Carry persistent local voiceprint naming from macOS to Windows, Linux, and Android—voiceprints remain strictly on-device and can be cleared anytime.
- **Expanded offline translation and summarization.** Local neural translation and on-device note generation to pair with the existing offline `faster-whisper` + Kokoro-82M / Piper ONNX pipeline so every feature works with zero cloud dependency.

## Later

- **Android in app stores.** Distribute signed Android releases via Play Store / F-Droid in addition to GitHub Releases APKs.
- **iPhone and iPad.** Companion app focused on in-person room capture, face-to-face interpreting, audio/video file import, and full compatibility with Dragonfly meeting records.
- **Expanded language packs.** Additional curated neural voices and RTL/multilingual enhancements beyond English, Persian (`فارسی`), and French (`Français`).

Windows, macOS, Linux, and Android architecture plans live alongside this document in `docs/`.

Back to the [README](../README.md).
