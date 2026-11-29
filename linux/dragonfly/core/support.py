"""Paths, the debug log and languages."""
from __future__ import annotations

import os
import sys
import tempfile
import threading
from datetime import datetime


class Paths:
    """Where the app keeps its files, by the XDG rules: records in ~/.local/share/dragonfly,
    settings and AI keys in ~/.config/dragonfly. Dev builds use "dragonfly-dev" so they never touch
    real records. Tests and the CLI point everything at one folder with DRAGONFLY_HOME."""
    dev = os.environ.get("DRAGONFLY_DEV") == "1"
    home_override: str | None = None

    @classmethod
    def _name(cls) -> str:
        return "dragonfly-dev" if cls.dev else "dragonfly"

    @classmethod
    def _home(cls) -> str | None:
        return cls.home_override or os.environ.get("DRAGONFLY_HOME") or None

    @classmethod
    def data(cls) -> str:
        h = cls._home()
        if h:
            return h
        base = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
        return os.path.join(base, cls._name())

    @classmethod
    def config(cls) -> str:
        h = cls._home()
        if h:
            return h
        base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
        return os.path.join(base, cls._name())

    @classmethod
    def sessions(cls) -> str:
        return os.path.join(cls.data(), "Sessions")

    @classmethod
    def settings(cls) -> str:
        return os.path.join(cls.config(), "settings.json")

    @classmethod
    def key_file(cls, service: str = "gemini") -> str:
        """One key file per AI service (`ai-key-<service>`)."""
        return os.path.join(cls.config(), "ai-key-" + service)

    log_override: str | None = None

    @classmethod
    def log(cls) -> str:
        """~/.local/state/dragonfly/debug.log (XDG state, private to the user), not a shared /tmp file."""
        if cls.log_override:
            return cls.log_override
        h = cls._home()
        if h:
            return os.path.join(h, "debug.log")
        base = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
        folder = os.path.join(base, cls._name())
        try:
            os.makedirs(folder, mode=0o700, exist_ok=True)
        except OSError:
            return os.path.join(tempfile.gettempdir(), cls._name() + "-debug.log")
        return os.path.join(folder, "debug.log")


class Log:
    """The debug log: timings and states, never meeting text or the key."""
    _gate = threading.Lock()
    echo = False

    @classmethod
    def d(cls, message: str) -> None:
        line = datetime.now().strftime("%H:%M:%S.%f")[:-3] + " " + message
        with cls._gate:
            try:
                with open(Paths.log(), "a", encoding="utf-8") as f:
                    f.write(line + "\n")
            except OSError:
                pass
            if cls.echo:
                print(line, file=sys.stderr)


# The languages Dragonfly offers, as translation codes (matching Support.cs).
SOURCES = [
    ("English", "en"), ("فارسی", "fa"), ("Français", "fr"),
    ("Japanese", "ja"), ("Chinese", "zh-CN"), ("Korean", "ko"),
    ("Español", "es"), ("Deutsch", "de"), ("Português", "pt"),
]
TARGETS = [
    ("English", "en"), ("فارسی", "fa"), ("Français", "fr"),
    ("Chinese (Simplified)", "zh-CN"), ("Chinese (Traditional)", "zh-TW"), ("Japanese", "ja"),
    ("Korean", "ko"), ("Español", "es"), ("Deutsch", "de"), ("Português", "pt"),
]

_ENGLISH = {
    "zh-CN": "Simplified Chinese", "zh-TW": "Traditional Chinese", "zh": "Chinese", "en": "English",
    "fa": "Persian", "ja": "Japanese", "ko": "Korean", "es": "Spanish", "fr": "French", "de": "German",
    "pt": "Portuguese", "it": "Italian", "ru": "Russian", "ar": "Arabic", "hi": "Hindi", "th": "Thai",
    "vi": "Vietnamese", "id": "Indonesian", "ms": "Malay", "tr": "Turkish", "nl": "Dutch", "pl": "Polish",
    "sv": "Swedish", "uk": "Ukrainian", "he": "Hebrew", "el": "Greek", "cs": "Czech", "da": "Danish",
    "fi": "Finnish", "no": "Norwegian", "hu": "Hungarian", "ro": "Romanian", "yue": "Cantonese",
}


def english_name(code: str) -> str:
    """"Simplified Chinese", "Persian", "Japanese": the names prompts use."""
    return _ENGLISH.get(code) or _ENGLISH.get(code.split("-")[0].lower()) or code


def from_system(tag: str) -> str:
    """A system UI language ("en_US.UTF-8", "fa_IR", "fr_FR", "zh-Hant-HK") as a translation code."""
    parts = tag.split(".")[0].split("@")[0].replace("_", "-").split("-")
    if parts[0] != "zh":
        return parts[0] or "en"
    return "zh-TW" if any(p in ("Hant", "TW", "HK", "MO") for p in parts) else "zh-CN"


def system_languages() -> list:
    """The desktop's languages, most preferred first: LANGUAGE is a list ("en_US:fr_FR"), the
    locale variables add one each."""
    out = []
    for var in ("LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"):
        for v in (os.environ.get(var) or "").split(":"):
            if v and v not in ("C", "POSIX", "C.UTF-8") and v not in out:
                out.append(v)
    return out or ["en_US"]


def my_language(prefs: list) -> str:
    """The reader's own language under "follow system": the first system language, defaulting to English."""
    return from_system(prefs[0] if prefs else "en_US")


def follow_system_target(source: str | None, prefs: list) -> str:
    """What "follow system" translates into: my language, unless that is what they speak; then the
    next system language, or English (or French when my language is English) when the system has only one."""
    mine = my_language(prefs)
    if source is None or source != mine:
        return mine
    return next((c for c in map(from_system, prefs) if c != mine), "fr" if mine == "en" else "en")


def system_language() -> str:
    """The desktop's language, as POSIX locale variables give it."""
    for var in ("LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"):
        v = os.environ.get(var)
        if v and v not in ("C", "POSIX", "C.UTF-8"):
            return v.split(":")[0]
    return "en_US"


def normalize(reported: str | None, fallback: str) -> str:
    """Normalizes what the hear model says the language is ("zh", "zh-Hans", "cmn", "fas", "per",
    "farsi", "fra", "french") to a source code."""
    if not reported or not reported.strip():
        return fallback
    r = reported.strip().strip('.`"')
    head = r.replace("_", "-").split("-")[0].lower()
    if head in ("zh", "cmn", "yue"):
        return "zh-TW" if "tw" in r.lower() or "hant" in r.lower() else "zh-CN"
    if head in ("fa", "fas", "per", "persian", "farsi"):
        return "fa"
    if head in ("fr", "fra", "fre", "french"):
        return "fr"
    return head if len(head) in (2, 3) else fallback


def _is_cjk(c: str) -> bool:
    cp = ord(c)
    return 0x3040 <= cp <= 0x9FFF or 0xAC00 <= cp <= 0xD7AF


def _is_rtl_char(c: str) -> bool:
    cp = ord(c)
    return (0x0590 <= cp <= 0x06FF or 0x0750 <= cp <= 0x077F or 0x08A0 <= cp <= 0x08FF
            or 0xFB50 <= cp <= 0xFDFF or 0xFE70 <= cp <= 0xFEFF)


def _count(text: str):
    letters = cjk = rtl = 0
    for c in text:
        if c.isalpha():
            letters += 1
            if _is_cjk(c):
                cjk += 1
            elif _is_rtl_char(c):
                rtl += 1
    return letters, cjk, rtl


def is_cjk_language(code: str) -> bool:
    return (code or "").startswith(("zh", "ja", "ko"))


def is_rtl_language(code: str | None) -> bool:
    """True for right-to-left language codes (Persian, Arabic, Hebrew, Urdu)."""
    if not code or not code.strip():
        return False
    head = code.replace("_", "-").split("-")[0].lower()
    return head in ("fa", "ar", "he", "iw", "ur")


def is_rtl_text(text: str | None) -> bool:
    """True when `text` should render right-to-left (Persian/Arabic/Hebrew script leads or dominates)."""
    if not text:
        return False
    letters = rtl = 0
    first_rtl = None
    for c in text:
        if not c.isalpha():
            continue
        letters += 1
        is_rtl = _is_rtl_char(c)
        if first_rtl is None:
            first_rtl = is_rtl
        if is_rtl:
            rtl += 1
    return rtl > 0 and (first_rtl is True or rtl * 2 >= letters)


def in_script(text: str, target: str) -> bool:
    """Whether text is in the target's script: CJK targets need CJK, Persian/Arabic targets need
    RTL script, and Latin/other targets must not be mostly CJK or RTL."""
    letters, cjk, rtl = _count(text)
    if letters == 0:
        return True
    if is_rtl_language(target):
        return rtl > 0
    return cjk > 0 if is_cjk_language(target) else cjk * 2 <= letters and rtl * 2 <= letters


def written_in(text: str, english_language: str) -> bool:
    """Notes' check: CJK and Persian/Arabic languages need a fair share of their own script (names
    and acronyms stay Latin)."""
    letters, cjk, rtl = _count(text)
    if letters == 0:
        return True
    lower = (english_language or "").lower()
    if any(w in lower for w in ("persian", "farsi", "arabic")):
        return rtl * 5 >= letters
    wants_cjk = any(w in (english_language or "") for w in ("Chinese", "Japanese", "Korean"))
    return cjk * 5 >= letters if wants_cjk else cjk * 2 < letters and rtl * 2 < letters


def clock(t: float) -> str:
    s = int(max(0.0, t))
    return "%d:%02d:%02d" % (s // 3600, s // 60 % 60, s % 60) if s >= 3600 else "%02d:%02d" % (s // 60, s % 60)
