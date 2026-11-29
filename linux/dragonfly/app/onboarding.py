"""First run, four setup steps: the logo and a labelled progress bar, a large left-aligned title,
white cards, the next action bottom right; then a closing page outside the count. Order:
AI service -> system audio (no permission on Linux) -> sample meeting -> Interpreting (optional) ->
where Dragonfly lives."""
from __future__ import annotations

import os
import shutil
import subprocess
import threading
from collections import deque

from gi.repository import Gdk, GLib, Gtk, Pango

from ..core import aiclient as aimod
from ..core.audio import Wav, sink_description
from ..core.strings import L, LF
from ..core.support import TARGETS, Log
from . import ui
from .capture import SystemAudio
from .settings_window import SHORTCUTS, choice, gnome_shortcut, open_uri, set_gnome_shortcut, target_options

KEY, AUDIO, SAMPLE, SPEAK, DONE = range(5)
STEPS = 4


class Onboarding(Gtk.Window):
    def __init__(self, app, step: int | None = None):
        super().__init__(title=L("Dragonfly"))
        self.app = app
        # Fixed at 860 x 640. Not set_resizable(False): GTK then sizes the window to its
        # content's natural width, so wrapped text would widen it instead of wrapping.
        geometry = Gdk.Geometry()
        geometry.min_width = geometry.max_width = 860
        geometry.min_height = geometry.max_height = 640
        self.set_geometry_hints(None, geometry, Gdk.WindowHints.MIN_SIZE | Gdk.WindowHints.MAX_SIZE)
        self.set_position(Gtk.WindowPosition.CENTER)
        self.set_wmclass("dragonfly", "Dragonfly")
        bar = Gtk.HeaderBar()
        bar.set_show_close_button(True)
        ui.classes(bar, "dragonfly", "ground-bar")
        self.set_titlebar(bar)
        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        ui.pad(outer, 6, 64, 36, 64)
        # The page's real width as its minimum: GTK 3 sizes a window for its content at the content's
        # minimum width, where every wrapped line wraps most, so the fixed 640 would be outgrown.
        outer.set_size_request(860 - 128, -1)
        self.head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
        outer.pack_start(self.head, False, False, 0)
        self.page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.pack_start(self.page, True, True, 0)
        self.footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=16)
        self.footer.set_size_request(-1, 44)
        outer.pack_end(self.footer, False, False, 0)
        self.add(ui.panel(outer, "ground"))
        self.tap = None
        self.levels = deque([0.0] * 8, maxlen=8)
        self.peak = 0.0
        self.meter = None
        self.speak_setup = None  # Interpreting: None until chosen here (then True / False)
        self.connect("destroy", lambda *_: self._stop_tap())
        self.connect("key-press-event", self._key)
        self.step = step if step is not None and (step == KEY or app.ai.has_key) else AUDIO if app.ai.has_key else KEY
        self.testing = None   # Play a test sound: the player while it plays
        self.tested = False   # a test sound played and nothing was heard
        self.device = None    # the default output's name, once pactl has said it
        self.render()

    def _key(self, _w, event) -> bool:
        if event.keyval in (Gdk.KEY_Return, Gdk.KEY_KP_Enter) and self.next_action is not None and not isinstance(self.get_focus(), Gtk.Entry):
            self.next_action()
            return True
        return False

    def go(self, step: int) -> None:
        self._stop_tap()
        if step > DONE:
            self.app.settings.onboarded = True
            self.app.settings.save()
            self.destroy()
            return
        self.step = max(KEY, step)
        self.render()

    def render(self) -> None:
        for box in (self.head, self.page, self.footer):
            ui.clear(box)
        self.next_action = None
        self._header()
        [self._key_step, self._audio_step, self._sample_step, self._speak_step, self._done_step][self.step]()
        self.show_all()
        self.resize(860, 640)  # back to the fixed size if a step's content asked for more

    def refresh(self) -> None:
        """Engine changes (the sample being heard, Dragonfly Microphone made, the key checked):
        only the step that shows them."""
        if self.step == SAMPLE:
            GLib.idle_add(lambda: self._fill_sample() and False)
        elif self.step == KEY:
            GLib.idle_add(lambda: self._fill_key_steps() and False)

    # Frame

    def _header(self) -> None:
        self.head.pack_start(self.app_logo(34), False, False, 0)
        if self.step == DONE:
            return
        names = [L("AI service"), L("Audio"), L("Try it"), L("Interpreting")]
        bars = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6, homogeneous=True)
        for i, name in enumerate(names):
            cap = ui.panel(Gtk.Box(), "stepbar", "on" if i <= self.step else "")
            cap.set_size_request(-1, 4)
            label = ui.text(name, 11, "ink" if i == self.step else "secondary", bold=i == self.step, wrap=False)
            bars.pack_start(ui.vbox(7, cap, label), True, True, 0)
        bars.set_margin_top(8)
        bars.get_accessible().set_name(LF("Step %lld of %lld: %@", self.step + 1, STEPS, names[self.step]))
        self.head.pack_start(bars, True, True, 0)

    def app_logo(self, px: int) -> Gtk.Widget:
        from .main import icon_path
        path = icon_path()
        if path:
            try:
                from gi.repository import GdkPixbuf
                img = Gtk.Image.new_from_pixbuf(GdkPixbuf.Pixbuf.new_from_file_at_size(path, px, px))
                img.set_valign(Gtk.Align.START)
                return img
            except GLib.Error:
                pass
        return ui.dot(True)

    def _title(self, title: str, sub: str) -> None:
        t = ui.text(title, 26, "heading", bold=True, width_chars=40)
        self.page.pack_start(ui.gap(t, 24 if self.step != DONE else 28), False, False, 0)
        self.page.pack_start(ui.gap(ui.text(sub, 14, "secondary", width_chars=70), 8), False, False, 0)

    def _card(self, *rows, gap: int = 24) -> Gtk.Widget:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        for i, r in enumerate(rows):
            if i:
                sep = ui.panel(Gtk.Box(), "hair")
                sep.set_size_request(-1, 1)
                box.pack_start(ui.pad(sep, 0, 22), False, False, 0)
            box.pack_start(r, False, False, 0)
        card = ui.panel(box, "bigcard")
        self.page.pack_start(ui.gap(card, gap), False, False, 0)
        return card

    def _row(self, icon_name: str | None, title: str, detail: str, trailing: Gtk.Widget | None = None, number: int | None = None) -> Gtk.Widget:
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=16)
        if icon_name:
            row.pack_start(ui.icon_tile(icon_name, 44, 20, "grey"), False, False, 0)
        elif number is not None:
            n = ui.panel(ui.text(str(number), 12, "", bold=True, wrap=False, ellipsize=False), "stepnum")
            n.set_size_request(24, 24)
            n.get_child().set_halign(Gtk.Align.CENTER)
            n.set_valign(Gtk.Align.START)
            row.pack_start(n, False, False, 0)
        texts = ui.vbox(4, ui.text(title, 15, "ink", bold=True, width_chars=34), ui.text(detail, 13, "secondary", width_chars=40))
        texts.set_valign(Gtk.Align.CENTER)
        row.pack_start(texts, True, True, 0)
        if trailing is not None:
            trailing.set_valign(Gtk.Align.CENTER)
            row.pack_end(trailing, False, False, 0)
        return ui.pad(row, 20, 22)

    def _primary(self, text: str, action, arrow: bool = True, enabled: bool = True) -> Gtk.Button:
        b = ui.button(text, action, "bigbtn" if enabled else "bigbtn waiting", "go-next-symbolic" if arrow else None)
        if arrow:  # the arrow after the words
            box = b.get_child()
            img = box.get_children()[0]
            box.reorder_child(img, 1)
        if enabled:
            self.next_action = action
        return b

    def _back(self) -> None:
        self.footer.pack_start(ui.button(L("Back"), lambda: self.go(self.step - 1), "quietbtn bigquiet"), False, False, 0)

    def _done_mark(self, text: str) -> Gtk.Widget:
        img = ui.icon("object-select-symbolic", 14)
        return ui.hbox(6, img, ui.text(text, 13, "ink", bold=True, wrap=False, ellipsize=False))

    # 1. AI service key

    PROVIDERS = ("gemini", "parspack", "offline", "openrouter", "zenmux")

    def _switch(self, provider: str) -> None:
        self.app.set_ai_provider(provider)
        self.render()

    def _key_step(self) -> None:
        """Connect an AI service: Google Gemini by default (AI Studio AIza... or Vertex Express AQ....),
        ParsPack AI Studio, local Offline Whisper (no key needed), OpenRouter, or ZenMux."""
        from ..core import providers
        p = providers.named(self.app.settings.aiProvider)
        if p.id not in self.PROVIDERS:
            p = providers.GEMINI
        name = L(p.name) if p.id == "offline" else p.name
        self._title(LF("Connect %@", name) if p.id != "offline" else L("Offline mode (local Whisper)"),
                    L("Transcription, translation and notes all run on it. Takes about a minute."))
        top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        choices = ui.segmented([(i, L("Offline") if i == "offline" else providers.named(i).name) for i in self.PROVIDERS],
                               p.id, lambda v: v != self.app.settings.aiProvider and self._switch(v))
        top.pack_start(choices, False, False, 0)
        if p.site:
            top.pack_end(ui.button(LF("Open %@", p.name) + " \u2197", lambda: open_uri(p.site), "outline midbtn"), False, False, 0)

        self.key_entry = None
        self.key_status = ui.text("", 13, "secondary", width_chars=40)
        self._key_extras(56)

        body = ui.vbox(14, top)
        if p.id == "offline":
            body.pack_start(ui.text(L("Local service, no key needed"), 14, "ink", bold=True, wrap=False), False, False, 0)
            body.pack_start(ui.text(L("Connects to a local OpenAI-compatible Whisper server on 127.0.0.1:18421. You can also customize URLs in Settings › AI Service."),
                                    13, "secondary", width_chars=60), False, False, 0)
            body.pack_start(self.key_status, False, False, 0)
            body.pack_start(self.key_steps, False, False, 0)
        else:
            entry = Gtk.Entry()
            entry.set_visibility(False)
            placeholder = "AIza… / AQ.…" if p.id == "gemini" else "sk-…" if p.id in ("openrouter", "zenmux") else LF("Paste %@ key", p.name)
            entry.set_placeholder_text(placeholder)
            ui.classes(entry, "keyentry")
            entry.set_icon_from_icon_name(Gtk.EntryIconPosition.SECONDARY, "view-reveal-symbolic")
            entry.set_icon_tooltip_text(Gtk.EntryIconPosition.SECONDARY, L("Show key"))
            entry.connect("icon-press", lambda e, *_: e.set_visibility(not e.get_visibility()))
            entry.connect("activate", lambda *_: self._save_key(entry.get_text()))
            self.key_entry = entry
            field = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            field.pack_start(entry, True, True, 0)
            field.pack_start(ui.button(L("Paste and Check"), self._paste, "darkbtn midbtn"), False, False, 0)
            body.pack_start(field, False, False, 0)
            body.pack_start(self.key_status, False, False, 0)
            body.pack_start(self.key_hint, False, False, 0)
            body.pack_start(self.key_steps, False, False, 0)
            GLib.idle_add(lambda: entry.grab_focus() and False)

        card = ui.panel(ui.pad(body, 22), "bigcard")
        self.page.pack_start(ui.gap(card, 24), False, False, 0)
        self._fill_key_steps()
        footer_text = (L("Runs locally on this computer; no API key required") if p.id == "offline"
                       else LF("Stored only for this account on this computer, sent only to %@", p.name))
        self.footer.pack_start(ui.text(footer_text, 13, "secondary", wrap=False), True, True, 0)
        self.footer.pack_end(self._primary(L("Continue"), self._key_next), False, False, 0)

    def _key_extras(self, width: int) -> None:
        """Under the key field: a pasted key that belongs elsewhere, and the check step by step."""
        self.key_hint = ui.hbox(8)
        self.key_hint.set_no_show_all(True)  # no gap while empty
        self.key_status.set_no_show_all(True)  # shown when it has something to say
        self.key_status.set_visible(False)
        self.key_steps = ui.vbox(0)
        self.key_steps_width = width
        self._steps_shown = None

    def _fill_key_steps(self) -> None:
        """Where it broke and the one thing that fixes it, as in Settings; Continue stays open."""
        from . import aicheck_view
        ai = self.app.ai
        r = ai.check_result
        if getattr(self, "key_steps", None) is None or self.key_steps.get_parent() is None:
            return
        shown = (r.summary(), ai.has_key, ai.config().hear_model, ai.config().text_model)
        if shown == self._steps_shown:
            return
        self._steps_shown = shown
        ui.clear(self.key_steps)
        if ai.has_key and (r.running or r.failure is not None):
            ui.retext(self.key_status, "")
            self.key_status.set_visible(False)

            def again():
                if self.key_entry is not None:
                    self.key_entry.set_text("")
                    self.key_entry.grab_focus()
            self.key_steps.pack_start(aicheck_view.steps_widget(self.app, again, width_chars=self.key_steps_width), False, False, 0)
            self.key_steps.show_all()
        elif ai.has_key and ai.key_state == aimod.OK and r.passed:
            self.key_status.set_visible(True)
            self._key_ok()

    def _key_hint(self, hint, key: str) -> None:
        ui.clear(self.key_hint)
        self.key_hint.set_visible(hint is not None)
        if hint is None:
            return
        words, service = hint
        self.key_hint.pack_start(ui.text(words, 13, "stepwhy", width_chars=36), True, True, 0)
        if service:
            from ..core.providers import named

            def switch():
                ui.clear(self.key_hint)
                self.app.switch_service(service, key)
                self.render()
            b = ui.button(LF("Switch to %@", named(service).name), switch, "darkbtn midbtn")
            b.set_valign(Gtk.Align.CENTER)
            self.key_hint.pack_end(b, False, False, 0)
        for w in self.key_hint.get_children():
            w.show_all()

    def _key_next(self) -> None:
        text = self.key_entry.get_text().strip() if self.key_entry is not None else ""
        if text:
            self._save_key(text)
        elif self.app.ai.has_key:
            self.go(AUDIO)
        else:
            self._key_problem(LF("Paste %@ key", self.app.ai.provider.name))

    def _paste(self) -> None:
        text = (Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD).wait_for_text() or "").strip()
        if not text:
            self._key_problem(LF("Clipboard is empty. Copy an API key from %@ first.", self.app.ai.provider.name))
            return
        if self.key_entry is not None:
            self.key_entry.set_text(text)
        self._save_key(text)

    def _key_problem(self, text: str) -> None:
        self.key_status.set_visible(True)
        ctx = self.key_status.get_style_context()
        ctx.remove_class("secondary")
        ctx.add_class("warn")
        ui.retext(self.key_status, text)

    def _key_ok(self) -> None:
        self.key_status.set_visible(True)
        ctx = self.key_status.get_style_context()
        ctx.remove_class("warn")
        ctx.add_class("ok")
        ui.retext(self.key_status, L("Connected") + " · " + L("Now available"))

    def _save_key(self, text: str) -> None:
        text = text.strip()
        if not text:
            self._key_problem(LF("Paste %@ key", self.app.ai.provider.name))
            return
        # Known key prefixes offer a 1-click provider switch; never a silent switch.
        from . import aicheck_view
        hint = aicheck_view.key_hint(self.app, text)
        self._key_hint(hint, text)
        if hint is not None:
            ui.retext(self.key_status, "")
            return
        self.app.key.save(text)
        self.app.ai.key_changed()
        ctx = self.key_status.get_style_context()
        ctx.remove_class("warn")
        self.key_status.set_visible(True)
        ui.retext(self.key_status, L("Checking…"))

        def check():
            self.app.ai.check()

            def done():
                if self.step != KEY:
                    return False
                self._fill_key_steps()
                ai = self.app.ai
                if ai.key_state == aimod.OK and ai.check_result.failure is None:
                    GLib.timeout_add(700, lambda: (self.step == KEY and self.go(AUDIO)) and False)
                return False
            GLib.idle_add(done)
        threading.Thread(target=check, daemon=True).start()

    # 2. System audio

    def _audio_step(self) -> None:
        self._title(L("Let Dragonfly hear your PC"), L("What others say in a meeting plays from the computer; the subtitles and notes come from there. No microphone and no permission needed."))
        if self.device is None:
            threading.Thread(target=self._find_device, daemon=True).start()
        if self.tap is None:
            self.tap = SystemAudio()

            def heard(buf):
                level = Wav.rms(buf)
                self.levels.append(level)
                self.peak = max(self.peak, level)
            self.tap.on_samples = heard
            self.tap.start()
            self.meter = GLib.timeout_add(80, self._meter_tick)
        self.bars = []
        meter = ui.hbox(3)
        meter.set_size_request(-1, 18)
        for _ in range(8):
            b = ui.panel(Gtk.Box(), "meterbar")
            b.set_size_request(3, 3)
            b.set_valign(Gtk.Align.END)
            meter.pack_start(b, False, False, 0)
            self.bars.append(b)
        self.heard_row = ui.hbox(6)
        trailing = ui.hbox(12, meter, self.heard_row)
        source = self._row("audio-speakers-symbolic", L("What your PC plays"), self._device_line(), trailing)
        self.device_label = source.get_children()[1].get_children()[1]  # the row's detail line
        test = ui.button(L("Playing…") if self.testing else L("Play a test sound"), self._play_test, "accentbtn midbtn",
                         "media-playback-start-symbolic")
        test.set_sensitive(self.testing is None)
        self.test_button = test
        test_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=16)
        test_row.pack_start(ui.vbox(2, ui.text(L("Nothing playing?"), 14, "ink", wrap=False),
                                    ui.text(L("Plays 3 seconds of test sound on the same device"), 13, "secondary", wrap=False)), True, True, 0)
        test.set_valign(Gtk.Align.CENTER)
        test_row.pack_end(test, False, False, 0)
        self._card(source, ui.pad(test_row, 16, 22))
        # The two sounds side by side: people try speaking first, but this step hears the computer.
        sources = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12, homogeneous=True)
        sources.pack_start(self._source(L("Their voices"), L("This step"), [L("Meeting app"), L("Speakers"), L("Dragonfly: subtitles and notes")], True), True, True, 0)
        sources.pack_start(self._source(L("Your voice · microphone"), L("Used in step 4"), [L("Microphone"), L("Interpreting"), L("People online hear the translation")], False), True, True, 0)
        self.page.pack_start(ui.gap(sources, 12), False, False, 0)
        self.sources = sources
        sources.set_no_show_all(True)  # _fill_silent decides, not the window's show_all
        # Played and still nothing: most likely the sound goes to another output (an HDMI screen).
        self.silent = Gtk.Box()
        self.page.pack_start(ui.gap(self.silent, 12), False, False, 0)
        self._fill_silent()
        self._back()
        self.audio_hint = Gtk.Box()
        self.footer.pack_start(self.audio_hint, True, True, 0)
        self.audio_next = Gtk.Box()
        self.footer.pack_end(self.audio_next, False, False, 0)
        self._heard_shown = None
        self._update_heard()

    def _meter_tick(self) -> bool:
        if self.step != AUDIO:
            self.meter = None
            return False
        for bar, level in zip(self.bars, list(self.levels)):  # the capture thread appends meanwhile
            v = ui.loudness(level)
            bar.set_size_request(3, max(3, int(v * 18)))
        self._update_heard()
        return True

    def _source(self, title: str, badge: str, flow: list, on: bool) -> Gtk.Widget:
        """One of the two sounds and where it goes, outlined in ink when it is this step's."""
        head = ui.hbox(8, ui.text(title, 14, "ink", bold=True, wrap=False),
                       ui.panel(ui.text(badge, 11, "", bold=on, wrap=False, ellipsize=False), "badge" if on else "srcbadge"))
        # One wrapping label, each step on a tinted ground (the last in ink when it is this step's):
        # GTK 3 sizes a FlowBox for its narrowest layout, which would stretch the fixed-size window.
        words = []
        for i, word in enumerate(flow):
            last = on and i == len(flow) - 1
            words.append('<span background="%s" foreground="%s">\u00a0%s\u00a0</span>'
                         % ("#15171C" if last else "#F3F4F6", "#FFFFFF" if last else "#15171C",
                            GLib.markup_escape_text(word).replace(" ", "\u00a0")))  # breaks only between steps
        path = ui.text("", 12, "", width_chars=36)
        path.set_markup('<span size="%d">%s</span>' % (round(12 * 768), '  <span foreground="#5A5F6B">\u2192</span>  '.join(words)))
        # Whole words only: WORD_CHAR's one-character minimum width makes GTK 3 ask for a window as
        # tall as the text would be one letter wide.
        path.set_line_wrap_mode(Pango.WrapMode.WORD)
        return ui.panel(ui.pad(ui.vbox(8, head, path), 12, 16, 10, 16), "srccard", "on" if on else "")

    def _device_line(self) -> str:
        return LF("%@ · Sound only, never the screen", self.device) if self.device else L("Sound only, never the screen")

    def _find_device(self) -> None:
        """The default output's name through pactl, off the main loop; none without pactl."""
        name = None
        if shutil.which("pactl"):
            env = dict(os.environ, LC_ALL="C")
            try:
                sink = subprocess.run(["pactl", "get-default-sink"], capture_output=True, text=True, timeout=3, env=env).stdout.strip()
                # Descriptions in the desktop's language: pactl translates them under LANG.
                sinks = subprocess.run(["pactl", "list", "sinks"], capture_output=True, text=True, timeout=3,
                                       env=dict(os.environ, LC_MESSAGES="C")).stdout
                name = sink_description(sinks, sink)
            except (OSError, subprocess.SubprocessError):
                pass

        def show():
            self.device = name or ""
            if self.step == AUDIO and hasattr(self, "device_label"):
                ui.retext(self.device_label, self._device_line())
            return False
        GLib.idle_add(show)

    def _play_test(self) -> None:
        """Play a test sound: the sample's first 3 s through the default output, the device
        Dragonfly hears: the bars move only if the sound really reaches the monitor."""
        from .main import sample_path
        path = sample_path()
        player = next((p for p in ("pw-play", "paplay", "aplay") if shutil.which(p)), None)
        if self.testing is not None or path is None or player is None:
            return
        try:
            self.testing = subprocess.Popen([player, path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError as e:
            Log.d("onboarding: test sound failed %s" % type(e).__name__)
            return
        Log.d("onboarding: test sound (%s)" % player)
        self.tested = False
        self._fill_silent()
        self.test_button.get_child().get_children()[-1].set_text(L("Playing…"))
        self.test_button.set_sensitive(False)
        GLib.timeout_add(3000, self._test_ended)

    def _test_ended(self) -> bool:
        self._stop_test()
        if self.step != AUDIO:
            return False

        def settle():  # the last buffers arrive a moment after the player stops
            if self.step != AUDIO:
                return False
            self.tested = self.peak < 0.01
            Log.d("onboarding: test sound %s" % ("not heard" if self.tested else "heard"))
            self.test_button.get_child().get_children()[-1].set_text(L("Play a test sound"))
            self.test_button.set_sensitive(True)
            self._fill_silent()
            return False
        GLib.timeout_add(400, settle)
        return False

    def _fill_silent(self) -> None:
        """The warning takes the two sounds' place, so the window keeps its fixed size."""
        ui.clear(self.silent)
        if self.tested:
            self.sources.hide()
        else:
            for child in self.sources.get_children():  # show_all() skips a no_show_all widget
                child.show_all()
            self.sources.show()
        if not self.tested:
            self.silent.hide()
            return
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        row.pack_start(ui.icon("dialog-warning-symbolic", 16), False, False, 0)
        row.get_children()[0].set_valign(Gtk.Align.START)
        ui.classes(row.get_children()[0], "link")
        row.pack_start(ui.vbox(2, ui.text(L("The test sound played, but Dragonfly didn't hear it"), 14, "ink", bold=True, wrap=False),
                               ui.text(L("Check whether the sound is going to another device (an HDMI monitor, say) or is muted."), 13, "ink", width_chars=50)),
                       True, True, 0)
        # GNOME's own sound page; other desktops differ, so only there.
        if "GNOME" in os.environ.get("XDG_CURRENT_DESKTOP", "").upper() and shutil.which("gnome-control-center"):
            b = ui.button(L("Open Sound Settings"), lambda: subprocess.Popen(["gnome-control-center", "sound"]), "outline")
            b.set_valign(Gtk.Align.CENTER)
            row.pack_end(b, False, False, 0)
        strip = ui.panel(ui.pad(row, 12, 16), "endingstrip")
        self.silent.pack_start(strip, True, True, 0)
        self.silent.show_all()

    def _update_heard(self) -> None:
        heard = self.peak >= 0.01
        if heard:
            self.app.setup_step_done("heardSystemAudio")
            if self.tested:
                self.tested = False
                self._fill_silent()
        if self._heard_shown == heard:
            return
        self._heard_shown = heard
        ui.clear(self.heard_row)
        ui.clear(self.audio_next)
        self.audio_hint.set_opacity(0 if heard else 1)
        if heard:
            self.heard_row.pack_start(self._done_mark(L("Sound coming in")), False, False, 0)
        else:
            self.heard_row.pack_start(ui.text(L("Waiting for audio…"), 13, "secondary", wrap=False), False, False, 0)
        # Continue stays grey until sound arrives, but still works (a quiet machine).
        self.audio_next.pack_start(self._primary(L("Continue"), lambda: self.go(SAMPLE), enabled=True), False, False, 0)
        if not heard:
            ui.classes(self.audio_next.get_children()[0], "waiting")
        self.heard_row.show_all()
        self.audio_next.show_all()

    # 3. Sample

    def _sample_step(self) -> None:
        self._title(L("Try a meeting"), L("A 9-second meeting in English. Subtitles appear as they talk."))
        self.stage = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
        self.stage.set_valign(Gtk.Align.END)
        stage = ui.panel(ui.pad(self.stage, 16), "samplestage")
        stage.set_size_request(-1, 184)
        self.page.pack_start(ui.gap(stage, 18), False, False, 0)
        s = self.app.settings

        def set_target(v):
            s.target = v
            s.save()
            self.app.settings_changed()
        self.heard_value = ui.text("", 13, "ink", bold=True, wrap=False, ellipsize=False)
        combos = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12, homogeneous=True)
        for label, control in ((L("Hearing"), self.heard_value), (L("Translate to"), choice(target_options(), s.target, set_target))):
            r = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            r.pack_start(ui.text(label, 13, "secondary", wrap=False), False, False, 0)
            control.set_valign(Gtk.Align.CENTER)
            r.pack_end(control, False, False, 0)
            card = ui.panel(ui.pad(r, 0, 14), "midcard")
            card.set_size_request(-1, 44)
            r.set_valign(Gtk.Align.CENTER)
            combos.pack_start(card, True, True, 0)
        self.page.pack_start(ui.gap(combos, 14), False, False, 0)
        teaser = ui.text(L("In meetings, the notes update along with the subtitles."), 14, "ink", bold=True, wrap=False)
        self.page.pack_start(ui.gap(ui.panel(ui.pad(teaser, 12, 18), "midcard"), 14), False, False, 0)
        self._back()
        self.footer.pack_start(Gtk.Box(), True, True, 0)
        self.sample_buttons = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=16)
        self.footer.pack_end(self.sample_buttons, False, False, 0)
        self._fill_sample()

    def _fill_sample(self) -> None:
        if self.step != SAMPLE or not hasattr(self, "stage"):
            return
        listen = self.app.listen
        s = self.app.store.get(listen.session_id) if listen.session_id else None
        line = s.lines[-1] if s and s.lines else None
        playing = listen.listening and listen.source_kind == "file"
        ui.clear(self.stage)
        if line is not None:
            if line.dst and line.dst != line.shown:
                src = ui.text(line.shown, 12, "stage-dim", width_chars=60, lang=line.srcLang)
                src.set_justify(Gtk.Justification.CENTER)
                src.set_xalign(0.5)
                self.stage.pack_start(src, False, False, 0)
            dst = ui.text(line.dst or line.shown, 17, "stage-ink", bold=True, width_chars=50, lang=line.dstLang)
            dst.set_justify(Gtk.Justification.CENTER)
            dst.set_xalign(0.5)
            self.stage.pack_start(dst, False, False, 0)
        elif playing:
            t = ui.text(L("Recognizing…"), 14, "stage-dim", wrap=False)
            t.set_xalign(0.5)
            self.stage.pack_start(t, False, False, 0)
        else:
            play = ui.button(L("Play sample"), self._play, "pillkeep bigplay", "media-playback-start-symbolic")
            play.set_halign(Gtk.Align.CENTER)
            self.stage.set_valign(Gtk.Align.CENTER)
            self.stage.pack_start(play, False, False, 0)
        if line is not None or playing:
            self.stage.set_valign(Gtk.Align.END)
        self.stage.show_all()
        from .records_window import lang_name
        ui.retext(self.heard_value, LF("Auto · %@", lang_name(line.srcLang)) if line is not None else L("Auto-detect"))
        ui.clear(self.sample_buttons)
        self.sample_buttons.pack_start(self._primary(L("Continue"), lambda: self.go(SPEAK)), False, False, 0)
        self.sample_buttons.show_all()

    def _play(self) -> None:
        self.app.play_sample()
        if self.app.listen.listening:
            self.app.setup_step_done("sampleSeen")
        self._fill_sample()

    # 4. Interpreting

    def _speak_step(self) -> None:
        app = self.app
        on = self.speak_setup if self.speak_setup is not None else app.settings.speakEnabled
        lang = dict((c, n) for n, c in TARGETS).get(app.settings.speak_from_code, app.settings.speak_from_code)
        head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=24)
        texts = ui.vbox(8, ui.text(L("Speaking another language in online meetings?"), 26, "heading", bold=True, width_chars=24),
                        ui.text(LF("Click “Start speaking” or press the shortcut and speak %@; people online hear it translated.", lang), 14, "secondary", width_chars=50))
        head.pack_start(texts, True, True, 0)
        if on:
            head.pack_end(self._keycaps(), False, False, 0)
        self.page.pack_start(ui.gap(head, 24), False, False, 0)
        if not on:
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14, homogeneous=True)
            for title, detail, action in ((L("Yes, set it up"), L("About a minute; adds a “Dragonfly Microphone”, no driver to install"), self._speak_yes),
                                          (L("Not now"), L("Turn it on later in Settings › Interpreting"), lambda: self.go(DONE))):
                b = Gtk.Button()
                b.add(ui.pad(ui.vbox(8, ui.text(title, 16, "ink", bold=True, wrap=False), ui.text(detail, 13, "secondary", width_chars=30)), 22))
                ui.classes(b, "choicecard")
                b.connect("clicked", lambda _b, a=action: a())
                row.pack_start(b, True, True, 0)
            self.page.pack_start(ui.gap(row, 28), False, False, 0)
            self._back()
            return
        made = app.room.on
        mic_state = self._done_mark(L("Ready")) if made else ui.text(L("Couldn't set up the Dragonfly microphone"), 13, "warn", wrap=False)
        keys = gnome_shortcut("speak")
        if keys:
            key_state = self._done_mark(L("Added"))
        elif keys is None:
            key_state = ui.text(L("Bind it in the system keyboard settings"), 12, "secondary", wrap=False)
        else:
            key_state = ui.button(L("Add this shortcut"), self._add_shortcut, "outline midbtn")
        self._card(self._row(None, L("Dragonfly Microphone"), L("The translation reaches your meeting app through it; no driver needed"), mic_state),
                   self._row(None, L("Start / stop speaking shortcut"), L("Works from any window"), key_state), gap=22)
        tip = ui.text(L("In your meeting app, choose “Dragonfly Microphone” (or “Default”) as the microphone, and wear headphones: on speakers, their voice is taken for yours."),
                      13, "ink", width_chars=80)
        self.page.pack_start(ui.gap(ui.panel(ui.pad(tip, 12, 16), "endingstrip"), 14), False, False, 0)
        if self.speak_setup:
            self.footer.pack_start(ui.button(L("Not now"), self._speak_no, "quietbtn bigquiet"), False, False, 0)
        else:
            self._back()
        self.footer.pack_start(Gtk.Box(), True, True, 0)
        self.footer.pack_end(self._primary(L("Done"), lambda: self.go(DONE), arrow=False), False, False, 0)

    def _keycaps(self) -> Gtk.Widget:
        caps = ui.hbox(6)
        for k, w in (("Super", 72), ("\u21e7", 52), ("S", 52)):
            label = ui.text(k, 11, "secondary", wrap=False, ellipsize=False)
            label.set_valign(Gtk.Align.END)
            label.set_halign(Gtk.Align.START)
            cap = ui.panel(ui.pad(label, 6, 8, 7, 8), "keycap")
            cap.set_size_request(w, 52)
            caps.pack_start(cap, False, False, 0)
        hint = ui.text(L("Change it in Settings"), 11, "tertiary", wrap=False)
        hint.set_halign(Gtk.Align.END)
        box = ui.vbox(6, caps, hint)
        box.set_valign(Gtk.Align.START)
        return box

    def _speak_yes(self) -> None:
        self.speak_setup = True
        self.app.set_speak_enabled(True)
        self.render()

    def _speak_no(self) -> None:
        self.speak_setup = None
        self.app.set_speak_enabled(False)
        self.render()

    def _add_shortcut(self) -> None:
        from ..core.support import Paths
        set_gnome_shortcut("speak", self.app.launcher + (" --dev" if Paths.dev else "") + " --speak")
        self.render()

    # Closing

    def _done_step(self) -> None:
        tray = self.app.tray is not None
        self._title(L("All set. Dragonfly lives in the top bar") if tray else L("All set"),
                    L("Your meetings window opens next; after that, find it by the icon at the top right.") if tray
                    else L("Your meetings window opens next; click “Start listening” there in a meeting."))
        if tray:
            self.page.pack_start(ui.gap(self._top_bar(), 24), False, False, 0)
        tips = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12, homogeneous=True)
        speak_keys = gnome_shortcut("speak")
        items = [(L("Click it in a meeting") if tray else L("Click “Start listening” in a meeting"), L("Starts listening: subtitles and notes"))]
        if self.app.settings.speakEnabled:
            items.append((LF("Press %@ to speak", SHORTCUTS["speak"][2].replace(" + Shift + ", " \u21e7 ")) if speak_keys else L("Click the mic in the notes window to speak"),
                          L("They hear it translated")))
        items.append((L("Review afterwards"), L("Every meeting is kept in Meetings")))
        for title, sub in items:
            tips.pack_start(ui.panel(ui.pad(ui.vbox(4, ui.text(title, 14, "ink", bold=True, wrap=False),
                                                    ui.text(sub, 12, "tertiary", width_chars=22)), 16), "tipcard"), True, True, 0)
        self.page.pack_start(ui.gap(tips, 24), False, False, 0)
        if not tray:
            note = ui.text(L("No Dragonfly icon in the top bar? Install the AppIndicator extension to open Dragonfly from there."), 12, "secondary", wrap=False)
            self.page.pack_start(ui.gap(note, 18), False, False, 0)
        self.footer.pack_start(Gtk.Box(), True, True, 0)
        self.footer.pack_end(self._primary(L("Get Started"), lambda: self.go(DONE + 1), arrow=False), False, False, 0)

    def _top_bar(self) -> Gtk.Widget:
        """A slice of GNOME's top bar with Dragonfly's icon ringed: where to look once this window is gone."""
        bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=16)
        bar.set_size_request(-1, 32)
        act = ui.panel(ui.pad(ui.text(L("Activities"), 12, "topbar-ink", wrap=False, ellipsize=False), 2, 10), "topbar-pill")
        act.set_valign(Gtk.Align.CENTER)
        bar.pack_start(act, False, False, 0)
        from datetime import datetime
        clock = ui.text(datetime.now().strftime("%H:%M"), 12, "topbar-ink", bold=True, wrap=False, ellipsize=False)
        bar.set_center_widget(clock)
        for name in ("battery-full-symbolic", "audio-volume-high-symbolic", "network-wireless-signal-excellent-symbolic"):
            img = ui.icon(name, 14)
            ui.classes(img, "topbar-ink")
            bar.pack_end(img, False, False, 0)
        ring = ui.panel(self.app_logo(16), "topbar-ring")
        ring.set_size_request(26, 24)
        ring.get_child().set_halign(Gtk.Align.CENTER)
        ring.get_child().set_valign(Gtk.Align.CENTER)
        ring.set_valign(Gtk.Align.CENTER)
        bar.pack_end(ring, False, False, 0)
        top = ui.panel(ui.pad(bar, 0, 14), "topbar")
        arrow = ui.vbox(4, ui.icon("go-up-symbolic", 14), ui.text(L("This one"), 13, "link", bold=True, wrap=False, ellipsize=False))
        arrow.get_children()[0].get_style_context().add_class("link")
        arrow.set_halign(Gtk.Align.END)
        arrow.set_margin_end(96)
        arrow.set_margin_top(8)
        below = Gtk.Box()
        below.set_size_request(-1, 76)
        below.pack_end(arrow, False, False, 0)
        return ui.panel(ui.vbox(0, top, below), "bigcard", "clip")

    def _stop_test(self) -> None:
        if self.testing is not None:
            player, self.testing = self.testing, None
            player.terminate()
            threading.Thread(target=player.wait, daemon=True).start()  # reaped, not left a zombie

    def _stop_tap(self) -> None:
        self._stop_test()
        if self.meter is not None:
            GLib.source_remove(self.meter)
            self.meter = None
        if self.tap is not None:
            self.tap.on_samples = None
            self.tap.stop()
            self.tap = None
