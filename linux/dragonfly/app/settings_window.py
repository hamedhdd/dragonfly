"""Settings, GNOME preferences style: groups of boxed-list rows, title and subtle helper text on
the left and the control on the right. AI Service (service, key, capabilities, models), languages,
behavior while listening (and Open at Login), Simultaneous Interpreting, End Meeting, About."""
from __future__ import annotations

import os
import subprocess
import threading
import time
import urllib.parse

from gi.repository import Gdk, GLib, Gtk, Pango

from .. import VERSION
from ..core import aiclient as aimod
from ..core import voices as voicemod
from ..core.aiclient import AIKey
from ..core.strings import L, LF
from ..core.support import TARGETS, Paths, follow_system_target, my_language, system_languages
from . import ui

WEBSITE_URL = "https://silversky.ir/dragonfly"


def open_uri(uri: str) -> None:
    try:
        Gtk.show_uri_on_window(None, uri, Gtk.get_current_event_time())
    except GLib.Error:
        subprocess.Popen(["xdg-open", uri], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def choice(options, current, on_change) -> Gtk.ComboBoxText:
    c = Gtk.ComboBoxText()
    for value, label in options:
        c.append(value, label)
    c.set_active_id(current if current in [o[0] for o in options] else options[0][0])
    c.connect("changed", lambda w: on_change(w.get_active_id()))
    c.set_size_request(170, -1)
    return c


def target_options():
    """Follow system (English / Persian): my language, then what it becomes when they speak mine."""
    names = {code: name for name, code in TARGETS}
    prefs = system_languages()
    mine = my_language(prefs)
    both = " / ".join(names.get(c, c) for c in (mine, follow_system_target(mine, prefs)))
    return [("system", LF("Follow system (%@)", both))] + [(code, name) for name, code in TARGETS]


# Open at Login: an XDG autostart entry, the file's presence being the setting.

def autostart_path() -> str:
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, "autostart", "ir.silversky.dragonfly%s.desktop" % (".dev" if Paths.dev else ""))


def autostart_enabled() -> bool:
    return os.path.isfile(autostart_path())


def set_autostart(on: bool, launcher: str) -> None:
    path = autostart_path()
    if not on:
        try:
            os.remove(path)
        except OSError:
            pass
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    # --background: a login start stays in the top bar; opening Dragonfly by hand shows its window.
    with open(path, "w", encoding="utf-8") as f:
        f.write("[Desktop Entry]\nType=Application\nName=Dragonfly\nName[fa]=سنجاقک\nName[fr]=Dragonfly\n"
                "Exec=%s%s --background\nIcon=dragonfly\nTerminal=false\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n"
                % (launcher, " --dev" if Paths.dev else ""))


def refresh_autostart(launcher: str) -> None:
    """An autostart file from before --background (or from another install place) is rewritten."""
    path = autostart_path()
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return
    if "--background" not in text or ("Exec=%s " % launcher) not in text:
        set_autostart(True, launcher)


# GNOME custom keyboard shortcuts: `dragonfly --toggle` and `dragonfly --speak`.

PREVIEW = {  # what Preview speaks, spoken text not UI (not L()): one per language a voice speaks
    "en": "This is the voice the room will hear.",
    "fa": "این صدایی است که افراد حاضر در جلسه می‌شنوند.",
    "fr": "Voici la voix que les autres entendront.",
    "es": "Esta es la voz que oirán los demás.",
    "de": "So klingt die Stimme, die die anderen hören.",
}
SHORTCUTS = {"toggle": ("dragonfly", "<Super><Shift>c", "Super + Shift + C"),
             "speak": ("dragonfly-speak", "<Super><Shift>s", "Super + Shift + S")}
MEDIA_KEYS = "org.gnome.settings-daemon.plugins.media-keys"
CUSTOM = "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding"


def _custom_path(which: str) -> str:
    return "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/%s%s/" % (SHORTCUTS[which][0], "-dev" if Paths.dev else "")


def gnome_shortcut(which: str):
    """None off GNOME; "" when not added; else the key, as shown."""
    try:
        from gi.repository import Gio
        source = Gio.SettingsSchemaSource.get_default()
        if not source or not source.lookup(MEDIA_KEYS, True):
            return None
        keys = Gio.Settings.new(MEDIA_KEYS)
        if _custom_path(which) not in keys.get_strv("custom-keybindings"):
            return ""
        return SHORTCUTS[which][2]
    except Exception:  # noqa: BLE001 - any failure: treat as not GNOME
        return None


def set_gnome_shortcut(which: str, command: str) -> None:
    from gi.repository import Gio
    keys = Gio.Settings.new(MEDIA_KEYS)
    paths = keys.get_strv("custom-keybindings")
    if _custom_path(which) not in paths:
        keys.set_strv("custom-keybindings", paths + [_custom_path(which)])
    one = Gio.Settings.new_with_path(CUSTOM, _custom_path(which))
    one.set_string("name", "Dragonfly" if which == "toggle" else "Dragonfly · Interpreting")
    one.set_string("command", command)
    one.set_string("binding", SHORTCUTS[which][1])


class SettingsWindow(Gtk.Window):
    def __init__(self, app):
        super().__init__(title=L("Settings") + " · " + L("Dragonfly"))
        self.app = app
        self.set_default_size(640, 760)
        self.set_position(Gtk.WindowPosition.CENTER)
        self.set_wmclass("dragonfly", "Dragonfly")
        self.connect("delete-event", lambda *_: self.hide() or True)
        self.connect("key-press-event", lambda _w, e: (self.hide() or True) if e.keyval == Gdk.KEY_Escape else False)
        bar = Gtk.HeaderBar()
        bar.set_show_close_button(True)
        bar.set_title(L("Settings"))
        ui.classes(bar, "dragonfly", "ground-bar")
        self.set_titlebar(bar)
        s = app.settings

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        ui.classes(scroll, "ground")
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=20)
        ui.pad(page, 8, 32, 28, 32)
        scroll.add(page)
        self.add(scroll)
        self.scroll = scroll

        def save():
            s.save()
            app.settings_changed()

        # AI Service: the service and its key, what works with it, and its models.
        self._ai_section(page)

        # Languages
        def set_target(v):
            s.target = v
            save()

        def set_notes(v):
            app.listen.set_notes_language(v)  # saves, and rewrites the live meeting's notes in it

        def set_ui(v):
            s.uiLanguage = v
            save()
        names = {code: name for name, code in TARGETS}
        heard = app.listen.meeting_language(app.listen.session_id) if app.listen.listening else None
        notes_options = [("mine", LF("Mine · %@", names.get(s.target_code, s.target_code))),
                         ("source", LF("Meeting's own · %@", names.get(heard, heard)) if heard else L("Meeting's own"))]
        combos = [choice(target_options(), s.target, set_target),
                  ui.segmented(notes_options, s.notesLanguage, set_notes),
                  choice([("system", L("Follow system")), ("en", "English"), ("fa", "فارسی"), ("fr", "Français")],
                         s.uiLanguage, set_ui)]
        ui_row = ui.prow(L("App language"), combos[2], L("Takes effect after restarting Dragonfly"))
        page.pack_start(self._group(L("Language"), ui.boxed([ui.prow(L("Translate to"), combos[0]), ui.prow(L("Notes language"), combos[1], L("Live and full notes use the same language")), ui_row])),
                        False, False, 0)

        # Word list (Fix misheard words), after Language.
        from .word_list import WordList
        self.word_list = WordList(app, self._group)
        self.word_list_group = self.word_list.widget
        page.pack_start(self.word_list_group, False, False, 0)

        # While listening
        switch = Gtk.Switch()
        switch.set_active(autostart_enabled())
        switch.connect("notify::active", lambda w, _p: set_autostart(w.get_active(), app.launcher))
        dock = Gtk.Switch()
        dock.set_active(s.showInDock)
        dock.connect("notify::active", lambda w, _p: app.set_show_in_dock(w.get_active()))
        warn = ui.hbox(12)
        warn_icon = ui.icon("view-reveal-symbolic", 15)
        ui.classes(warn_icon, "warn")
        warn_icon.set_valign(Gtk.Align.START)
        warn.pack_start(warn_icon, False, False, 0)
        warn.pack_start(ui.text(L("On Linux, the notes window is visible when sharing your screen. Click × at its top right to hide it before sharing; Dragonfly will keep listening."), 12, "", width_chars=50), True, True, 0)
        warn_row = ui.panel(ui.pad(warn, 10, 14), "warnrow")
        page.pack_start(self._group(L("While listening"), ui.boxed([
            ui.prow(L("Floating window"), ui.segmented([("notes", L("Live notes")), ("subtitles", L("Subtitle bar"))], s.view, app.set_view)),
            ui.prow(L("Open at Login"), switch, L("Stand by in top bar after login")),
            ui.prow(L("Show in Dock"), dock, L("Off: top bar only, in the Dock just while a window is open")),
            self._shortcut_row(),
            warn_row])), False, False, 0)

        # General, the records section: what each meeting keeps.
        self.general = self._group(L("General"), ui.boxed([self._record_row(), self._voices_row()]))
        page.pack_start(self.general, False, False, 0)
        # Save to folder, under General.
        from .folder_export_view import FolderExportCard
        self.folder_card = FolderExportCard(app, self._group, self)
        page.pack_start(self.folder_card.widget, False, False, 0)
        self.connect("show", lambda *_: app.folder_export.retry())  # a folder fixed meanwhile

        room_group, room_combos = self._room_group()
        page.pack_start(room_group, False, False, 0)
        combos += room_combos
        page.pack_start(self._speak_group(combos), False, False, 0)
        page.pack_start(self._end_group(), False, False, 0)

        # About
        # Version with the update check under it and its button.
        self.version_slot = ui.hbox(0)
        self.version_row = ui.prow(LF("Version %@", VERSION + " · Linux"), self.version_slot, " ")
        rows = [self.version_row]
        for label, action in ((L("Website"), lambda: open_uri(WEBSITE_URL)),
                              (L("Open meetings folder"), lambda: self._open_folder(Paths.sessions())),
                              (L("Open Log"), lambda: open_uri("file://" + Paths.log())),
                              (L("Getting Started"), app.show_onboarding)):
            b = Gtk.Button()
            inner = ui.hbox(8, ui.text(label, 13, "ink", wrap=False))
            if label == L("Website"):
                site = ui.text("silversky.ir/dragonfly", 12, "tertiary", wrap=False)
                inner.pack_end(ui.icon("external-link-symbolic", 12), False, False, 0)
                inner.pack_end(site, False, False, 6)
            else:
                chevron = ui.icon("go-next-symbolic", 12)
                ui.classes(chevron, "tertiary")
                inner.pack_end(chevron, False, False, 0)
            b.add(ui.pad(inner, 10, 14))
            ui.classes(b, "linkrow")
            b.connect("clicked", lambda _b, a=action: a())
            rows.append(b)
        page.pack_start(self._group(L("About"), ui.boxed(rows)), False, False, 0)

        for c in combos:
            ui.no_wheel(c, scroll)
        app.ai.on_change(lambda: GLib.idle_add(self.show_key_state))
        self.ai_shown = None
        self.connect("show", lambda *_: self.show_key_state())
        self.refresh_version()

    def refresh_version(self) -> None:
        """The update line and button: Check for Updates, Install and Reopen / Retry, nothing while downloading."""
        u = self.app.updates
        detail = u.detail()
        sub = next((w for w in _labels(self.version_row) if w.get_style_context().has_class("secondary")
                    or w.get_style_context().has_class("tertiary")), None)
        if sub is not None:
            ui.retext(sub, detail or " ")
            ui.classes(sub, "err") if u.failure and u.update else sub.get_style_context().remove_class("err")
            # The release page's address, when no browser opened: copyable.
            sub.set_selectable(bool(u.failure and u.update and not u.opened))
        key = (u.update is not None, u.progress is not None, bool(u.failure), u.check == "checking", u.after_meeting)
        if key == getattr(self, "_version_key", None):
            return
        self._version_key = key
        ui.clear(self.version_slot)
        if u.update is not None and u.progress is None:
            if u.after_meeting:
                return
            b = ui.button(L("Retry") if u.failure else L("Install and Reopen"), u.install, "outline" if u.failure else "darkbtn")
        elif u.update is None:
            b = ui.button(L("Check for Updates"), u.check_now, "outline")
            b.set_sensitive(u.check != "checking")
        else:
            return
        b.set_valign(Gtk.Align.CENTER)
        self.version_slot.pack_start(b, False, False, 0)
        self.version_slot.show_all()

    def _end_group(self) -> Gtk.Widget:
        """End Meeting: when a meeting ends by itself (meeting_end.py)."""
        s = self.app.settings

        def save():
            s.save()
            self.app.settings_changed()
        app_switch = Gtk.Switch()
        app_switch.set_active(s.endWithApp)
        app_switch.connect("notify::active", lambda w, _p: (setattr(s, "endWithApp", w.get_active()), save()))
        minutes = ui.prow(L("Silent for"), ui.segmented([(str(m), LF("%lld min", m)) for m in (5, 10, 15, 30)],
                                                       str(s.silenceMinutes),
                                                       lambda v: (setattr(s, "silenceMinutes", int(v)), save())))
        # Hidden after the window's show_all() (a no_show_all row would stay empty once shown).
        self.connect("show", lambda *_: minutes.set_visible(s.silenceEnd != "off"))

        def set_silence(v):
            s.silenceEnd = v
            save()
            minutes.set_visible(v != "off")
        silence = ui.prow(L("When no one speaks"), ui.segmented([("prompt", L("Ask, then end")), ("end", L("End")), ("off", L("Keep going"))],
                                                    s.silenceEnd, set_silence), L("Counts recognized words, not background music"))
        return self._group(L("End Meeting"), ui.boxed([
            ui.prow(L("End when the meeting app hangs up"), app_switch, L("Zoom, Tencent Meeting, Lark, Teams and others")), silence, minutes]))

    def _shortcut_row(self, which: str = "toggle") -> Gtk.Widget:
        """From anywhere: GNOME runs `dragonfly --toggle` / `--speak` on a custom keyboard shortcut.
        Added only when the user asks (it writes to their keyboard settings)."""
        title = L("Start / stop listening shortcut") if which == "toggle" else L("Start / stop speaking shortcut")
        flag = " --toggle" if which == "toggle" else " --speak"
        state = gnome_shortcut(which)
        if state is None:  # not GNOME: say how
            return ui.prow(title, None, LF("In your system keyboard settings, bind the command %@ to a key", self.app.launcher + flag))
        label = ui.text(state or "", 12, "secondary", wrap=False)

        def add():
            set_gnome_shortcut(which, self.app.launcher + (" --dev" if Paths.dev else "") + flag)
            ui.retext(label, SHORTCUTS[which][2])
            button.set_visible(False)
        button = ui.button(L("Add"), add, "outline")
        box = ui.hbox(8, label, button)
        if state:
            button.set_visible(False)
            button.set_no_show_all(True)
        return ui.prow(title, box, L("Works from any window"))

    def _record_row(self) -> Gtk.Widget:
        """Save meeting audio: on by default; greyed out, saying why, without an AAC encoder."""
        app = self.app
        sw = Gtk.Switch()
        sw.set_valign(Gtk.Align.CENTER)
        hint = ui.text("", 11, "tertiary", width_chars=50)
        state = {"ok": False}

        def check(*_):
            from . import media
            media.rescan()
            ok = state["ok"] = app.can_record
            sw.set_active(ok and app.settings.recordAudio)
            sw.set_sensitive(ok)
            ui.retext(hint, L("Stored only on this PC") if ok else L("This computer has no AAC encoder. Available once third-party media formats are installed"))

        def toggled(w, _p):
            if not state["ok"]:
                return
            app.settings.recordAudio = w.get_active()
            app.settings.save()
            app.settings_changed()
        check()
        sw.connect("notify::active", toggled)
        self.connect("show", check)
        return ui.prow(L("Save meeting audio"), sw, subtitle_widget=hint)

    def scroll_to_general(self) -> None:
        """Brings General into view (from a record's Save meeting audio link), once laid out."""
        def go():
            pos = self.general.translate_coordinates(self.scroll.get_child().get_child(), 0, 0)
            if pos is not None:
                self.scroll.get_vadjustment().set_value(max(0, pos[1] - 8))
            return False
        GLib.timeout_add(150, go)
        GLib.timeout_add(500, go)

    def _voices_row(self) -> Gtk.Widget:
        """Speaker identification: on by default; off when this build has no voiceprint library."""
        app = self.app
        sw = Gtk.Switch()
        sw.set_valign(Gtk.Align.CENTER)
        ok = app.voices_available
        sw.set_active(ok and app.settings.speakerVoices)
        sw.set_sensitive(ok)
        sw.connect("notify::active", lambda w, _p: app.set_speaker_voices(w.get_active()))
        return ui.prow(L("Speaker identification"), sw, L("Labels lines Speaker 1, 2… by voice, on this PC only") if ok
                       else L("This build lacks the voiceprint component, so this is unavailable"))

    def _speak_group(self, combos) -> Gtk.Widget:
        """Interpreting: on/off (creates Dragonfly Microphone), my language, what they hear, voice, preview, shortcut."""
        from ..core import voices as voicemod
        from ..core.support import TARGETS
        app, s = self.app, self.app.settings
        names = {c: n for n, c in TARGETS}
        rows = []
        switch = Gtk.Switch()
        switch.set_active(s.speakEnabled)
        dependents = []

        def toggled(w, _p):
            on = w.get_active()
            if on != s.speakEnabled and not app.set_speak_enabled(on):
                w.set_active(False)
                self.speak_status.set_visible(True)
                ui.retext(self.speak_status, L("Couldn't set up the Dragonfly microphone"))
            for d in dependents:
                d.set_sensitive(s.speakEnabled)
        switch.connect("notify::active", toggled)
        rows.append(ui.prow(L("Interpreting"), switch, L("What you say is translated and sent to people online through “Dragonfly Microphone”")))

        def set_from(v):
            s.speakFrom = v
            s.save()

        def set_to(v):
            s.speakTo = v
            s.save()
            fill_voices()
        mine = choice([("system", LF("Same as subtitles (%@)", names.get(s.target_code, s.target_code)))] + [(c, n) for n, c in TARGETS],
                      s.speakFrom, set_from)
        theirs = choice([("room", LF("Follow them (%@)", names.get(app.speak.target, app.speak.target)))] +
                        [(c, names.get(c, c)) for c in voicemod.ROOM_LANGUAGES], s.speakTo, set_to)
        voice = Gtk.ComboBoxText()
        voice.set_size_request(170, -1)

        def fill_voices():
            code = app.speak.target
            voice.handler_block_by_func(set_voice) if getattr(voice, "_wired", False) else None
            voice.remove_all()
            opts = voicemod.voices(code, app.ai.config())
            for v, n, tags in opts:
                label = "%s · %s" % (n, ", ".join(L(t) for t in tags)) if tags else n
                voice.append(v, label)
            picked = app.speak.voice(code) or ""
            voice.set_active_id(picked)
            voice.set_sensitive(bool(opts))
            if getattr(voice, "_wired", False):
                voice.handler_unblock_by_func(set_voice)

        def set_voice(w):
            v = w.get_active_id()
            if v:
                s.speakVoices[voicemod.key(app.speak.target)] = v
                s.save()
        fill_voices()
        voice.connect("changed", set_voice)
        voice._wired = True
        self._fill_voices = fill_voices  # again when the AI service (and so its voices) changes

        def preview():
            code = app.speak.target
            text = PREVIEW.get(code[:2], PREVIEW["en"])
            from .room import Player

            def run():
                from ..core.support import Log
                p = Player(None)  # the speakers, not the room
                start, n = time.monotonic(), 0
                try:
                    for pcm in app.speak.speech(text, code, voice=app.speak.voice(code)):
                        n += len(pcm)
                        p.write(pcm)
                    p.drain()
                    Log.d("speak: preview %s %.1f s of voice in %.1f s" % (code, n / 2 / 24000, time.monotonic() - start))
                except Exception as e:  # noqa: BLE001
                    Log.d("speak: preview failed %s" % type(e).__name__)
                finally:
                    p.close()
            threading.Thread(target=run, daemon=True).start()
        self._preview_voice = preview
        voice_box = ui.hbox(8, voice, ui.button(L("Preview"), preview, "outline"))
        self.voice_box = voice_box
        combos.extend([mine, theirs, voice])
        for title, control, sub in ((L("I speak"), mine, None),
                                    (L("They hear"), theirs, L("Following them: translated into whatever language they speak")),
                                    (L("Voice"), voice_box, None)):
            r = ui.prow(title, control, sub)
            dependents.append(r)
            rows.append(r)
        short = self._shortcut_row("speak")
        dependents.append(short)
        rows.append(short)
        # Without headphones a sentence said while they talk may be their voice from the speakers, so
        # it is dropped; with them it's mine, and talking over each other is normal in a meeting.
        phones = Gtk.Switch()
        phones.set_active(s.speakHeadphones)
        phones.set_valign(Gtk.Align.CENTER)

        def phones_toggled(sw, _p):
            self.app.set_headphones(sw.get_active())
        phones.connect("notify::active", phones_toggled)
        self.speak_phones = phones
        phones_row = ui.prow(L("Wearing headphones"), phones, L("What you say while they talk goes out too"))
        dependents.append(phones_row)
        rows.append(phones_row)
        tip = ui.hbox(12)
        tip_icon = ui.icon("audio-headphones-symbolic", 15)
        ui.classes(tip_icon, "warn")
        tip_icon.set_valign(Gtk.Align.START)
        tip.pack_start(tip_icon, False, False, 0)
        tip.pack_start(ui.text(L("In your meeting app, choose “Dragonfly Microphone” (or “Default”) as the microphone, and wear headphones: on speakers, their voice is taken for yours."),
                               12, "", width_chars=50), True, True, 0)
        rows.append(ui.panel(ui.pad(tip, 10, 14), "warnrow"))
        for d in dependents:
            d.set_sensitive(s.speakEnabled)
        self.speak_status = ui.text("", 11, "warn", width_chars=60)
        self.speak_status.set_no_show_all(True)
        return ui.vbox(6, self._group(L("Interpreting"), ui.boxed(rows)), ui.pad(self.speak_status, 0, 4, 0, 4))

    def _room_group(self):
        """Room: the microphone that hears the room (Auto picks via roommic.pick). Whether
        it hears the speakers is measured (roommic.EchoGate), not asked."""
        from ..core import roommic
        from . import capture
        app = self.app
        s = app.settings
        inputs = [i for i in roommic.parse_sources(capture.sources_text()) if not i.virtual]
        default = capture.default_source()
        if default == "dragonfly_mic":
            default = app.room.real_mic
        auto = roommic.pick(default, inputs)
        auto_name = next((i.description for i in inputs if i.name == auto), None)

        def set_mic(v):
            s.roomMic = v
            s.save()
        options = [("", LF("Auto (%@)", auto_name) if auto_name else L("Auto"))] + [(i.name, i.description) for i in inputs]
        if s.roomMic and all(v != s.roomMic for v, _ in options):
            options.append((s.roomMic, s.roomMic))  # chosen before, not plugged in now
        mic = choice(options, s.roomMic, set_mic)
        rows = [ui.prow(L("Microphone"), mic, L("With a Bluetooth headset on, Auto uses the computer's own mic"))]
        return self._group(L("Room"), ui.boxed(rows)), [mic]

    def _group(self, title, body, footer=None) -> Gtk.Widget:
        box = ui.vbox(6, ui.pad(ui.text(title, 12, "group-title", bold=True, wrap=False), 0, 0, 0, 2), body)
        if footer:
            box.pack_start(ui.pad(ui.text(footer, 11, "tertiary", width_chars=60), 0, 2, 0, 2), False, False, 0)
        return box

    def _toggle_entry(self) -> None:
        self.entry_row.set_visible(not self.entry_row.get_visible())
        if self.entry_row.get_visible():
            self.key_entry.grab_focus()

    # AI Service

    def _ai_section(self, page) -> None:
        """The service menu, its key (and a custom service's address), what works with it, and the
        models chosen for it. Rebuilt in parts by show_key_state as the service and its check change."""
        from ..core import providers
        app, s = self.app, self.app.settings
        self.provider_menu = choice([(p.id, p.name + L(" (Recommended)") if p.id == "gemini"
                                      else L(p.name) if p.id in ("offline", "custom") else p.name) for p in providers.ALL],
                                    s.aiProvider, app.set_ai_provider)
        self.key_line = ui.text("", 13, "ink mono", wrap=False)
        self.key_status = ui.hbox(6)
        key_left = ui.vbox(4, self.key_line, self.key_status)
        self.change_button = ui.button(L("Change…"), self._toggle_entry, "outline")
        self.recheck_button = ui.button(L("Check again"), app.recheck, "outline")
        self.remove_button = ui.button(L("Delete"), self.remove_key, "dangertext")
        key_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        key_row.pack_start(key_left, True, True, 0)
        for b in (self.change_button, self.recheck_button, self.remove_button):
            b.set_valign(Gtk.Align.CENTER)
            key_row.pack_start(b, False, False, 0)
        key_row = ui.panel(ui.pad(key_row, 10, 14), "prow")
        self.key_entry = Gtk.Entry()
        self.key_entry.set_visibility(False)
        self.key_entry.set_placeholder_text("AIza… / AQ.…")
        self.key_entry.connect("activate", lambda *_: self.save_key())
        self.key_entry.set_icon_from_icon_name(Gtk.EntryIconPosition.SECONDARY, "view-reveal-symbolic")
        self.key_entry.set_icon_tooltip_text(Gtk.EntryIconPosition.SECONDARY, L("Show key"))
        self.key_entry.connect("icon-press", lambda e, *_: e.set_visibility(not e.get_visibility()))
        entry_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        entry_row.pack_start(self.key_entry, True, True, 0)
        entry_row.pack_start(ui.button(L("Save and check"), self.save_key, "darkbtn"), False, False, 0)
        # A pasted key that belongs elsewhere: what it is, and one click to switch service.
        self.key_hint = ui.hbox(8)
        self.key_hint.set_no_show_all(True)  # no gap while empty
        self.entry_row = ui.panel(ui.pad(ui.vbox(8, entry_row, self.key_hint), 12, 16), "prow")
        # A custom service: one row per use instead of the key card (_custom_page).
        self.custom_page = self._custom_page()
        self.get_key = Gtk.Button()
        self.get_key_label = ui.text("", 13, "ink", wrap=False)
        self.get_key.add(ui.pad(ui.hbox(8, self.get_key_label), 10, 14))
        self.get_key.get_child().pack_end(ui.icon("external-link-symbolic", 14), False, False, 0)
        ui.classes(self.get_key, "linkrow")
        self.get_key.connect("clicked", lambda *_: open_uri(app.ai.provider.site or ""))
        self.get_key.set_no_show_all(True)
        self.get_key.get_child().show_all()
        # Shown and hidden by show_key_state; show_all() must leave them alone.
        self.entry_row.set_no_show_all(True)
        self.entry_row.get_child().show_all()
        self.key_group = ui.boxed([key_row, self.entry_row, self.get_key])
        title = ui.hbox(8, ui.pad(ui.text(L("AI Service"), 12, "group-title", bold=True, wrap=False), 0, 0, 0, 2))
        title.pack_end(self.provider_menu, False, False, 0)
        self.lock_line = ui.text("", 11, "tertiary", width_chars=60)
        # The check, step by step, while something is wrong or being checked; OpenRouter's balance.
        self.steps = ui.vbox(0)
        self.steps_card = ui.panel(ui.pad(self.steps, 2, 14), "boxed")
        self.steps_card.set_no_show_all(True)
        self.balance_row = ui.hbox(8)
        self.balance_strip = ui.panel(ui.pad(self.balance_row, 10, 12), "warnstrip")
        self.balance_strip.set_no_show_all(True)
        page.pack_start(ui.vbox(6, title, self.custom_page, self.key_group, self.steps_card, self.balance_strip,
                                ui.pad(self.lock_line, 0, 2, 0, 2)), False, False, 0)
        # What works with it (a custom service says so in its own rows).
        self.uses = ui.vbox(0)
        self.uses_group = self._group(L("What works now"), self.uses)
        self.uses_group.set_no_show_all(True)
        for w in self.uses_group.get_children():  # show_all() stops at a no_show_all widget
            w.show_all()
        page.pack_start(self.uses_group, False, False, 0)
        # Its models, folded away: the recommended ones are already chosen.
        self.models = ui.vbox(0)
        self.models.set_no_show_all(True)
        fold = Gtk.Button()
        self.fold_label = ui.text(L("Choose models yourself") + " ›", 12, "secondary", wrap=False)
        fold.add(self.fold_label)
        ui.classes(fold, "linkrow")
        fold.set_halign(Gtk.Align.START)
        fold.connect("clicked", lambda *_: self._toggle_models())
        self.footnote = ui.text("", 11, "tertiary", width_chars=60)
        self.fold = fold
        fold.set_no_show_all(True)
        fold.get_child().show_all()
        page.pack_start(ui.vbox(6, fold, self.models, ui.pad(self.footnote, 0, 2, 0, 2)), False, False, 0)

    # Other (OpenAI-compatible): custom service configuration

    def _custom_page(self) -> Gtk.Widget:
        """One row per use, each opening to its fields and status, each at its own address if need be:
        Translation and notes, Interpreting voice, and Listening. Fields are built once;
        show_key_state rewrites the headers and status under them."""
        s = self.app.settings
        self.custom_open: set = set()
        self.custom_heads: dict = {}
        self.custom_bodies: dict = {}
        # Translation and notes
        self.custom_base = self._field("http://192.168.1.20:8000/v1", s.aiCustomBase)
        self.custom_base_bad = ui.text(L("The address must use https; services on this PC or your local network can use http."), 11, "stepwhy", width_chars=46)
        self.custom_base_bad.set_no_show_all(True)
        self.custom_base.connect("changed", lambda *_: self._custom_base_typed())
        # The models the service lists, once fetched; a name can always be typed.
        self.custom_text = ModelPicker(self._label(L("Model")), s.aiModels.get("custom", ""), L("e.g. qwen3:14b"),
                                       self._custom_model_picked, lambda: self._refetch(False))
        self.custom_key_line = ui.text("", 13, "ink mono", wrap=False)
        self.custom_key = Gtk.Entry()
        self.custom_key.set_visibility(False)
        self.custom_key.set_width_chars(26)
        self.custom_key.connect("activate", lambda *_: self.save_key())
        self.custom_change = ui.button(L("Change"), self._custom_change_key, "outline")
        self.custom_remove = ui.button(L("Remove key"), self.remove_key, "dangertext")
        self.custom_save = ui.button(L("Save and check"), self.save_key, "darkbtn")
        key_row = ui.hbox(8, self._label("key"), self.custom_key_line)
        key_row.pack_start(self.custom_key, True, True, 0)
        for b in (self.custom_change, self.custom_remove):
            b.set_valign(Gtk.Align.CENTER)
            key_row.pack_end(b, False, False, 0)
        self.custom_key_hint = ui.hbox(8)
        self.custom_key_hint.set_no_show_all(True)
        self.custom_text_status = ui.vbox(6)
        self.custom_editing = False
        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        ui.classes(sep, "hairline")
        save_row = ui.hbox(8)
        save_row.pack_end(self.custom_save, False, False, 0)
        text_body = ui.vbox(8, self._subgroup(L("Translation")),
                            ui.hbox(8, self._label(L("URL")), self.custom_base), self.custom_base_bad,
                            key_row, self.custom_key_hint, self.custom_text.widget,
                            sep, self._notes_group(), save_row, self.custom_text_status)
        # Interpreting voice: Linux relies on configured cloud/custom speech endpoints.
        self.custom_voice_model = self._field(L("e.g. qwen3-tts"), s.aiVoiceModels.get("custom", ""))
        self.custom_voice = self._field(L("e.g. vivian"), s.aiCustomVoice)
        self.custom_voice_base = self._field(L("Same as above"), s.aiCustomVoiceBase)
        voice_body = ui.vbox(8, ui.text(L("Must support /audio/speech; without one, interpreting won't work"), 11, "tertiary", width_chars=50),
                             ui.hbox(8, self._label(L("Model")), self.custom_voice_model),
                             ui.hbox(8, self._label(L("Voice")), self.custom_voice),
                             ui.hbox(8, self._label(L("URL")), self.custom_voice_base))
        # Listening: the hear model, at the text model's address unless it has its own.
        self.custom_hear = self._field(L("e.g. qwen3-omni"), s.aiHearModels.get("custom", ""))
        self.custom_hear_base = self._field(L("Same as above"), s.aiCustomHearBase)
        self.custom_hear_status = ui.vbox(4)
        hear_body = ui.vbox(8, ui.text(L("Must take audio in: used for Listen and for Speak"), 11, "tertiary", width_chars=50),
                            ui.hbox(8, self._label(L("Model")), self.custom_hear),
                            ui.hbox(8, self._label(L("URL")), self.custom_hear_base), self.custom_hear_status)
        rows = []
        for sid, title, body in (("text", L("Translation and notes"), text_body), ("voice", L("Interpreting voice"), voice_body),
                                 ("hear", L("Listening"), hear_body)):
            rows.append(ui.vbox(0, self._custom_head(sid, title), self._custom_body(sid, body)))
        hint = ui.text(L("Each can use a different machine; services on this PC or your local network can use http."), 12, "tertiary", width_chars=60)
        # Send audio and text only to your service: Google is never asked.
        self.only_switch = Gtk.Switch()
        self.only_switch.set_active(s.aiCustomOnly)
        self.only_switch.connect("notify::active", self._only_toggled)
        self.only_detail = ui.text(L("No Google Translate; translation appears after each sentence ends"), 11, "tertiary", width_chars=50)
        only = ui.boxed([ui.prow(L("Send audio and text only to your service"), self.only_switch, subtitle_widget=self.only_detail)])
        page = ui.vbox(6, ui.pad(hint, 0, 2, 0, 2), ui.boxed(rows), only)
        page.set_no_show_all(True)
        for w in page.get_children():
            w.show_all()
        self.custom_base_bad.set_visible(False)
        self.custom_key_hint.set_visible(False)
        for body in self.custom_bodies.values():
            body.set_visible(False)
        return page

    # Notes: same service or own service

    def _notes_group(self) -> Gtk.Widget:
        """The same service as translation (another model at most), or another one with its own
        address and key. Switching back keeps what was typed."""
        s = self.app.settings
        head = ui.hbox(8, self._subgroup(L("Notes")))
        head.pack_end(ui.segmented([("same", L("Same service")), ("own", L("Another service"))],
                                   "own" if s.aiCustomNotesOwn else "same", self._notes_own_picked), False, False, 0)
        self.notes_base = self._field(L("Same as above"), s.aiCustomNotesBase)
        self.notes_base_bad = ui.text(L("The address must use https; services on this PC or your local network can use http."), 11, "stepwhy", width_chars=46)
        self.notes_base_bad.set_no_show_all(True)
        self.notes_key_line = ui.text("", 13, "ink mono", wrap=False)
        self.notes_key = Gtk.Entry()
        self.notes_key.set_visibility(False)
        self.notes_key.set_width_chars(26)
        self.notes_key.set_placeholder_text(L("Empty: the key above"))
        self.notes_key.connect("activate", lambda *_: self.save_key())
        self.notes_change = ui.button(L("Change"), self._notes_change_key, "outline")
        self.notes_remove = ui.button(L("Remove"), self._notes_remove_key, "dangertext")
        self.notes_editing = False
        key_row = ui.hbox(8, self._label("key"), self.notes_key_line)
        key_row.pack_start(self.notes_key, True, True, 0)
        for b in (self.notes_change, self.notes_remove):
            b.set_valign(Gtk.Align.CENTER)
            key_row.pack_end(b, False, False, 0)
        self.notes_own = ui.vbox(8, ui.hbox(8, self._label(L("URL")), self.notes_base), self.notes_base_bad, key_row)
        self.notes_own.set_no_show_all(True)
        for w in self.notes_own.get_children():
            w.show_all()
        self.notes_own.set_visible(s.aiCustomNotesOwn)
        self.notes_model = ModelPicker(self._label(L("Model")), s.aiModels.get("custom.notes", ""), L("Same as translation"),
                                       self._notes_model_picked, lambda: self._refetch(True), same_label=L("Same as translation"))
        # The grey helper, or why the notes' own model or server doesn't work.
        self.notes_line = ui.text("", 11, "tertiary", width_chars=46)
        return ui.vbox(8, head, self.notes_own, self.notes_model.widget,
                       ui.pad(self.notes_line, 0, 0, 0, 42))

    def _notes_own_picked(self, value: str) -> None:
        s = self.app.settings
        own = value == "own"
        if own == s.aiCustomNotesOwn:
            return
        s.aiCustomNotesOwn = own
        if own:
            s.aiCustomNotesBase = self.notes_base.get_text().strip()
        s.save()
        self.notes_own.set_visible(own)
        self.app.ai_changed()

    def _notes_model_picked(self, mid: str) -> None:
        self.save_key()

    def _notes_change_key(self) -> None:
        self.notes_editing = True
        self.notes_key.set_text("")
        self._show_notes_key()
        self.notes_key.grab_focus()

    def _notes_remove_key(self) -> None:
        """Notes go back to the translation key."""
        self.app.ai.notes_key_file.remove()
        self.notes_editing = False
        self.app.ai_changed()

    def _show_notes_key(self) -> None:
        ai = self.app.ai
        own = ai.notes_key_file.read() if ai.notes_has_own_key else None
        editing = not own or self.notes_editing
        self.notes_key_line.set_visible(not editing)
        ui.retext(self.notes_key_line, AIKey.masked(own) if own else "")
        self.notes_key.set_visible(editing)
        self.notes_change.set_visible(not editing)
        self.notes_remove.set_visible(not editing)
        n = ai.check_result.notes
        bad = n is not None and n.reason == aimod.aicheck.INVALID_KEY
        (self.notes_key.get_style_context().add_class if bad else self.notes_key.get_style_context().remove_class)("error")

    def _refetch(self, notes: bool) -> None:
        """Refresh: the list of models at the service URL."""
        ai = self.app.ai
        c = ai.config()
        own = notes and c.notes_apart and c.for_notes.base != c.base
        threading.Thread(target=ai.fetch_notes_catalog if own else ai.fetch_catalog, daemon=True).start()

    @staticmethod
    def _subgroup(title: str) -> Gtk.Widget:
        """Translation / Notes subheading inside Translation and notes."""
        return ui.text(title, 12, "ink", bold=True, wrap=False)

    def _check_rows(self, c, r) -> Gtk.Widget:
        """After a check with notes apart: one row each, what it runs and how it did."""
        from ..core import aicheck
        t, n = r.translate, r.notes
        if n is None:
            notes_text, notes_ok = "", True
        elif n.kind == aicheck.OK:
            notes_text, notes_ok = LF("Writes notes · %@ s", "%.1f" % (n.seconds or 0)), True
        elif n.kind == aicheck.RUNNING:
            notes_text, notes_ok = L("Checking…"), True
        elif n.reason in (aicheck.INVALID_KEY, aicheck.MGMT_KEY):
            notes_text, notes_ok = L("Wrong key"), False
        else:
            notes_text, notes_ok = L("Can't write notes"), False

        def row(use, model, ok, result):
            dot = Gtk.Box()
            dot.set_valign(Gtk.Align.CENTER)
            ui.classes(dot, "statedot", "ok" if ok else "error")
            name = ui.text(use, 12, "ink", wrap=False, ellipsize=False)
            name.set_size_request(34, -1)
            m = ui.text(model, 12, "secondary mono", wrap=False)
            m.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
            line = ui.hbox(10, dot, name)
            line.pack_start(m, True, True, 0)
            line.pack_end(ui.text(result, 12, "ok" if ok else "stepwhy", wrap=False, ellipsize=False), False, False, 0)
            line.set_size_request(-1, 36)
            return ui.pad(line, 0, 12)
        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        ui.classes(sep, "hairline")
        return ui.panel(ui.vbox(0, row(L("Translation"), c.text_model, True,
                                       LF("%@ s a sentence", "%.1f" % t.seconds) + " · " + (L("Thinks first") if t.thinks else L("Doesn't think"))),
                                sep, row(L("Notes"), c.for_notes.text_model, notes_ok, notes_text)), "boxed")

    def _only_toggled(self, w, _p) -> None:
        if w.get_active() != self.app.settings.aiCustomOnly:
            self.app.set_custom_only(w.get_active())

    @staticmethod
    def _label(title: str) -> Gtk.Widget:
        l = ui.text(title, 12, "secondary", wrap=False, ellipsize=False)
        l.set_size_request(34, -1)
        l.set_xalign(0)
        return l

    def _custom_head(self, sid: str, title: str) -> Gtk.Widget:
        """A row that opens to its fields: a state dot, the use, what it runs on, and how it's doing."""
        dot = Gtk.Box()
        dot.set_valign(Gtk.Align.CENTER)
        ui.classes(dot, "statedot")
        detail = ui.text("", 11, "tertiary", wrap=False)
        trailing = ui.text("", 12, "tertiary", wrap=False, ellipsize=False)
        chevron = ui.icon("pan-end-symbolic", 12)
        left = ui.vbox(2, ui.text(title, 13, "ink", wrap=False), detail)
        # The middle takes the room left over and keeps its text at the start (not centred in it).
        row = ui.hbox(10, dot)
        row.pack_start(left, True, True, 0)
        row.pack_end(chevron, False, False, 0)
        row.pack_end(trailing, False, False, 0)
        b = Gtk.Button()
        b.add(ui.pad(row, 10, 14))
        ui.classes(b, "linkrow")
        b.connect("clicked", lambda *_: self._custom_toggle(sid))
        self.custom_heads[sid] = (dot, detail, trailing, chevron)
        return b

    def _custom_body(self, sid: str, body: Gtk.Widget) -> Gtk.Widget:
        box = ui.pad(body, 0, 16, 14, 32)
        self.custom_bodies[sid] = box
        return box

    def _custom_toggle(self, sid: str, on: bool | None = None) -> None:
        on = sid not in self.custom_open if on is None else on
        if on:
            self.custom_open.add(sid)
        else:
            self.custom_open.discard(sid)
        self.custom_bodies[sid].set_visible(on)
        self.custom_heads[sid][3].set_from_icon_name("pan-down-symbolic" if on else "pan-end-symbolic", Gtk.IconSize.MENU)

    def _custom_base_typed(self) -> None:
        from ..core import providers
        typed = self.custom_base.get_text().strip()
        self.custom_base_bad.set_visible(bool(typed) and providers.custom_base(typed) is None)
        self.custom_key.set_placeholder_text(L("Optional on this PC or your local network") if typed and providers.is_nearby(typed) else "sk-…")

    def _custom_model_picked(self, mid: str) -> None:
        """A model picked from the service's list (or typed, then Enter) saves and checks it."""
        self.save_key()

    def _custom_change_key(self) -> None:
        self.custom_editing = True
        self.custom_key.set_text("")
        self._show_custom_key()
        self.custom_key.grab_focus()

    def _show_custom_key(self) -> None:
        k = self.app.ai.current_key()
        editing = not k or self.custom_editing
        self.custom_key_line.set_visible(not editing)
        ui.retext(self.custom_key_line, AIKey.masked(k) if k else "")
        self.custom_key.set_visible(editing)
        self.custom_change.set_visible(not editing)
        self.custom_remove.set_visible(bool(k) and not editing)
        self.custom_save.set_visible(True)

    def _show_custom(self) -> None:
        """The custom rows' headers and status, from the settings and the last check."""
        from ..core import aicheck, providers
        from . import aicheck_view
        app = self.app
        ai = app.ai
        c = ai.config()
        s = app.settings
        r = ai.check_result
        f = r.failure
        have = ai.has_key
        self._custom_base_typed()
        self._show_custom_key()
        sens = not r.running
        self.custom_save.set_sensitive(sens)
        self.custom_save.set_label(L("Checking…") if r.running else L("Save and check"))
        # The model menus: what each address lists, once fetched.
        host = urllib.parse.urlsplit(c.base or "").hostname or ""
        self.custom_text.fill(ai.text_catalog, host)
        notes_elsewhere = c.notes_apart and c.for_notes.base != c.base
        notes_host = urllib.parse.urlsplit(c.for_notes.base or "").hostname or host
        self.notes_model.fill(ai.notes_catalog if notes_elsewhere else ai.text_catalog, notes_host)
        self.notes_base_bad.set_visible(s.aiCustomNotesOwn and c.notes_bad_address)
        self._show_notes_key()
        shared = not ai.notes_has_own_key
        why = r.notes_line(notes_host, c.for_notes.text_model, shared) if have else None
        for cls in ("stepwhy", "tertiary"):
            self.notes_line.get_style_context().remove_class(cls)
        self.notes_line.get_style_context().add_class("stepwhy" if why else "tertiary")
        # 12 px for the error line, 11 px for helper text (retext applies the size).
        self.notes_line.dragonfly_format = (12 if why else 11,) + tuple(self.notes_line.dragonfly_format[1:])
        ui.retext(self.notes_line, why or L("For live notes and telling speakers apart. Same as translation unless you pick one."))
        self.notes_own.set_visible(s.aiCustomNotesOwn)  # a debug command may have switched it

        def head(sid, state, detail, trailing, tone=""):
            dot, d, t, _ = self.custom_heads[sid]
            for cls in ("ok", "warn", "error", "live"):
                dot.get_style_context().remove_class(cls)
            if state:
                dot.get_style_context().add_class(state)
            ui.retext(d, detail)
            ui.retext(t, trailing or "")
            for cls in ("warn", "stepwhy", "tertiary"):
                t.get_style_context().remove_class(cls)
            t.get_style_context().add_class(tone or "tertiary")

        # Translation and notes
        text_failed = f is not None and f[0] != "hear"
        notes_down = f is None and r.notes_failed
        if not have:
            state = ""
        elif r.running:
            state = "live"
        elif text_failed:
            state = "error"
        elif r.slow or r.busy or r.notes_failed:
            state = "warn"
        else:
            state = "ok" if r.passed or (f is not None and f[0] == "hear") else ""
        if r.running:
            trailing = L("Checking…")
        elif text_failed and have:
            trailing = {"reach": L("Can't connect right now"), "key": L("This key doesn't work")}.get(f[0], L("The model doesn't work"))
        elif notes_down and have:
            trailing = L("Can't write notes")
        elif r.translate is not None:
            trailing = LF("%@ s a sentence", "%.1f" % r.translate.seconds)
        else:
            trailing = None
        head("text", state, self._text_detail(c, host), trailing,
             "stepwhy" if have and (text_failed or notes_down) else "warn" if r.slow else "")
        ui.clear(self.custom_text_status)
        slow = r.slow_line(google_off=s.aiCustomOnly)  # this page is the custom service's
        if slow:
            self.custom_text_status.pack_start(ui.text(slow, 12, "warn", width_chars=46), False, False, 0)
        if have and aicheck_view.show_steps(r) and (text_failed or r.running or r.busy):
            card = ui.panel(ui.pad(aicheck_view.steps_widget(app, self._custom_change_key, recheck_in_step=False,
                                                             width_chars=40), 2, 12), "boxed")
            self.custom_text_status.pack_start(card, False, False, 0)
        elif (r.passed or (f is not None and f[0] == "hear")) and c.notes_apart and r.translate is not None:
            self.custom_text_status.pack_start(self._check_rows(c, r), False, False, 0)
        elif r.passed or (f is not None and f[0] == "hear"):
            facts = [L("Can write notes")]
            if r.translate is not None:
                facts.append(L("Thinks first") if r.translate.thinks else L("Doesn't think"))
            self.custom_text_status.pack_start(ui.text(" · ".join(facts), 11, "tertiary", wrap=False), False, False, 0)
        elif r.reason == aicheck.NO_JSON:
            self.custom_text_status.pack_start(ui.text(L("Can't write notes"), 11, "tertiary", wrap=False), False, False, 0)
        self.custom_text_status.show_all()
        # Interpreting voice
        voice = (s.aiVoiceModels.get("custom") or "").strip()
        vhost = urllib.parse.urlsplit(c.voice_base or "").hostname or host
        last = ai.last_voice
        head("voice", "" if not voice or last is None else "ok" if last[0] else "error",
             " · ".join(x for x in (vhost, voice, s.aiCustomVoice.strip()) if x) if voice else L("Not set: no voice for interpreting"),
             L("Unavailable") if not voice else (L("Worked last time") if last[0] else L("Silent last time")) if last else None,
             "stepwhy" if last is not None and not last[0] and voice else "")
        # Listening
        hear_st = r["hear"]
        hear_failed = f is not None and f[0] == "hear"
        hhost = ai.hear_host
        if not c.hear_model:
            hstate, htrail = "", None
        elif hear_failed:
            hstate, htrail = "error", L("Can't connect right now") if f[1] in (aicheck.UNREACHABLE, aicheck.BLOCKED) else L("The model doesn't work")
        elif hear_st.kind == aicheck.OK:
            hstate = "ok"
            htrail = LF("%@ s", "%.1f" % hear_st.seconds) if hear_st.seconds is not None else None
        elif hear_st.kind == aicheck.BUSY_STATE:
            hstate, htrail = "warn", LF("%@ is busy right now", ai.service_name)
        else:
            hstate, htrail = ("live", L("Checking…")) if r.running else ("", None)
        head("hear", hstate if have else "", "%s · %s" % (hhost, c.hear_model) if c.hear_model and hhost
             else c.hear_model or L("Add a listening model"), htrail, "stepwhy" if hear_failed else "")
        ui.clear(self.custom_hear_status)
        if hear_failed and have:
            why = ai.message()
            if why:
                self.custom_hear_status.pack_start(ui.text(why, 12, "stepwhy", width_chars=46), False, False, 0)
        elif s.aiCustomHearBase.strip() and providers.custom_base(s.aiCustomHearBase) is None:
            self.custom_hear_status.pack_start(ui.text(L("The address must use https; services on this PC or your local network can use http."), 12, "stepwhy",
                                                       width_chars=46), False, False, 0)
        self.custom_hear_status.show_all()
        # Send audio and text only to your service
        on = s.aiCustomOnly
        if self.only_switch.get_active() != on:
            self.only_switch.set_active(on)  # _only_toggled sees it already saved
        down = on and have and not r.running and f is not None and f[1] != aicheck.BUSY
        ui.retext(self.only_detail, L("Unreachable: new subtitles show the original only for now") if down else L("No Google Translate; translation appears after each sentence ends"))
        # A service that isn't set up yet, or doesn't work, opens where it needs filling in.
        if not getattr(self, "_custom_opened", False):
            self._custom_opened = True
            if not r.passed or r.slow:
                self._custom_toggle("text", True)

    @staticmethod
    def _text_detail(c, host: str) -> str:
        """"192.168.1.20 · qwen-mt-turbo", then the notes' model, or their own server after a bar."""
        if not host or not c.text_model:
            return L("Add an address and a model")
        line = "%s · %s" % (host, c.text_model)
        if not c.notes_apart:
            return line
        n = c.for_notes
        nhost = urllib.parse.urlsplit(n.base or "").hostname
        if nhost and n.base != c.base:
            return line + " | %s · %s" % (nhost, n.text_model)
        return line if n.text_model == c.text_model else line + " · " + n.text_model

    def _field(self, placeholder: str, value: str) -> Gtk.Entry:
        e = Gtk.Entry()
        e.set_placeholder_text(placeholder)
        e.set_text(value)
        e.set_width_chars(26)
        e.connect("activate", lambda *_: self.save_key())
        return e

    def _toggle_models(self, on: bool | None = None) -> None:
        on = not self.models.get_visible() if on is None else on
        self.models.set_visible(on)
        if on:
            self.models.foreach(lambda w: w.show_all())
        ui.retext(self.fold_label, L("Choose models yourself") + (" ⌄" if on else " ›"))

    def _model_menu(self, kind: str, current: str, recommended, listed: list) -> Gtk.Widget:
        """Recommended models first, with why, then everything the service lists; a name can be typed."""
        c = Gtk.ComboBoxText.new_with_entry()
        seen = set()
        for m in recommended:
            c.append(m.id, m.id + ("  · " + L(m.note) if m.note else ""))
            seen.add(m.id)
        for mid in listed:
            if mid not in seen:
                c.append(mid, mid)
                seen.add(mid)
        if current not in seen:
            c.append(current, current)
        c.set_active_id(current)
        c.get_child().set_text(current)
        c.get_child().set_width_chars(26)

        def chosen(w):
            mid = w.get_active_id()
            if mid is not None:
                w.get_child().set_text(mid)  # the id, not the label with its note
                if mid != getattr(self.app.ai.config(), kind + "_model"):
                    self.app.set_ai_model(kind, mid)
        c.connect("changed", chosen)
        c.get_child().connect("activate", lambda e: self.app.set_ai_model(kind, e.get_text().strip()))
        if getattr(self, "scroll", None) is not None:
            ui.no_wheel(c, self.scroll)
        return c

    def _uses_rows(self) -> list:
        """What works now: listening, live notes, translation, word list fixes, interpreting voice."""
        from ..core import aicheck
        ai = self.app.ai
        c = ai.config()
        r = ai.check_result
        name = L(c.provider.name) if c.provider.id in ("custom", "offline") else c.provider.name
        reason = r.reason
        down = ai.has_key and r.down
        on = ai.usable and not down
        text_on = on and reason != aicheck.NO_MODEL
        notes_on = text_on and reason != aicheck.NO_JSON
        hear_on = on and ai.hears is not False
        uses = LF("Uses %@", name)
        later = ((LF("Available once %@ is reachable", name) if reason in (aicheck.UNREACHABLE, aicheck.BLOCKED) else L("Available with a working key")) if down
                 else L("Available once a key is set"))
        off = L("Unavailable") if ai.has_key else L("Needs key")
        rows = []
        if hear_on:
            hear = (uses, "ok", c.hear_model + " · " + L("Used for Listen and for Speak"))
        elif on:
            hear = (off, "off", LF("%@ can't hear audio.", c.hear_model) if c.hear_model else L("Available with another model"))
        else:
            hear = (off, "off", later)
        rows.append((L("Listening"),) + hear)
        if notes_on and r.busy:
            rows.append((L("Live notes"), L("Busy"), "warn", L("Retries automatically; notes may be a little late")))
        else:
            rows.append((L("Live notes"),) + ((uses, "ok", L("Updated every 45 s during a meeting")) if notes_on else
                                          (off, "off", L("This service doesn't support JSON") if reason == aicheck.NO_JSON
                                           else L("Available with another model") if reason == aicheck.NO_MODEL else later)))
        rows.append((L("Translation"),) + ((uses, "ok", L("Used for full sentences; falls back to Google")) if text_on else
                                  ("Google", "off", L("Google Translate for now") if ai.has_key else L("Works without a key"))))
        fix_on = text_on and self.app.settings.fixMisheard
        rows.append((L("Fix misheard words"), uses if fix_on else L("Off") if text_on else off, "ok" if fix_on else "off",
                     L("One more text request per sentence") if fix_on else L("Turn on in Word list") if text_on else later))
        if ai.speaks and hear_on:
            if ai.last_voice is not None:
                note = L("Worked last time it interpreted") if ai.last_voice[0] else L("Silent last time it interpreted")
            else:
                note = c.voice_model
            rows.append((L("Interpreting voice"), uses, "ok", note))
        elif ai.speaks:
            rows.append((L("Interpreting voice"), off, "off", LF("%@ can't hear audio.", c.hear_model) if on else later))
        else:
            rows.append((L("Interpreting voice"), L("Unavailable") if on else off, "off", L("This service can't speak") if on else later))
        out = []
        for title, tag, style, note in rows:
            label = ui.text(tag, 11, "", bold=True, wrap=False, ellipsize=False)
            chip = ui.panel(ui.pad(label, 2, 8), "aitag", style)
            out.append(ui.prow(title, chip, note))
        return out

    def _model_rows(self) -> list:
        app = self.app
        c = app.ai.config()
        p = c.provider
        if p.id == "custom":
            return []  # its models are in its own rows (_custom_page)
        rows = [ui.prow(L("Listening model"), self._model_menu("hear", c.hear_model, p.hear_models, app.ai.hear_catalog),
                        L("Used for Listen and for Speak")),
                ui.prow(L("Text model"), self._model_menu("text", c.text_model, p.text_models, app.ai.text_catalog), L("Notes and sentence translation"))]
        if p.has_voices:
            rows.append(ui.prow(L("Voice model"), self._model_menu("voice", c.voice_model, p.voice_models, []), L("Speaks to the room when interpreting")))
        return rows

    def show_key_state(self) -> bool:
        app = self.app
        c = app.ai.config()
        p = c.provider
        k = app.ai.current_key()
        state = app.ai.key_state
        name = L(p.name) if p.id in ("custom", "offline") else p.name
        ui.clear(self.key_status)
        have = k is not None
        ui.retext(self.key_line, AIKey.masked(k) if k else (L("Local service, no key needed") if have else
                                                           (L("Incomplete") if p.id == "custom" else L("No API key yet"))))
        self.key_entry.set_placeholder_text("AIza… / AQ.…" if p.id == "gemini" else "sk-…")
        from ..core import aicheck
        from . import aicheck_view
        r = app.ai.check_result
        f = r.failure
        if r.running or state == aimod.CHECKING:
            icon_name, cls, label = "content-loading-symbolic", "secondary", L("Checking…")
        elif f is not None and f[1] != aicheck.BUSY:
            label = {"reach": L("Can't connect right now"), "key": L("This key doesn't work")}.get(f[0], L("The model doesn't work"))
            icon_name, cls = "dialog-warning-symbolic", "warn"
        elif r.busy:
            icon_name, cls, label = "dialog-warning-symbolic", "busyline", LF("%@ is busy right now", name)
        elif state == aimod.OK:
            line = aicheck_view.passed_line(app)
            icon_name, cls, label = "object-select-symbolic", "ok", L("Connected") + (" · " + line if line else "")
        else:
            icon_name, cls, label = None, "secondary", ""
        if have and label:
            if icon_name:
                img = ui.icon(icon_name, 14)
                ui.classes(img, cls)
                self.key_status.pack_start(img, False, False, 0)
            self.key_status.pack_start(ui.text(label, 12, cls, width_chars=48), False, False, 0)
        self.key_status.show_all()
        self.key_status.set_visible(have and bool(label))
        self.change_button.set_visible(bool(k))
        self.recheck_button.set_visible(have)
        self.recheck_button.set_sensitive(not r.running)
        self.remove_button.set_visible(bool(k))
        needs_key = p.site is not None
        self.entry_row.set_visible((needs_key and not k) or state == aimod.INVALID or (self.entry_row.get_visible() and bool(self.key_hint.get_children())))
        # The steps, rebuilt when they change.
        steps_key = (r.summary(), r.at is None, c.text_model, c.hear_model, have)
        if steps_key != getattr(self, "_steps_shown", None):
            self._steps_shown = steps_key
            ui.clear(self.steps)
            if have and aicheck_view.show_steps(r):
                self.steps.pack_start(aicheck_view.steps_widget(app, self._change_key, recheck_in_step=False), False, False, 0)
                self.steps.show_all()
                self.steps_card.get_child().show_all()  # show_all stops at a no_show_all widget
                self.steps_card.set_visible(True)
            else:
                self.steps_card.set_visible(False)
            ui.clear(self.balance_row)
            low = r.balance_line(name) if have else None
            if low:
                self.balance_row.pack_start(ui.text(low, 12, "", width_chars=40), True, True, 0)
                b = ui.button(L("Add credits"), lambda: open_uri(aicheck_view.top_up_url(p)), "outline")
                b.set_valign(Gtk.Align.CENTER)
                self.balance_row.pack_end(b, False, False, 0)
                self.balance_strip.get_child().show_all()
            self.balance_strip.set_visible(bool(low))
        custom = p.id == "custom"
        self.custom_page.set_visible(custom)
        self.key_group.set_visible(not custom)
        self.uses_group.set_visible(not custom)
        self.fold.set_visible(not custom)
        if custom:
            self.steps_card.set_visible(False)  # under Translation and notes instead
            self.models.set_visible(False)
            self._show_custom()
        self.get_key.set_visible(p.site is not None and not k)
        ui.retext(self.get_key_label, LF("Open %@", name))
        host = (c.base or "").split("//")[-1].split("/")[0] or L("the URL you entered")
        if custom:
            from ..core.providers import hosts
            host = _hosts_words(hosts(c, notes=not app.ai.notes_has_own_key))
        if p.id == "offline":
            ui.retext(self.lock_line, L("Runs on your own machine, with no usage charges."))
            ui.retext(self.footnote, L("Local service, no key needed"))
        else:
            ui.retext(self.lock_line, LF("Stored only for this account on this computer, sent only to %@", host) if p.id == "custom"
                      else LF("Stored only for this account on this computer, sent only to %1$@ (%2$@)", name, host))
            if custom:
                from ..core.providers import is_nearby
                cost = L("Runs on your own machine, with no usage charges. ") if c.base and is_nearby(c.base) else L("Charges are set by this service. ")
                if app.settings.aiCustomOnly:
                    from ..core.providers import hosts
                    ui.retext(self.footnote, cost + LF("Meeting audio and text go only to %@, never through Google or other outside services.", _hosts_words(hosts(c))))
                else:
                    ui.retext(self.footnote, cost + LF("While listening, your computer's audio is sent to %@.", app.ai.hear_host or L("the URL you entered")))
            else:
                ui.retext(self.footnote, L("Billed by the models you choose. ") + LF("While listening, your computer's audio is sent to %@.", name))
        # The rows that depend on the service and what its check found.
        shown = (p.id, state, app.ai.hears, bool(k), c.text_model, c.hear_model, c.voice_model,
                 len(app.ai.text_catalog), len(app.ai.hear_catalog), r.reason, r.busy, app.ai.last_voice)
        if shown != getattr(self, "ai_shown", None):
            self.ai_shown = shown
            ui.clear(self.uses)
            self.uses.pack_start(ui.boxed(self._uses_rows()), False, False, 0)
            self.uses.show_all()
            ui.clear(self.models)
            self.models.pack_start(ui.boxed(self._model_rows()), False, False, 0)
            if self.models.get_visible():
                self.models.foreach(lambda w: w.show_all())
            if self.provider_menu.get_active_id() != p.id:
                self.provider_menu.set_active_id(p.id)
            if hasattr(self, "_fill_voices"):
                self._fill_voices()
            if hasattr(self, "voice_box"):
                self.voice_box.set_sensitive(app.ai.speaks or not app.ai.usable)
        return False

    def save_key(self) -> None:
        app, s = self.app, self.app.settings
        if s.aiProvider == "custom":
            s.aiCustomBase = self.custom_base.get_text().strip()
            s.aiModels["custom"] = self.custom_text.text()
            notes_model = self.notes_model.text()
            if notes_model:
                s.aiModels["custom.notes"] = notes_model
            else:
                s.aiModels.pop("custom.notes", None)
            if s.aiCustomNotesOwn:
                s.aiCustomNotesBase = self.notes_base.get_text().strip()
            s.aiHearModels["custom"] = self.custom_hear.get_text().strip()
            s.aiCustomHearBase = self.custom_hear_base.get_text().strip()
            s.aiVoiceModels["custom"] = self.custom_voice_model.get_text().strip()
            s.aiCustomVoice = self.custom_voice.get_text().strip()
            s.aiCustomVoiceBase = self.custom_voice_base.get_text().strip()
            s.save()
        entry = self.custom_key if s.aiProvider == "custom" else self.key_entry
        text = entry.get_text().strip()
        self._show_key_hint(None)
        if text:
            from . import aicheck_view
            hint = aicheck_view.key_hint(app, text)
            if hint is not None:
                self._show_key_hint(hint, text)
                return
            if not app.key.save(text):
                return
            entry.set_text("")
        self.custom_editing = False
        # Notes' own key (another service): saved here too; it goes only to the notes' address.
        nk = self.notes_key.get_text().strip()
        if s.aiProvider == "custom" and nk and s.aiCustomNotesOwn and app.ai.notes_key_file.save(nk):
            self.notes_key.set_text("")
            self.notes_editing = False
        app.ai_changed()

    def _show_key_hint(self, hint, key: str = "") -> None:
        for box in (self.key_hint, self.custom_key_hint):
            ui.clear(box)
            box.set_visible(False)
        if hint is None:
            return
        box = self.custom_key_hint if self.app.settings.aiProvider == "custom" else self.key_hint
        box.set_visible(True)
        words, service = hint
        box.pack_start(ui.text(words, 12, "stepwhy", width_chars=40), True, True, 0)
        if service:
            from ..core.providers import named

            def switch():
                self._show_key_hint(None)
                self.key_entry.set_text("")
                self.custom_key.set_text("")
                self.app.switch_service(service, key)
            b = ui.button(LF("Switch to %@", named(service).name), switch, "darkbtn")
            b.set_valign(Gtk.Align.CENTER)
            box.pack_end(b, False, False, 0)
        for w in box.get_children():
            w.show_all()

    def _change_key(self) -> None:
        """Change key from a failed step: opens the key entry and focuses it."""
        self.entry_row.set_visible(True)
        self.key_entry.grab_focus()

    def remove_key(self) -> None:
        self.app.key.remove()
        self.app.ai_changed()

    @staticmethod
    def _open_folder(path) -> None:
        os.makedirs(path, exist_ok=True)
        open_uri("file://" + path)


def _hosts_words(hosts: list) -> str:
    """One host, "a and b", or fallback label when more than two."""
    if len(hosts) == 1:
        return hosts[0]
    if len(hosts) == 2:
        return LF("%@ and %@", hosts[0], hosts[1])
    return L("the URL you entered")


class ModelPicker:
    """A custom service's model picker: lists models from /models, searches as you type, and allows
    unlisted model IDs. Enter picks the single match or what was typed. Refresh calls `refetch`."""

    def __init__(self, label: Gtk.Widget, value: str, placeholder: str, on_pick, refetch, same_label: str | None = None):
        self.on_pick = on_pick
        self.same_label = same_label
        self.catalog: tuple = ()
        self._filling = False
        self.combo = Gtk.ComboBoxText.new_with_entry()
        self.entry = self.combo.get_child()
        self._action = False
        self.entry.connect("changed", lambda *_: self._typed())
        self.entry.set_text(value)
        self.entry.set_placeholder_text(same_label or placeholder)
        self.entry.set_width_chars(26)
        self.entry.connect("activate", lambda *_: self._enter())
        self.combo.connect("changed", self._chosen)
        self.combo.set_button_sensitivity(Gtk.SensitivityType.OFF)
        # Search: every listed name that contains what's typed, any case.
        self.store = Gtk.ListStore(str)
        self.completion = Gtk.EntryCompletion()
        self.completion.set_model(self.store)
        self.completion.set_text_column(0)
        self.completion.set_minimum_key_length(1)
        self.completion.set_match_func(lambda _c, key, it: key.strip().lower() in (self.store[it][0] or "").lower())
        self.completion.connect("match-selected", lambda _c, model, it: (self.pick(model[it][0]), True)[1])
        self.completion.connect("action-activated", lambda *_: self.pick(self.text()))
        self.entry.set_completion(self.completion)
        self.refetch_button = ui.button(L("Refresh"), refetch, "outline")
        self.refetch_button.set_valign(Gtk.Align.CENTER)
        self.refetch_button.set_no_show_all(True)
        self.footer = ui.text("", 11, "tertiary", wrap=False)
        self.footer.set_no_show_all(True)
        row = ui.hbox(8, label)
        row.pack_start(self.combo, True, True, 0)
        row.pack_end(self.refetch_button, False, False, 0)
        # The list's line sits under the field, past the row's label (34 px and the 8 px gap).
        self.widget = ui.vbox(4, row, ui.pad(self.footer, 0, 0, 0, 42))

    def text(self) -> str:
        return self.entry.get_text().strip()

    def fill(self, catalog, host: str) -> None:
        """The names `host` lists (empty: none, or not fetched yet). Keeps what's typed."""
        listed = tuple(catalog)
        self.refetch_button.set_visible(bool(host))
        if listed == self.catalog:
            return
        self.catalog = listed
        typed = self.entry.get_text()
        self._filling = True
        self.combo.remove_all()
        if listed and self.same_label:
            self.combo.append("", self.same_label)
        for mid in listed:
            self.combo.append(mid, mid)
        self.store.clear()
        for mid in listed:
            self.store.append([mid])
        self.entry.set_text(typed)
        self._filling = False
        self.combo.set_button_sensitivity(Gtk.SensitivityType.ON if listed else Gtk.SensitivityType.OFF)
        self.entry.set_tooltip_text(None if listed else L("This address lists no models. Type the name."))
        ui.retext(self.footer, LF("%1$@ lists %2$lld models", host, len(listed)) if listed else "")
        self.footer.set_visible(bool(listed))

    def pick(self, mid: str) -> None:
        self._filling = True
        self.entry.set_text(mid)
        self._filling = False
        self.on_pick(mid)

    def _chosen(self, combo) -> None:
        mid = combo.get_active_id()
        if mid is not None and not self._filling:
            self.pick(mid)

    def _enter(self) -> None:
        q = self.text()
        matches = [m for m in self.catalog if q.lower() in m.lower()] if q else list(self.catalog)
        self.pick(matches[0] if len(matches) == 1 else q)

    def _typed(self) -> None:
        """Offer 'Use <name> (not listed)' when typed model isn't in catalog."""
        if self._action:
            self.completion.delete_action(0)
            self._action = False
        q = self.text()
        (self.entry.get_style_context().add_class if q else self.entry.get_style_context().remove_class)("mono")
        if q and self.catalog and q not in self.catalog:
            self.completion.insert_action_text(0, LF("Use %@ (not listed)", q))
            self._action = True


def _labels(w) -> list:
    out = [w] if isinstance(w, Gtk.Label) else []
    if hasattr(w, "get_children"):
        for c in w.get_children():
            out += _labels(c)
    return out
