"""The voices for what the room hears (matching Voices.cs): the active AI service's speech model
voices (Gemini TTS: Kore, Aoede, Charon, Puck, or a custom speech voice). Linux has no system voice
worth sending into a meeting, so only configured cloud voices are offered."""
from __future__ import annotations

from .providers import GEMINI


def key(code: str) -> str:
    """"en" for en-US, "fa" for fa-IR, "fr" for fr-FR, "zh" for zh-CN / zh-TW."""
    return (code or "en").split("-")[0].lower() or "en"


# The languages the room can hear.
ROOM_LANGUAGES = ["en", "fa", "fr", "zh-CN", "zh-TW", "ja", "ko", "es", "de", "pt"]


def voices(code: str, config=None) -> list:
    """(voice, name, tags) for a language. `config` is the AI service in use (None: Gemini)."""
    src = config.voices if config is not None else GEMINI.voices
    return [(v.id, v.id, [v.gender] if v.gender else []) for v in src]


def default_voice(code: str, config=None) -> str | None:
    v = voices(code, config)
    return v[0][0] if v else None


def chosen(choice: str | None, code: str, config=None) -> str | None:
    """The voice a language uses: the choice while the service in use can speak it, else the
    default. A voice saved for another service isn't sent elsewhere."""
    names = [v for v, _n, _t in voices(code, config)]
    return choice if choice in names else default_voice(code, config)


def sample(code: str) -> str:
    """A short line to try a voice with, in the language it will speak."""
    return {
        "fa": "سلام به همه. بیایید برنامه انتشار را بررسی کنیم و مشخص کنیم چه کسی تست میکروفون را انجام می‌دهد.",
        "fr": "Merci à tous. Regardons ensemble le calendrier de lancement.",
        "zh": "\u8c22\u8c22\u5927\u5bb6\u3002\u6211\u4eec\u6765\u770b\u4e00\u4e0b\u4e0a\u7ebf\u65f6\u95f4\u8868\uff0c\u5e76\u786e\u5b9a\u8c01\u8d1f\u8d23\u9ea6\u514b\u98ce\u6d4b\u8bd5\u3002",
        "ja": "\u7686\u3055\u3093\u3001\u3042\u308a\u304c\u3068\u3046\u3054\u3056\u3044\u307e\u3059\u3002\u767a\u58f2\u30b9\u30b1\u30b8\u30e5\u30fc\u30eb\u3092\u78ba\u8a8d\u3057\u307e\u3057\u3087\u3046\u3002",
        "ko": "\uac10\uc0ac\ud569\ub2c8\ub2e4. \ucd9c\uc2dc \uc77c\uc815\uc744 \ud568\uaed8 \ud655\uc778\ud574 \ubcf4\uaca0\uc2b5\ub2c8\ub2e4.",
        "es": "Gracias a todos. Revisemos el calendario de lanzamiento.",
        "de": "Danke an alle. Schauen wir uns den Zeitplan für den Start an.",
        "pt": "Obrigado a todos. Vamos ver o cronograma de lançamento.",
    }.get(key(code), "Thanks everyone. Let's look at the launch timeline and decide who owns the microphone tests.")
