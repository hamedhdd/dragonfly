"""Resident offline neural TTS worker for Dragonfly Windows (Kokoro-82M ONNX + Piper ONNX).

Reads newline-delimited JSON commands from stdin and writes JSON replies to stdout:
  {"cmd": "list"} -> {"ok": true, "kokoro": true, "piper": ["en_US-lessac-low", "fa_IR-mana-medium", ...]}
  {"cmd": "speak", "text": "...", "lang": "en", "voice": "kokoro:af_heart"}
      -> {"ok": true, "rate": 24000, "pcm_b64": "..."}
"""

from __future__ import annotations

import base64
import io
import json
import os
import sys
import wave
from pathlib import Path

import numpy as np

# Preferred Piper voice order per language (higher quality / more natural first).
PREFERRED_PIPER = {
    "fa": [
        "fa_IR-mana-medium",
        "fa_IR-ganji-medium",
        "fa_IR-reza_ibrahim-medium",
        "fa_IR-amir-medium",
        "fa_IR-gyro-medium",
    ],
    "en": [
        "en_US-lessac-high",
        "en_US-ryan-high",
        "en_US-lessac-medium",
        "en_US-lessac-low",
    ],
    "fr": [
        "fr_FR-siwis-medium",
        "fr_FR-upmc-medium",
        "fr_FR-siwis-low",
    ],
}

DEFAULT_KOKORO_VOICE = {
    "en": "af_heart",
    "fr": "ff_siwis",
}


def kokoro_files() -> tuple[Path, Path] | None:
    candidates: list[Path] = []
    env = os.environ.get("DRAGONFLY_KOKORO_MODELS", "").strip()
    if env:
        candidates.append(Path(env))
    here = Path(__file__).resolve().parent
    candidates.append(here / "kokoro")
    appdata = os.environ.get("APPDATA", "")
    if appdata:
        candidates.append(Path(appdata) / "Dragonfly" / "models" / "kokoro")
    for d in candidates:
        model = d / "kokoro-v1.0.onnx"
        voices = d / "voices-v1.0.bin"
        if model.is_file() and voices.is_file():
            return model, voices
    return None


def piper_model_dirs() -> list[Path]:
    dirs: list[Path] = []
    env = os.environ.get("DRAGONFLY_PIPER_MODELS", "").strip()
    if env:
        dirs.append(Path(env))
    here = Path(__file__).resolve().parent
    dirs.append(here / "piper" / "models")
    appdata = os.environ.get("APPDATA", "")
    if appdata:
        dirs.append(Path(appdata) / "Dragonfly" / "models" / "piper")
    return [d for d in dirs if d.is_dir()]


def discover_piper_models() -> dict[str, Path]:
    """Return stem -> .onnx path for every valid Piper model across search paths."""
    found: dict[str, Path] = {}
    for d in piper_model_dirs():
        for p in sorted(d.glob("*.onnx")):
            if not (p.with_suffix(".onnx.json").is_file() or Path(str(p) + ".json").is_file()):
                continue
            if p.stem not in found:
                found[p.stem] = p
    return found


def pick_piper_model(all_models: dict[str, Path], lang: str, requested_stem: str | None = None) -> Path | None:
    if requested_stem:
        if requested_stem in all_models:
            return all_models[requested_stem]
        stem = requested_stem.removesuffix(".onnx")
        if stem in all_models:
            return all_models[stem]
    for pref in PREFERRED_PIPER.get(lang, []):
        if pref in all_models:
            return all_models[pref]
    for stem, path in all_models.items():
        prefix = stem.split("_")[0].split("-")[0].lower()
        if prefix == lang:
            return path
    return None


def synthesize_piper_pcm(voice, text: str) -> tuple[bytes, int]:
    """Synthesize raw 16-bit mono PCM bytes and sample rate across piper-tts versions."""
    if hasattr(voice, "synthesize"):
        try:
            chunks = list(voice.synthesize(text))
            if chunks and hasattr(chunks[0], "audio_int16_bytes"):
                pcm = b"".join(c.audio_int16_bytes for c in chunks)
                rate = int(getattr(chunks[0], "sample_rate", voice.config.sample_rate))
                return pcm, rate
        except TypeError:
            pass
    if hasattr(voice, "synthesize_wav"):
        buf = io.BytesIO()
        with wave.open(buf, "wb") as wf:
            voice.synthesize_wav(text, wf)
        buf.seek(0)
        with wave.open(buf, "rb") as rf:
            return rf.readframes(rf.getnframes()), rf.getframerate()
    if hasattr(voice, "synthesize_stream_raw"):
        pcm = b"".join(voice.synthesize_stream_raw(text))
        return pcm, int(voice.config.sample_rate)
    raise RuntimeError("Unsupported piper-tts Voice API")


def synthesize_kokoro_pcm(kokoro, text: str, lang: str, voice_name: str) -> tuple[bytes, int]:
    if lang == "fr":
        klang = "fr-fr"
    elif voice_name.startswith("b"):
        klang = "en-gb"
    else:
        klang = "en-us"
    samples, rate = kokoro.create(text, voice=voice_name, speed=1.0, lang=klang)
    arr = np.asarray(samples, dtype=np.float32)
    pcm = (np.clip(arr, -1.0, 1.0) * 32767.0).astype("<i2").tobytes()
    return pcm, int(rate)


def main() -> int:
    sys.stdin.reconfigure(encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")

    piper_cls = None
    kokoro_cls = None
    try:
        from piper.voice import PiperVoice as _PiperVoice
        piper_cls = _PiperVoice
    except Exception:
        pass
    try:
        from kokoro_onnx import Kokoro as _Kokoro
        kokoro_cls = _Kokoro
    except Exception:
        pass

    if piper_cls is None and kokoro_cls is None:
        print(json.dumps({"ready": False, "error": "neither kokoro-onnx nor piper-tts is installed"}), flush=True)
        return 1

    piper_models = discover_piper_models()
    loaded_piper: dict[str, object] = {}
    kokoro_instance = None

    def get_kokoro():
        nonlocal kokoro_instance
        if kokoro_instance is not None:
            return kokoro_instance
        if kokoro_cls is None:
            return None
        files = kokoro_files()
        if files is None:
            return None
        kokoro_instance = kokoro_cls(str(files[0]), str(files[1]))
        return kokoro_instance

    langs = sorted({s.split("_")[0].split("-")[0].lower() for s in piper_models})
    has_kokoro = kokoro_cls is not None and kokoro_files() is not None
    if has_kokoro:
        for kl in ("en", "fr"):
            if kl not in langs:
                langs.append(kl)
        langs.sort()

    print(json.dumps({"ready": True, "kokoro": has_kokoro, "langs": langs}), flush=True)

    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
            cmd = req.get("cmd", "speak")
            if cmd == "list":
                piper_models = discover_piper_models()
                resp = {
                    "ok": True,
                    "kokoro": kokoro_cls is not None and kokoro_files() is not None,
                    "piper": sorted(piper_models.keys()),
                }
            elif cmd == "quit":
                print(json.dumps({"ok": True}), flush=True)
                break
            elif cmd == "speak":
                text = str(req.get("text", "")).strip()
                lang = str(req.get("lang", "en")).split("-")[0].split("_")[0].lower()
                voice_spec = str(req.get("voice") or "").strip()
                if not text:
                    resp = {"ok": False, "error": "empty text"}
                else:
                    pcm = None
                    rate = 22050
                    use_kokoro = (
                        voice_spec.startswith("kokoro:")
                        or (not voice_spec and lang in DEFAULT_KOKORO_VOICE and kokoro_cls is not None and kokoro_files() is not None)
                    )
                    if use_kokoro:
                        try:
                            k = get_kokoro()
                            if k is not None:
                                vname = voice_spec.split(":", 1)[1] if voice_spec.startswith("kokoro:") else DEFAULT_KOKORO_VOICE[lang]
                                pcm, rate = synthesize_kokoro_pcm(k, text, lang, vname)
                        except Exception:
                            pcm = None
                    if pcm is None and piper_cls is not None:
                        requested_stem = voice_spec.split(":", 1)[1] if voice_spec.startswith("piper:") else None
                        path = pick_piper_model(piper_models, lang, requested_stem)
                        if path is None:
                            piper_models = discover_piper_models()
                            path = pick_piper_model(piper_models, lang, requested_stem)
                        if path is not None:
                            key = str(path)
                            if key not in loaded_piper:
                                loaded_piper[key] = piper_cls.load(key)
                            pcm, rate = synthesize_piper_pcm(loaded_piper[key], text)
                    if pcm is None:
                        resp = {"ok": False, "error": f"no offline voice for {lang} ({voice_spec or 'default'})"}
                    else:
                        resp = {
                            "ok": True,
                            "rate": rate,
                            "pcm_b64": base64.b64encode(pcm).decode("ascii"),
                        }
            else:
                resp = {"ok": False, "error": f"unknown cmd {cmd}"}
        except Exception as exc:
            resp = {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
        print(json.dumps(resp), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
