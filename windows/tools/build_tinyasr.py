"""Build TinyASR native shared library (C API) and download INT4 Persian / EN-FA models.

Usage:
    python windows/tools/build_tinyasr.py
    python windows/tools/build_tinyasr.py --models fa,en-fa --out windows/tools/tinyasr
    python windows/tools/build_tinyasr.py --skip-build
    python windows/tools/build_tinyasr.py --skip-models
"""

from __future__ import annotations

import argparse
import gzip
import os
import platform
import re
import shutil
import subprocess
import sys
import urllib.request
from pathlib import Path

TINYASR_REPO = "https://github.com/dkaraush/tinyasr.git"
TINYASR_RAW_BASE = "https://raw.githubusercontent.com/dkaraush/tinyasr/main/models"
HF_RAW_BASE = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main"
MIN_RUST_VERSION = (1, 89)

HERE = Path(__file__).resolve().parent
DEFAULT_SRC = HERE / ".tinyasr-src"
DEFAULT_OUT = HERE / "tinyasr"

MODEL_FILES = {
    "fa": "fa.tzf",
    "en-fa": "en-fa.tzf",
}
REQUIRED_SHARED = ["silero_vad.onnx", "tinylid.bin"]


def shared_lib_name() -> str:
    sysname = platform.system().lower()
    if sysname == "windows":
        return "tinyasr.dll"
    if sysname == "darwin":
        return "libtinyasr.dylib"
    return "libtinyasr.so"


def download_and_gunzip(filename: str, dest: Path) -> None:
    if dest.is_file() and dest.stat().st_size > 1024:
        print(f"[tinyasr] already exists: {dest.name} ({dest.stat().st_size / (1024 * 1024):.1f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp_gz = dest.with_suffix(dest.suffix + ".gz.part")
    tmp_out = dest.with_suffix(dest.suffix + ".part")
    urls = [
        f"{TINYASR_RAW_BASE}/{filename}.gz",
        f"{HF_RAW_BASE}/{filename}.gz",
    ]
    last_err: Exception | None = None
    for url in urls:
        try:
            print(f"[tinyasr] downloading {url} ...")
            req = urllib.request.Request(url, headers={"User-Agent": "Dragonfly-TinyASR/1.0"})
            with urllib.request.urlopen(req, timeout=180) as res, tmp_gz.open("wb") as out_f:
                shutil.copyfileobj(res, out_f)
            print(f"[tinyasr] decompressing {filename} ...")
            with gzip.open(tmp_gz, "rb") as gz_in, tmp_out.open("wb") as out_f:
                shutil.copyfileobj(gz_in, out_f)
            tmp_out.replace(dest)
            try:
                tmp_gz.unlink(missing_ok=True)
            except OSError:
                pass
            print(f"[tinyasr] saved {dest.name} ({dest.stat().st_size / (1024 * 1024):.1f} MB)")
            return
        except Exception as exc:
            last_err = exc
            tmp_gz.unlink(missing_ok=True)
            tmp_out.unlink(missing_ok=True)
            print(f"[tinyasr] download failed from {url}: {exc}", file=sys.stderr)
    raise RuntimeError(f"Could not download {filename}: {last_err}")


def ensure_repo(src_dir: Path) -> None:
    if (src_dir / "Cargo.toml").is_file() and (src_dir / "src").is_dir():
        print(f"[tinyasr] using existing source at {src_dir}")
        return
    if src_dir.exists():
        shutil.rmtree(src_dir)
    print(f"[tinyasr] cloning {TINYASR_REPO} (sparse source only, skipping unused models/) ...")
    subprocess.run(
        ["git", "clone", "--depth", "1", "--filter=blob:none", "--sparse", TINYASR_REPO, str(src_dir)],
        check=True,
    )
    subprocess.run(
        ["git", "sparse-checkout", "set", "src", "include"],
        cwd=str(src_dir),
        check=True,
    )


def check_rust_version() -> None:
    try:
        out = subprocess.check_output(["rustc", "--version"], text=True, stderr=subprocess.STDOUT).strip()
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RuntimeError(
            f"Rust compiler (rustc >= {MIN_RUST_VERSION[0]}.{MIN_RUST_VERSION[1]}) is required to build TinyASR: {exc}"
        ) from exc
    m = re.search(r"rustc\s+(\d+)\.(\d+)", out)
    if m:
        ver = (int(m.group(1)), int(m.group(2)))
        if ver < MIN_RUST_VERSION:
            raise RuntimeError(
                f"Found {out}, but dkaraush/tinyasr requires Rust >= {MIN_RUST_VERSION[0]}.{MIN_RUST_VERSION[1]} "
                "(stabilized AVX-512/AVX-VNNI intrinsics). Run: rustup update stable"
            )
    print(f"[tinyasr] using {out}")


def build_library(src_dir: Path, out_dir: Path) -> Path:
    check_rust_version()
    ensure_repo(src_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    lib_name = shared_lib_name()
    print(f"[tinyasr] compiling {lib_name} with cargo rustc --release --features c-api --crate-type cdylib ...")
    env = os.environ.copy()
    proc = subprocess.run(
        [
            "cargo",
            "rustc",
            "--release",
            "--features",
            "c-api",
            "--lib",
            "--crate-type",
            "cdylib",
        ],
        cwd=str(src_dir),
        env=env,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            "cargo rustc failed building TinyASR. Ensure Rust >= "
            f"{MIN_RUST_VERSION[0]}.{MIN_RUST_VERSION[1]} (run `rustup update stable`) "
            "and required native build tools (MSVC on Windows) are installed."
        )
    built = src_dir / "target" / "release" / lib_name
    if not built.is_file():
        # Cargo names cdylib outputs with lib prefix on Unix or exact name on Windows.
        candidates = list((src_dir / "target" / "release").glob(f"*{lib_name}"))
        if not candidates:
            raise FileNotFoundError(f"Built library not found in {src_dir / 'target' / 'release'}")
        built = candidates[0]
    dest = out_dir / lib_name
    shutil.copy2(built, dest)
    print(f"[tinyasr] built {dest} ({dest.stat().st_size / 1024:.0f} KB)")
    return dest


def download_models(out_dir: Path, models: list[str]) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    targets: list[str] = list(REQUIRED_SHARED)
    for key in models:
        k = key.strip().lower()
        if k in MODEL_FILES:
            targets.append(MODEL_FILES[k])
        elif k:
            targets.append(f"{k}.tzf")
    for fname in targets:
        download_and_gunzip(fname, out_dir / fname)


def main() -> int:
    parser = argparse.ArgumentParser(description="Build TinyASR native library and download Persian/EN-FA models")
    parser.add_argument("--src", type=Path, default=DEFAULT_SRC, help="TinyASR git checkout directory")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="Output directory for library & models")
    parser.add_argument("--models", default="fa,en-fa", help="Comma-separated model names (default: fa,en-fa)")
    parser.add_argument("--skip-build", action="store_true", help="Skip cargo build")
    parser.add_argument("--skip-models", action="store_true", help="Skip model downloads")
    args = parser.parse_args()

    out_dir: Path = args.out.resolve()
    if not args.skip_build:
        build_library(args.src.resolve(), out_dir)
    if not args.skip_models:
        models = [m for m in args.models.split(",") if m.strip()]
        download_models(out_dir, models)
    print(f"[tinyasr] ready in {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
