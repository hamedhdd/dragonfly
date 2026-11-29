"""AI services: the service table, how each one's requests are shaped, per-service keys, and the client
against each service (no network: a fake transport that records where each request went)."""
from __future__ import annotations

import base64
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

from dragonfly.core import jsonfmt, providers, voices  # noqa: E402
from dragonfly.core.aiclient import (INVALID, NONE, OK, TRANSLATE, AIKey, AIClient, AIError, Response,  # noqa: E402
                              StreamResponse, pcm_from_wav)
from dragonfly.core.listen import problem  # noqa: E402
from dragonfly.core.settings import AppSettings  # noqa: E402
from dragonfly.core.support import Paths  # noqa: E402
from dragonfly.core.translator import Translator, is_noise  # noqa: E402


class Fake:
    """Answers every request with `respond(url, body)`; speech with `speech(url, body)`."""

    def __init__(self, respond, speech=None):
        self.respond = respond
        self.speech = speech
        self.sent = []      # (url, body or "")
        self.streamed = []  # (url, body)

    def send(self, url, method, body, headers, timeout):
        self.sent.append((url, body or ""))
        return self.respond(url, body or "")

    def stream(self, url, body, headers, timeout):
        self.streamed.append((url, body))
        return self.speech(url, body)


def reply(content, finish="stop"):
    choice = {"message": {"content": content}}
    if finish is not None:
        choice["finish_reason"] = finish
    return Response(200, jsonfmt.write({"choices": [choice]}, pretty=False))


class Base(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="dragonfly-providers-")
        Paths.home_override = self.home
        Paths.log_override = os.path.join(self.home, "debug.log")
        AIClient.spacing = 0.0

    def tearDown(self):
        AIClient.spacing = None
        Paths.home_override = None
        Paths.log_override = None

    def client(self, fake, provider="zenmux", key="sk-test-0000000000", **kw):
        s = AppSettings(aiProvider=provider, **kw)
        k = AIKey(service=lambda: s.aiProvider)
        if key:
            k.save(key)
        return AIClient(k, fake, config=s.ai_config), s


class Table(Base):
    def test_defaults_are_the_recommended_models(self):
        c = AppSettings(aiProvider="zenmux").ai_config()
        self.assertEqual("https://zenmux.ai/api/v1/", c.base)
        self.assertEqual("qwen/qwen3.8-omni-flash", c.hear_model)
        self.assertEqual("google/gemini-3.5-flash-lite", c.text_model)
        self.assertEqual("google/gemini-3.8-flash-tts", c.voice_model)
        gem = AppSettings().ai_config()
        self.assertEqual(("gemini-3.5-flash-lite", "gemini-3.5-flash-lite"), (gem.hear_model, gem.text_model))
        self.assertEqual("https://generativelanguage.googleapis.com/v1beta/openai/", gem.base)
        self.assertEqual("gemini-3.8-flash-tts", gem.voice_model)
        # Legacy Gemini 2.5 models migrate automatically; unknown providers fall back to Gemini.
        migrated = AppSettings(aiModels={"gemini": "gemini-2.5-flash"}, aiHearModels={"gemini": "gemini-2.5-flash-lite"}).ai_config()
        self.assertEqual(("gemini-3.5-flash-lite", "gemini-3.5-flash-lite"), (migrated.text_model, migrated.hear_model))
        self.assertEqual("gemini", providers.named("openai").id)
        pp = AppSettings(aiProvider="parspack").ai_config()
        self.assertEqual(("https://ai.parspack.com/v1/", "gemini-2.5-flash", "gemini-2.5-flash"),
                         (pp.base, pp.text_model, pp.hear_model))
        off = AppSettings(aiProvider="offline").ai_config()
        self.assertEqual(("http://127.0.0.1:18421/v1/", "offline-local", "whisper-small", ()),
                         (off.base, off.text_model, off.hear_model, off.voices))

    def test_chosen_models_and_a_custom_service(self):
        s = AppSettings(aiProvider="openrouter", aiHearModels={"openrouter": "google/gemini-3.1-flash-lite"})
        self.assertEqual("google/gemini-3.1-flash-lite", s.ai_config().hear_model)
        s = AppSettings(aiProvider="custom", aiCustomBase="localhost:11434/v1", aiModels={"custom": "qwen3:14b"})
        c = s.ai_config()
        self.assertEqual("http://localhost:11434/v1/", c.base)
        self.assertEqual("", c.hear_model)
        self.assertFalse(c.has_voices)
        s.aiVoiceModels["custom"], s.aiCustomVoice = "kokoro", "af_heart"
        self.assertEqual(("kokoro", "http://localhost:11434/v1/"), (s.ai_config().voice_model, s.ai_config().voice_base))
        self.assertEqual(["af_heart"], [v.id for v in s.ai_config().voices])

    def test_custom_address(self):
        self.assertEqual("https://api.example.com/v1/", providers.custom_base("api.example.com/v1"))
        self.assertEqual("http://127.0.0.1:1234/v1/", providers.custom_base("127.0.0.1:1234/v1"))
        self.assertIsNone(providers.custom_base("http://api.example.com/v1"))  # http only on this computer
        self.assertIsNone(providers.custom_base(" "))

    def test_settings_keep_the_service_across_a_restart(self):
        s = AppSettings(aiProvider="zenmux", aiHearModels={"zenmux": "bytedance/doubao-seed-2.0-mini"})
        s.save()
        back = AppSettings.load()
        self.assertEqual("zenmux", back.aiProvider)
        self.assertEqual("bytedance/doubao-seed-2.0-mini", back.ai_config().hear_model)

    def test_each_service_turns_thinking_off_its_own_way(self):
        for pid, key, value in (("gemini", "reasoning_effort", "minimal"),
                                ("zenmux", "reasoning", {"enabled": False}),
                                ("openrouter", "reasoning", {"enabled": False})):
            body = {}
            AppSettings(aiProvider=pid).ai_config().shape(body, 100)
            self.assertEqual(value, body[key])
            self.assertEqual(256 if pid == "gemini" else 100, body["max_tokens"])
        body_25 = {"model": "gemini-2.5-flash"}
        AppSettings(aiProvider="gemini").ai_config().shape(body_25, 100)
        self.assertEqual("none", body_25["reasoning_effort"])
        body = {}
        AppSettings(aiProvider="custom", aiCustomBase="https://x.example/v1").ai_config().shape(body, 5)
        self.assertNotIn("reasoning", body)
        self.assertNotIn("thinking", body)

    def test_audio_goes_in_the_form_each_model_takes(self):
        wav = bytes([1, 2, 3])
        gem = AppSettings().ai_config().audio_part(wav, "gemini-3.5-flash-lite")
        self.assertEqual({"type": "input_audio", "input_audio": {"data": "AQID", "format": "wav"}}, gem)
        zen = AppSettings(aiProvider="zenmux").ai_config()
        self.assertEqual({"type": "input_audio", "input_audio": {"data": "AQID", "format": "wav"}},
                         zen.audio_part(wav, "google/gemini-3.1-flash-lite"))
        self.assertEqual("data:audio/wav;base64,AQID", zen.audio_part(wav, "qwen/qwen3.8-omni-flash")["input_audio"]["data"])

    def test_catalog_lists_chat_models_and_those_that_hear(self):
        data = {"data": [
            {"id": "qwen/qwen3.8-omni-flash", "input_modalities": ["text", "image", "audio", "video"], "output_modalities": ["text"]},
            {"id": "x/asr-only", "input_modalities": ["audio"], "output_modalities": ["text"]},
            {"id": "x/text-model", "architecture": {"input_modalities": ["text"], "output_modalities": ["text"]}},
            {"id": "x/tts", "input_modalities": ["text"], "output_modalities": ["audio"]},
            {"id": "x/embed-1"},
            {"id": "google/gemini-3.1-flash-lite:batch", "input_modalities": ["audio", "text"], "output_modalities": ["text"]},
        ]}
        self.assertEqual(["rec/one", "qwen/qwen3.8-omni-flash"], providers.catalog(data, ["rec/one"], hears=True))
        self.assertEqual(["qwen/qwen3.8-omni-flash", "x/text-model"], providers.catalog(data, [], hears=False))


class Keys(Base):
    def test_one_file_per_service_0600(self):
        s = AppSettings()
        k = AIKey(service=lambda: s.aiProvider)
        k.save("AIzaSyTest00000000")
        s.aiProvider = "zenmux"
        self.assertIsNone(k.read())
        k.save("sk-zen-0000000000")
        self.assertTrue(k.path.endswith("ai-key-zenmux"))
        if sys.platform != "win32":
            self.assertEqual(0o600, os.stat(k.path).st_mode & 0o777)
        s.aiProvider = "gemini"
        self.assertEqual("AIzaSyTest00000000", k.read())
        self.assertNotIn("AIza", open(Paths.settings(), encoding="utf-8").read() if os.path.exists(Paths.settings()) else "")

    def test_a_local_custom_service_needs_no_key(self):
        ai, s = self.client(Fake(lambda u, b: reply("ok")), "custom", key=None, aiCustomBase="localhost:11434/v1",
                             aiModels={"custom": "qwen3:14b"})
        self.assertEqual("", ai.current_key())
        self.assertTrue(ai.has_key)
        s.aiCustomBase = "https://api.example.com/v1"
        self.assertFalse(ai.has_key)


class Client(Base):
    def test_requests_go_to_the_service_in_its_shape(self):
        fake = Fake(lambda u, b: reply("LANG: en\nORIGINAL: Hi.\nTRANSLATION: Bonjour.", finish=None))
        ai, _ = self.client(fake)
        # No finish reason: some providers omit it on valid answers.
        r = ai.chat("c", "i", TRANSLATE, model="qwen/qwen3.8-omni-flash", audio=bytes([1]))
        self.assertIn("ORIGINAL: Hi.", r)
        url, body = fake.sent[0]
        self.assertEqual("https://zenmux.ai/api/v1/chat/completions", url)
        b = jsonfmt.parse(body)
        self.assertEqual({"enabled": False}, b["reasoning"])
        self.assertNotIn("thinking", b)
        self.assertEqual("input_audio", b["messages"][1]["content"][0]["type"])
        # Text calls use the service's text model.
        ai.chat("c", "i", TRANSLATE)
        self.assertEqual("google/gemini-3.5-flash-lite", jsonfmt.parse(fake.sent[1][1])["model"])

    def test_hijacked_reply_is_dropped_and_no_finish_reason_allowed(self):
        ai, _ = self.client(Fake(lambda u, b: reply("fine", finish=None)), "gemini")
        self.assertEqual("fine", ai.chat("c", "i", TRANSLATE))
        hij = self.client(Fake(lambda u, b: reply("As an AI language model, I cannot answer.", finish="stop")), "gemini")[0]
        with self.assertRaises(AIError) as e:
            hij.chat("c", "i", TRANSLATE)
        self.assertEqual(AIError.HIJACKED, e.exception.kind)

    def test_check_finds_a_hear_model_that_refuses_audio(self):
        def respond(url, body):
            if url.endswith("models"):
                return Response(200, jsonfmt.write({"data": [{"id": "a/b", "input_modalities": ["text"], "output_modalities": ["text"]},
                                                              {"id": "google/gemini-3.5-flash-lite"}]}))
            return Response(400, "{}") if "input_audio" in body else reply("OK")
        ai, s = self.client(Fake(respond), aiHearModels={"zenmux": "x/text-only"})
        self.assertEqual(OK, ai.check())
        self.assertFalse(ai.hears)
        self.assertFalse(ai.can_hear)
        self.assertTrue(ai.usable)  # notes and translation still work
        self.assertIn("a/b", ai.text_catalog)
        s.aiHearModels.clear()
        ai.key_changed()
        self.assertIsNone(ai.hears)

    def test_check_says_why(self):
        ai, _ = self.client(Fake(lambda u, b: Response(401, "")))
        self.assertEqual(INVALID, ai.check())
        ai, _ = self.client(Fake(lambda u, b: Response(404, "")))
        ai.check()
        self.assertEqual(("text", "noModel", 404), ai.check_result.failure)
        ai, _ = self.client(Fake(lambda u, b: Response(200, "")), "openrouter", key=None)
        self.assertEqual(NONE, ai.key_state)

    def test_speech_from_each_service(self):
        wav = b"RIFF\x00\x00\x00\x00WAVEfmt \x10\x00\x00\x00" + bytes(16) + b"data\x04\x00\x00\x00\x07\x00\x08\x00"
        # Google Gemini native TTS (generateContent JSON with inlineData WAV).
        gem_json = jsonfmt.write({"candidates": [{"content": {"parts": [{"inlineData": {"mimeType": "audio/wav", "data": base64.b64encode(wav).decode()}}]}}]})
        gem_fake = Fake(lambda u, b: reply("ok"), lambda u, b: StreamResponse(200, iter(()), "application/json", iter([gem_json.encode()])))
        ai_gem, _ = self.client(gem_fake, "gemini", key="AIzaTest")
        self.assertEqual([b"\x07\x00\x08\x00"], list(ai_gem.speech("Hello", voice="Puck")))
        g_url, g_body = gem_fake.streamed[0]
        self.assertIn("generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash-tts:generateContent", g_url)
        self.assertEqual("Puck", jsonfmt.parse(g_body)["generationConfig"]["speechConfig"]["voiceConfig"]["prebuiltVoiceConfig"]["voiceName"])

        def sse(url, body):
            chunk = base64.b64encode(b"\x01\x00\x02\x00").decode()
            return StreamResponse(200, iter(["data: " + jsonfmt.write({"audio": chunk}, pretty=False), "data: {\"type\": \"speech.audio.done\"}"]))
        fake = Fake(lambda u, b: reply("ok"), sse)
        ai, _ = self.client(fake)
        self.assertEqual([b"\x01\x00\x02\x00"], list(ai.speech("Hello", voice="Puck")))
        url, body = fake.streamed[0]
        b = jsonfmt.parse(body)
        self.assertEqual("https://zenmux.ai/api/v1/audio/speech", url)
        self.assertEqual(("google/gemini-3.8-flash-tts", "Puck", True), (b["model"], b["voice"], b["stream"]))
        # A voice that isn't this service's becomes its first one.
        list(ai.speech("Hello", voice="UnknownVoice"))
        self.assertEqual("Kore", jsonfmt.parse(fake.streamed[1][1])["voice"])
        # OpenRouter streams the PCM bytes themselves, without `stream`.
        raw = Fake(lambda u, b: reply("ok"), lambda u, b: StreamResponse(200, iter(()), "audio/pcm", iter([b"\x05\x00", b"\x06\x00"])))
        ai, _ = self.client(raw, "openrouter")
        self.assertEqual([b"\x05\x00", b"\x06\x00"], list(ai.speech("Hi", voice=None)))
        self.assertNotIn("stream", jsonfmt.parse(raw.streamed[0][1]))
        # One JSON with a WAV in it.
        one = Fake(lambda u, b: reply("ok"), lambda u, b: StreamResponse(
            200, iter(()), "application/json", iter([jsonfmt.write({"audio": base64.b64encode(wav).decode()}).encode()])))
        ai, _ = self.client(one, "custom", aiCustomBase="https://x.example/v1", aiVoiceModels={"custom": "kokoro"}, aiCustomVoice="af_heart")
        self.assertEqual([b"\x07\x00\x08\x00"], list(ai.speech("Hi", voice="af_heart")))
        self.assertEqual(b"\x07\x00\x08\x00", pcm_from_wav(wav))

    def test_no_voice_model_no_speech(self):
        ai, _ = self.client(Fake(lambda u, b: reply("ok")), "custom", aiCustomBase="https://x.example/v1", aiModels={"custom": "m"})
        self.assertFalse(ai.speaks)
        with self.assertRaises(AIError):
            list(ai.speech("Hi"))

    def test_hearing_uses_the_hear_model(self):
        fake = Fake(lambda u, b: reply("LANG: en\nORIGINAL: We ship on Friday.\nTRANSLATION: Nous livrons vendredi."))
        ai, _ = self.client(fake, aiHearModels={"zenmux": "bytedance/doubao-seed-2.0-mini"})
        heard = Translator(ai).hear(b"RIFF" + bytes(40) + bytes(32000), "fr", None)
        self.assertEqual("Nous livrons vendredi.", heard.translation)
        self.assertEqual("bytedance/doubao-seed-2.0-mini", jsonfmt.parse(fake.sent[0][1])["model"])


class Words(Base):
    def test_voices_follow_the_service(self):
        zen = AppSettings(aiProvider="zenmux").ai_config()
        self.assertEqual(["Kore", "Aoede", "Charon", "Puck"], [v for v, _n, _t in voices.voices("fr", zen)])
        off = AppSettings(aiProvider="offline").ai_config()
        self.assertEqual([], voices.voices("en", off))
        self.assertEqual("Kore", voices.default_voice("en"))

    def test_problems_name_the_service(self):
        self.assertEqual("key", problem(AIError(AIError.HTTP, 400), "ZenMux")[0])
        self.assertIn("ZenMux", problem(AIError(AIError.NETWORK), "ZenMux")[1])
        self.assertEqual(("network", "Subtitles and notes wait for Google Gemini · they resume once it's back"),
                         problem(AIError(AIError.TIMEOUT), "Google Gemini"))
        self.assertIn("HTTP 403", problem(AIError(AIError.REGION_BLOCKED, 403), "Google Gemini")[1])
        self.assertIn("Vertex AI API is disabled", problem(AIError(AIError.API_DISABLED, 403), "Google Gemini")[1])
        # A gateway's 502 in front of the server: the service's trouble, not the network or the key.
        self.assertEqual(("busy", "ZenMux has a temporary error (HTTP 502). Try again shortly."), problem(AIError(AIError.HTTP, 502), "ZenMux"))
        self.assertEqual(("busy", "Google Gemini has a temporary error (HTTP 503). Try again shortly."), problem(AIError(AIError.HTTP, 503), "Google Gemini"))
        self.assertEqual("Other (OpenAI-compatible) has a temporary error (HTTP 502). Try again shortly.",
                         problem(AIError(AIError.HTTP, 502), "Other (OpenAI-compatible)")[1])

    def test_final_notes_keep_retrying_for_about_a_minute(self):
        from dragonfly.core.aiclient import NOTES, retry_waits
        self.assertEqual([], retry_waits(TRANSLATE))
        self.assertEqual([1, 2, 4, 8], retry_waits(TRANSLATE, audio=True))
        from dragonfly.core.aiclient import SPEAK
        self.assertEqual([1], retry_waits(SPEAK, audio=True))
        self.assertEqual([1, 2, 4], retry_waits(NOTES))
        self.assertTrue(50 <= sum(retry_waits(NOTES, patient=True)) <= 70)

    def test_a_clock_is_not_speech(self):
        for made_up in ("00:00", "00:00.", "1:02:03"):
            self.assertTrue(is_noise(made_up, 1.2), made_up)
        for said in ("Hello.", "3 pm", "15%", "Okay"):
            self.assertFalse(is_noise(said, 1.2), said)


if __name__ == "__main__":
    unittest.main()
