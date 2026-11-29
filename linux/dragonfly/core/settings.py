"""The app's settings, in settings.json beside the key (never the key itself: it has its own file)."""
from __future__ import annotations

import os

from . import jsonfmt
from .support import Log, Paths, follow_system_target, my_language, system_language, system_languages


class AppSettings:
    FIELDS = {
        "target": "system",          # what subtitles translate into; "system" follows the desktop language
        "notesLanguage": "mine",     # notes language: "mine" (my language) or "source" (the meeting's own)
        "model": "",                 # optional legacy text model field kept for JSON compatibility
        # AI service and per-service model overrides. aiHearModels is what hears the audio.
        "aiProvider": "gemini",
        "aiModels": {},
        "aiHearModels": {},
        "aiVoiceModels": {},
        "aiCustomBase": "",
        "aiCustomVoiceBase": "",
        "aiCustomVoice": "",
        # A custom service's hear model at an address of its own; empty: the same address as the text model.
        "aiCustomHearBase": "",
        # A custom service's notes: separate notes server, at its own address (empty: the same one)
        # with its own key in the `custom-notes` key file. Off keeps the address. The notes model is
        # aiModels["custom.notes"] (empty: the translation model).
        "aiCustomNotesOwn": False,
        "aiCustomNotesBase": "",
        # Custom-only mode: with the custom service, Google Translate is never asked. Kept when
        # another service is picked, but only acts on the custom one.
        "aiCustomOnly": False,
        "view": "notes",             # "notes" (the notes window, default) or "subtitles" (the subtitle bar)
        "showInCapture": False,      # show in screen sharing (Linux can't hide it; see NotesWindow)
        "onboarded": False,
        # The setup checklist: the onboarding heard the computer's sound / played the sample.
        "heardSystemAudio": False,
        "sampleSeen": False,
        "speakLater": False,         # setup checklist: interpretation skipped for now
        "trayHintShown": False,      # tray notice shown once after the records window is first closed
        "showInDock": True,          # stay in the dock for as long as Dragonfly runs
        "uiLanguage": "system",      # "system", "en", "fa" or "fr"
        # Save meeting audio: system.m4a beside session.json, when GStreamer has an AAC encoder.
        "recordAudio": True,
        # Save to folder: settled meetings also written as Markdown into exportFolder (a path; ""
        # until one is chosen). See folder_export.py.
        "exportOn": False,
        "exportFolder": "",
        # Fix misheard words during meetings: finished sentences carry the word list to the AI
        # service, which points out misheard words (correction.py); askNames: a new name is asked once.
        "fixMisheard": True,
        "askNames": True,
        "speakerVoices": True,       # speaker identification: tell the other side's voices apart (Speaker 1, 2...)
        "speakEnabled": False,
        "speakFrom": "system",       # the language I speak; "system" = the subtitles' language
        "speakTo": "room",           # what the room hears; "room" = the language they have been speaking
        "speakVoices": {},           # cloud voice per language key ("en": "Kore")
        "speakHeadphones": False,    # wearing headphones: skip the echo guard, talking over them is fine
        # Turn mic on: "both" while the mic is on (people online and in the room, each heard on its
        # own), else "system"; never kept for the next launch. roomMic: the room's microphone, "" = auto.
        "listenSource": "system",
        "roomMic": "",
        # Auto-end meeting (meeting_end.py): end when the meeting app hangs up; when nobody speaks,
        # "prompt" (count down, then end), "end" or "off", after silenceMinutes.
        "endWithApp": True,
        "silenceEnd": "prompt",
        "silenceMinutes": 10,
    }

    SOURCES = ("system", "room", "both")

    def __init__(self, **kw):
        for k, v in self.FIELDS.items():
            v = kw.get(k, v)
            setattr(self, k, dict(v) if isinstance(v, dict) else v)

    @property
    def target_code(self) -> str:
        """My language: the translate-to choice, or under "follow system" my desktop language."""
        return my_language(system_languages()) if self.target == "system" else self.target

    def resolved_target(self, source: str | None) -> str:
        """What lines in `source` translate into: under "follow system", the next system language when
        they speak mine."""
        return follow_system_target(source, system_languages()) if self.target == "system" else self.target

    def ai_config(self):
        """The AI service in use, its address and models (what AIClient calls with)."""
        from .providers import config_from
        return config_from(self)

    def notes_code(self, choice: str | None = None, meeting: str | None = None) -> str:
        """The notes' language for a notes-language choice (this one's when None): the meeting's own
        language (`meeting`, the one it was heard in) for "source", else mine."""
        return meeting if (choice or self.notesLanguage) == "source" and meeting else self.target_code

    @property
    def google_off(self) -> bool:
        """Custom-only mode in effect: on, and the custom service in use."""
        return self.aiProvider == "custom" and self.aiCustomOnly

    @property
    def hears_room(self) -> bool:
        """The room microphone is open: room or PC + room."""
        return self.listenSource != "system"

    @property
    def speak_from_code(self) -> str:
        return self.target_code if self.speakFrom == "system" else self.speakFrom

    @property
    def ui_code(self) -> str:
        return system_language() if self.uiLanguage == "system" else self.uiLanguage

    def to_json(self) -> dict:
        return {k: getattr(self, k) for k in self.FIELDS}

    def save(self) -> None:
        try:
            os.makedirs(Paths.config(), exist_ok=True)
            with open(Paths.settings(), "w", encoding="utf-8") as f:
                f.write(jsonfmt.write(self.to_json()))
        except OSError as e:
            Log.d("settings: save failed %s" % type(e).__name__)

    @staticmethod
    def load() -> "AppSettings":
        try:
            if os.path.isfile(Paths.settings()):
                with open(Paths.settings(), encoding="utf-8") as f:
                    o = jsonfmt.parse_object(f.read())
                if o is not None:
                    kw = {k: o[k] for k, d in AppSettings.FIELDS.items() if k in o and type(o[k]) is type(d)}
                    # Legacy notesLanguage values fall back to "mine".
                    if kw.get("notesLanguage") not in (None, "mine", "source"):
                        kw["notesLanguage"] = "mine"
                    # Every launch starts with the microphone off.
                    kw.pop("listenSource", None)
                    return AppSettings(**kw)
        except OSError as e:
            Log.d("settings: unreadable, defaults used (%s)" % type(e).__name__)
        return AppSettings()
