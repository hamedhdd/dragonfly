"""Lightweight on-device TinyASR backend (Apache-2.0, dkaraush/tinyasr) for Dragonfly Offline mode.

Supports:
  - tinyasr-fa:    Persian INT4 Zipformer (~34 MB, ~5.5% FLEURS WER)
  - tinyasr-en-fa: Bilingual Persian + English INT4 Zipformer (~36 MB) + tinylid spoken-language ID

Uses the native C API shared library (tinyasr.dll / libtinyasr.so / libtinyasr.dylib) via ctypes,
or the `tinyasr` PyPI package if installed. Missing model files are downloaded lazily on first use.
"""

from __future__ import annotations

import ctypes
import gzip
import json
import os
import platform
import shutil
import threading
import urllib.request
from pathlib import Path
from typing import Any

import numpy as np

TINYASR_RAW_BASE = "https://raw.githubusercontent.com/dkaraush/tinyasr/main/models"
HF_RAW_BASE = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main"


def _lib_filename() -> str:
    sysname = platform.system().lower()
    if sysname == "windows":
        return "tinyasr.dll"
    if sysname == "darwin":
        return "libtinyasr.dylib"
    return "libtinyasr.so"


def tinyasr_cache_dir() -> Path:
    env = os.environ.get("DRAGONFLY_TINYASR_MODELS", "").strip()
    if env:
        p = Path(env)
        p.mkdir(parents=True, exist_ok=True)
        return p
    here = Path(__file__).resolve().parent
    local = here / "tinyasr"
    if local.is_dir():
        return local
    appdata = os.environ.get("APPDATA", "")
    if appdata:
        p = Path(appdata) / "Dragonfly" / "models" / "tinyasr"
        p.mkdir(parents=True, exist_ok=True)
        return p
    local.mkdir(parents=True, exist_ok=True)
    return local


def _find_library() -> Path | None:
    env = os.environ.get("DRAGONFLY_TINYASR_LIB", "").strip()
    if env and Path(env).is_file():
        return Path(env)
    lib_name = _lib_filename()
    here = Path(__file__).resolve().parent
    candidates = [
        here / "tinyasr" / lib_name,
        here / lib_name,
        tinyasr_cache_dir() / lib_name,
    ]
    appdata = os.environ.get("APPDATA", "")
    if appdata:
        candidates.append(Path(appdata) / "Dragonfly" / "models" / "tinyasr" / lib_name)
    for c in candidates:
        if c.is_file():
            return c
    return None


def _ensure_model_file(filename: str, root: Path) -> Path:
    dest = root / filename
    if dest.is_file() and dest.stat().st_size > 1024:
        return dest
    root.mkdir(parents=True, exist_ok=True)
    tmp_gz = dest.with_suffix(dest.suffix + ".gz.part")
    tmp_out = dest.with_suffix(dest.suffix + ".part")
    last_err: Exception | None = None
    for base in (TINYASR_RAW_BASE, HF_RAW_BASE):
        url = f"{base}/{filename}.gz"
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "Dragonfly-TinyASR/1.0"})
            with urllib.request.urlopen(req, timeout=180) as res, tmp_gz.open("wb") as out_f:
                shutil.copyfileobj(res, out_f)
            with gzip.open(tmp_gz, "rb") as gz_in, tmp_out.open("wb") as out_f:
                shutil.copyfileobj(gz_in, out_f)
            tmp_out.replace(dest)
            tmp_gz.unlink(missing_ok=True)
            return dest
        except Exception as exc:
            last_err = exc
            tmp_gz.unlink(missing_ok=True)
            tmp_out.unlink(missing_ok=True)
    raise RuntimeError(f"Failed to download TinyASR model {filename}: {last_err}")


def _join_words(items: list[dict[str, Any]]) -> str:
    parts: list[str] = []
    for item in items:
        text = str(item.get("text", "")).strip()
        if not text:
            continue
        if parts and not text.startswith((".", ",", "!", "?", ";", ":", ")", "]", "،", "؛", "؟")):
            parts.append(" ")
        parts.append(text)
    return "".join(parts).strip()


class _NativeTinyAsr:
    """Thin ctypes wrapper around dkaraush/tinyasr C API (tinyasr.h + tinylid.h)."""

    def __init__(self, lib_path: Path) -> None:
        self.lib_path = lib_path
        lib = ctypes.CDLL(str(lib_path))

        lib.tinyasr_version.restype = ctypes.c_uint32
        lib.tinyasr_version.argtypes = []

        lib.tinyasr_load_file.restype = ctypes.c_void_p
        lib.tinyasr_load_file.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_size_t]

        lib.tinyasr_free.restype = None
        lib.tinyasr_free.argtypes = [ctypes.c_void_p]

        lib.tinyasr_set_threads.restype = None
        lib.tinyasr_set_threads.argtypes = [ctypes.c_void_p, ctypes.c_uint32]

        lib.tinyasr_file_new.restype = ctypes.c_void_p
        lib.tinyasr_file_new.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32, ctypes.c_char_p, ctypes.c_size_t]

        lib.tinyasr_file_push.restype = None
        lib.tinyasr_file_push.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.c_size_t]

        lib.tinyasr_file_finish.restype = None
        lib.tinyasr_file_finish.argtypes = [ctypes.c_void_p]

        lib.tinyasr_file_next.restype = ctypes.c_char_p
        lib.tinyasr_file_next.argtypes = [ctypes.c_void_p]

        lib.tinyasr_file_free.restype = None
        lib.tinyasr_file_free.argtypes = [ctypes.c_void_p]

        lib.tinylid_load.restype = ctypes.c_void_p
        lib.tinylid_load.argtypes = [ctypes.c_char_p, ctypes.c_size_t]

        lib.tinylid_free.restype = None
        lib.tinylid_free.argtypes = [ctypes.c_void_p]

        lib.tinylid_set_vad.restype = ctypes.c_int32
        lib.tinylid_set_vad.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t]

        lib.tinylid_set_threads.restype = None
        lib.tinylid_set_threads.argtypes = [ctypes.c_void_p, ctypes.c_uint32]

        lib.tinylid_detect.restype = ctypes.c_int32
        lib.tinylid_detect.argtypes = [
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_float),
            ctypes.c_size_t,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_size_t,
            ctypes.POINTER(ctypes.c_float),
        ]

        self.lib = lib

    @property
    def version(self) -> int:
        return int(self.lib.tinyasr_version())


class TinyAsrPool:
    """Thread-safe lazy loader for TinyASR Persian & bilingual Persian+English models."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._native: _NativeTinyAsr | None = None
        self._models: dict[str, int] = {}
        self._lid: int | None = None
        self._threads = max(2, min(4, (os.cpu_count() or 4) // 2))
        self._root = tinyasr_cache_dir()

    def is_available(self) -> bool:
        if _find_library() is not None:
            return True
        try:
            import tinyasr  # noqa: F401
            return True
        except Exception:
            return False

    def version(self) -> int:
        native = self._ensure_native()
        return native.version if native else 0

    def _ensure_native(self) -> _NativeTinyAsr | None:
        if self._native is not None:
            return self._native
        lib_path = _find_library()
        if lib_path is None:
            return None
        self._native = _NativeTinyAsr(lib_path)
        return self._native

    def _get_model(self, pack: str) -> tuple[_NativeTinyAsr, int]:
        native = self._ensure_native()
        if native is None:
            raise RuntimeError("TinyASR native library not found (run `python windows/tools/build_tinyasr.py`)")
        if pack not in self._models:
            asr_path = _ensure_model_file(f"{pack}.tzf", self._root)
            vad_path = _ensure_model_file("silero_vad.onnx", self._root)
            err = ctypes.create_string_buffer(512)
            ptr = native.lib.tinyasr_load_file(
                str(asr_path).encode("utf-8"),
                str(vad_path).encode("utf-8"),
                err,
                len(err),
            )
            if not ptr:
                reason = err.value.decode("utf-8", errors="replace") or "unknown error"
                raise RuntimeError(f"tinyasr_load_file({pack}) failed: {reason}")
            native.lib.tinyasr_set_threads(ptr, self._threads)
            self._models[pack] = ptr
        return native, self._models[pack]

    def _get_lid(self, native: _NativeTinyAsr) -> int:
        if self._lid is None:
            lid_path = _ensure_model_file("tinylid.bin", self._root)
            vad_path = _ensure_model_file("silero_vad.onnx", self._root)
            lid_bytes = lid_path.read_bytes()
            ptr = native.lib.tinylid_load(lid_bytes, len(lid_bytes))
            if not ptr:
                raise RuntimeError("tinylid_load failed")
            vad_bytes = vad_path.read_bytes()
            native.lib.tinylid_set_vad(ptr, vad_bytes, len(vad_bytes))
            native.lib.tinylid_set_threads(ptr, self._threads)
            self._lid = ptr
        return self._lid

    def _detect_lang(self, native: _NativeTinyAsr, pcm: np.ndarray, candidates: str, hint: str | None) -> str:
        default_lang = hint if hint in ("fa", "en") else "fa"
        try:
            lid_ptr = self._get_lid(native)
            c_pcm = pcm.ctypes.data_as(ctypes.POINTER(ctypes.c_float))
            out_buf = ctypes.create_string_buffer(32)
            prob = ctypes.c_float(0.0)
            rc = native.lib.tinylid_detect(
                lid_ptr,
                c_pcm,
                pcm.size,
                candidates.encode("utf-8"),
                out_buf,
                len(out_buf),
                ctypes.byref(prob),
            )
            if rc == 1:
                detected = out_buf.value.decode("utf-8", errors="replace").strip().lower()
                if detected in ("fa", "en"):
                    if prob.value < 0.55 and hint in ("fa", "en"):
                        return hint
                    return detected
        except Exception:
            pass
        return default_lang

    def transcribe(self, audio_f32_16k: np.ndarray, model_id: str, hint: str | None = None) -> tuple[str, str]:
        pcm = np.ascontiguousarray(audio_f32_16k, dtype=np.float32)
        if pcm.size == 0:
            return "", hint if hint in ("fa", "en") else "fa"

        mid = model_id.strip().lower()
        if mid == "tinyasr-fa":
            pack = "fa"
            fixed_lang: str | None = "fa"
        else:
            pack = "en-fa"
            fixed_lang = None

        with self._lock:
            native = self._ensure_native()
            if native is None:
                # Optional fallback to PyPI `tinyasr` wheel if installed.
                from tinyasr import Model as PyTinyModel  # type: ignore[import-not-found]

                lang = fixed_lang or (hint if hint in ("fa", "en") else "fa")
                model = PyTinyModel(pack, threads=self._threads)
                res = model.transcribe(pcm, language=lang)
                return str(res.text).strip(), lang

            native, model_ptr = self._get_model(pack)
            lang = fixed_lang or self._detect_lang(native, pcm, "fa,en", hint)

            err = ctypes.create_string_buffer(512)
            f_ptr = native.lib.tinyasr_file_new(model_ptr, lang.encode("utf-8"), 0, err, len(err))
            if not f_ptr:
                reason = err.value.decode("utf-8", errors="replace") or "unknown error"
                raise RuntimeError(f"tinyasr_file_new({lang}) failed: {reason}")
            try:
                words: list[dict[str, Any]] = []
                chunk_size = 16000 * 10
                for offset in range(0, pcm.size, chunk_size):
                    chunk = np.ascontiguousarray(pcm[offset : offset + chunk_size], dtype=np.float32)
                    c_ptr = chunk.ctypes.data_as(ctypes.POINTER(ctypes.c_float))
                    native.lib.tinyasr_file_push(f_ptr, c_ptr, chunk.size)
                    while True:
                        raw = native.lib.tinyasr_file_next(f_ptr)
                        if not raw:
                            break
                        parsed = json.loads(raw.decode("utf-8", errors="replace"))
                        if isinstance(parsed, list):
                            words.extend(w for w in parsed if isinstance(w, dict))
                native.lib.tinyasr_file_finish(f_ptr)
                while True:
                    raw = native.lib.tinyasr_file_next(f_ptr)
                    if not raw:
                        break
                    parsed = json.loads(raw.decode("utf-8", errors="replace"))
                    if isinstance(parsed, list):
                        words.extend(w for w in parsed if isinstance(w, dict))
                return _join_words(words), lang
            finally:
                native.lib.tinyasr_file_free(f_ptr)
