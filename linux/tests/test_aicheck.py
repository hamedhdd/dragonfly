"""AI service check (AICheckTests.swift, plus the listening check step): which step a failure stops at
and why, what passes, key prefixes, OpenRouter's balance, the models a service lists, the proxy hint,
and whole checks against a fake service, including results from real requests."""
from __future__ import annotations

import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

from test_providers import Base, Fake, reply  # noqa: E402

from dragonfly.core import aicheck, jsonfmt, proxy  # noqa: E402
from dragonfly.core.aicheck import AICheck, State  # noqa: E402
from dragonfly.core.aiclient import INVALID, OK, TRANSLATE, UNREACHABLE, AIError, Response, silence_wav  # noqa: E402

MODELS = {"data": [
    {"id": "google/gemini-3.5-flash-lite", "input_modalities": ["text", "audio"], "output_modalities": ["text"]},
    {"id": "qwen/qwen3.8-flash", "input_modalities": ["text"], "output_modalities": ["text"]},
    {"id": "qwen/qwen3.8-omni-flash", "input_modalities": ["text", "audio"], "output_modalities": ["text"]},
    {"id": "x/text-only", "input_modalities": ["text"], "output_modalities": ["text"]}]}


def kinds(r: AICheck) -> list:
    return [r[s].kind for s in aicheck.STEPS]


class Rules(unittest.TestCase):
    def test_classify(self):
        c = aicheck.classify
        self.assertEqual(("reach", "unreachable", None), c(AIError(AIError.NETWORK), "text"))
        self.assertEqual(("reach", "unreachable", None), c(AIError(AIError.TIMEOUT), "hear", True))
        self.assertEqual(("reach", "blocked", 403), c(AIError(AIError.REGION_BLOCKED, 403), "text"))
        self.assertEqual(("hear", "blocked", 403), c(AIError(AIError.REGION_BLOCKED, 403), "hear", True, hear_elsewhere=True))
        self.assertEqual(("key", "apiDisabled", 403), c(AIError(AIError.API_DISABLED, 403), "text"))
        self.assertEqual(("key", "invalidKey", None), c(AIError(AIError.INVALID_KEY), "text"))
        self.assertEqual(("text", "busy", None), c(AIError(AIError.RATE_LIMITED), "text"))
        self.assertEqual(("hear", "busy", None), c(AIError(AIError.RATE_LIMITED), "hear", True))
        self.assertEqual(("key", "noCredit", 402), c(AIError(AIError.HTTP, 402), "text"))
        self.assertEqual(("text", "noModel", 404), c(AIError(AIError.HTTP, 404), "text"))
        self.assertEqual(("key", "serverError", 400), c(AIError(AIError.HTTP, 400), "key"))
        self.assertEqual(("text", "serverError", 503), c(AIError(AIError.HTTP, 503), "text"))
        # The hear model: what says "this model takes no audio".
        for code in (400, 404, 415, 422):
            self.assertEqual(("hear", "deaf", code), c(AIError(AIError.HTTP, code), "hear", True))
        self.assertEqual(("hear", "serverError", 500), c(AIError(AIError.HTTP, 500), "hear", True))
        for kind in (AIError.NO_KEY, AIError.HIJACKED, AIError.PARSE):
            self.assertIsNone(c(AIError(kind), "text"))

    def test_a_failed_step_skips_the_rest(self):
        r = AICheck()
        r.fail("key", "invalidKey")
        self.assertEqual(["ok", "fail", "skipped", "skipped"], kinds(r))
        self.assertEqual(("key", "invalidKey", None), r.failure)
        # Nothing sent (a management key): the steps before it are not claimed.
        r = AICheck()
        r.fail("key", "mgmtKey", reached=False)
        self.assertEqual(["untested", "fail", "skipped", "skipped"], kinds(r))

    def test_passing_clears_a_failure_and_reopens_skipped_steps(self):
        r = AICheck()
        r.fail("reach", "unreachable")
        r.proxy = ("none",)
        r.pass_up_to("text", 1.5)
        self.assertEqual(["ok", "ok", "ok", "untested"], kinds(r))
        self.assertEqual(1.5, r["text"].seconds)
        self.assertIsNone(r.proxy)
        self.assertIsNone(r.failure)

    def test_busy_passes_and_needs_nobody(self):
        r = AICheck()
        r.pass_up_to("key", None)
        r["text"] = State(aicheck.BUSY_STATE)
        r.at = 1.0
        self.assertTrue(r.passed)
        self.assertTrue(r.busy)
        self.assertFalse(r.needs_user)
        self.assertIn("is busy right now", r.message("ZenMux", "zenmux.ai", "m", "h"))
        r.fail("text", "serverError", 503)
        self.assertFalse(r.needs_user)
        r.pass_up_to("text", 1.0)
        r.fail("hear", "deaf", 400)
        self.assertTrue(r.needs_user)
        self.assertFalse(r.down)  # notes and translation still work

    def test_not_passed_until_a_result(self):
        r = AICheck()
        self.assertFalse(r.passed)
        r["reach"] = State(aicheck.RUNNING)
        r.at = 1.0
        self.assertFalse(r.passed)

    def test_key_prefixes(self):
        self.assertEqual(("gemini", False), aicheck.owner("AIzaSyTestKey123"))
        self.assertEqual(("gemini", False), aicheck.owner(" AQ.Ab8RN6TestVertexKey "))
        self.assertEqual(("openrouter", False), aicheck.owner("sk-or-v1-abc"))
        self.assertEqual(("zenmux", False), aicheck.owner(" sk-payg-abc\n"))
        self.assertEqual(("zenmux", True), aicheck.owner("sk-mgmt-abc"))
        self.assertIsNone(aicheck.owner("sk-abc"))

    def test_balance_is_the_smaller(self):
        b = aicheck.balance
        self.assertEqual(1.5, b({"data": {"limit_remaining": 1.5}}, {"data": {"total_credits": 10, "total_usage": 2}}))
        self.assertEqual(8.0, b({"data": {"limit_remaining": None}}, {"data": {"total_credits": 10, "total_usage": 2}}))
        self.assertEqual(0.3, b({"data": {"limit_remaining": 0.3}}, None))
        self.assertIsNone(b(None, None))
        r = AICheck()
        r.balance = 0.4
        self.assertTrue(r.low_balance)
        self.assertTrue(r.needs_user)
        self.assertEqual("OpenRouter balance is almost used up ($0.40 left)", r.balance_line("OpenRouter"))
        r.balance = 0.5
        self.assertIsNone(r.balance_line("OpenRouter"))

    def test_listed_models(self):
        every, hear = aicheck.listed(jsonfmt.write(MODELS))
        self.assertIn("x/text-only", every)
        self.assertEqual({"google/gemini-3.5-flash-lite", "qwen/qwen3.8-omni-flash"}, hear)
        # Google prefixes `models/`: stripped form is also indexed.
        every_g, _ = aicheck.listed({"data": [{"id": "models/gemini-3.5-flash-lite"}]})
        self.assertIn("gemini-3.5-flash-lite", every_g)
        # OpenRouter keeps them under `architecture`.
        _, hear = aicheck.listed({"data": [{"id": "a", "architecture": {"input_modalities": ["audio", "text"]}}]})
        self.assertEqual({"a"}, hear)
        # Nothing about modalities: can't tell who hears.
        every, hear = aicheck.listed({"data": [{"id": "a"}]})
        self.assertEqual({"a"}, every)
        self.assertIsNone(hear)
        self.assertEqual((None, None), aicheck.listed("not json"))

    def test_messages(self):
        r = AICheck()
        r.fail("reach", "unreachable")
        self.assertEqual("This PC can't reach zenmux.ai.", r.message("ZenMux", "zenmux.ai", "m", "h"))
        r = AICheck()
        r.fail("reach", "blocked", 403)
        self.assertIn("HTTP 403", r.message("Google Gemini", "generativelanguage.googleapis.com", "m", "h"))
        r = AICheck()
        r.fail("key", "apiDisabled", 403)
        self.assertIn("Vertex AI API is disabled", r.message("Google Gemini", "aiplatform.googleapis.com", "m", "h"))
        r = AICheck()
        r.fail("text", "noModel", 404)
        self.assertEqual("ZenMux doesn't have the model x/y.", r.message("ZenMux", "zenmux.ai", "x/y", "h"))
        r = AICheck()
        r.pass_up_to("text", 1.0)
        r.fail("hear", "deaf", 400)
        self.assertEqual("x/text-only can't hear audio.", r.message("ZenMux", "zenmux.ai", "m", "x/text-only"))
        r = AICheck()
        r.fail("text", "serverError", 502)
        self.assertEqual("ZenMux has a temporary error (HTTP 502). Try again shortly.", r.message("ZenMux", "zenmux.ai", "m", "h"))

    def test_summary(self):
        r = AICheck()
        r.pass_up_to("text", 1.25)
        r.fail("hear", "deaf", 400)
        self.assertEqual("reach=ok key=ok text=ok(1.2s) hear=fail(deaf 400)", r.summary())

    def test_every_simulated_reason(self):
        for reason in aicheck.REASONS:
            r = aicheck.simulated(reason)
            if reason == "busy":
                self.assertTrue(r.busy)
            else:
                self.assertEqual(reason, r.reason)
        self.assertIsNone(aicheck.simulated("lowBalance").failure)


class ProxyHint(unittest.TestCase):
    def test_cases(self):
        # More in test_proxy.py.
        nothing = lambda: ""  # noqa: E731
        up, down = (lambda h, p: True), (lambda h, p: False)  # noqa: E731
        gnome = ("org.gnome.system.proxy mode '%s'\norg.gnome.system.proxy.https host '10.0.2.2'\n"
                 "org.gnome.system.proxy.https port 7890\n")
        self.assertEqual(("system",), proxy.hint({"https_proxy": "http://10.0.2.2:7890"}, nothing, lambda p: False, up))
        # GNOME's manual proxy: requests go through it now, so "a proxy is on" is true when it answers.
        self.assertEqual(("system",), proxy.hint({}, lambda: gnome % "manual", lambda p: False, up))
        # One that doesn't answer isn't "a proxy is on, try another server".
        self.assertEqual(("dead", "10.0.2.2:7890"), proxy.hint({}, lambda: gnome % "manual", lambda p: True, down))
        # Automatic (PAC) isn't used: requests go direct, so it isn't "a proxy is on" either.
        self.assertEqual(("pac",), proxy.hint({}, lambda: gnome % "auto", lambda p: False, up))
        self.assertEqual(("app", 7897), proxy.hint({}, lambda: gnome % "none", lambda p: p == 7897, up))
        self.assertEqual(("none",), proxy.hint({"https_proxy": " "}, nothing, lambda p: False, up))
        # all_proxy, which urllib ignored, counts now that requests go through it.
        self.assertEqual(("dead", "127.0.0.1:1"), proxy.hint({"all_proxy": "socks5://127.0.0.1:1"}, nothing, lambda p: False, down))

    def test_words(self):
        r = AICheck()
        r.fail("reach", "unreachable")
        for hint, words in ((("system",), "A proxy is on but it still can't connect. Try another server, or check that your proxy app routes zenmux.ai."),
                            (("app", 7890), "A proxy app is running (port 7890), but the system proxy is off. Turn on \"System Proxy\" in the proxy app."),
                            (("none",), "No proxy is enabled on this PC. A VPN or system proxy may be required to reach ZenMux."),
                            (("dead", "10.0.2.2:7890"), "The proxy 10.0.2.2:7890 doesn't answer. Open your proxy app, or fix it in Settings › Network › Network Proxy."),
                            (("pac",), "The system proxy is set to Automatic, which Dragonfly can't use. Set it to Manual in Settings › Network › Network Proxy.")):
            r.proxy = hint
            self.assertEqual(words, r.proxy_line("ZenMux", "zenmux.ai"))
        r.fail("key", "invalidKey")
        self.assertIsNone(r.proxy_line("ZenMux", "zenmux.ai"))  # only after "can't reach"

    def test_help_url(self):
        self.assertEqual("https://silversky.ir/dragonfly/start/#proxy", aicheck.help_url("en"))
        self.assertEqual("https://silversky.ir/dragonfly/fa/start/#proxy", aicheck.help_url("fa"))
        self.assertEqual("https://silversky.ir/dragonfly/fr/start/#proxy", aicheck.help_url("fr"))


def service(text=200, hear=200, models=MODELS, json_ok=True, key_info=None, credits=None):
    """A fake service: the text model's status, the hear model's, its `/models`."""
    def respond(url, body):
        if url.endswith("/models"):
            return Response(200, jsonfmt.write(models)) if models is not None else Response(404, "")
        if url.endswith("/key"):
            return Response(200, jsonfmt.write(key_info or {"data": {"limit_remaining": None}}))
        if url.endswith("/credits"):
            return Response(200, jsonfmt.write(credits or {"data": {"total_credits": 5, "total_usage": 1}}))
        status = hear if "input_audio" in body else text
        if status != 200:
            return Response(status, "{}")
        if "json_object" in body and not json_ok:
            return Response(400, "{}")
        return reply("OK")
    return Fake(respond)


class Checks(Base):
    def setUp(self):
        super().setUp()
        proxy_calls = []
        self.proxy_calls = proxy_calls

    def client(self, fake, provider="zenmux", key="sk-payg-test-000000", **kw):
        ai, s = super().client(fake, provider, key, **kw)
        ai.proxy_hint = lambda: (self.proxy_calls.append(1), ("none",))[1]
        return ai, s

    def test_zenmux_passes_every_step(self):
        ai, _ = self.client(service())
        self.assertEqual(OK, ai.check())
        r = ai.check_result
        self.assertEqual(["ok"] * 4, kinds(r))
        self.assertIsNotNone(r["text"].seconds)
        self.assertIsNotNone(r["hear"].seconds)
        self.assertTrue(r.passed)
        self.assertTrue(ai.hears)

    def test_a_missing_text_model(self):
        ai, _ = self.client(service(text=404), aiModels={"zenmux": "no/such"})
        self.assertEqual(UNREACHABLE, ai.check())
        self.assertEqual(("text", "noModel", 404), ai.check_result.failure)
        self.assertEqual(["ok", "ok", "fail", "ok"], kinds(ai.check_result))
        self.assertTrue(ai.usable)
        # One the service answers but doesn't list (an alias, a name typed by hand on Gemini/ParsPack/Custom):
        # a real request just went through, so it exists whatever the list says (check, 2026-11).
        ai, _ = self.client(service(), "parspack", key="sk-pp",
                            aiModels={"parspack": "old/model"}, aiHearModels={"parspack": "google/gemini-3.5-flash-lite"})
        self.assertEqual(OK, ai.check())
        self.assertIsNone(ai.check_result.failure)

    def test_a_deaf_hear_model(self):
        ai, _ = self.client(service(hear=400), aiHearModels={"zenmux": "x/text-only"})
        self.assertEqual(OK, ai.check())  # notes and translation still work
        self.assertEqual(("hear", "deaf", 400), ai.check_result.failure)
        self.assertFalse(ai.hears)
        self.assertFalse(ai.can_hear)
        # It takes the request, but the service doesn't list it as taking audio.
        ai, _ = self.client(service(), aiHearModels={"zenmux": "x/text-only"})
        ai.check()
        self.assertEqual(("hear", "deaf", None), ai.check_result.failure)
        # A service that says nothing about modalities can't make it deaf.
        ai, _ = self.client(service(models={"data": [{"id": "google/gemini-3.5-flash-lite"}]}))
        ai.check()
        self.assertIsNone(ai.check_result.failure)

    def test_an_invalid_key_stops_there(self):
        ai, _ = self.client(service(text=401))
        self.assertEqual(INVALID, ai.check())
        self.assertEqual(["ok", "fail", "skipped", "skipped"], kinds(ai.check_result))
        self.assertEqual("ZenMux says this key is invalid. It may be incomplete or deleted.", ai.message())

    def test_no_credit(self):
        ai, _ = self.client(service(text=402))
        ai.check()
        self.assertEqual(("key", "noCredit", 402), ai.check_result.failure)

    def test_a_management_key_sends_nothing(self):
        fake = service()
        ai, _ = self.client(fake, key="sk-mgmt-000000")
        self.assertEqual(INVALID, ai.check())
        self.assertEqual(("key", "mgmtKey", None), ai.check_result.failure)
        self.assertEqual([], fake.sent)

    def test_busy_counts_as_passed(self):
        ai, _ = self.client(service(text=429))
        self.assertEqual(OK, ai.check())
        r = ai.check_result
        self.assertTrue(r.passed)
        self.assertEqual("busy", r["text"].kind)

    def test_unreachable_words_the_proxy(self):
        def down(url, body):
            raise OSError("no route")
        ai, _ = self.client(Fake(down))
        self.assertEqual(UNREACHABLE, ai.check())
        r = ai.check_result
        self.assertEqual(["fail", "skipped", "skipped", "skipped"], kinds(r))
        self.assertEqual(("none",), r.proxy)
        self.assertEqual("This PC can't reach zenmux.ai.", ai.message())

    def test_custom_without_json(self):
        ai, _ = self.client(service(json_ok=False, models=None), "custom", key="sk-x",
                            aiCustomBase="https://x.example/v1", aiModels={"custom": "m"}, aiHearModels={"custom": "h"})
        ai.check()
        self.assertEqual(("text", "noJSON", 400), ai.check_result.failure)
        ai, _ = self.client(service(), "custom", key="sk-x", aiCustomBase="http://x.example/v1")
        ai.check()
        self.assertEqual(("reach", "badAddress", None), ai.check_result.failure)

    def test_openrouter_reads_the_balance(self):
        ai, _ = self.client(service(key_info={"data": {"limit_remaining": 0.3}}), "openrouter", key="sk-or-v1-x",
                            aiModels={"openrouter": "google/gemini-3.5-flash-lite"}, aiHearModels={"openrouter": "qwen/qwen3.8-omni-flash"})
        ai.check()
        self.assertEqual(0.3, ai.check_result.balance)
        self.assertTrue(ai.check_result.needs_user)

    def test_gemini_vertex_express_and_403_classification(self):
        seen_headers = []

        class HeaderFake(Fake):
            def send(self, url, method, body, headers, timeout):
                seen_headers.append((url, headers))
                return super().send(url, method, body, headers, timeout)

        def vertex_ok(url, body):
            return Response(200, jsonfmt.write({"candidates": [{"content": {"parts": [{"text": "OK"}]}}]}))
        ai, _ = self.client(HeaderFake(vertex_ok), "gemini", key="AQ.Ab8RN6TestVertexKey")
        self.assertEqual(OK, ai.check())
        self.assertTrue(seen_headers[0][0].startswith("https://aiplatform.googleapis.com/v1/publishers/google/models/"))
        self.assertEqual("AQ.Ab8RN6TestVertexKey", seen_headers[0][1]["x-goog-api-key"])
        self.assertNotIn("Authorization", seen_headers[0][1])
        # HTML 403 -> RegionBlocked, distinct from SERVICE_DISABLED JSON -> ApiDisabled.
        ai_blk, _ = self.client(Fake(lambda u, b: Response(403, "<html>Forbidden</html>", content_type="text/html")), "gemini", key="AIzaTest")
        self.assertEqual(UNREACHABLE, ai_blk.check())
        self.assertEqual(("reach", "blocked", 403), ai_blk.check_result.failure)
        ai_dis, _ = self.client(Fake(lambda u, b: Response(403, '{"error":{"status":"PERMISSION_DENIED","message":"Vertex AI API has not been used in project 123 (SERVICE_DISABLED)."}}',
                                                          content_type="application/json")), "gemini", key="AQ.Ab8Disabled")
        self.assertEqual(INVALID, ai_dis.check())
        self.assertEqual(("key", "apiDisabled", 403), ai_dis.check_result.failure)

    def test_parspack_and_offline_and_real_requests(self):
        # ParsPack AI Studio omits input_modalities from /models: check still passes without making hear deaf.
        pp_models = {"data": [{"id": "gemini-2.5-flash"}, {"id": "gpt-4o-mini"}]}
        ai_pp, _ = self.client(service(models=pp_models), "parspack", key="sk-pp-test")
        self.assertEqual(OK, ai_pp.check())
        self.assertTrue(any(u.startswith("https://ai.parspack.com/v1/") for u, _ in ai_pp.transport.sent))
        # Offline mode requires no key and hits 127.0.0.1:18421.
        ai_off, _ = self.client(service(models=None), "offline", key=None)
        self.assertEqual("", ai_off.current_key())
        self.assertEqual(OK, ai_off.check())
        self.assertTrue(any(u.startswith("http://127.0.0.1:18421/v1/") for u, _ in ai_off.transport.sent))

    def test_real_requests_update_the_steps(self):
        status = {"text": 200}
        ai, _ = self.client(Fake(lambda u, b: Response(status["text"], "{}") if status["text"] != 200 else reply("OK")))
        ai.check()
        self.assertIsNone(ai.check_result.failure)
        status["text"] = 401
        with self.assertRaises(AIError):
            ai.chat("c", "i", TRANSLATE)
        self.assertEqual(("key", "invalidKey", None), ai.check_result.failure)
        self.assertTrue(ai.check_result.passive)
        # A server error in a meeting changes nothing.
        status["text"] = 200
        ai.key_state = OK
        ai.chat("c", "i", TRANSLATE)
        self.assertIsNone(ai.check_result.failure)
        status["text"] = 503
        with self.assertRaises(AIError):
            ai.chat("c", "i", TRANSLATE)
        self.assertIsNone(ai.check_result.failure)
        # The hear model refusing audio in a meeting: deaf, the text model keeps its ok.
        status["text"] = 415
        with self.assertRaises(AIError):
            ai.chat("c", "i", TRANSLATE, audio=silence_wav())
        self.assertEqual(("hear", "deaf", 415), ai.check_result.failure)
        self.assertEqual("ok", ai.check_result["text"].kind)

    def test_network_change_rechecks_only_after_unreachable(self):
        ai, _ = self.client(service())
        ai.check()
        self.assertFalse(ai.network_changed())
        ai.check_result = aicheck.simulated("unreachable")
        self.assertTrue(ai.network_changed())

    def test_a_stale_check_is_dropped(self):
        ai, s = self.client(service())
        seq = ai._check_seq
        r = aicheck.simulated("invalidKey")
        ai.key_changed()  # the settings changed while that check ran
        ai._finish_check(r, ai.config(), seq)
        self.assertIsNone(ai.check_result.failure)

    def test_simulated_check(self):
        ai, _ = self.client(service())
        ai.simulate = "deaf"
        ai.check()
        self.assertEqual(("hear", "deaf", 400), ai.check_result.failure)
        ai.simulate = "lowBalance"
        ai.check()
        self.assertTrue(ai.check_result.low_balance)


if __name__ == "__main__":
    unittest.main()
