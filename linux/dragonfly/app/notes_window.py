"""The window shown while listening: live notes (default) or the subtitle bar. It stays above other
windows and never takes focus, so the user keeps typing in their meeting app: an X11 window (the app
runs on XWayland under GNOME's Wayland session, see main.py) with the "above" state and an input
hint of false, which the window manager honours.

Linux has no way to keep one window out of screen sharing (the portal shares whatever is on screen),
so the footer always says Visible in screen shares. The notes panel follows the desktop's dark style;
the subtitle bar is always dark, to read over video."""
from __future__ import annotations

from datetime import datetime, timezone

from gi.repository import Gdk, GLib, Gtk, Pango

from ..core import notes as notesmod
from ..core import problem
from ..core import correction, live_fixes, roommic, speakers, transcript_search
from ..core.strings import L, LF
from ..core.support import Log, clock
from . import ui, x11


class NotesWindow(Gtk.Window):
    def __init__(self, app):
        super().__init__(type=Gtk.WindowType.TOPLEVEL)
        self.app = app
        self.set_title(L("Dragonfly"))
        self.set_decorated(False)
        self.set_keep_above(True)
        self.set_accept_focus(False)
        self.set_focus_on_map(False)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        # A notification-type window: Mutter keeps it in the top layer and doesn't move focus when
        # it's clicked (a utility window still blinks the meeting app out of focus for ~0.1 s).
        # The WM won't move such a window, so dragging is done here (_drag/_motion).
        self.set_type_hint(Gdk.WindowTypeHint.NOTIFICATION)
        self.set_wmclass("dragonfly", "Dragonfly")
        screen = self.get_screen()
        visual = screen.get_rgba_visual()
        if visual is not None and screen.is_composited():
            self.set_visual(visual)
            self.set_app_paintable(True)
        ui.classes(self, "notes-window")
        self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.BUTTON_RELEASE_MASK | Gdk.EventMask.BUTTON1_MOTION_MASK)
        self._grab = None
        self.connect("button-press-event", self._drag)
        self.connect("motion-notify-event", self._motion)
        self.connect("button-release-event", lambda *_: setattr(self, "_grab", None))
        self._bottom = None  # the subtitle bar's bottom edge: it grows upward as text wraps
        self.connect("configure-event", self._configured)
        self.connect("realize", lambda w: x11.never_take_focus(w.get_window()))
        # Mutter flags it as demanding attention once it's mapped (just after map-event).
        self.connect("map-event", lambda w, _e: GLib.timeout_add(200, lambda: x11.no_attention(w.get_window()) or False) and False)
        self.connect("delete-event", lambda *_: self.hide() or True)
        self._queued = False
        self._built = False
        self._timer = None
        # Notes / Transcript, the search in the transcript and side-by-side mode.
        self.tab = "notes"
        self.wide = False
        self.query = ""
        self.matches = []
        self.match_index = 0
        self._transcript_key = None
        self._keys = False  # taking the keyboard while the search is typed in
        self.connect("show", lambda *_: self._start_clock())
        self.connect("hide", lambda *_: self._stop_clock())
        self.render()
        self.place()

    @property
    def subtitles(self) -> bool:
        return self.app.settings.view == "subtitles"

    @property
    def dark(self) -> bool:
        return self.subtitles or ui.prefers_dark()

    # Moving and placing

    def _drag(self, _w, event):
        Log.d("notes window: click at %d,%d, active=%s" % (event.x, event.y, self.is_active()))
        if event.button == 1:
            x, y = self.get_position()
            self._grab = (event.x_root - x, event.y_root - y)
        return False

    def _motion(self, _w, event):
        if self._grab is not None:
            x, y = int(event.x_root - self._grab[0]), int(event.y_root - self._grab[1])
            self.move(x, y)
            if self._bottom is not None:
                self._bottom = y + self.get_size()[1]
        return False

    def _configured(self, _w, event):
        if self.subtitles and self._bottom is not None and self._grab is None and event.y + event.height != self._bottom:
            self.move(event.x, self._bottom - event.height)
        return False

    def place(self) -> None:
        """Notes at the top right, subtitles along the bottom, on the primary monitor's work area."""
        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        area = mon.get_workarea()
        if self.subtitles:
            w = min(860, area.width - 40)
            self.set_size_request(w, -1)
            self.resize(w, 1)
            self._bottom = area.y + area.height - 16
            self.move(area.x + (area.width - w) // 2, self._bottom - 120)
        else:
            h = min(680, area.height - 40)
            w = 820 if self.wide else 400
            self.set_size_request(w, 260)
            self.resize(w, h)
            self.move(area.x + area.width - w - 12, area.y + 12)

    def _start_clock(self):
        if self._timer is None:
            self._timer = GLib.timeout_add_seconds(1, self._tick)

    def _stop_clock(self):
        if self._timer is not None:
            GLib.source_remove(self._timer)
            self._timer = None

    def _tick(self):
        if self.app.listen.listening:
            self._fill_header()
            s = self.app.store.get(self.app.listen.session_id) if self.app.listen.session_id else None
            if s is not None and not s.lines:
                self._fill_live()  # before the first line the state follows the sound
            if self.footer_time is not None:
                self._fill_footer()
            self._fill_ending()
        return True

    def refresh(self) -> None:
        """Changes come from engine threads (via the controller): coalesce them into one render."""
        if self._queued:
            return
        self._queued = True

        def run():
            self._queued = False
            self.render()
            return False
        GLib.idle_add(run)

    # Layout

    def _build(self) -> None:
        self._built = True
        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.panel = ui.panel(outer, "panel")
        ui.pad(self.panel, 8)
        self.header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
        ui.pad(self.header, 8, 8, 4, 16)
        outer.pack_start(self.header, False, False, 0)
        # Room microphone toggle while listening: changed here, the same meeting goes on.
        self.source_row = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        self.source_row.set_no_show_all(True)
        if not self.subtitles:
            outer.pack_start(ui.pad(self.source_row, 0, 16, 4, 16), False, False, 0)
        self.live = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        self.body = None
        self.footer_time = None
        self.speakbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
        if self.subtitles:
            ui.pad(self.live, 0, 22, 16, 22)
            outer.pack_start(self.live, False, False, 0)
            # The wrapper is what hides: show_all() skips a no_show_all widget's own children.
            self.speakwrap = Gtk.Box()
            self.speakwrap.pack_start(ui.pad(self.speakbox, 0, 22, 14, 22), True, True, 0)
            outer.pack_start(self.speakwrap, False, False, 0)
        else:
            # Below the header: the ending strip (a meeting about to end by itself), the tabs, then
            # the notes and / or the transcript (side by side when wide).
            self.ending_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            self.ending_wrap = ui.pad(ui.panel(ui.pad(self.ending_box, 14), "endingstrip"), 2, 12, 8, 12)
            self.tabs = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0, homogeneous=True)
            ui.classes(self.tabs, "segmented", "big")
            self.tab_buttons = {}
            for value in ("notes", "transcript"):
                b = Gtk.ToggleButton()
                b.add(ui.text("", 13, "", wrap=False, ellipsize=False))
                b.set_can_focus(False)
                b.connect("toggled", self._tab_toggled, value)
                self.tab_buttons[value] = b
                self.tabs.pack_start(b, True, True, 0)
            self.tabs_wrap = ui.pad(self.tabs, 2, 16, 10, 16)
            outer.pack_start(self.tabs_wrap, False, False, 0)
            outer.pack_start(self.ending_wrap, False, False, 0)
            # This meeting's languages ("English -> Persian") and, opened from it, the card that
            # changes them; after the meeting, Rewrite in another language.
            self.lang_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            self.lang_wrap = ui.pad(self.lang_box, 0, 12, 8, 12)
            outer.pack_start(self.lang_wrap, False, False, 0)
            # Fixing misheard words: confirmation card above both tabs (the window opens on Notes,
            # where a card in the transcript would never be seen), and the last decision with Undo.
            self.fix_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            self.fix_wrap = ui.pad(self.fix_box, 0, 12, 8, 12)
            self.fix_wrap.set_no_show_all(True)
            outer.pack_start(self.fix_wrap, False, False, 0)
            self.columns = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0, homogeneous=True)
            self.scroll = Gtk.ScrolledWindow()
            self.scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
            self.body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
            ui.pad(self.body, 6, 18, 12, 18)
            self.scroll.add(self.body)
            self.columns.pack_start(self.scroll, True, True, 0)
            self.transcript_col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
            self.transcript_col.pack_start(self._search_row(), False, False, 0)
            self.tscroll = Gtk.ScrolledWindow()
            self.tscroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
            self.transcript = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
            ui.pad(self.transcript, 4, 18, 12, 18)
            self.tscroll.add(self.transcript)
            self._after_layout = None
            self.transcript.connect("size-allocate", self._laid_out)
            self.transcript_col.pack_start(self.tscroll, True, True, 0)
            self.columns.pack_start(self.transcript_col, True, True, 0)
            outer.pack_start(self.columns, True, True, 0)
            # What is being said, at the bottom as on the Mac: a dark card (a light one for states).
            # Only under the notes: the transcript shows what is said in place.
            ui.pad(self.live, 12, 16)
            self.live_box = ui.panel(self.live, "livebox")
            ui.pad(self.live_box, 6, 12, 0, 12)
            outer.pack_start(self.live_box, False, False, 0)
            for w in (self.ending_wrap, self.tabs_wrap, self.scroll, self.transcript_col, self.live_box, self.lang_wrap):
                w.set_no_show_all(True)
            speak_panel = ui.panel(ui.pad(self.speakbox, 10, 16), "speakbox")
            self.speakwrap = Gtk.Box()
            self.speakwrap.pack_start(ui.pad(speak_panel, 8, 12, 0, 12), True, True, 0)
            outer.pack_start(self.speakwrap, False, False, 0)
            footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
            ui.pad(footer, 9, 16)
            eye = ui.icon("view-reveal-symbolic", 12)
            ui.classes(eye, "secondary")
            footer.pack_start(eye, False, False, 0)
            footer.pack_start(ui.text(L("Visible in screen shares"), 11, "tertiary", wrap=False), False, False, 0)
            self.footer_time = ui.text("", 11, "tertiary", wrap=False)
            footer.pack_end(self.footer_time, False, False, 0)
            outer.pack_start(ui.panel(footer, "footer"), False, False, 0)
        self.add(self.panel)
        self.speakwrap.set_no_show_all(True)
        self.panel.show_all()
        if self.body is not None:
            for w in (self.ending_wrap, self.tabs_wrap, self.scroll, self.transcript_col, self.live_box):
                for c in w.get_children():
                    c.show_all()
            self.search_tools.hide()  # until there is a query
            self.connect("key-press-event", self._key)
            self.connect("focus-out-event", lambda *_: self._take_keys(False) or False)

    def render(self) -> None:
        if not self._built:
            self._build()
        ctx = self.panel.get_style_context()
        if self.dark or self.subtitles:  # the subtitle bar is dark, as on the Mac
            ctx.add_class("dark")
        else:
            ctx.remove_class("dark")
        self._fill_header()
        self._fill_live()
        self._fill_speak()
        if self.subtitles:
            # Back to the text's height when a shorter line follows a long one (the bottom stays put).
            self.resize(self.get_size()[0], 1)
        if self.body is not None:
            self._layout()
            self._fill_ending()
            self._fill_languages()
            self._fill_fix()
            adj = self.scroll.get_vadjustment()
            keep = adj.get_value()
            self._fill_body()
            self._fill_footer()
            GLib.idle_add(lambda: adj.set_value(keep) and False)
            self._fill_transcript()

    def _fill_header(self) -> None:
        h = self.header
        ui.clear(h)
        listen = self.app.listen
        session = self.app.store.get(listen.session_id) if listen.session_id else None
        h.pack_start(ui.breathing_dot() if listen.listening else ui.dot(False), False, False, 4)
        if listen.listening and session is not None:
            h.pack_start(ui.text(L("Listening"), 13, "ink", bold=True, wrap=False, ellipsize=False), False, False, 2)
            t = ui.text(clock((datetime.now(timezone.utc) - session.startedAt).total_seconds()), 13, "tertiary", wrap=False, ellipsize=False)
            h.pack_start(t, False, False, 0)
        else:
            h.pack_start(ui.text(L("Dragonfly"), 13, "ink", bold=True, wrap=False, ellipsize=False), False, False, 2)
        h.pack_end(ui.icon_button("window-close-symbolic", L("Hide notes (keep listening)") if not self.subtitles else L("Hide subtitle bar (keep listening)"),
                                  self.hide, focus=False), False, False, 0)
        if listen.listening:
            h.pack_end(ui.icon_button("media-playback-stop-symbolic", L("End"), self._ask_end, "stop", 14, focus=False), False, False, 0)
        else:
            h.pack_end(ui.icon_button("media-record-symbolic", L("Start listening"), self.app.toggle_listening, "stop", 14, focus=False), False, False, 0)
        if self.app.settings.speakEnabled:
            speaking = self.app.speak.active
            h.pack_end(ui.icon_button("audio-input-microphone-symbolic", L("Stop speaking") if speaking else L("Start speaking"),
                                      self.app.toggle_speaking, "stop" if speaking else "", focus=False), False, False, 0)
        if self.subtitles:
            h.pack_end(ui.icon_button("x-office-document-symbolic", L("Switch to live notes"), lambda: self.app.set_view("notes"), focus=False), False, False, 0)
        else:
            h.pack_end(ui.icon_button("media-view-subtitles-symbolic", L("Switch to subtitle bar"), lambda: self.app.set_view("subtitles"), focus=False), False, False, 0)
            h.pack_end(ui.icon_button("view-dual-symbolic", L("Narrow") if self.wide else L("Notes and Transcript Side by Side"),
                                      lambda: self.set_wide(not self.wide), "on" if self.wide else "", focus=False), False, False, 0)
        if self.subtitles and self.app.ending is not None:
            # The subtitle bar has no room for buttons: it says what will happen (the Mac's notice).
            p = self.app.ending
            note = ui.text(self.app.ending_title(p) + " · " + LF("ending in %lld s", self.app.ending_left(p)), 12, "accent", wrap=False)
            h.pack_start(note, False, False, 8)
        h.show_all()
        self._fill_source()

    def _fill_source(self) -> None:
        """Room microphone toggle under the header: what the mic does now, and the button that turns
        it on or off."""
        row = self.source_row
        ui.clear(row)
        listen = self.app.listen
        if not listen.listening or listen.source_kind == "file" or self.subtitles:
            row.hide()
            return
        on = self.app.mic_on
        line = ui.hbox(8, ui.text(L("People at the table are recorded too") if on else L("Off · PC audio only"), 12, "secondary", wrap=False))
        b = ui.button(L("Turn off mic") if on else L("Turn on mic"), lambda: self.app.set_mic(not on),
                      "outline" if on else "darkbtn", "audio-input-microphone-symbolic")
        b.set_can_focus(False)
        line.pack_end(b, False, False, 0)
        row.pack_start(line, False, False, 0)
        for c in row.get_children():
            c.show_all()
        row.show()  # show_all() skips a no_show_all widget itself

    # Notes / Transcript, side by side

    def _layout(self) -> None:
        """What shows below the header: both columns when wide, else the chosen tab; the live
        caption only under the notes."""
        session = self._session()
        heard = len(session.lines) if session else 0
        labels = {"notes": L("Notes"),
                  "transcript": LF("Transcript · %lld", heard) if self.app.notes.notes.is_empty and heard else L("Transcript")}
        self._setting_tab = True
        for value, b in self.tab_buttons.items():
            b.set_active(value == self.tab)
            ui.retext(b.get_child(), labels[value])
        self._setting_tab = False
        self.tabs_wrap.set_visible(not self.wide)
        self.scroll.set_visible(self.wide or self.tab == "notes")
        self.transcript_col.set_visible(self.wide or self.tab == "transcript")
        self.live_box.set_visible(not self.wide and self.tab == "notes")
        ctx = self.columns.get_style_context()
        (ctx.add_class if self.wide else ctx.remove_class)("wide")

    def _tab_toggled(self, button, value) -> None:
        if getattr(self, "_setting_tab", False):
            return
        if button.get_active():
            self.set_tab(value)
        elif value == self.tab:
            button.set_active(True)  # a segmented control: clicking the chosen tab keeps it

    def set_tab(self, tab: str) -> None:
        if tab not in ("notes", "transcript"):
            return
        self.tab = tab
        if tab == "notes":
            self._take_keys(False)
        self.render()

    def set_wide(self, wide: bool) -> None:
        self.wide = wide
        self._transcript_key = None
        x, y = self.get_position()
        w0 = self.get_size()[0]
        w = 820 if wide else 400
        self.set_size_request(w, 260)
        self.resize(w, self.get_size()[1])
        self.move(max(0, x + w0 - w), y)  # it grows to the left, keeping its right edge
        self.render()

    def _session(self):
        sid = self.app.listen.session_id
        return self.app.store.get(sid) if sid else None

    # The search in the transcript

    def _search_row(self) -> Gtk.Widget:
        self.search = Gtk.Entry()
        self.search.set_placeholder_text(L("Search Transcript"))
        self.search.set_icon_from_icon_name(Gtk.EntryIconPosition.PRIMARY, "system-search-symbolic")
        ui.classes(self.search, "search", "notes-search")
        self.search.connect("changed", self._searched)
        self.search.connect("activate", lambda *_: self.step(1))
        # The window never takes focus, so typing in here needs it for a moment (as the Mac makes its
        # panel key for a search): from the click until Esc, or until the pointer goes elsewhere.
        self.search.connect("button-press-event", lambda *_: self._take_keys(True) or False)
        self.count = ui.text("", 12, "tertiary", wrap=False, ellipsize=False)
        self.prev_b = ui.icon_button("go-up-symbolic", L("Previous"), lambda: self.step(-1), px=13, focus=False)
        self.next_b = ui.icon_button("go-down-symbolic", L("Next"), lambda: self.step(1), px=13, focus=False)
        self.clear_b = ui.icon_button("window-close-symbolic", L("Clear"), lambda: self.search.set_text(""), px=12, focus=False)
        self.search_tools = ui.hbox(2, self.count, self.prev_b, self.next_b, self.clear_b)
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        row.pack_start(self.search, True, True, 0)
        row.pack_start(self.search_tools, False, False, 0)
        return ui.pad(row, 0, 16, 10, 16)

    def _take_keys(self, on: bool) -> None:
        if on == self._keys or self.get_window() is None:
            return
        self._keys = on
        Log.d("notes window: %s the keyboard for the search" % ("takes" if on else "gives back"))
        self.set_accept_focus(on)
        if on:
            x11.take_focus(self.get_window())
            self.get_window().focus(Gtk.get_current_event_time())
            self.present_with_time(Gtk.get_current_event_time())
            self.search.grab_focus()
        else:
            x11.never_take_focus(self.get_window())

    def _key(self, _w, event) -> bool:
        name = Gdk.keyval_name(event.keyval)
        if name == "Escape":
            if self.search.get_text():
                self.search.set_text("")
            else:
                self._take_keys(False)
            return True
        if event.state & Gdk.ModifierType.CONTROL_MASK and name in ("f", "F"):
            self.set_tab("transcript")
            self._take_keys(True)
            return True
        return False

    def _searched(self, entry) -> None:
        self.query = entry.get_text()
        self.match_index = 0
        if self.query.strip() and not self.wide and self.tab != "transcript":
            self.set_tab("transcript")
            return
        self._fill_transcript(scroll=True)

    def step(self, d: int) -> None:
        if not self.matches:
            return
        self.match_index = (self.match_index + d) % len(self.matches)
        self._fill_transcript(scroll=True)

    def _terms(self) -> list:
        return transcript_search.terms(self.query, self.app.notes.notes.terms)

    def _fill_transcript(self, scroll: bool = False) -> None:
        if not self.transcript_col.get_visible():
            return
        session = self._session()
        lines = session.lines if session else []
        terms = self._terms()

        def hit(l):
            return transcript_search.line_matches(l, terms)
        self.matches = transcript_search.matches(lines, terms)
        if self.matches:
            self.match_index %= len(self.matches)
        current = self.matches[self.match_index] if self.matches else None
        voices = self.app.settings.speakerVoices and session is not None and session.sourceFile is None
        nums = speakers.numbers(lines) if voices else {}
        names = speakers.names(session) if voices else {}
        pending = self.app.listen.listening and self.app.listen.pending > 0
        topics = [(t.start, notesmod.shortened_title(t.title)) for t in self.app.notes.notes.topics]
        self._places = roommic.heard_both(lines)  # Computer & Room: each of their lines says where
        key = (self._places, len(lines), lines[-1].id if lines else None, (lines[-1].dst or "") if lines else "", tuple(terms), current,
               tuple(sorted(nums.items())), tuple(sorted(names.items())), pending, tuple(topics),
               # Fixing misheard words: any line's fixes changing redraws it.
               tuple((l.id, tuple((f.from_, f.to, f.ask, f.off, f.user) for f in l.fixes)) for l in lines if l.fixes))
        self._newest = lines[-1].id if lines and self.app.listen.listening else None
        self._fill_search_tools()
        if key == self._transcript_key and not scroll:
            return
        self._transcript_key = key
        box = self.transcript
        adj = self.tscroll.get_vadjustment()
        keep = adj.get_value()
        ui.clear(box)
        target = None
        if not lines:
            box.pack_start(ui.gap(ui.text(L("What's said will appear here"), 13, "tertiary"), 8), False, False, 0)
        nxt = 0
        for l in lines:
            while nxt < len(topics) and topics[nxt][0] <= l.t:
                box.pack_start(ui.text(clock(topics[nxt][0]) + " · " + topics[nxt][1], 11, "tertiary", bold=True, wrap=False), False, False, 0)
                nxt += 1
            row = self._line(l, nums, names, terms, l.id == current)
            if terms and not hit(l):
                row.set_opacity(0.45)
            if l.id == current:
                target = row
            box.pack_start(row, False, False, 0)
        if pending:
            live = ui.hbox(6, ui.text("•••", 11, "accent", wrap=False, ellipsize=False), ui.text(L("Recognizing…"), 11, "tertiary", wrap=False))
            box.pack_start(live, False, False, 0)
        box.show_all()
        # After the new rows are laid out: to the current match, to the newest line while listening
        # (it follows what's said), else where the reader was.
        if target is not None and scroll:
            def to_match():
                # PyGObject gives (x, y), or None when they share no toplevel.
                pos = target.translate_coordinates(box, 0, 0)
                if pos is not None:
                    adj.set_value(max(0, pos[1] - adj.get_page_size() / 3))
            self._after_layout = to_match
        elif not terms and self.app.listen.listening:
            self._after_layout = lambda: adj.set_value(adj.get_upper())
        elif target is None or not scroll:
            self._after_layout = lambda: adj.set_value(keep)

    def _laid_out(self, *_):
        fn, self._after_layout = self._after_layout, None
        if fn is not None:
            # Once now and once more when a column that just appeared (side by side) has its final height.
            GLib.idle_add(lambda: fn() and False)
            GLib.timeout_add(150, lambda: fn() and False)

    def _fill_search_tools(self) -> None:
        searching = bool(self.query.strip())
        self.search_tools.set_visible(searching)
        if searching:
            ui.retext(self.count, "%d / %d" % (self.match_index + 1, len(self.matches)) if self.matches else L("No results"))
            for b in (self.prev_b, self.next_b):
                b.set_sensitive(bool(self.matches))

    def _line(self, l, nums, names, terms, current) -> Gtk.Widget:
        row = ui.vbox(2)
        top = ui.hbox(8)
        if l.speaker == "me":
            top.pack_start(ui.me_tag(), False, False, 0)
        elif l.id in nums:
            n = nums[l.id]
            top.pack_start(ui.text(speakers.label(n, names), 11, "spk%d" % ((n - 1) % 4 + 1), bold=True, wrap=False, ellipsize=False), False, False, 0)
        if l.speaker != "me" and getattr(self, "_places", False):
            top.pack_start(ui.place_tag(l), False, False, 0)
        top.pack_start(ui.text(clock(l.t), 11, "tertiary", wrap=False, ellipsize=False), False, False, 0)
        row.pack_start(top, False, False, 0)
        distinct_dst = l.dst if (l.dst and l.dst != l.shown and l.dst != l.src) else None
        if distinct_dst:
            row.pack_start(ui.fixed(l, 12, "secondary", terms, current), False, False, 0)
            row.pack_start(ui.marked(distinct_dst, terms, 13, "ink", current, lang=l.dstLang), False, False, 0)
        else:
            row.pack_start(ui.fixed(l, 13, "ink", terms, current), False, False, 0)
        applied = [(l.id, f) for f in l.fixes or [] if f.applied and correction.apply([f], l.src)[1]]
        if not applied:
            return row
        # Fixing misheard words: pointing at the line shows what each fixed word was heard as, with
        # Revert. The newest line shows it open too: hover in a window that never takes focus is not
        # to be counted on.
        sid = self._session().id

        def revert(line_id, fix):
            self.app.fixes.revert(fix, line_id, sid)
        words = ui.gap(ui.fixed_words(applied, revert), 2)
        row.pack_start(words, False, False, 0)
        if l.id == getattr(self, "_newest", None):
            return row
        words.set_no_show_all(True)
        for c in words.get_children():  # ready, so show() alone reveals them
            c.show_all()
        hover = Gtk.EventBox()
        hover.add_events(Gdk.EventMask.ENTER_NOTIFY_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK)
        hover.add(row)
        hover.connect("enter-notify-event", lambda *_: words.show() or False)

        def left(_w, event):
            if event.detail != Gdk.NotifyType.INFERIOR:
                words.hide()
            return False
        hover.connect("leave-notify-event", left)
        return hover

    # Fixing misheard words

    def _fill_fix(self) -> None:
        """Confirmation card for an unfamiliar name: clicks only (the window never takes focus).
        Yes fixes every line waiting on it and adds it to the Word list; x asks again after the
        meeting. Then the last decision, with Undo."""
        session = self._session()
        fx = self.app.fixes
        a = fx.asking(session.id) if session is not None else None
        toast = fx.toast_text()
        key = (session.id if session else None, a[1].from_ if a else None, a[1].to if a else None, a[3] if a else 0,
               a[0].id if a else None, fx.toast if toast else None, fx.can_undo)  # the toast with its time
        if key == getattr(self, "_fix_key", None):
            return
        self._fix_key = key
        ui.clear(self.fix_box)
        if a is not None:
            self.fix_box.pack_start(self._fix_card(session.id, *a), False, False, 0)
        if toast:
            self.fix_box.pack_start(ui.fix_toast(fx, toast), False, False, 0)
            # Gone once its time is up.
            GLib.timeout_add(int(1000 * (live_fixes.TOAST_SECONDS + 0.2)), lambda: self.refresh() and False)
        self.fix_wrap.set_visible(a is not None or bool(toast))
        for c in self.fix_box.get_children():  # show_all() stops at a no_show_all box
            c.show_all()

    def _fix_card(self, sid, line, fix, _position, of) -> Gtk.Widget:
        from ..core.correction import label
        cf, ct = label(fix)
        fx = self.app.fixes
        head = ui.hbox(8)
        head.pack_start(ui.text(L("Is this fix right?"), 13, "ink", bold=True, wrap=False, ellipsize=False), False, False, 0)
        head.pack_start(ui.text(L("Applies to this meeting and future ones"), 12, "tertiary", wrap=False), True, True, 0)
        if of > 1:
            head.pack_end(ui.text("1 / %d" % of, 12, "tertiary", wrap=False, ellipsize=False), False, False, 0)
        what = Gtk.Label()
        what.set_xalign(0)
        what.set_markup('<span size="%d">%s <span foreground="#6B7080">→</span> <b>%s</b></span>'
                        % (14 * 768, ui.esc(cf), ui.esc(ct)))
        ui.classes(what, "ink")
        where = ui.text("%s · %s" % (clock(line.t), line.src), 11, "tertiary", wrap=False, lang=line.srcLang)
        left = ui.vbox(2, what, where)
        row = ui.hbox(8)
        row.pack_start(left, True, True, 0)
        row.pack_start(ui.soft_button(L("Yes"), lambda: fx.answer(fix, True, sid), dark=True), False, False, 0)
        row.pack_start(ui.soft_button(L("No"), lambda: fx.answer(fix, False, sid)), False, False, 0)
        row.pack_start(ui.icon_button("window-close-symbolic", L("Decide later"), lambda: fx.later(fix, sid), px=11, focus=False),
                       False, False, 0)
        return ui.panel(ui.pad(ui.vbox(8, head, row), 10, 12), "fixcard")

    # Ending by itself

    def _names(self) -> dict:
        from ..core.support import TARGETS
        return {code: name for name, code in TARGETS}

    def _fill_languages(self) -> None:
        """While live: "English -> French" (what they speak -> the notes' language), which opens this
        meeting's choice in place, not a popup (the window never takes focus). After the meeting: the
        notes once more in the other language, when the meeting wasn't in mine."""
        listen = self.app.listen
        names = self._names()
        name = lambda c: names.get(c, c)  # noqa: E731
        s = self._session()
        live = listen.listening and s is not None
        mine = self.app.settings.target_code
        heard = listen.meeting_language(s.id) if s is not None else None
        notes = self.app.notes
        other = None
        if not live and s is not None and s.lines and heard and heard != mine and notes.status != notesmod.UPDATING \
                and (notes.notes.is_empty or notes.notes.final):
            other = ("mine", mine) if listen.notes_choice(s.id) == "source" else ("source", heard)
        open_ = live and getattr(self, "lang_open", False)
        key = (live, open_, s.id if s else None, heard, listen.notes_choice(s.id) if s else None, mine, other)
        self.lang_wrap.set_visible(live or other is not None)
        if key == getattr(self, "_lang_key", None):
            return
        self._lang_key = key
        ui.clear(self.lang_box)
        if live:
            # 12 px grey and underlined, as on the Mac: a quiet way in, not a button.
            link = Gtk.Button()
            label = ui.text((name(heard) if heard else L("Auto")) + " → " + name(listen.notes_code(s.id)), 12, "secondary", wrap=False)
            label.set_markup(label.get_label().replace("<span ", '<span underline="single" ', 1))
            link.add(label)
            ui.classes(link, "quietbtn")
            link.set_relief(Gtk.ReliefStyle.NONE)
            link.connect("clicked", lambda *_: self._toggle_languages())
            link.set_tooltip_text(L("Languages for this meeting"))
            link.get_accessible().set_name(L("Languages for this meeting"))
            link.set_can_focus(False)
            link.set_halign(Gtk.Align.START)
            self.lang_box.pack_start(link, False, False, 0)
        if open_:
            card = ui.vbox(10)
            top = ui.hbox(8)
            top.pack_start(ui.text(L("Languages for this meeting"), 13, "ink", bold=True, wrap=False), True, True, 0)
            top.pack_end(ui.icon_button("window-close-symbolic", L("Hide"), self._toggle_languages, focus=False), False, False, 0)
            card.pack_start(top, False, False, 0)
            card.pack_start(ui.vbox(6, ui.text(L("They say"), 12, "secondary", bold=True, wrap=False),
                                    ui.text(name(heard) if heard else L("Not detected yet"), 13, "ink", wrap=False)), False, False, 0)
            seg = ui.segmented([("mine", name(mine)), ("source", LF("%@ (original)", name(heard)) if heard else L("Meeting's own"))],
                               listen.notes_choice(s.id), lambda v: listen.set_notes_language(v, meeting_only=True))
            for b in seg.get_children():
                b.set_can_focus(False)
            card.pack_start(ui.vbox(6, ui.text(L("Notes"), 12, "secondary", bold=True, wrap=False), seg,
                                    ui.text(L("Changing it rewrites the notes in the new language right away"), 12, "tertiary", width_chars=30)), False, False, 0)
            settings = ui.link(L("Open language settings"), lambda: (self._toggle_languages(), self.app.show_settings()))
            settings.set_can_focus(False)
            settings.set_halign(Gtk.Align.START)
            card.pack_start(settings, False, False, 0)
            self.lang_box.pack_start(ui.panel(ui.pad(card, 14), "notice"), False, False, 0)
        if other is not None:
            sid, choice = s.id, other[0]

            def again():
                listen.notes_for[sid] = choice
                notes.generate(sid)
                GLib.timeout_add(150, lambda: self.refresh() or False)
            label = name(other[1])
            b = ui.button(LF("Rewrite in %@", label), again, "outline")
            b.set_can_focus(False)
            b.set_halign(Gtk.Align.START)
            self.lang_box.pack_start(b, False, False, 0)
        # The box itself is no_show_all (it hides with the tabs), so show_all() on it does nothing.
        for c in self.lang_box.get_children():
            c.show_all()

    def _toggle_languages(self) -> None:
        self.lang_open = not getattr(self, "lang_open", False)
        self._fill_languages()

    def _ask_end(self) -> None:
        """End in the header: nothing said yet just stops; otherwise the question goes in the window,
        never a dialog, which would take the focus from the meeting."""
        if self.subtitles:
            self.app.request_stop()
        elif self.app.recorded() is None:
            self.app.toggle_listening()
        else:
            self.confirm_end = True
            self._fill_ending()

    def _end_answer(self, end: bool) -> None:
        self.confirm_end = False
        self._fill_ending()
        if end and self.app.listen.listening:
            self.app.stop_listening()

    def _fill_ending(self) -> None:
        """Auto-end strip: what will happen, and Keep Recording / End now; under it End this meeting?
        when End was pressed. No timeout on the question: a strip that went away under the pointer
        would let the click land on the notes."""
        if getattr(self, "ending_wrap", None) is None:
            return
        listening = self.app.listen.listening
        p = self.app.ending if listening else None
        rec = self.app.recorded() if listening and getattr(self, "confirm_end", False) else None
        if rec is None:
            self.confirm_end = False
        self.ending_wrap.set_visible(p is not None or rec is not None)
        if p is None and rec is None:
            self._ending_key = None
            return
        key = (repr(p.reason) if p is not None else None, rec is not None)
        if key != getattr(self, "_ending_key", None):
            self._ending_key = key
            ui.clear(self.ending_box)
            self._ending_detail = self._confirm_detail = None
            if p is not None:
                self._ending_detail = ui.text("", 12, "secondary", wrap=False)
                self.ending_box.pack_start(ui.vbox(3, ui.text(self.app.ending_title(p), 14, "ink", bold=True, width_chars=30),
                                                   self._ending_detail), False, False, 0)
                keep = ui.button(L("Keep Recording"), self.app.keep_recording, "darkbtn")
                now = ui.button(L("End now"), self.app.toggle_listening, "outline")
                for b in (keep, now):
                    b.set_can_focus(False)
                self.ending_box.pack_start(ui.hbox(8, keep, now), False, False, 0)
            if rec is not None:
                self._confirm_detail = ui.text("", 12, "secondary", width_chars=30)
                self.ending_box.pack_start(ui.vbox(3, ui.text(L("End this meeting?"), 14, "ink", bold=True, width_chars=30),
                                                   self._confirm_detail), False, False, 0)
                keep = ui.button(L("Keep Recording"), lambda: self._end_answer(False), "outline")
                end = ui.button(L("End Meeting"), lambda: self._end_answer(True), "darkbtn")
                for b in (keep, end):
                    b.set_can_focus(False)
                self.ending_box.pack_start(ui.hbox(8, keep, end), False, False, 0)
            self.ending_box.show_all()
        if self._ending_detail is not None:
            ui.retext(self._ending_detail, LF("Ending in %lld s and writing up the notes", self.app.ending_left(p)))
        if self._confirm_detail is not None:
            ui.retext(self._confirm_detail, LF("Recorded %@ · %lld lines. Ending stops listening and writes the full notes.", clock(rec[0]), rec[1]))

    def _state_card(self, box, icon_name, tone, title, body, action=None, on_action=None) -> None:
        self._state_shown = True  # a state (waiting, no network…) sits on a light card, not the dark caption
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        row.pack_start(ui.icon_tile(icon_name, 34, 16, tone), False, False, 0)
        texts = ui.vbox(1)
        if title:
            texts.pack_start(ui.text(title, 13, "ink", bold=True, wrap=False), False, False, 0)
        texts.pack_start(ui.text(body, 12, "secondary", width_chars=30), False, False, 0)
        texts.set_valign(Gtk.Align.CENTER)
        row.pack_start(texts, True, True, 0)
        if action:
            b = ui.button(action, on_action, "outline")
            b.set_valign(Gtk.Align.CENTER)
            b.set_can_focus(False)
            row.pack_end(b, False, False, 0)
        box.pack_start(row, False, False, 0)

    def _reason(self) -> str | None:
        ai = self.app.ai
        return ai.check_result.reason if ai.has_key else None

    def shows_problem(self, reason) -> bool:
        """Whether this window, as it is laid out, says what's wrong (then no notification): the
        subtitle bar and the live card only what stops hearing; the notes column the rest."""
        if not problem.blocking(reason) and reason not in ("unreachable", "blocked"):
            return True
        if self.subtitles or getattr(self, "body", None) is None:
            return problem.stops_hearing(reason) or reason in ("unreachable", "blocked")
        return self.wide or self.tab == "notes"

    def _fill_live(self) -> None:
        box = self.live
        ui.clear(box)
        listen = self.app.listen
        session = self.app.store.get(listen.session_id) if listen.session_id else None
        # What they said: my own sentences show in the Interpreting strip below, not twice.
        theirs = [l for l in session.lines if l.speaker != "me"] if session else []
        line = theirs[-1] if theirs else None
        kind = listen.problem_kind
        self._state_shown = False
        if kind == "source":
            # Saved only if something was heard before the audio service went away.
            body = L("Audio disconnected, meeting saved") if session is not None and session.lines else L("Couldn't start listening")
            self._state_card(box, "audio-volume-muted-symbolic", "warn", listen.problem or L("System audio interrupted"), body, L("Start listening"),
                             self.app.toggle_listening)
        elif kind == "network" and (line is None or listen.listening):
            service = self.app.ai.service_label
            self._state_card(box, "network-offline-symbolic", "warn", LF("Can't connect to %@", service),
                             L("Check your network. Will resume automatically; audio while offline is lost"))
        elif kind == "key":
            self._state_card(box, "dialog-password-symbolic", "warn", listen.problem or L("Invalid API key"),
                             L("Change it in Settings › AI Service"), L("Settings"), lambda: self.app.show_settings(ai=True))
        elif problem.stops_hearing(self._reason()) and kind not in ("network", "busy"):
            # Nothing is heard until it's fixed (no credit, a bad address...): said where the subtitles
            # would be, with the way to fix it, not "Waiting for speech".
            from .aicheck_view import blocking, blocking_detail
            self._state_card(box, "dialog-warning-symbolic", "warn", blocking(self.app), blocking_detail(self.app),
                             L("Settings"), lambda: self.app.show_settings(ai=True))
        elif line is None:
            if listen.listening:
                hearing = listen.pending > 0 or listen.level >= 0.01
                room = listen.source_kind == "room"
                # Busy or erring before anything was heard: said here, or it reads as a quiet meeting.
                # In the wrapping line, not the one-line title, which would cut it off.
                trouble = listen.problem if kind == "busy" else None
                self._state_card(box, "audio-input-microphone-symbolic" if room else "audio-speakers-symbolic", "grey",
                                 L("Recognizing…") if hearing else L("Waiting for speech"),
                                 trouble or (L("Listening to the room through the microphone. Subtitles appear about 3 s after someone speaks") if room
                                             else L("Listening to computer audio. Subtitles appear ~3s after sound starts")))
            else:
                self._state_card(box, "audio-speakers-symbolic", "grey", None,
                                 L("Click \"Start listening\" to turn computer audio into bilingual subtitles and notes"))
        else:
            big = 22 if self.subtitles else 15
            # Speaker identification: who said it, once voices are told apart ("Speaker 2", or the name given).
            if self.app.settings.speakerVoices and session is not None and session.sourceFile is None:
                nums = speakers.numbers(session.lines)
                if line.id in nums:
                    n = nums[line.id]
                    box.pack_start(ui.text(speakers.label(n, speakers.names(session)), 11, "spk%d" % ((n - 1) % 4 + 1),
                                           bold=True, wrap=False), False, False, 0)
            distinct_dst = line.dst if (line.dst and line.dst != line.shown and line.dst != line.src) else None
            if distinct_dst:
                src = ui.fixed(line, 13 if self.subtitles else 12, "secondary")
                if self.subtitles:
                    src.set_line_wrap(False)
                    src.set_ellipsize(Pango.EllipsizeMode.END)
                box.pack_start(src, False, False, 0)
            box.pack_start(ui.text(distinct_dst or line.shown, big, "ink", bold=True, width_chars=60 if self.subtitles else 30,
                                   lang=line.dstLang if distinct_dst else line.srcLang), False, False, 0)
            if not self.subtitles and (listen.pending > 0 or kind == "busy"):
                foot = ui.hbox(6)
                foot.pack_start(ui.text("•••", 11, "accent", wrap=False, ellipsize=False), False, False, 0)
                foot.pack_start(ui.text(listen.problem if kind == "busy" else L("Recognizing…"), 11, "secondary", wrap=False), False, False, 0)
                box.pack_start(ui.gap(foot, 6), False, False, 0)
        if getattr(self, "live_box", None) is not None:
            ctx = self.live_box.get_style_context()
            (ctx.add_class if self._state_shown else ctx.remove_class)("light")
        box.show_all()

    def _fill_speak(self) -> None:
        """Interpreting: where my sentence is (hearing -> translating -> speaking), what I said and
        what they hear."""
        box = self.speakbox
        sp = self.app.speak
        show = self.app.settings.speakEnabled and (sp.active or sp.last is not None or sp.problem is not None)
        ui.clear(box)
        self.speakwrap.set_visible(show)
        if not show:
            return
        from ..core.support import TARGETS
        names = {c: n for n, c in TARGETS}
        stage = {"hearing": L("Interpreting · you're speaking…  ").rstrip(), "interpreting": L("Interpreting · translating…  ").rstrip(),
                 "speaking": L("Interpreted") + " · " + L("Speaking") + " · " + names.get(sp.target, sp.target)}.get(sp.stage, L("Interpreting"))
        top = ui.hbox(8)
        mic = ui.icon("audio-input-microphone-symbolic", 14)
        ui.classes(mic, "accent" if sp.active else "secondary")
        top.pack_start(mic, False, False, 0)
        top.pack_start(ui.text(stage if sp.active else L("Interpreting"), 11, "secondary", bold=True, wrap=False), False, False, 0)
        box.pack_start(top, False, False, 0)
        if sp.last:
            original, translation = sp.last
            if not self.subtitles:
                box.pack_start(ui.text(LF("You said: %@", original), 11, "secondary", width_chars=34, lang=sp.source), False, False, 0)
            box.pack_start(ui.text(LF("People online hear: %@", translation), 13 if not self.subtitles else 15, "ink", bold=True,
                                   width_chars=34 if not self.subtitles else 70, lang=sp.target), False, False, 0)
        if sp.problem:
            box.pack_start(ui.text(sp.problem, 11, "warn", width_chars=34), False, False, 0)
        for child in self.speakwrap.get_children():
            child.show_all()

    def _fill_footer(self) -> None:
        n = self.app.notes.notes
        when = n.updatedAt if not n.is_empty else None
        if when is None:
            ui.retext(self.footer_time, "")
            return
        ago = max(0, int((datetime.now(timezone.utc) - when).total_seconds()))
        ui.retext(self.footer_time, L("Updated just now") if ago < 10 else LF("Updated %lld s ago", ago) if ago < 60 else LF("Updated %lld min ago", ago // 60))

    def _banner(self, body, engine) -> None:
        """Why the notes stopped, above them, notes or not (the Mac's banner): one status line for a
        dead key, a busy or unreachable service, or a round that failed; each says what waits and
        what still works."""
        s = self._session()
        covered = engine.notes.covered
        last = s.lines[covered - 1].t if s is not None and 0 < covered <= len(s.lines) else 0.0
        reason = self._reason()
        ai = self.app.ai
        # Who the line names: a custom service by its address, which says more than "this service".
        name = ai.service_label
        # All but the key are about a round of the meeting going on now: a record opened later has none.
        live = self.app.listen.listening
        status = engine.status
        action = on_action = None
        if status == notesmod.INVALID_KEY:
            tone = "needsyou"
            text = LF("Key no longer works · notes stopped at %@", clock(last)) if last > 0 else L("Key no longer works · notes wait for a new key")
            action, on_action = L("Change Key"), lambda: self.app.show_settings(ai=True)
        elif problem.blocking(reason) and (reason in problem.NOTES_ONLY or not self.live_box.get_visible()):
            # Only the user can fix it (the live card says it too, when it shows): what, and Settings.
            from .aicheck_view import blocking, blocking_detail
            row = ui.hbox(10)
            row.pack_start(ui.vbox(2, ui.text(blocking(self.app), 12, "ink", bold=True, width_chars=24),
                                   ui.text(blocking_detail(self.app), 12, "secondary", width_chars=24)), True, True, 0)
            b = ui.button(L("Settings"), lambda: self.app.show_settings(ai=True), "darkbtn")
            b.set_can_focus(False)
            b.set_valign(Gtk.Align.CENTER)
            row.pack_end(b, False, False, 0)
            body.pack_start(ui.pad(ui.panel(ui.pad(row, 12), "notice", "error"), 0, 0, 10, 0), False, False, 0)
            return
        elif live and self.app.translator.google_off and self.app.translator.sentences_untranslated:
            # Custom-only mode, and the service didn't translate the last sentence: it picks up by itself.
            notes_wait = status in (notesmod.UNREACHABLE, notesmod.UPDATING) and ai.check_result.reason in ("unreachable", "blocked")
            tone = "waiting"
            text = LF("Translation and notes wait for %@ · subtitles show the original for now", name) if notes_wait else LF("Translation waits for %@ · subtitles show the original for now", name)
        elif status == notesmod.RATE_LIMITED and live:
            # A 429 holds hearing at the start gate and its retries wait it out: subtitles come late
            # for a moment, not lost; the live card says so if hearing itself stays busy.
            tone, text = "waiting", LF("%@ is busy · notes catch up later, subtitles carry on", name)
        elif status in (notesmod.UNREACHABLE, notesmod.UPDATING) and live and ai.check_result.reason in ("unreachable", "blocked"):
            # The network or the proxy, not the notes: it picks up by itself.
            tone, text = "waiting", LF("Subtitles and notes wait for %@ · they resume once it's back", name)
        elif status == notesmod.FAILED and live:
            tone, text = "info", L("This round of notes didn't work · the next one catches up")
        else:
            return
        body.pack_start(ui.pad(ui.status_line(tone, text, action, on_action), 0, 0, 10, 0), False, False, 0)

    def _listening_view(self) -> Gtk.Widget:
        """NotesListeningView: one quiet status row, then the notes' own shape waiting to be filled, so
        the first version lands where the reader is already looking."""
        view = ui.vbox(22)
        row = ui.hbox(12, ui.sound_bars())
        row.pack_start(ui.text(L("First notes about 30 s after someone speaks"), 13, "ink", width_chars=20), True, True, 0)
        self._heard = ui.text("", 12, "tertiary", wrap=False, ellipsize=False)
        self._heard.set_no_show_all(True)
        self._heard.set_valign(Gtk.Align.CENTER)
        row.pack_end(self._heard, False, False, 0)
        view.pack_start(ui.panel(ui.pad(row, 12, 14), "listenrow"), False, False, 0)
        summary = ui.vbox(10, ui.text(L("Summary"), 15, "ghost", bold=True, wrap=False))
        for f in (0.94, 0.8, 0.56):
            summary.pack_start(ui.skeleton(f, 10), False, False, 0)
        view.pack_start(summary, False, False, 0)
        topics = ui.vbox(12, ui.text(L("Topics"), 15, "ghost", bold=True, wrap=False))
        for time, lines, opacity in (("00:00", (0.52, 0.88, 0.7), 1.0), ("--:--", (0.4, 0.76), 0.6)):
            bars = ui.vbox(8)
            for i, f in enumerate(lines):
                bars.pack_start(ui.skeleton(f, 11 if i == 0 else 8), False, False, 0)
            slot = ui.hbox(12, ui.text(time, 12, "ghost", wrap=False, ellipsize=False))
            slot.get_children()[0].set_valign(Gtk.Align.START)
            slot.pack_start(bars, True, True, 0)
            card = ui.panel(ui.pad(slot, 14), "slot")
            card.set_opacity(opacity)
            topics.pack_start(card, False, False, 0)
        view.pack_start(topics, False, False, 0)
        # Wraps: the English chips don't fit one line in the narrow window.
        flow = ui.Wrap(6)
        flow.add(ui.pad(ui.text(L("You'll get"), 12, "tertiary", wrap=False, ellipsize=False), 4, 0))
        for t in (L("Conclusions"), L("To-dos"), L("Names and terms"), L("Fishbone")):
            flow.add(ui.panel(ui.pad(ui.text(t, 12, "secondary", wrap=False, ellipsize=False), 4, 10), "pill"))
        view.pack_start(ui.gap(flow, 4), False, False, 0)
        return view

    def _fill_body(self) -> None:
        body = self.body
        engine = self.app.notes
        n = engine.notes
        listening = self.app.listen.listening
        # The Mac's notesPane: notes; else the key; else a request actually out; else, while listening,
        # the placeholder, which stays up after lines arrive until that first request goes out.
        session = self._session()
        generating = engine.status == notesmod.UPDATING and (session is None or engine.working_id == session.id)
        placeholder = n.is_empty and listening and not generating and engine.status not in (notesmod.NO_KEY, notesmod.INVALID_KEY)
        # Kept across rebuilds (one per heard line) so its CSS animations don't start over.
        keep = getattr(self, "_listening", None) if placeholder else None
        for c in body.get_children():
            if c is not keep:
                body.remove(c)
                c.destroy()
        self._listening = keep
        self._banner(body, engine)
        if placeholder:
            if keep is None:
                self._listening = self._listening_view()
                body.pack_start(self._listening, False, False, 0)
            else:
                body.reorder_child(keep, -1)  # below the banner
            heard = len(session.lines) if session is not None else 0
            ui.retext(self._heard, LF("Heard %lld lines", heard) if heard else "")
            self._heard.set_visible(heard > 0)
            body.show_all()
            return
        if n.is_empty:
            hint = {notesmod.NO_KEY: L("Notes need an API key"),
                    notesmod.UPDATING: L("Writing notes…")}.get(engine.status, "")
            if engine.status in (notesmod.INVALID_KEY, notesmod.RATE_LIMITED, notesmod.FAILED, notesmod.UNREACHABLE):
                hint = ""  # the banner says it
            if hint:
                body.pack_start(ui.helper(hint), False, False, 0)
            body.show_all()
            return
        if not listening and generating:
            body.pack_start(ui.pad(ui.status_line("waiting", L("Writing full notes…")), 0, 0, 10, 0), False, False, 0)
        elif not listening and not n.final:
            action = L("Write Full Notes") if self.app.ai.has_key and session is not None else None
            on_action = (lambda sid=session.id: self.app.notes.generate(sid)) if action else None
            body.pack_start(ui.pad(ui.status_line("info", L("Meeting ended; draft notes saved"), action, on_action), 0, 0, 10, 0), False, False, 0)
        if n.title:
            body.pack_start(ui.text(n.title, 15, "heading", bold=True, width_chars=30), False, False, 0)
        if n.summary:
            body.pack_start(ui.gap(ui.text(n.summary, 13, "body", width_chars=30), 6), False, False, 0)
        for i, t in enumerate(n.topics):
            now = listening and i == len(n.topics) - 1
            row = ui.hbox(8, ui.chip(clock(t.start)))
            title_lbl = ui.text(notesmod.shortened_title(t.title), 13, "ink", bold=True, width_chars=24)
            if len(t.title) > notesmod.TOPIC_TITLE_LIMIT:
                title_lbl.set_tooltip_text(t.title)
            row.pack_start(title_lbl, True, True, 0)
            if now:
                badge = ui.panel(ui.pad(ui.text(L("Discussing"), 11, "", wrap=False, ellipsize=False), 1, 6), "badge")
                badge.set_valign(Gtk.Align.CENTER)
                row.pack_start(badge, False, False, 0)
            body.pack_start(ui.gap(row, 16), False, False, 0)
            for p in t.points:
                body.pack_start(ui.gap(ui.text(p, 13, "body", width_chars=30), 4), False, False, 0)
        for title, items in ((L("Conclusions"), [c.text for c in n.conclusions]),
                             (L("To-dos"), [t.with_owner for t in n.todos])):
            if not items:
                continue
            body.pack_start(ui.gap(ui.text(title, 11, "tertiary", bold=True), 16), False, False, 0)
            for it in items:
                body.pack_start(ui.gap(ui.text(("☐ " if title == L("To-dos") else "") + it, 13, "body", width_chars=30), 4), False, False, 0)
        if engine.status == notesmod.UPDATING and listening:
            body.pack_start(ui.gap(ui.helper(L("Writing notes…")), 14), False, False, 0)
        body.show_all()
