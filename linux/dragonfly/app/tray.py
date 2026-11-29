"""The tray icon (like a menu bar panel), through Ayatana AppIndicator: Ubuntu's top bar shows it
(the AppIndicator extension ships enabled), as do KDE, Xfce and most others. Ubuntu installs the C
library but not its GObject typelib, so it's called through ctypes with our own Gtk.Menu. Plain GNOME
has no tray; then there is none, and the records window's header bar carries Start listening instead."""
from __future__ import annotations

import ctypes
import ctypes.util
import os

from ..core.strings import L, LF
from ..core.support import Log


def _gpointer(obj) -> int:
    """The C pointer behind a PyGObject object (its __gpointer__ capsule)."""
    get = ctypes.pythonapi.PyCapsule_GetPointer
    get.restype = ctypes.c_void_p
    get.argtypes = [ctypes.py_object, ctypes.c_char_p]
    return get(obj.__gpointer__, None)


def make(app, icon: str | None):
    for name in ("ayatana-appindicator3", "appindicator3"):
        path = ctypes.util.find_library(name)
        if not path:
            continue
        try:
            return Tray(app, ctypes.CDLL(path), icon)
        except (OSError, AttributeError) as e:
            Log.d("tray: %s unusable (%s)" % (name, e))
    Log.d("tray: no AppIndicator, records window instead")
    return None


class Tray:
    CATEGORY_APPLICATION_STATUS = 0
    STATUS_ACTIVE = 1

    def __init__(self, app, lib, icon):
        from gi.repository import Gtk
        self.app = app
        self.Gtk = Gtk
        lib.app_indicator_new.restype = ctypes.c_void_p
        lib.app_indicator_new.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int]
        for f in ("app_indicator_set_status",):
            getattr(lib, f).argtypes = [ctypes.c_void_p, ctypes.c_int]
        lib.app_indicator_set_menu.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
        lib.app_indicator_set_title.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
        lib.app_indicator_set_label.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        lib.app_indicator_set_icon_full.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        self.lib = lib
        self.icon = icon or "dragonfly"
        self.badged = (False, None)
        # An absolute path works as the icon "name", so no icon theme install is needed.
        self.ind = lib.app_indicator_new(b"dragonfly", (icon or "dragonfly").encode(), self.CATEGORY_APPLICATION_STATUS)
        lib.app_indicator_set_status(self.ind, self.STATUS_ACTIVE)
        lib.app_indicator_set_title(self.ind, L("Dragonfly").encode())
        self.menu = None
        self.update()
        Log.d("tray: AppIndicator")

    def update(self) -> None:
        Gtk = self.Gtk
        listening = self.app.listen.listening
        menu = Gtk.Menu()

        def item(label, action, sensitive=True):
            i = Gtk.MenuItem(label=label)
            if action:
                i.connect("activate", lambda *_: action())
            i.set_sensitive(sensitive)
            menu.append(i)
            return i
        # The AI service when only the user can fix it: what's wrong, and a click opens
        # Settings › AI Service. One that stays until the user changes something also puts
        # the dot on the icon (below).
        from .aicheck_view import blocking, strip_words
        broken = strip_words(self.app)
        if broken:
            item("\u26a0 " + broken[0].rstrip(".") + " · " + L("Settings"), lambda: self.app.show_settings(ai=True))
            menu.append(Gtk.SeparatorMenuItem())
        # A new version, with the accent dot; greyed while it downloads.
        upd = self.app.updates.menu_label()
        if upd:
            item("\u25cf " + upd, self.app.updates.install, sensitive=self.app.updates.progress is None
                 and not self.app.updates.after_meeting)
            menu.append(Gtk.SeparatorMenuItem())
        # A status header: what's happening, then the actions.
        self.status_item = item(self._status(), None, False)
        if listening:
            self.detail_item = item(self._detail(), None, False)
        else:
            self.detail_item = None
        menu.append(Gtk.SeparatorMenuItem())
        item(L("End") if listening else L("Start listening"), self.app.request_stop)
        # Microphone: on mid-meeting, the room joins the same meeting.
        if self.app.listen.source_kind != "file" or not listening:
            mic = Gtk.CheckMenuItem.new_with_label(L("Microphone"))
            mic.set_active(self.app.mic_on)
            mic.connect("toggled", lambda w: self.app.set_mic(w.get_active()))
            menu.append(mic)
            menu.append(Gtk.SeparatorMenuItem())
        if self.app.settings.speakEnabled:
            item(L("Stop speaking") if self.app.speak.active else L("Start speaking"), self.app.toggle_speaking)
        item(L("Show Live Notes"), self.app.show_notes)
        item(L("Open meetings"), self.app.show_records)
        item(L("Settings…"), self.app.show_settings)
        menu.append(Gtk.SeparatorMenuItem())
        item(LF("Quit %@", L("Dragonfly")), self.app.quit)
        menu.show_all()
        menu.connect("show", lambda *_: self.app.updates.menu_opened())  # an hour-old check: check again
        self.lib.app_indicator_set_menu(self.ind, _gpointer(menu))
        self.menu = menu  # the indicator holds a ref too; keep ours so Python doesn't free it early
        self.lib.app_indicator_set_label(self.ind, (self._clock() if listening else "").encode(), b"")
        self._badge(self.app.updates.update, blocking(self.app))

    def _badge(self, update, problem) -> None:
        """A badge dot on the top-bar icon for something only the user can fix or a new version.
        The icon's description says which (tooltip; screen readers and the indicator read it)."""
        on = problem is not None or update is not None
        desc = L("Dragonfly") + (" · " + problem if problem else " · " + LF("Version %@ is available", update.version) if update else "")
        if (on, desc) == self.badged:
            return
        path = badged_icon(self.icon) if on else self.icon
        if path is None:
            path = self.icon
        self.lib.app_indicator_set_icon_full(self.ind, path.encode(), desc.encode())
        self.badged = (on, desc)
        Log.d("tray: badge=%s %s" % ("problem" if problem else "update" if update else "none", desc))

    def _clock(self) -> str:
        from datetime import datetime, timezone
        from ..core.support import clock
        s = self.app.store.get(self.app.listen.session_id) if self.app.listen.session_id else None
        return clock((datetime.now(timezone.utc) - s.startedAt).total_seconds()) if s else ""

    def _status(self) -> str:
        return (L("Listening") + " · " + self._clock()) if self.app.listen.listening else L("Dragonfly")

    def _detail(self) -> str:
        from ..core import session_store
        s = self.app.store.get(self.app.listen.session_id) if self.app.listen.session_id else None
        if s is None:
            return ""
        return LF("%@ · %lld lines", session_store.display_title(s), len(s.lines))

    def tick(self) -> None:
        """Once a second while listening: the clock in the top bar and the menu's header."""
        if not self.app.listen.listening:
            return
        self.status_item.set_label(self._status())
        if self.detail_item is not None:
            self.detail_item.set_label(self._detail())
        self.lib.app_indicator_set_label(self.ind, self._clock().encode(), b"")


def badged_icon(icon: str) -> str | None:
    """A copy of the app icon with the accent dot over its top right corner and a white ring around
    it, written once under the data folder. Handles SVG icons directly; for PNG icons (docs/icon.png),
    draws the dot using Cairo/GdkPixbuf when available, or falls back to the base icon."""
    if not icon or not os.path.isfile(icon):
        return None
    if icon.lower().endswith(".svg"):
        try:
            with open(icon, encoding="utf-8") as f:
                svg = f.read()
        except OSError:
            return None
        end = svg.rfind("</svg>")
        if end < 0 or 'viewBox="0 0 100 100"' not in svg:
            return icon
        dot = '<circle cx="80" cy="20" r="20" fill="#fff"/><circle cx="80" cy="20" r="13" fill="#E8552B"/>'
        from ..core.support import Paths
        out = os.path.join(Paths.data(), "tray-update.svg")
        try:
            os.makedirs(Paths.data(), exist_ok=True)
            with open(out, "w", encoding="utf-8") as f:
                f.write(svg[:end] + dot + svg[end:])
            return out
        except OSError:
            return icon
    # PNG icon (e.g. dragonfly.png from docs/icon.png)
    try:
        import math
        import cairo
        from gi.repository import Gdk, GdkPixbuf
        from ..core.support import Paths
        pix = GdkPixbuf.Pixbuf.new_from_file(icon)
        w, h = pix.get_width(), pix.get_height()
        surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, w, h)
        cr = cairo.Context(surf)
        Gdk.cairo_set_source_pixbuf(cr, pix, 0, 0)
        cr.paint()
        cx, cy = w * 0.80, h * 0.20
        r_ring = min(w, h) * 0.20
        r_dot = min(w, h) * 0.13
        cr.arc(cx, cy, r_ring, 0, 2 * math.pi)
        cr.set_source_rgb(1.0, 1.0, 1.0)
        cr.fill()
        cr.arc(cx, cy, r_dot, 0, 2 * math.pi)
        cr.set_source_rgb(0xE8 / 255.0, 0x55 / 255.0, 0x2B / 255.0)
        cr.fill()
        out = os.path.join(Paths.data(), "tray-update.png")
        os.makedirs(Paths.data(), exist_ok=True)
        surf.write_to_png(out)
        return out
    except Exception:  # noqa: BLE001
        return icon
