"""What the last look at the AI service found, step by step (matching AICheck.cs): can this computer
reach it, does it take the key, does the text model answer, does the hear model take audio. A failed
step stops the ones that need it, so the settings can say exactly where it broke and offer the one
thing that fixes it.

Most of the time the answer comes from real requests (hearing, notes, translation): every call
reports back here, so a meeting keeps the steps current without an extra request. A check runs only
when the service, a model or the key changes, at launch, on Recheck, and when the network changes
while the service was unreachable or blocked."""
from __future__ import annotations

import copy
import time
from dataclasses import dataclass

from .jsonfmt import arr, obj, parse_object, string
from .strings import L, LF

STEPS = ("reach", "key", "text", "hear")

UNREACHABLE, BLOCKED, BAD_ADDRESS, INVALID_KEY, API_DISABLED, MGMT_KEY, NO_CREDIT, NO_MODEL, NO_JSON, DEAF, BUSY, SERVER_ERROR = (
    "unreachable", "blocked", "badAddress", "invalidKey", "apiDisabled", "mgmtKey",
    "noCredit", "noModel", "noJSON", "deaf", "busy", "serverError")
REASONS = (UNREACHABLE, BLOCKED, BAD_ADDRESS, INVALID_KEY, API_DISABLED, MGMT_KEY,
           NO_CREDIT, NO_MODEL, NO_JSON, DEAF, BUSY, SERVER_ERROR)

RUNNING, OK, BUSY_STATE, FAIL, SKIPPED, UNTESTED = "running", "ok", "busy", "fail", "skipped", "untested"

# Below this many dollars left, OpenRouter's balance is worth a word.
LOW_BALANCE = 0.5
TOP_UP = "https://openrouter.ai/settings/credits"
# A custom service whose sentence takes this long often misses the 6 s a translation is given and
# falls back to Google.
SLOW_AFTER = 3.0


@dataclass(frozen=True)
class Speed:
    """A custom service: how long one real sentence took, and whether the model thought first."""
    seconds: float
    thinks: bool

    @property
    def slow(self) -> bool:
        return self.thinks or self.seconds >= SLOW_AFTER


@dataclass(frozen=True)
class State:
    kind: str = UNTESTED
    seconds: float | None = None   # ok: how long the request that proved it took (None: proved by another step's)
    reason: str | None = None      # fail
    code: int | None = None        # fail: the HTTP status, when there was one


def _needs(later: str, step: str) -> bool:
    """Whether a request to `later` must have got past `step`: the hear model's request proves the
    address and the key, not the text model, and the text model's says nothing about hearing."""
    if later == "hear":
        return step in ("reach", "key")
    return STEPS.index(step) < STEPS.index(later)


class AICheck:
    """The steps in order, when the newest result came in, whether it came from a real request
    (`passive`), the proxy hint after `unreachable`/`blocked`, and OpenRouter's balance. Replaced
    whole, never changed in place once shown: engine threads and the UI read it at the same time."""

    def __init__(self):
        self.steps = {s: State() for s in STEPS}
        self.at: float | None = None
        self.passive = False
        # proxy.hint: ("system",) a proxy is in use; ("dead", "host:port") it doesn't answer; ("pac",)
        # GNOME's is automatic; ("app", port) a proxy app listens but no proxy is set; ("none",).
        self.proxy: tuple | None = None
        self.balance: float | None = None
        # A custom service: the real sentence the check translated (Speed).
        self.translate: Speed | None = None
        # A custom service whose notes go to another model or server: how that one answered (a State:
        # running, ok or fail). None while notes use the translation model (then the steps say it
        # all). A notes failure doesn't stop translation: `failure` and `passed` stay about it.
        self.notes: State | None = None

    def copy(self) -> "AICheck":
        return copy.deepcopy(self)

    def __getitem__(self, step: str) -> State:
        return self.steps[step]

    def __setitem__(self, step: str, state: State) -> None:
        self.steps[step] = state

    @property
    def failure(self):
        """(step, reason, code) of the first step that failed, else None."""
        for s in STEPS:
            st = self.steps[s]
            if st.kind == FAIL:
                return s, st.reason, st.code
        return None

    @property
    def reason(self) -> str | None:
        f = self.failure
        return f[1] if f else None

    @property
    def running(self) -> bool:
        return any(st.kind == RUNNING for st in self.steps.values()) or (self.notes is not None and self.notes.kind == RUNNING)

    @property
    def notes_failed(self) -> bool:
        """Translation works but the notes' own model or server doesn't (a busy one fixes itself)."""
        return self.notes is not None and self.notes.kind == FAIL and self.notes.reason != BUSY

    @property
    def busy(self) -> bool:
        return any(st.kind == BUSY_STATE for st in self.steps.values())

    @property
    def passed(self) -> bool:
        """Every step passed (busy counts; a step nothing has tested yet does not block)."""
        return self.at is not None and self.failure is None and not self.running

    @property
    def slow(self) -> bool:
        """Text works but every sentence is slow (a thinking model): translations will fall back.
        The hear model is a job of its own here: one that isn't set yet or can't hear doesn't hide it."""
        f = self.failure
        return (f is None or f[0] == "hear") and self.translate is not None and self.translate.slow

    @property
    def low_balance(self) -> bool:
        return self.balance is not None and self.balance < LOW_BALANCE

    @property
    def needs_user(self) -> bool:
        """Something only the user can fix (a busy service, or one that errs, fixes itself)."""
        f = self.failure
        if f is None:
            return self.low_balance
        return f[1] not in (BUSY, SERVER_ERROR)

    @property
    def down(self) -> bool:
        """Nothing AI works: the service can't be reached, is blocked, or won't take the key. A hear
        model at an address of its own that can't be reached leaves the text model working."""
        f = self.failure
        return f is not None and f[0] != "hear" and f[1] in (
            UNREACHABLE, BLOCKED, BAD_ADDRESS, INVALID_KEY, API_DISABLED, MGMT_KEY, NO_CREDIT)

    def fail(self, step: str, reason: str, code: int | None = None, reached: bool = True) -> None:
        """`step` failed and the steps that need it were never reached. `reached`: a reply came back,
        so the steps it needs passed (False when nothing was sent, like a management key)."""
        for s in STEPS:
            if s == step:
                self.steps[s] = State(FAIL, reason=reason, code=code)
            elif _needs(s, step):
                self.steps[s] = State(SKIPPED)
            elif reached and _needs(step, s) and self.steps[s].kind != OK:
                self.steps[s] = State(OK)
        if reason not in (UNREACHABLE, BLOCKED):
            self.proxy = None

    def pass_up_to(self, step: str, seconds: float | None) -> None:
        """One request proved `step` and the steps it needs (a chat proves the address, the key and
        the text model). Clears what failed before; skipped steps whose prerequisites passed reopen."""
        for s in STEPS:
            if s == step:
                self.steps[s] = State(OK, seconds)
            elif _needs(step, s) and self.steps[s].kind != OK:
                self.steps[s] = State(OK)
        for s in STEPS:
            if self.steps[s].kind == SKIPPED and not any(_needs(s, n) and self.steps[n].kind == FAIL for n in STEPS):
                self.steps[s] = State(UNTESTED)
        self.proxy = None

    # Words

    def message(self, service: str, host: str, text_model: str, hear_model: str) -> str | None:
        """Why the failed step failed, in one sentence."""
        f = self.failure
        if f is None:
            return LF("%@ is busy right now; the key is fine. Meetings retry automatically.", service) if self.busy else None
        reason, code = f[1], f[2]
        return {
            UNREACHABLE: lambda: LF("This PC can't reach %@.", host),
            BLOCKED: lambda: LF("%@ blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.", service),
            BAD_ADDRESS: lambda: L("The address must use https; services on this PC or your local network can use http."),
            INVALID_KEY: lambda: LF("%@ says this key is invalid. It may be incomplete or deleted.", service),
            API_DISABLED: lambda: LF("%@ recognized this key, but Vertex AI API is disabled on its Google Cloud project. Enable Vertex AI API in Google Cloud Console, or use an AI Studio key or ParsPack AI Studio.", service),
            MGMT_KEY: lambda: L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg."),
            NO_CREDIT: lambda: LF("Your %@ balance has run out.", service),
            NO_MODEL: lambda: LF("%1$@ doesn't have the model %2$@.", service, text_model),
            NO_JSON: lambda: L("This service doesn't support JSON, so notes can't be written. Translation still works."),
            DEAF: lambda: LF("%@ can't hear audio.", hear_model or service),  # no hear model yet: the service
            BUSY: lambda: LF("%@ is busy right now; the key is fine. Meetings retry automatically.", service),
            SERVER_ERROR: lambda: LF("%@ has a temporary error (HTTP %lld). Try again shortly.", service, code or 0),
        }[reason]()

    def slow_line(self, google_off: bool = False) -> str | None:
        """Why translations are slow, and what to do (a custom service). Linux falls back to Google
        too (Translator.translate, 6 s); with custom-only mode (`google_off`) a sentence over 6 s is
        given up on instead."""
        if not self.slow:
            return None
        secs = "%.1f" % self.translate.seconds
        if google_off:
            if self.translate.thinks:
                return LF("This model thinks before answering: one sentence takes %@ s, and anything over 6 s isn't waited for. Turn thinking off on the server, or pick a model that doesn't think.", secs)
            return LF("One sentence takes %@ s, and anything over 6 s isn't waited for. A smaller model will be faster.", secs)
        if self.translate.thinks:
            return LF("This model thinks before answering: one sentence takes %@ s, and anything over 6 s falls back to Google. Turn thinking off on the server, or pick a model that doesn't think.", secs)
        return LF("One sentence takes %@ s, and anything over 6 s falls back to Google. A smaller model will be faster.", secs)

    def notes_line(self, host: str, model: str, shared_key: bool) -> str | None:
        """The notes' own model or server's problem, in one sentence. `shared_key`: notes use the
        translation key, so a refused key wants one of their own."""
        n = self.notes
        if n is None or n.kind != FAIL:
            return None
        reason = n.reason
        if reason in (INVALID_KEY, API_DISABLED, MGMT_KEY):
            return LF("%@ doesn't accept the key above. Give it its own.", host) if shared_key else LF("%@ says this key is invalid. It may be incomplete or deleted.", host)
        if reason == SERVER_ERROR:
            return LF("%@ has a temporary error (HTTP %lld). Try again shortly.", host, n.code or 0)
        return {
            UNREACHABLE: lambda: LF("This PC can't reach %@.", host),
            BLOCKED: lambda: LF("%@ blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.", host),
            BAD_ADDRESS: lambda: L("The address must use https; services on this PC or your local network can use http."),
            NO_CREDIT: lambda: LF("Your %@ balance has run out.", host),
            NO_MODEL: lambda: LF("%1$@ doesn't have the model %2$@.", host, model),
            NO_JSON: lambda: L("This model didn't return JSON, so it can't write notes. Try a general-purpose model."),
        }.get(reason, lambda: None)()

    def proxy_line(self, service: str, host: str) -> str | None:
        """Under "can't reach" or "blocked": what this computer's proxy looks like, and what to do."""
        from .providers import is_nearby
        # A server on this computer or the local network: a proxy has nothing to do with it.
        if self.reason not in (UNREACHABLE, BLOCKED) or self.proxy is None or is_nearby(host):
            return None
        if self.proxy[0] == "system":
            return LF("A proxy is on but it still can't connect. Try another server, or check that your proxy app routes %@.", host)
        if self.proxy[0] == "dead":
            # Linux: the proxy requests go through (the environment's or GNOME's) doesn't answer.
            return LF("The proxy %@ doesn't answer. Open your proxy app, or fix it in Settings › Network › Network Proxy.", self.proxy[1])
        if self.proxy[0] == "pac":
            # GNOME's "automatic" needs a PAC file evaluated, which the app can't: requests go direct.
            return L("The system proxy is set to Automatic, which Dragonfly can't use. Set it to Manual in Settings › Network › Network Proxy.")
        if self.proxy[0] == "app":
            # As text: a number would be grouped ("7,890").
            return LF("A proxy app is running (port %@), but the system proxy is off. Turn on \"System Proxy\" in the proxy app.", str(self.proxy[1]))
        return LF("No proxy is enabled on this PC. A VPN or system proxy may be required to reach %@.", service)

    def balance_line(self, service: str) -> str | None:
        """"OpenRouter balance is almost used up ($0.40 left)" when it is."""
        if not self.low_balance:
            return None
        return LF("%1$@ balance is almost used up ($%2$@ left)", service, "%.2f" % max(0.0, self.balance))

    def summary(self) -> str:
        """Debug and logs: "reach=ok key=fail(invalidKey) text=skipped hear=skipped"."""
        out = ["%s=%s" % (s, _state(self.steps[s])) for s in STEPS]
        if self.proxy is not None:
            out.append("proxy=" + ":".join(str(p) for p in self.proxy))
        if self.balance is not None:
            out.append("balance=%.2f" % self.balance)
        if self.passive:
            out.append("passive")
        if self.translate is not None:
            out.append("translate=%.1fs%s" % (self.translate.seconds, " thinks" if self.translate.thinks else ""))
        if self.notes is not None:
            out.append("notes=" + _state(self.notes))
        return " ".join(out)


def _state(st: State) -> str:
    if st.kind == OK:
        return "ok" if st.seconds is None else "ok(%.1fs)" % st.seconds
    if st.kind == FAIL:
        return "fail(%s%s)" % (st.reason, "" if st.code is None else " %d" % st.code)
    return st.kind


def title(step: str, host: str) -> str:
    return {"reach": lambda: LF("Reach %@", host), "key": lambda: L("Key works"),
            "text": lambda: L("Notes and translation"), "hear": lambda: L("Listening")}[step]()


def classify(e, at: str, audio: bool = False, hear_elsewhere: bool = False):
    """(step, reason, code) a failed request stops at, or None when it says nothing about the
    service. `at` is the step the request was proving; `audio`: it carried audio for the hear model;
    `hear_elsewhere`: the hear model has its own address."""
    from .aiclient import AIError  # here: aiclient.py imports this module
    k = e.kind
    if k in (AIError.NETWORK, AIError.TIMEOUT):
        return ("hear" if hear_elsewhere and (audio or at == "hear") else "reach"), UNREACHABLE, None
    if k == AIError.REGION_BLOCKED:
        return ("hear" if hear_elsewhere and (audio or at == "hear") else "reach"), BLOCKED, (e.status or 403)
    if k == AIError.API_DISABLED:
        return "key", API_DISABLED, (e.status or 403)
    if k == AIError.INVALID_KEY:
        return "key", INVALID_KEY, None
    if k == AIError.RATE_LIMITED:
        return at, BUSY, None
    if k != AIError.HTTP:
        return None  # no key, a search essay, an unreadable reply
    code = e.status
    if code == 402:
        return "key", NO_CREDIT, code
    if audio and code in (400, 404, 415, 422):
        return "hear", DEAF, code
    if code in (400, 404):
        return ("key", SERVER_ERROR, code) if at == "key" else ("text", NO_MODEL, code)
    return at, SERVER_ERROR, code


def owner(key: str):
    """(service id, management) the prefix of a key says it belongs to: `AIza` or `AQ.` Google
    Gemini, `sk-or-` OpenRouter, `sk-payg` ZenMux, `sk-mgmt` ZenMux's management key (it can't call
    models). None: can't tell."""
    k = (key or "").strip()
    if k.startswith("AIza") or k.startswith("AQ."):
        return "gemini", False
    if k.startswith("sk-or-"):
        return "openrouter", False
    if k.startswith("sk-payg"):
        return "zenmux", False
    if k.startswith("sk-mgmt"):
        return "zenmux", True
    return None


def listed(data) -> tuple:
    """(every model id, the ids that take audio in) from a `/models` reply, as listed: unlike the
    menus' catalog, recommended models are not added, so one the service dropped shows. Strips
    Google's leading `models/` prefix so `gemini-3.5-flash-lite` matches `models/gemini-3.5-flash-lite`.
    Either is None when the reply can't tell."""
    root = parse_object(data) if isinstance(data, str) else data
    ids, hear, declared = set(), set(), False
    for m in arr((root or {}).get("data")):
        m = obj(m) or {}
        mid = string(m.get("id"))
        if not mid:
            continue
        ids.add(mid)
        stripped = mid[len("models/"):] if mid.startswith("models/") else None
        if stripped:
            ids.add(stripped)
        ins = m.get("input_modalities")
        if ins is None:
            ins = (obj(m.get("architecture")) or {}).get("input_modalities")
        if isinstance(ins, list):
            declared = True
            if "audio" in ins:
                hear.add(mid)
                if stripped:
                    hear.add(stripped)
    return (ids or None), (hear if declared and ids else None)


def balance(key_info, credits) -> float | None:
    """OpenRouter: dollars left from `/key` (`limit_remaining`, null without a key limit) and
    `/credits` (bought minus used); the smaller one is what the next meeting can spend."""
    k = (obj((obj(key_info) or {}).get("data")) or {}).get("limit_remaining")
    k = float(k) if isinstance(k, (int, float)) and not isinstance(k, bool) else None
    d = obj((obj(credits) or {}).get("data")) or {}
    total, used = d.get("total_credits"), d.get("total_usage")
    c = float(total) - float(used) if all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in (total, used)) else None
    have = [v for v in (k, c) if v is not None]
    return min(have) if have else None


def simulated(reason: str) -> AICheck:
    """A made-up result for `reason` (debug screenshots of every state)."""
    r = AICheck()
    if reason == BUSY:
        r.pass_up_to("text", 1.2)
        r["text"] = State(BUSY_STATE)
        r.pass_up_to("hear", 0.9)
    elif reason in (UNREACHABLE, BAD_ADDRESS):
        r.fail("reach", reason, reached=False)
    elif reason == BLOCKED:
        r.fail("reach", reason, 403, reached=False)
    elif reason == INVALID_KEY:
        r.fail("key", reason)
    elif reason == API_DISABLED:
        r.fail("key", reason, 403)
    elif reason == NO_CREDIT:
        r.fail("key", reason, 402)
    elif reason == MGMT_KEY:
        r.fail("key", reason, reached=False)
    elif reason in (NO_MODEL, NO_JSON):
        r.fail("text", reason, 404)
        r.pass_up_to("hear", 0.9)
    elif reason == DEAF:
        r.pass_up_to("text", 1.2)
        r.fail("hear", reason, 400)
    elif reason == SERVER_ERROR:
        r.fail("text", reason, 503)
    else:  # lowBalance: everything passed
        r.pass_up_to("text", 1.2)
        r.pass_up_to("hear", 1.4)
    return r


def relative(at: float, now: float | None = None) -> str:
    """"used in a meeting 12 min ago", from when a meeting last proved the service."""
    ago = max(0, int((now if now is not None else time.time()) - at))
    if ago < 60:
        return L("used in a meeting just now")
    if ago < 3600:
        return LF("used in a meeting %lld min ago", ago // 60)
    if ago < 86400:
        return LF("used in a meeting %lld h ago", ago // 3600)
    return LF("used in a meeting %lld days ago", ago // 86400)


def help_url(language: str) -> str:
    """The website's proxy help, in the UI language."""
    prefix = next(("/" + p for p in ("fa", "fr") if (language or "").startswith(p)), "")
    return "https://silversky.ir/dragonfly%s/start/#proxy" % prefix
