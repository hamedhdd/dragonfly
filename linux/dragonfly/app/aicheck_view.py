"""The AI service's check, step by step (AICheckView): Settings and Onboarding show the same list.
Every step that ran shows its result; the one that failed says why in one line and offers the one
thing that fixes it. Also the words the tray, the checklist and Start listening use."""
from __future__ import annotations

from gi.repository import Gtk

from ..core import aicheck
from ..core.providers import is_nearby
from ..core import strings
from ..core.strings import L, LF
from . import ui

ICONS = {aicheck.OK: ("object-select-symbolic", "ok"), aicheck.FAIL: ("window-close-symbolic", "fail"),
         aicheck.BUSY_STATE: ("dialog-warning-symbolic", "busy"), aicheck.RUNNING: ("content-loading-symbolic", "running"),
         aicheck.SKIPPED: ("list-remove-symbolic", "off"), aicheck.UNTESTED: ("list-remove-symbolic", "off")}


def recommended(app, kind: str) -> str | None:
    """The service's first recommended text or hear model, when it isn't the one in use."""
    return app.ai.recommended(kind)


def top_up_url(provider) -> str:
    return aicheck.TOP_UP if provider.id == "openrouter" else (provider.site or aicheck.TOP_UP)


def actions(app, change_key, recheck_in_step: bool = True) -> list:
    """(title, run) for the failed step: one primary fix, at most one other."""
    from .settings_window import open_uri
    ai = app.ai
    f = ai.check_result.failure
    if f is None:
        return []
    p = ai.provider
    reason = f[1]
    recheck = [(L("Check again"), app.recheck)] if recheck_in_step else []
    if reason in (aicheck.UNREACHABLE, aicheck.BLOCKED):
        # A proxy has nothing to do with a server on this computer or the local network.
        if reason == aicheck.UNREACHABLE and is_nearby(ai.service_host):
            return recheck
        return [(L("How to set up a proxy"), lambda: open_uri(aicheck.help_url(strings.language)))] + recheck
    if reason in (aicheck.INVALID_KEY, aicheck.MGMT_KEY, aicheck.API_DISABLED):
        out = [(L("Change Key"), change_key)]
        if p.site:
            out.append((LF("Open %@", p.name), lambda: open_uri(p.site)))
        return out
    if reason == aicheck.NO_CREDIT:
        return [(L("Add credits"), lambda: open_uri(top_up_url(p)))] + recheck
    if reason in (aicheck.NO_MODEL, aicheck.DEAF):
        kind = "text" if reason == aicheck.NO_MODEL else "hear"
        rec = recommended(app, kind)
        if rec is None:
            return [(L("Check again"), app.recheck)]
        return [(LF("Use recommended %@", rec), lambda: app.use_recommended(kind))]
    if reason == aicheck.SERVER_ERROR:
        return [(L("Check again"), app.recheck)]
    return []


def steps_widget(app, change_key, recheck_in_step: bool = True, width_chars: int = 46) -> Gtk.Widget:
    """The step list: a disc, the step's name and seconds; under the failed one, why, the proxy hint
    and its buttons (the first dark)."""
    ai = app.ai
    r = ai.check_result
    c = ai.config()
    host = ai.service_host
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    for i, step in enumerate(aicheck.STEPS):
        st = r[step]
        if i:
            sep = ui.panel(Gtk.Box(), "hair")
            sep.set_size_request(-1, 1)
            sep.set_margin_start(30)
            box.pack_start(sep, False, False, 0)
        icon_name, tone = ICONS[st.kind]
        img = ui.icon(icon_name, 11)
        img.set_halign(Gtk.Align.CENTER)
        img.set_valign(Gtk.Align.CENTER)
        disc = ui.panel(img, "stepdisc", tone)
        disc.set_size_request(20, 20)
        disc.set_valign(Gtk.Align.START)
        quiet = st.kind in (aicheck.SKIPPED, aicheck.UNTESTED)
        texts = ui.vbox(4, ui.text(aicheck.title(step, host), 13, "tertiary" if quiet else "ink", wrap=False))
        if st.kind == aicheck.OK and step in ("text", "hear"):
            texts.pack_start(ui.text(c.text_model if step == "text" else c.hear_model, 11, "tertiary", wrap=False), False, False, 0)
        if st.kind == aicheck.UNTESTED and r.passed:
            texts.pack_start(ui.text(L("Confirmed after the first meeting"), 11, "tertiary", wrap=False), False, False, 0)
        if st.kind in (aicheck.FAIL, aicheck.BUSY_STATE) and (st.kind == aicheck.BUSY_STATE or r.failure[0] == step):
            why = ai.message()
            if why:
                w = ui.text(why, 12, "stepwhy", width_chars=width_chars)
                if st.kind == aicheck.BUSY_STATE:
                    ui.classes(w, "busy")
                texts.pack_start(w, False, False, 0)
            line = r.proxy_line(ai.service_label, host)
            if line:
                texts.pack_start(ui.panel(ui.pad(ui.text(line, 12, "", width_chars=width_chars), 7, 10), "proxybox"), False, False, 0)
            acts = actions(app, change_key, recheck_in_step) if st.kind == aicheck.FAIL else []
            if acts:
                row = ui.hbox(8)
                for j, (title, run) in enumerate(acts):
                    row.pack_start(ui.button(title, run, "darkbtn" if j == 0 else "outline"), False, False, 0)
                texts.pack_start(ui.gap(row, 2), False, False, 0)
        row = ui.hbox(10, disc)
        row.pack_start(texts, True, True, 0)
        if st.kind == aicheck.OK and st.seconds is not None:
            secs = ui.text(LF("%@ s", "%.1f" % st.seconds), 11, "tertiary", wrap=False, ellipsize=False)
            secs.set_valign(Gtk.Align.START)
            row.pack_end(secs, False, False, 0)
        box.pack_start(ui.pad(row, 8, 0), False, False, 0)
    return box


def show_steps(r) -> bool:
    """The list shows while something is wrong or being checked; all passed folds into one line."""
    return r.running or r.failure is not None or r.busy or (r.at is not None and not r.passed)


def passed_line(app) -> str | None:
    """All passed, in one line: e.g. 'text 1.8 s · hearing 2.1 s', or 'Used in a meeting 12 min ago'
    when the newest evidence came from a meeting."""
    r = app.ai.check_result
    if not r.passed or r.busy:
        return None
    if r.passive and r.at is not None:
        return aicheck.relative(r.at)
    parts = []
    text, hear = r["text"], r["hear"]
    if text.kind == aicheck.OK and text.seconds is not None:
        parts.append(LF("text %@ s", "%.1f" % text.seconds))
    if hear.kind == aicheck.OK and hear.seconds is not None:
        parts.append(LF("hearing %@ s", "%.1f" % hear.seconds))
    return " · ".join(parts) or None


def strip_words(app):
    """(title, detail) for the tray's first item and the checklist: only failures the user must fix.
    On Linux the service hears too, so nothing goes on without it."""
    ai = app.ai
    r = ai.check_result
    if not ai.has_key or not r.needs_user:
        return None
    name = ai.service_label
    f = r.failure
    if f is None:
        return r.balance_line(name), L("Notes stop when it runs out")
    c = ai.config()
    from ..core import problem
    title = LF("Can't connect to %@", name) if f[1] in (aicheck.UNREACHABLE, aicheck.BLOCKED) else \
        problem.title(f[1], name, c.text_model, c.hear_model) or L("AI service settings need a change")
    return title, ai.message() or ""


def blocking(app) -> str | None:
    """What stops Dragonfly until the user changes something: the tray's dot and the notification.
    Not the network, a busy service or one that errs."""
    from ..core import problem
    ai = app.ai
    if not ai.has_key:
        return None
    c = ai.config()
    return problem.title(ai.check_result.reason, ai.service_label, c.text_model, c.hear_model)


def blocking_detail(app) -> str:
    """The line under blocking(): why, unless that only says the title again (low credit, can't hear
    audio, model not found), then where it's fixed."""
    why = app.ai.message() or ""
    return why if why and why != blocking(app) else L("Change it in Settings › AI Service")


def key_hint(app, key: str):
    """A pasted key that belongs elsewhere: (what it is, the service it fits or None), else None.
    A management key can't call models; another service's key goes there with one click."""
    owner = aicheck.owner(key)
    if owner is None:
        return None
    service, management = owner
    if management:
        return L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg."), None
    if service != app.settings.aiProvider:
        from ..core.providers import named
        return LF("This key is for %@.", named(service).name), service
    return None
