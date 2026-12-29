"""End-to-end verification test for Dragonfly's TinyASR Persian & EN-FA backend."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))

import numpy as np  # noqa: E402
import offline_server  # noqa: E402
from tinyasr_backend import TinyAsrPool, tinyasr_cache_dir  # noqa: E402


def load_wav_f32_16k(path: Path) -> np.ndarray:
    return offline_server.wav_to_float32_16k(path.read_bytes())


def convert_sample_to_wav(dest: Path) -> None:
    sample = ROOT / "Resources" / "sample" / "sample.m4a"
    subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-y", "-i", str(sample), "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", str(dest)],
        check=True,
    )


def synth_persian_wav(dest: Path, text: str) -> bool:
    """Synthesize a real Persian WAV using local Piper if available."""
    piper_dir = HERE / "piper" / "models"
    if not piper_dir.is_dir():
        return False
    models = sorted(piper_dir.glob("fa_IR-*.onnx"))
    if not models:
        return False
    py = HERE / ".venv" / "Scripts" / "python.exe"
    exe = str(py) if py.is_file() else sys.executable
    code = (
        "import sys, wave\n"
        "from piper import PiperVoice\n"
        "v = PiperVoice.load(sys.argv[1])\n"
        "with wave.open(sys.argv[2], 'wb') as wf:\n"
        "    wf.setnchannels(1)\n"
        "    wf.setsampwidth(2)\n"
        "    wf.setframerate(v.config.sample_rate)\n"
        "    for chunk in v.synthesize(sys.argv[3]):\n"
        "        wf.writeframes(chunk.audio_int16_bytes)\n"
    )
    proc = subprocess.run([exe, "-c", code, str(models[0]), str(dest), text], capture_output=True, text=True)
    if proc.returncode != 0:
        print(f"[test_tinyasr] Piper synthesis skipped ({proc.stderr.strip()[:200]})")
        return False
    return dest.is_file() and dest.stat().st_size > 1000


def main() -> int:
    pool = TinyAsrPool()
    print("tinyasr_cache_dir:", tinyasr_cache_dir())
    assert pool.is_available(), "TinyASR native library not available; run build_tinyasr.py first"
    ver = pool.version()
    print("tinyasr_version:", ver)
    assert ver >= 10, f"Expected tinyasr API version >= 10, got {ver}"

    with tempfile.TemporaryDirectory(prefix="dragonfly-tinyasr-") as tmp:
        tmp_dir = Path(tmp)

        # 1. Verify English sample with bilingual en-fa model + tinylid
        en_wav = tmp_dir / "sample.wav"
        convert_sample_to_wav(en_wav)
        en_audio = load_wav_f32_16k(en_wav)[: 16000 * 12]
        text_en, lang_en = pool.transcribe(en_audio, "tinyasr-en-fa", hint="en")
        print(f"[en-fa / sample.m4a] lang={lang_en} text={text_en!r}")
        assert text_en.strip(), "Expected non-empty transcription from tinyasr-en-fa"
        assert lang_en == "en", f"Expected detected language 'en', got {lang_en!r}"

        # 2. Verify Persian model (and en-fa Persian detection) using local Piper if installed
        fa_wav = tmp_dir / "persian.wav"
        fa_phrase = "سلام، این یک آزمایش برای تشخیص گفتار فارسی در دراگون فلای است."
        if synth_persian_wav(fa_wav, fa_phrase):
            fa_audio_raw = fa_wav.read_bytes()
            fa_audio = offline_server.wav_to_float32_16k(fa_audio_raw)
            text_fa, lang_fa = pool.transcribe(fa_audio, "tinyasr-fa", hint="fa")
            print(f"[tinyasr-fa] lang={lang_fa} text={text_fa!r}")
            assert lang_fa == "fa" and text_fa.strip(), f"Unexpected fa result: ({lang_fa!r}, {text_fa!r})"

            text_fa_bi, lang_fa_bi = pool.transcribe(fa_audio, "tinyasr-en-fa", hint=None)
            print(f"[tinyasr-en-fa on fa] lang={lang_fa_bi} text={text_fa_bi!r}")
            assert lang_fa_bi == "fa" and text_fa_bi.strip(), f"Unexpected en-fa fa result: ({lang_fa_bi!r}, {text_fa_bi!r})"

            reply = offline_server.handle_audio(
                "tinyasr-fa",
                fa_audio_raw,
                "You transcribe and interpret meeting audio into English.",
                "LANG:\nORIGINAL:\nTRANSLATION:",
            )
            print("[offline_server.handle_audio tinyasr-fa]\n" + reply)
            assert "LANG: fa" in reply and "ORIGINAL:" in reply and "TRANSLATION:" in reply
        else:
            print("[test_tinyasr] No local Piper fa_IR model found; testing tinyasr-fa load with short silence fallback")
            # Ensure fa.tzf loads cleanly without crashing
            res_fa, lang_fa = pool.transcribe(np.zeros(16000, dtype=np.float32), "tinyasr-fa", hint="fa")
            assert lang_fa == "fa" and res_fa == "", f"Unexpected silence result: ({lang_fa!r}, {res_fa!r})"

    print("test_tinyasr: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
