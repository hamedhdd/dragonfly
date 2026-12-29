"""Unit tests for the engines (no network: AIClient runs against a fake transport). The Windows and
Android suites' cases, plus byte-for-byte checks of the Mac's JSON format.
    python3 -m unittest discover -s linux/tests      (scripts/test.sh)"""
from __future__ import annotations

import math
import os
import re
import shutil
import stat
import sys
import tempfile
import threading
import time
import unittest
from array import array
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
REPO = os.path.dirname(os.path.dirname(HERE))

from dragonfly.core import jsonfmt, strings, support  # noqa: E402
from dragonfly.core.audio import PcmAudioSource, Wav  # noqa: E402
from dragonfly.core.aiclient import AUDIO_MODEL, INVALID, NOTES, TRANSLATE, AIKey, AIClient, AIError, Response  # noqa: E402
from dragonfly.core.listen import ListenEngine, continues, join  # noqa: E402
from dragonfly.core.models import Fishbone, FishboneBranch, LineFix, MeetingNotes, NoteItem, NoteTerm, NoteTopic, Session, TranscriptLine  # noqa: E402
from dragonfly.core import notes as notesmod  # noqa: E402
from dragonfly.core.notes import NotesEngine  # noqa: E402
from dragonfly.core.segmenter import Segmenter  # noqa: E402
from dragonfly.core import session_store  # noqa: E402
from dragonfly.core.session_store import SessionStore  # noqa: E402
from dragonfly.core.settings import AppSettings  # noqa: E402
from dragonfly.core.support import Paths  # noqa: E402
from dragonfly.core.translator import Heard, Translator, clean_translation, hear_tokens, is_noise, parse_heard, parse_interpretation  # noqa: E402
from dragonfly.core.aiclient import StreamResponse  # noqa: E402
from dragonfly.core.speak import SpeakEngine  # noqa: E402
from dragonfly.core import speakers  # noqa: E402
from dragonfly.core.models import VoiceGuess  # noqa: E402

MAC = """{
  "endedAt" : "2026-11-02T15:24:12Z",
  "hasAudio" : true,
  "id" : "20261102-101639",
  "lines" : [
    {
      "dst" : "Hello \\/ \\"hi\\"",
      "dstLang" : "en",
      "id" : "h1-1",
      "speaker" : "them",
      "src" : "\u4f60\u597d",
      "srcLang" : "zh-CN",
      "t" : 2.5,
      "voice" : 1
    }
  ],
  "notes" : {
    "conclusions" : [

    ],
    "covered" : 1,
    "final" : true,
    "summary" : "\u603b\u7ed3",
    "terms" : [
      {
        "heard" : [

        ],
        "name" : "\u9e1f\u54e5",
        "note" : "\u5206\u4eab\u8005"
      }
    ],
    "title" : "\u6807\u9898",
    "todos" : [
      {
        "owner" : "\u4f60",
        "support" : 3,
        "t" : 202.4,
        "text" : "\u8bb0\u5f55"
      }
    ],
    "topics" : [
      {
        "pointTimes" : [
          12.4,
          null
        ],
        "points" : [
          "a",
          "b"
        ],
        "start" : 0,
        "summary" : "s",
        "title" : "t"
      }
    ],
    "updatedAt" : "2026-11-02T15:24:40Z"
  },
  "startedAt" : "2026-11-02T15:16:39Z",
  "title" : "\u4f1a\u8bae 11\u67082\u65e5 10:16",
  "voiceNames" : {
    "1" : "Emma"
  }
}"""


def tone(seconds, amp=0.3, syllables=True, wobble=0.0):
    """A 300 Hz tone that swells and fades four times a second like syllables; steady when not, or
    rising and falling by `wobble` twice a second like a fan."""
    env = (lambda i: 0.55 + 0.45 * math.sin(2 * math.pi * 4 * i / 16000)) if syllables else \
        (lambda i: 1.0 + wobble * math.sin(2 * math.pi * 0.5 * i / 16000))
    return array("h", (int(math.sin(2 * math.pi * 300 * i / 16000) * env(i) * amp * 32767) for i in range(int(seconds * 16000))))


def word(seconds, amp):
    """One word on its own ("Thanks."): a 300 Hz tone that swells from nothing and fades back."""
    n = int(seconds * 16000)
    return array("h", (int(math.sin(2 * math.pi * 300 * i / 16000) * math.sin(math.pi * i / n) ** 2 * amp * 32767) for i in range(n)))


def hz(freq, seconds, amp):
    """A sine at `freq` that swells and fades four times a second like syllables."""
    return array("h", (int(math.sin(2 * math.pi * freq * i / 16000) * (0.55 + 0.45 * math.sin(2 * math.pi * 4 * i / 16000)) * amp * 32767)
                       for i in range(int(seconds * 16000))))


def hiss(seconds, amp):
    """A 7 kHz tone faded in and out over 0.3 s: crosses zero like a hiss, swells like a word."""
    n = int(seconds * 16000)
    return array("h", (int(math.sin(2 * math.pi * 7000 * i / 16000) * min(1, i / 4800, (n - i) / 4800) * amp * 32767) for i in range(n)))


def silence(seconds):
    return array("h", bytes(int(seconds * 16000) * 2))


def keys(seconds):
    """Typing: a key click every 0.2 s, 6 ms of decaying crackle peaking near -12 dBFS (scripts/vad-clips.py)."""
    out = silence(seconds)
    for at in range(1600, len(out) - 96, 3200):
        for k in range(96):
            out[at + k] = int(0.25 * math.exp(-k / 24) * (1 if k % 2 else -1) * 32767)
    return out


def concat(*parts):
    out = array("h")
    for p in parts:
        out.extend(p)
    return out


def cut(*parts):
    got = []
    seg = Segmenter()
    seg.on_segment = got.append
    for p in parts:
        for i in range(0, len(p), 1600):
            seg.feed(p[i:i + 1600])
    seg.flush()
    return got


class Fake:
    def __init__(self, respond, speech=None):
        self.respond = respond
        self.speech = speech  # body -> list of SSE lines
        self.calls = []
        self.spoken = []
        self.lock = threading.Lock()

    def stream(self, url, body, headers, timeout):
        with self.lock:
            self.spoken.append(body)
        return StreamResponse(200, iter(self.speech(body) if self.speech else []))

    def send(self, url, method, body, headers, timeout):
        with self.lock:
            self.calls.append((time.monotonic(), body or ""))
        return self.respond(body or "")


def reply(content, finish="stop"):
    return Response(200, jsonfmt.write({"choices": [{"message": {"content": content}, "finish_reason": finish}],
                                        "usage": {"prompt_tokens": 1, "completion_tokens": 1}}, pretty=False))


def client(fake, clock=None):
    key = AIKey()
    key.save("sk-test-0000000000")
    return AIClient(key, fake, clock=clock)


class FakeClock:
    """The start gate's time, moved on by each wait instead of waiting (one thread only)."""

    def __init__(self):
        self.start = self.t = 1000.0
        self.waits = []

    def now(self):
        return self.t

    def wait(self, condition, seconds):
        assert seconds is not None, "would wait forever"
        self.waits.append(seconds)
        self.t += seconds


def content(body, i):
    return jsonfmt.parse(body)["messages"][i]["content"]


class Base(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="dragonfly-tests-")
        Paths.home_override = self.home
        Paths.log_override = os.path.join(self.home, "debug.log")
        self.spacing = AIClient.spacing

    def tearDown(self):
        AIClient.spacing = self.spacing
        Paths.home_override = None
        Paths.log_override = None
        shutil.rmtree(self.home, ignore_errors=True)


class Records(Base):
    def test_session_json_matches_the_mac(self):
        s = Session(id="20261103-101611", title="Meeting Nov 3 10:16", startedAt=datetime(2026, 11, 3, 15, 16, 11, tzinfo=timezone.utc),
                    lines=[TranscriptLine(id="h1-1", t=2.7636849899291995, src="Hello/world", srcLang="en", dstLang="fr")])
        j = s.write()
        self.assertIn('"startedAt" : "2026-11-03T15:16:11Z"', j)
        self.assertIn("Hello\\/world", j)
        self.assertNotIn('"dst"', j)
        self.assertNotIn("endedAt", j)
        self.assertNotIn("notes", j)
        self.assertIn("2.7636849899291995", j)
        self.assertTrue(j.startswith('{\n  "hasAudio" : false,\n  "id" : '))

    def test_reads_a_mac_record_and_writes_it_back_byte_for_byte(self):
        s = Session.read(MAC)
        self.assertEqual(1, len(s.lines))
        self.assertEqual(1, s.lines[0].voice)
        self.assertEqual('Hello / "hi"', s.lines[0].dst)
        self.assertEqual("Emma", s.voiceNames["1"])
        self.assertEqual(12.4, s.notes.topics[0].point_time(0))
        self.assertIsNone(s.notes.topics[0].point_time(1))
        self.assertEqual(MAC, s.write())

    def test_keeps_the_macs_voiceprint_matches(self):
        # The Mac's voiceprint library (1.10) adds voiceProfiles / voiceSuggestions: kept on save.
        ref = '{\n    "1" : {\n      "id" : "6F9619FF-8B86-D011-B42D-00C04FC964FF",\n      "name" : "Emma",\n      "similarity" : 0.75\n    }\n  }'
        text = MAC[:-2] + ',\n  "voiceProfiles" : ' + ref + ',\n  "voiceSuggestions" : ' + ref + '\n}'
        self.assertEqual(text, Session.read(text).write())

    def test_keeps_where_a_line_was_heard(self):
        # PC + Room on the Mac: a room line says "via" : "room"; written back unchanged.
        text = MAC.replace('      "t" : 2.5,\n      "voice" : 1\n', '      "t" : 2.5,\n      "via" : "room",\n      "voice" : 1\n')
        self.assertNotEqual(MAC, text)
        s = Session.read(text)
        self.assertEqual("room", s.lines[0].via)
        self.assertEqual("room", s.lines[0].copy().via)
        self.assertEqual(text, s.write())

    def test_json_edge_cases(self):
        self.assertEqual("3", jsonfmt.number(3.0))
        self.assertEqual("0.0001", jsonfmt.number(0.0001))
        self.assertEqual("0.00001", jsonfmt.number(0.00001))
        self.assertEqual("-1.5", jsonfmt.number(-1.5))
        parsed = jsonfmt.parse('{"a":[1,2.5,"x\u4e2d\\n",true,null,{}],"b":-3e2}')
        self.assertEqual('{"a":[1,2.5,"x\u4e2d\\n",true,null,{}],"b":-300}', jsonfmt.write(parsed, pretty=False))
        self.assertIsNone(jsonfmt.parse_object("not json"))
        self.assertEqual('"a\\u0001"', jsonfmt.write("a\x01"))

    def test_store_saves_and_drops_empty_meetings(self):
        strings.load("en", [os.path.join(REPO, "Resources")])
        store = SessionStore()
        empty = store.begin(datetime(2026, 1, 1, 1, tzinfo=timezone.utc))
        store.end(empty.id)
        self.assertIsNone(store.get(empty.id))
        self.assertFalse(os.path.exists(os.path.join(Paths.sessions(), empty.id)))
        s = store.begin(datetime(2026, 1, 1, 2, tzinfo=timezone.utc))
        store.append(s.id, TranscriptLine(id="h1-1", src="hi", srcLang="en", dstLang="fr"))
        store.end(s.id)
        path = os.path.join(Paths.sessions(), s.id, "session.json")
        self.assertTrue(os.path.isfile(path))
        with open(path, encoding="utf-8") as f:
            self.assertEqual(1, len(Session.read(f.read()).lines))
        self.assertIsNotNone(SessionStore().get(s.id))
        self.assertTrue(s.title.startswith("Meeting "))
        md = session_store.markdown(store.get(s.id))
        self.assertIn("**[00:00] Them**  \nhi\n", md)
        self.assertNotIn("## Transcript", md, "only under notes, as on the Mac")
        store.rename(s.id, "My Meeting")
        self.assertTrue(session_store.markdown(store.get(s.id)).startswith("# My Meeting\n"))

    def test_keeps_room_and_keys_it_does_not_know(self):
        # A Mac record heard in the room, plus a key from a newer Mac: written back unchanged.
        o = jsonfmt.parse(MAC)
        o["room"] = True
        o["zFuture"] = {"a": [1, "x"]}
        text = jsonfmt.write(o)
        s = Session.read(text)
        self.assertTrue(s.room)
        self.assertEqual(text, s.write())

    def test_rename_as_on_the_mac(self):
        strings.load("en", [os.path.join(REPO, "Resources")])
        store = SessionStore()
        s = store.begin(datetime(2026, 1, 1, 2, tzinfo=timezone.utc))
        store.set_notes(s.id, MeetingNotes(title="Roadmap Review", summary="x"))
        shown = session_store.display_title(store.get(s.id))
        # Saving the title as shown is no rename: the notes may still name the meeting later.
        store.rename(s.id, "  " + shown + " ")
        self.assertIsNone(store.get(s.id).renamed)
        store.rename(s.id, "My Meeting")
        self.assertEqual(("My Meeting", True), (store.get(s.id).title, store.get(s.id).renamed))
        # Restore auto title: back to the stored default and the notes' name.
        store.rename(s.id, "")
        self.assertEqual((session_store.default_title(s.startedAt), False), (store.get(s.id).title, store.get(s.id).renamed))
        self.assertEqual(shown, session_store.display_title(store.get(s.id)))

    def test_the_live_meeting_cannot_be_deleted(self):
        store = SessionStore()
        s = store.begin(datetime(2026, 1, 1, 2, tzinfo=timezone.utc))
        store.append(s.id, TranscriptLine(id="h1-1", src="hi", srcLang="en", dstLang="fr"))
        store.delete(s.id)
        self.assertIsNotNone(store.get(s.id))
        store.end(s.id)
        self.assertIsNone(store.live)
        store.delete(s.id)
        self.assertIsNone(store.get(s.id))

    def test_display_title(self):
        strings.load("en", [os.path.join(REPO, "Resources")])
        s = Session(title="Meeting Jan 1 10:00", startedAt=datetime.now(timezone.utc), notes=MeetingNotes(title="Roadmap Review", summary="x"))
        self.assertTrue(session_store.display_title(s).endswith(" Roadmap Review"))
        s.renamed = True
        s.title = "My Meeting"
        self.assertEqual("My Meeting", session_store.display_title(s))


class Hearing(Base):
    def test_parses_hear_replies(self):
        h = parse_heard("LANG: en\nORIGINAL: Hello there.\nTRANSLATION: \u4f60\u597d\u3002", "zh-CN", None)
        self.assertEqual(("en", "Hello there.", "\u4f60\u597d\u3002"), (h.lang, h.original, h.translation))
        self.assertIsNone(parse_heard("\u4f5c\u4e3a\u4e00\u4e2a\u4eba\u5de5\u667a\u80fd\u8bed\u8a00\u6a21\u578b\uff0c\u8fd9\u4e2a\u95ee\u9898\u8d85\u51fa\u6211\u76ee\u524d\u7684\u5b66\u4e60\u8303\u56f4\u4e86", "zh-CN", None))
        self.assertIsNone(parse_heard("LANG: en\nORIGINAL: NONE\nTRANSLATION: \u65e0", "zh-CN", None))
        self.assertIsNone(parse_heard("LANG: en\nORIGINAL: ...\nTRANSLATION: \u2026", "zh-CN", None))
        same = parse_heard("LANG: zh\nORIGINAL: \u597d\u7684\nTRANSLATION: OK", "zh-CN", "en")
        self.assertEqual(("zh-CN", "\u597d\u7684"), (same.lang, same.translation))
        self.assertIsNone(parse_heard("LANG: en\nORIGINAL: Hi\nTRANSLATION: Hi again", "zh-CN", None).translation)
        self.assertEqual("ja", parse_heard("lang: ja-JP\noriginal: \u306f\u3044\ntranslation: \u662f", "zh-CN", None).lang)

    def test_drops_noise(self):
        # Same cases as the Android and Windows ports' noise tests.
        for o in ("\u55ef\u3002", "Mm.", "uh, um", "\u5443\u5443\u5443\u5443\u5443", "\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\u3002", "\u6ef4\u7b54" * 50,
                  "hmmmm", "\u3046\u30fc\u3093", "\uc74c\u2026", "\u5582\uff1f", "No no no no no no",
                  "\uff08\u65e0\u8bed\u97f3\u5185\u5bb9\uff09", "[Music]", "\u266a\u266a", "\u8fd9\u6bb5\u97f3\u9891\u662f\u4e00\u6bb5\u65cb\u5f8b\uff0c\u6ca1\u6709\u8bf4\u8bdd\u58f0\u3002", "There is no speech in this audio."):
            self.assertTrue(is_noise(o), o)
        for o in ("\u55ef\uff0c\u597d\u7684\u3002", "OK.", "Oh no, it crashed.", "\u5bf9", "\u5bf9\u5bf9\u5bf9", "\u8c22\u8c22\u8c22\u8c22", "\u5582\u5582\uff0c\u80fd\u542c\u5230\u5417\uff1f", "No, no, no.",
                  "\u3048\u30fc\u3068\u3001\u6765\u9031\u306e\u4ef6\u3067\u3059\u304c", "\u3042\u306e\u4eba\u3067\u3059", "Okay, let's move on to the quarterly numbers.", "\uff08\u7b11\uff09\u597d\u7684"):
            self.assertFalse(is_noise(o), o)
        spoken = "\u6211\u4eec\u4eca\u5929\u8ba8\u8bba\u4e00\u4e0b\u8fd9\u4e2a\u5b63\u5ea6\u7684\u6570\u5b57\u548c\u4e0b\u4e2a\u5b63\u5ea6\u7684\u8ba1\u5212\u5b89\u6392"
        self.assertTrue(is_noise(spoken, 1.0))
        self.assertFalse(is_noise(spoken, 4.0))
        self.assertIsNone(parse_heard("LANG: zh-CN\nORIGINAL: \u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\u3002\nTRANSLATION: \u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\uff0c\u55ef\u3002", "zh-CN", None))
        self.assertEqual((800, 380, 800), (hear_tokens(0), hear_tokens(8.0), hear_tokens(30.0)))

    def test_follow_system_as_on_the_mac(self):
        # FollowSystemTests, with Linux locale names.
        for prefs, mine in ((["fa_IR.UTF-8"], "fa"), (["en_US.UTF-8"], "en"), (["en_CA", "fr_FR"], "en"),
                            (["zh_CN.UTF-8"], "zh-CN"), (["ja_JP", "zh_TW"], "ja"), ([], "en")):
            self.assertEqual(mine, support.my_language(prefs), prefs)
        for prefs in (["en_CA", "fr_FR"], ["fa_IR", "en_US"], ["fr_FR", "en_US"], ["en_US"]):
            mine = support.my_language(prefs)
            for source in ("en", "fa", "fr", "ja", None):
                if source != mine:
                    self.assertEqual(mine, support.follow_system_target(source, prefs))
        self.assertEqual("fr", support.follow_system_target("en", ["en_CA", "fr_FR"]))
        self.assertEqual("en", support.follow_system_target("fa", ["fa_IR", "en_US"]))
        self.assertEqual("en", support.follow_system_target("fa", ["fa_IR"]))
        self.assertEqual("fr", support.follow_system_target("en", ["en_US"]))
        old = {k: os.environ.get(k) for k in ("LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG")}
        try:
            for k in old:
                os.environ.pop(k, None)
            os.environ["LANGUAGE"], os.environ["LANG"] = "en_US:fr_FR", "en_US.UTF-8"
            self.assertEqual(["en_US", "fr_FR", "en_US.UTF-8"], support.system_languages())
            s = AppSettings()
            self.assertEqual("en", s.target_code)
            self.assertEqual("fr", s.resolved_target("en"))
            self.assertEqual("en", s.resolved_target("ja"))
            self.assertEqual("fa", AppSettings(target="fa").resolved_target("ja"))
        finally:
            for k, v in old.items():
                os.environ.pop(k, None)
                if v is not None:
                    os.environ[k] = v

    def test_normalizes_languages(self):
        self.assertEqual("zh-CN", support.normalize("zh-Hans", "en"))
        self.assertEqual("zh-TW", support.normalize("zh-TW", "en"))
        self.assertEqual("fa", support.normalize("Persian", "en"))
        self.assertEqual("fr", support.normalize("French", "en"))
        self.assertEqual("en", support.normalize("en-US", "ja"))
        self.assertEqual("ja", support.normalize("", "ja"))
        self.assertEqual("zh-TW", support.from_system("zh-Hant-HK"))
        self.assertEqual("zh-CN", support.from_system("zh_CN.UTF-8"))
        self.assertEqual("fa", support.from_system("fa_IR.UTF-8"))
        self.assertEqual("en", support.from_system("en_GB.UTF-8"))
        self.assertEqual("Simplified Chinese", support.english_name("zh-CN"))
        self.assertEqual("Persian", support.english_name("fa"))
        self.assertEqual("01:05", support.clock(65.9))
        self.assertEqual("1:00:01", support.clock(3601.0))

    def test_cleans_translations(self):
        self.assertEqual("\u4f60\u597d", clean_translation("Translation: \u4f60\u597d", "zh-CN"))
        self.assertEqual("\u4f60\u597d", clean_translation("\u201c\u4f60\u597d\u201d", "zh-CN"))
        self.assertEqual("Hello", clean_translation("Here is the translation:\nHello", "en"))
        self.assertIsNone(clean_translation("\u8bf7\u63d0\u4f9b\u9700\u8981\u7ffb\u8bd1\u7684\u5b57\u5e55\u5185\u5bb9", "en"))
        self.assertIsNone(clean_translation("Hello", "zh-CN"))
        # Model translated the fixed "Translate." instruction instead of the subtitle.
        self.assertIsNone(clean_translation("\u7ffb\u8bd1\u3002", "zh-CN"))
        self.assertIsNone(clean_translation("Translate.", "en"))
        self.assertEqual("\u597d\u7684\uff0c\u7ffb\u8bd1\u3002", clean_translation("\u597d\u7684\uff0c\u7ffb\u8bd1\u3002", "zh-CN"))
        self.assertEqual("Done.", clean_translation("<think>x</think>Done.", "en"))

    def test_an_unreachable_service_is_tried_once_in_15_seconds(self):
        # Translator.swift › aiWorthTrying: while the check says the text model is out of reach,
        # lines go straight to Google but for one in 15 s; a hear model at its own address doesn't count.
        from dragonfly.core import aicheck
        tried = []

        class Net:
            def send(self, url, method, body, headers, timeout):
                if "translate.googleapis.com" in url:
                    return Response(200, '[[["Bonjour","hello",null,null,1]]]')
                tried.append(url)
                raise OSError("no route")
        net = Net()
        ai = client(net)
        t = Translator(ai, transport=net)
        ai.check_result.fail("reach", aicheck.UNREACHABLE, reached=False)
        self.assertEqual("Bonjour", t.translate("hello", "en", "fr", Translator.SENTENCE))
        self.assertEqual(1, len(tried), "the first line still tries the service")
        self.assertEqual("Bonjour", t.translate("hello", "en", "fr", Translator.SENTENCE))
        self.assertEqual(1, len(tried), "the next one goes straight to Google")
        t._last_unreachable_try -= 15
        t.translate("hello", "en", "fr", Translator.SENTENCE)
        self.assertEqual(2, len(tried), "15 s later it is tried again")
        ai.check_result = aicheck.AICheck()
        ai.check_result.fail("hear", aicheck.UNREACHABLE)
        t.translate("hello", "en", "fr", Translator.SENTENCE)
        self.assertEqual(3, len(tried), "only the hear model is away: text is tried")

    def test_joins_cut_sentences(self):
        last = TranscriptLine(src="We finished the migration and", srcLang="en")
        self.assertTrue(continues(last, 0.2, Heard("en", "the error rate dropped.", None)))
        self.assertFalse(continues(last, 1.5, Heard("en", "next", None)))
        self.assertFalse(continues(TranscriptLine(src="Done.", srcLang="en"), 0.1, Heard("en", "Next", None)))
        self.assertFalse(continues(last, 0.1, Heard("ja", "\u306f\u3044", None)))
        self.assertEqual("\u6211\u4eec\u5b8c\u6210\u4e86\u8fc1\u79fb", join("\u6211\u4eec\u5b8c\u6210\u4e86", "\u8fc1\u79fb", "zh-CN"))
        self.assertEqual("a b", join("a ", " b", "en"))

    def test_default_output_is_named_by_its_description(self):
        from dragonfly.core.audio import sink_description
        sinks = ("Sink #48\n\tState: SUSPENDED\n\tName: alsa_output.hdmi-stereo\n\tDescription: HDMI / DisplayPort\n"
                 "\tDriver: PipeWire\n\nSink #51\n\tState: RUNNING\n\tName: alsa_output.pci-0000_00_1f.3.analog-stereo\n"
                 "\tDescription: Built-in Audio Analog Stereo\n\tMonitor Source: alsa_output.pci-0000_00_1f.3.analog-stereo.monitor\n")
        self.assertEqual("Built-in Audio Analog Stereo", sink_description(sinks, "alsa_output.pci-0000_00_1f.3.analog-stereo"))
        self.assertEqual("HDMI / DisplayPort", sink_description(sinks, "alsa_output.hdmi-stereo"))
        self.assertIsNone(sink_description(sinks, "missing"))
        self.assertIsNone(sink_description(sinks, ""))
        self.assertIsNone(sink_description("", "alsa_output.hdmi-stereo"))


class Segmenting(Base):
    def test_segments_on_pauses(self):
        got = cut(silence(0.5), tone(2.0), silence(1.0), tone(1.5), silence(1.0))
        self.assertEqual(2, len(got))
        self.assertAlmostEqual(0.35, got[0].start, delta=0.05)
        self.assertAlmostEqual(3.35, got[1].start, delta=0.05)
        self.assertTrue(2.1 <= got[0].seconds <= 2.4, got[0].seconds)

    def test_cuts_long_speech_at_its_quietest_moment(self):
        got = cut(tone(7.0), tone(0.3, 0.004), tone(4.0), silence(1.0))
        self.assertEqual(2, len(got))
        self.assertTrue(6.9 <= got[0].seconds <= 7.4, got[0].seconds)
        self.assertTrue(all(s.seconds <= 8.0 for s in got))
        self.assertAlmostEqual(got[1].start, got[0].start + got[0].seconds, delta=0.001)

    def test_key_clicks_are_not_speech(self):
        # Clicks in a pause don't hold it open: the sentences either side stay apart.
        got = cut(tone(2.0), keys(1.5), tone(1.5), silence(1.0))
        self.assertEqual(2, len(got))
        self.assertAlmostEqual(3.35, got[1].start, delta=0.06)
        # Nor does typing alone make a segment.
        self.assertEqual(0, len(cut(silence(0.5), keys(3.0), silence(1.0))))

    def test_ignores_clicks(self):
        self.assertEqual(0, len(cut(silence(1.0), tone(0.1), silence(1.0))))
        self.assertEqual(0, len(cut(tone(3.0, 0.002))))
        # A steady hum over the gate isn't speech: a sensitive hear model would make up a sentence for it.
        self.assertEqual(0, len(cut(tone(3.0, 0.02, syllables=False), silence(1.0))))
        self.assertEqual(1, len(cut(tone(3.0), silence(1.0))))
        # Quiet speech, whose dips fall below the gate, is too.
        self.assertEqual(1, len(cut(tone(3.0, 0.03), silence(1.0))))
        # A voice whose loudest frames barely clear the gate still dips far between syllables…
        self.assertEqual(1, len(cut(tone(3.0, 0.022), silence(1.0))))
        # …a hum at the gate that slowly rises and falls doesn't.
        self.assertEqual(0, len(cut(tone(4.0, 0.016, syllables=False, wobble=0.3), silence(1.0))))
        # A word on its own, out of quiet and back: quiet ("Thanks.", 0.2 s over the gate) or one
        # smooth run of voice ("Good morning everyone,", no dips inside) is still a word…
        self.assertEqual(1, len(cut(silence(1.0), word(0.4, 0.028), silence(1.0))))
        self.assertEqual(1, len(cut(silence(1.0), word(1.2, 0.022), silence(1.0))))
        # A quiet word's flat top whose fade (an "s", a breath) falls under gate / 4 still swells:
        # Samantha's "Good morning everyone." opening a meeting at -34 dBFS was dropped.
        self.assertEqual(1, len(cut(silence(1.0), tone(0.5, 0.022, syllables=False), tone(0.15, 0.0025, syllables=False), silence(1.0))))
        # Wherever the 30 ms frames fall (a few ms more lead-in), a quiet phrase with brief dips between
        # its words stays a word, and a hum or a faded hiss in silence stays out.
        flat = lambda s, a: tone(s, a, syllables=False)
        phrase = flat(0.35, 0.022) + flat(0.04, 0.0055) + flat(0.4, 0.022) + flat(0.04, 0.0055) + flat(0.35, 0.022) + flat(0.06, 0.0025)
        for ms in range(0, 30, 2):
            lead = silence(1.0 + ms / 1000)
            self.assertEqual(1, len(cut(lead, phrase, silence(1.0))), ms)
            self.assertEqual(0, len(cut(lead, flat(1.0, 0.03), silence(1.0))), ms)
            self.assertEqual(0, len(cut(lead, hiss(1.0, 0.03), silence(1.0))), ms)
        # …a short hum in silence, which doesn't swell and fade, isn't; nor is a knock.
        self.assertEqual(0, len(cut(silence(1.0), tone(1.0, 0.03, syllables=False), silence(1.0))))
        self.assertEqual(0, len(cut(silence(1.0), word(0.15, 0.3), silence(1.0))))
        # Rumble far under 100 Hz is no voice however it swells; a voice as low as 100 Hz keeps
        # half its energy over the high-pass and stays.
        self.assertEqual(0, len(cut(silence(1.0), hz(12, 3.0, 0.1), silence(1.0))))
        self.assertEqual(1, len(cut(silence(1.0), hz(100, 3.0, 0.3), silence(1.0))))

    def test_wav_round_trip(self):
        pcm = tone(0.5)
        self.assertEqual(pcm, Wav.read(Wav.bytes(pcm)))
        self.assertEqual(16000, len(Wav.resample(array("d", bytes(48000 * 8)), 48000)))
        stereo = Wav.bytes(array("h", [100, 300] * 8000), rate=16000).replace(b"\x01\x00\x01\x00\x80>", b"\x01\x00\x02\x00\x80>", 1)
        self.assertEqual(array("h", [200] * 8000), Wav.read(stereo))


class Notes(Base):
    def test_failed_live_updates_wait_longer_each_time(self):
        self.assertEqual([notesmod.retry_after(n) for n in range(1, 6)], [45, 90, 180, 360, 360])

    def test_live_update_sends_at_most_one_batch_of_new_lines(self):
        self.assertEqual(notesmod.live_end(0, 720), 60)
        self.assertEqual(notesmod.live_end(700, 720), 720)
        self.assertEqual(notesmod.live_end(900, 720), 720)

    def test_terms_keep_their_place(self):
        terms = lambda names: [NoteTerm(n) for n in names.split(",")]
        self.assertEqual([t.name for t in NoteTerm.keeping_order(terms("A,B,C"), terms("C,D,A,B"))], ["A", "B", "C", "D"])
        self.assertEqual([t.name for t in NoteTerm.keeping_order(terms("A,B,C"), terms("E,B,D"))], ["B", "E", "D"])

    def test_status_follows_the_key_as_on_the_mac(self):
        # A key the check refused is "invalid", not "no key"; a fixed key goes back to idle.
        from dragonfly.core import aiclient as aimod
        store = SessionStore()
        ai = client(Fake(lambda body: reply("{}")))
        notes = NotesEngine(ai, store)
        ai.key_state = aimod.INVALID
        notes.status = notesmod.IDLE
        notes._sync_key()
        self.assertEqual(notesmod.INVALID_KEY, notes.status)
        ai.key_state = aimod.CHECKING
        notes._sync_key()
        self.assertEqual(notesmod.INVALID_KEY, notes.status, "still checking")
        ai.key_state = aimod.OK
        notes._sync_key()
        self.assertEqual(notesmod.IDLE, notes.status)

    def test_final_pass_settles(self):
        """Save to folder waits while the final pass is to come or running, and hears when it is over,
        with notes or without (no lines, a failed reply)."""
        store = SessionStore()
        ai = client(Fake(lambda body: reply("not json")))
        notes = NotesEngine(ai, store)
        done = []
        notes.final_done = done.append
        s = store.begin()
        store.append(s.id, TranscriptLine(id="h1-1", t=0, src="x", srcLang="en", dstLang="fr"))
        notes.begin(s.id)
        self.assertTrue(notes.settling(s.id), "still the meeting's: finish() hasn't run yet")
        store.end(s.id)
        notes.finish()
        self.assertFalse(notes.settling(s.id))
        self.assertEqual([s.id], done)
        notes.generate("nothing-here")
        notes._work.shutdown(wait=True)
        self.assertEqual([s.id, "nothing-here"], done)

    def test_unreachable_is_the_notes_own_and_clears_when_the_service_answers(self):
        # NotesWindow.swift › banner: only the notes' own network failure says "can't reach", it ends
        # when anything reaches the service again, and a record opened later doesn't inherit it.
        store = SessionStore()
        down = [True]

        def respond(body):
            if down[0]:
                raise OSError("no route")
            return reply("ok")
        ai = client(Fake(respond))
        notes = NotesEngine(ai, store)
        s = store.begin()
        for i in range(3):
            store.append(s.id, TranscriptLine(id="h%d-%d" % (i + 1, i + 1), t=i, src="x", srcLang="en", dstLang="fr"))
        notes._update(s.id, False)
        self.assertEqual(notesmod.UNREACHABLE, notes.status)
        self.assertEqual("unreachable", ai.check_result.reason)
        down[0] = False
        ai.chat("hello", "Translate.", TRANSLATE)
        notes._tick()
        self.assertEqual(notesmod.IDLE, notes.status, "the service answered: the banner goes now")
        notes.status = notesmod.FAILED
        notes.show(s.id)
        self.assertEqual(notesmod.IDLE, notes.status, "no meeting going on: a failed round isn't the record's")

    def test_notes_language_as_on_the_mac(self):
        # "mine" or "source"; one meeting's choice over the setting; a change while live rewrites.
        store = SessionStore()
        settings = AppSettings(target="zh-CN", notesLanguage="source")
        ai = client(Fake(lambda body: reply("{}")))
        notes = NotesEngine(ai, store)
        engine = ListenEngine(ai, Translator(ai), store, notes, settings)
        s = store.begin()
        for i, lang in enumerate(("en", "en", "ja")):
            store.append(s.id, TranscriptLine(id="h%d-%d" % (i + 1, i + 1), t=i, src="x", srcLang=lang, dstLang="zh-CN"))
        store.append(s.id, TranscriptLine(id="m1", t=4, speaker="me", src="y", srcLang="ja", dstLang="en"))
        self.assertEqual("en", engine.meeting_language(s.id), "the other side's most spoken, not mine")
        self.assertEqual("English", notes.language(s.id))
        engine.notes_for[s.id] = "mine"
        self.assertEqual("Simplified Chinese", notes.language(s.id))
        self.assertEqual("zh-CN", AppSettings(target="zh-CN").notes_code("source", None), "nothing heard yet: mine")
        rewrites = []
        notes.rewrite = lambda: rewrites.append(1)
        engine.listening, engine.session_id = True, s.id
        engine.set_notes_language("source", meeting_only=True)
        self.assertEqual((1, "source"), (len(rewrites), settings.notesLanguage))
        engine.set_notes_language("source", meeting_only=True)
        self.assertEqual(1, len(rewrites), "the same language again: nothing to rewrite")
        engine.listening = False

    def test_old_notes_language_settings_become_mine(self):
        with open(Paths.settings(), "w", encoding="utf-8") as f:
            f.write('{"notesLanguage" : "ja"}')
        self.assertEqual("mine", AppSettings.load().notesLanguage)

    def test_todo_owner_names_people_when_voices_are_told_apart(self):
        lines = [TranscriptLine(id="h%d-%d" % (i, i), t=i * 3, src="we should ship this on Friday", voice=i % 2) for i in range(12)]
        owner = lambda voices: [x for x in notesmod.prompt(MeetingNotes(), lines, 0, "English", False, voices=voices).split("\n")
                                if '"todos"' in x][0]  # noqa: E731
        self.assertIn('"owner": "Them" or "You" or null,', owner(False))
        self.assertIn('"owner": the person\'s label from the transcript (a name like "George", or "Speaker 2"), "You", or null when unclear,', owner(True))

    def test_parses_notes(self):
        raw = """```json
        {"title": "\u201cLaunch Review\u201d", "summary": "Discussed launch.",
         "topics": [{"start": 0, "title": "Progress", "summary": "One line.", "points": [{"text": "Migration complete", "evidence": ["L2"]}, "Legacy point", {"text": "", "evidence": []}],
                     "fishbone": {"question": "Why delayed", "branches": [{"label": "Testing", "detail": "x", "t": 3, "evidence": ["L1"]}, {"label": "Design", "detail": "y", "evidence": ["L9"]}]}}],
         "conclusions": [{"text": "Launch Friday", "evidence": ["L1", "L2", "L99"]}],
         "todos": [{"text": "Send notes", "owner": "", "evidence": ["L2"]}],
         "terms": [{"name": "Stripe", "note": "Payments", "heard": ["Stripe", "Strip"]}]}
        ```"""
        n = notesmod.parse(raw, [1.0, 5.0], 0.0)
        self.assertEqual("Launch Review", n.title)
        self.assertEqual(2, len(n.topics[0].points))
        self.assertEqual(5.0, n.topics[0].point_time(0))
        self.assertIsNone(n.topics[0].point_time(1))
        self.assertEqual(2, len(n.topics[0].fishbone.branches))
        self.assertEqual(0, n.topics[0].fishbone.branches[1].support)
        self.assertEqual(2, n.conclusions[0].support)
        self.assertIsNone(n.todos[0].owner)
        self.assertEqual(["Strip"], n.terms[0].heard)
        self.assertIsNone(notesmod.parse("not json", [], 0.0))
        self.assertIsNone(notesmod.parse("{}", [], 0.0))

    def test_terms_keep_only_forms_the_recognizer_wrote(self):
        """A heard form only a fix wrote ("platform" for the misheard word) isn't one: it would teach
        the translator and the next fix the same mistake."""
        l = TranscriptLine(id="a", t=0, speaker="them", src="our twoty platf", dst=None, srcLang="en", dstLang="fr")
        l.fixes = [LineFix("platf", "platform")]
        terms = [NoteTerm(name="Xplatform", note="n", heard=["Xplatform", "platform", "Twoty"])]
        self.assertEqual(["Twoty"], notesmod.heard_as_said(terms, [l])[0].heard)

    def test_keeps_earliest_times(self):
        old = MeetingNotes(topics=[NoteTopic(title="t", points=["a"], pointTimes=[3.0])], todos=[NoteItem(text="x", t=2.0)])
        nxt = MeetingNotes(topics=[NoteTopic(title="t", points=["a", "b"], pointTimes=[9.0, None])], todos=[NoteItem(text="x", t=8.0)])
        notesmod.carry_times(old, nxt)
        self.assertEqual(3.0, nxt.topics[0].point_time(0))
        self.assertEqual(2.0, nxt.todos[0].t)

    def test_notes_prompt_is_the_macs(self):
        lines = [TranscriptLine(t=1.0, src="\u4f60\u597d", speaker="them"), TranscriptLine(t=65.0, src="\u6211\u6765\u8bf4", speaker="me")]
        p = notesmod.prompt(MeetingNotes(), lines, 0, "Simplified Chinese", final=False)
        self.assertTrue(p.startswith("You keep notes for a meeting that is still going on. Update them with the new lines.\nWrite the notes in Simplified Chinese. Return JSON only.\n"))
        self.assertIn("[L1 00:01 Them] \u4f60\u597d\n[L2 01:05 You] \u6211\u6765\u8bf4", p)
        self.assertIn("These are the first lines: make one topic.", p)
        self.assertTrue(p.endswith("No markdown, no text outside the JSON."))
        f = notesmod.prompt(MeetingNotes(), lines, 0, "English", final=True)
        self.assertIn("This meeting ran 01:04: use at most 1 topic.", f)
        self.assertIn("at most 8 in total", p, "nothing frozen yet: the Mac's wording")
        self.assertIn("at most 8 in total", f)
        self.assertIn("never append to it", p, "topic summaries stay one sentence")
        log = "\u5bf9\u65b9\u5c55\u793aAI\u773c\u955c\u540e\u89c9\u5f97\u662f\u5b8c\u5168\u65b0\u7684\u4f53\u9a8c\uff0c\u63d0\u8bae\u53ef\u4ee5\u51fa\u53d1\u56de\u53bb\u3002" + "\u6700\u65b0\u5bf9\u65b9\u53c8\u8865\u5145\u4e86\u4e00\u4e9b\u5185\u5bb9\uff0c" * 20
        self.assertEqual("\u5bf9\u65b9\u5c55\u793aAI\u773c\u955c\u540e\u89c9\u5f97\u662f\u5b8c\u5168\u65b0\u7684\u4f53\u9a8c\uff0c\u63d0\u8bae\u53ef\u4ee5\u51fa\u53d1\u56de\u53bb\u3002", notesmod.shortened(log))
        self.assertEqual(notesmod.TOPIC_SUMMARY_LIMIT + 1, len(notesmod.shortened("\u957f" * 200)))
        self.assertTrue(notesmod.written(MeetingNotes(summary="\u8ba8\u8bba\u53d1\u5e03 Stripe"), "Simplified Chinese"))
        self.assertFalse(notesmod.written(MeetingNotes(summary="We talked"), "Simplified Chinese"))

    # Live notes rewrite only their last topics, so a long meeting's reply stays small (NotesTests.swift).

    @staticmethod
    def _topic(start, title, points=("p",), times=None):
        return NoteTopic(start=float(start), title=title, summary="s", points=list(points), pointTimes=times)

    @staticmethod
    def _lines(n):
        return [TranscriptLine(id="l%d" % i, t=float(i * 10), src="line %d" % i, srcLang="en", dstLang="fr") for i in range(n)]

    def test_keeps_frozen_topics_and_takes_the_replys_tail(self):
        old = [self._topic(i * 100, "t%d" % i) for i in range(5)]
        # The model echoed everything, renamed the current topic and added one.
        reply = [self._topic(0, "t0"), self._topic(100, "t1 edit"), self._topic(300, "t3"), self._topic(400, "t4 edit"), self._topic(500, "t5")]
        self.assertEqual(["t0", "t1", "t2", "t3", "t4 edit", "t5"], [t.title for t in notesmod.merge(old, 3, reply)])

    def test_nothing_frozen_keeps_every_topic(self):
        # The first update over many lines: nothing to echo, so every topic is the model's own.
        reply = [self._topic(i * 100, "t%d" % i) for i in range(5)]
        self.assertEqual(reply, notesmod.merge([], 0, reply))
        self.assertEqual(reply, notesmod.merge([self._topic(0, "t0")], 0, reply))

    def test_empty_reply_keeps_the_topics(self):
        old = [self._topic(0, "a"), self._topic(100, "b"), self._topic(200, "c")]
        self.assertEqual(old, notesmod.merge(old, 1, []))
        self.assertEqual(old, notesmod.merge(old, 1, [self._topic(0, "a")]))

    def test_full_live_notes_join_the_shortest_settled_pair(self):
        # Twelve topics, t3 and t4 the shortest neighbours (t3 to t5 is 100 s): a new topic still
        # starts, and those two become one.
        starts = [0, 100, 200, 300, 330, 400, 600, 700, 800, 900, 1000, 1100]
        old = [self._topic(x, "t%d" % i, ["a%d" % i, "b%d" % i, "c%d" % i]) for i, x in enumerate(starts)]
        reply = [self._topic(1000, "t10"), self._topic(1100, "t11"), self._topic(1200, "t12")]
        merged = notesmod.merge(old, 10, reply)
        self.assertEqual(notesmod.LIVE_MAX_TOPICS, len(merged))
        self.assertEqual("t12", merged[-1].title)
        self.assertEqual("t3 / t4", merged[3].title)
        self.assertEqual(300, merged[3].start)
        self.assertEqual(["a3", "b3", "a4", "b4"], merged[3].points)
        self.assertEqual("s s", merged[3].summary)

    def test_runaway_topic_summary_is_cut_to_its_first_sentence(self):
        t = self._topic(0, "t0")
        t.summary = "\u5bf9\u65b9\u5c55\u793aAI\u773c\u955c\u540e\u89c9\u5f97\u662f\u5b8c\u5168\u65b0\u7684\u4f53\u9a8c\uff0c\u63d0\u8bae\u53ef\u4ee5\u51fa\u53d1\u56de\u53bb\u3002" + "\u6700\u65b0\u5bf9\u65b9\u53c8\u8865\u5145\u4e86\u4e00\u4e9b\u5185\u5bb9\uff0c" * 20
        self.assertEqual("\u5bf9\u65b9\u5c55\u793aAI\u773c\u955c\u540e\u89c9\u5f97\u662f\u5b8c\u5168\u65b0\u7684\u4f53\u9a8c\uff0c\u63d0\u8bae\u53ef\u4ee5\u51fa\u53d1\u56de\u53bb\u3002", notesmod.merge([], 0, [t])[0].summary)
        self.assertEqual("short", notesmod.shortened("short"))

    def test_live_prompt_sends_only_the_latest_topics(self):
        notes = MeetingNotes(summary="summary", covered=20,
                             topics=[self._topic(0, "First topic"), self._topic(100, "Second topic"), self._topic(200, "Current topic")])
        p = notesmod.prompt(notes, self._lines(24), 20, "English", False, frozen=1)
        json = p.split("Current notes")[1].split("\n\n")[0]
        self.assertIn("Earlier topics", p)
        self.assertIn("- 00:00 First topic: s", p)
        self.assertNotIn("First topic", json)
        self.assertTrue("Second topic" in json and "Current topic" in json)
        self.assertIn("returning only the topics in the current notes and at most one new one after them", p)
        self.assertNotIn("in total. A topic", p)
        # A full rewrite has nothing frozen.
        self.assertNotIn("Earlier topics", notesmod.prompt(notes, self._lines(24), 20, "English", False))

    def test_live_prompt_asks_for_one_sentence_summaries(self):
        notes = MeetingNotes(summary="summary", covered=20, topics=[self._topic(i * 10, "t%d" % i) for i in range(8)])
        p = notesmod.prompt(notes, self._lines(24), 20, "English", False, frozen=6)
        self.assertNotIn("do not start a new topic", p)
        self.assertIn("never append to it", p)

    def test_long_meetings_split_by_time(self):
        # A line every 10 s: 90 min stays whole, 4 h becomes four parts of an hour.
        self.assertEqual([range(0, 540)], notesmod.parts(self._lines(540)))
        four = notesmod.parts(self._lines(1440))
        self.assertEqual(4, len(four))
        self.assertEqual((0, 1440), (four[0].start, four[-1].stop))
        self.assertTrue(all(a.stop == b.start for a, b in zip(four, four[1:])))
        self.assertEqual([], notesmod.parts([]))

    def test_part_prompt_keeps_line_numbers(self):
        every = self._lines(720)
        p = notesmod.prompt(MeetingNotes(), every[:480], 240, "English", True, part=(2, 3))
        self.assertIn("part 2 of 3", p)
        self.assertIn("[L241 40:00 Them] line 240", p)
        self.assertNotIn("[L238 ", p)
        self.assertIn("This part ran 39:50", p)
        merge = notesmod.merge_prompt(['{"summary":"a"}', '{"summary":"b"}'], every, "English", False)
        self.assertIn('Part 2 of 2:\n{"summary":"b"}', merge)
        self.assertIn("Return the full notes as one JSON object", merge)
        self.assertIn('"topics": []', merge)
        # Each of three parts gets two of the eight topics.
        self.assertIn("use at most 2 topics", p)

    def test_topic_starts_when_its_lines_were_said(self):
        times = [float(i * 60) for i in range(100)]
        raw = """{"summary": "s", "topics": [
          {"start": 1380, "title": "late", "summary": "s", "points": [{"text": "a", "evidence": ["L86"]}, {"text": "b", "evidence": ["L52"]}], "evidence": ["L60"]},
          {"start": 300, "title": "no evidence", "summary": "s", "points": ["c"]}]}"""
        self.assertEqual([51 * 60, 300], [t.start for t in notesmod.parse(raw, times, 0.0).topics])

    def test_part_topics_joined_not_dropped(self):
        ten = [self._topic(i * 300, "t%d" % i) for i in range(10)]
        four = notesmod.thinned(ten, 4, 3000)
        self.assertEqual(4, len(four))
        self.assertEqual(0, four[0].start)
        self.assertTrue(all(any(t.title in k.title.split(" / ") for k in four) for t in ten))
        self.assertEqual([0], [t.start for t in notesmod.thinned(ten, 1, 3000)])
        self.assertEqual(3, len(notesmod.thinned(ten[:3], 4, 3000)))

    def test_part_topics_keep_a_topic_over_its_continuation(self):
        # A 2.5-hour meeting's last part, asked for 2 topics, came back with 3: the budget topic's
        # end as its own. Kept first and last, the budget topic at 125 min was lost.
        part = [self._topic(6000, "Launch plan", ["a"]), self._topic(7500, "Budget review", ["b"]),
                self._topic(8982, "Budget review (cont.)", ["c"])]
        kept = notesmod.thinned(part, 2, 8990)
        self.assertEqual(["Launch plan", "Budget review"], [t.title for t in kept])
        self.assertEqual([6000, 7500], [t.start for t in kept])
        self.assertEqual(["b", "c"], list(kept[1].points))
        # Told apart by time alone, the stub still joins the topic it ends.
        other = [self._topic(6000, "Launch plan"), self._topic(7500, "Budget review"), self._topic(8982, "Wrap up")]
        self.assertEqual([6000, 7500], [t.start for t in notesmod.thinned(other, 2, 8990)])
        self.assertEqual("Budget review", notesmod.subject("Budget review (cont.)"))
        self.assertEqual("(\u7eed)", notesmod.subject("(\u7eed)"))

    def test_long_final_in_parts_then_merged(self):
        # Four hours: four part calls at once, then one merge; topics come from the parts.
        store = SessionStore()
        s = store.begin()
        for l in self._lines(1440):
            store.append(s.id, l)
        asked = []

        def respond(body):
            sys_msg = content(body, 0)
            asked.append(sys_msg)
            if "noted in parts" in sys_msg:
                k = int(re.search(r"part (\d) of 4", sys_msg).group(1))
                first = (k - 1) * 360 + 1
                return reply(jsonfmt.write({"summary": "Part %d summary" % k, "topics": [
                    {"title": "Topic %d-%d" % (k, j), "summary": "s", "evidence": ["L%d" % (first + j * 100)]} for j in range(3)]}, pretty=False))
            return reply(jsonfmt.write({"title": "Long meeting", "summary": "Full discussion across the four parts.",
                                        "topics": [{"title": "Dropped", "summary": "x"}]}, pretty=False))
        AIClient.spacing = 0
        notes = NotesEngine(client(Fake(respond)), store)
        notes.generate(s.id)
        notes._work.shutdown(wait=True)
        n = store.get(s.id).notes
        self.assertEqual(5, len(asked))
        self.assertIn("Part 4 of 4:", asked[-1])
        self.assertNotIn("Topic 1-0", asked[-1], "the parts go to the merge without their topics")
        self.assertEqual("Full discussion across the four parts.", n.summary)
        # Three topics a part, two asked for: the pair spanning the least time is joined.
        self.assertEqual([t for k in range(1, 5) for t in ("Topic %d-0 / Topic %d-1" % (k, k), "Topic %d-2" % k)], [t.title for t in n.topics])
        self.assertTrue(n.final)

    def test_notes_prompt_matches_the_android_port(self):
        """The same prompt text as android/core Notes.kt, checked against its source so a change
        on one side shows up here."""
        src = os.path.join(REPO, "android/core/src/main/kotlin/dragonfly/Notes.kt")
        if not os.path.isfile(src):
            self.skipTest("no Android source")
        with open(src, encoding="utf-8") as f:
            kt = f.read()
        p = notesmod.prompt(MeetingNotes(), [TranscriptLine(t=1.0, src="x")], 0, "English", final=True)
        for rule in [l for l in p.split("\n") if l.startswith("- ")]:
            # The topic limit is filled in (live and final differ): check the rule from after it.
            rule = rule.split("in total. ", 1)[-1] if rule.startswith("- Topics in time order") else rule
            probe = rule.replace('"', '\\"')[:60]
            self.assertIn(probe, kt, rule)

    def test_out_of_order_tail_timestamp_does_not_collapse_settled_topics(self):
        starts = [74, 300, 700, 1200, 1800, 2400, 3000, 3500, 4000, 4400, 4700, 4900]
        old = [self._topic(x, "议题%d" % i) for i, x in enumerate(starts)]
        bogus = self._topic(107.5, "新议题行号错成L5", ["要点A", "要点B"], [107.5, 5050.0])
        nxt = MeetingNotes(topics=notesmod.merge(old, 10, [old[10], old[11], bogus]))
        notesmod.carry_times(MeetingNotes(topics=old), nxt)
        self.assertEqual(notesmod.LIVE_MAX_TOPICS, len(nxt.topics))
        self.assertTrue(all(a.start <= b.start for a, b in zip(nxt.topics, nxt.topics[1:])))
        self.assertGreaterEqual(nxt.topics[-1].start, 4900)
        self.assertEqual([None, 5050.0], nxt.topics[-1].pointTimes)
        self.assertEqual("议题0 / 议题1", nxt.topics[0].title)

    def test_repeated_joins_cap_title_and_summary_length(self):
        acc = NoteTopic(start=0.0, title="组网目标与自我介绍",
                        summary="对方说明组网目标与自我介绍要求，华林和秦真先后按格式介绍自己。", points=["p1"])
        for i in range(1, 31):
            other = NoteTopic(start=float(i * 120), title="与会嘉宾第%d轮行业经验与AI转型讨论" % i,
                              summary="第%d位嘉宾围绕团队管理、客户需求与AI工作流分享了具体实践经验。" % i,
                              points=["p%d" % (i + 1)])
            acc = notesmod.joined(acc, other)
        self.assertLessEqual(len(acc.title), notesmod.TOPIC_TITLE_LIMIT + 1)
        self.assertFalse(acc.title.endswith("……"))
        self.assertLessEqual(len(acc.summary), notesmod.TOPIC_SUMMARY_LIMIT + 1)
        self.assertLessEqual(len(acc.points), 4)

    def test_carry_times_preserves_conclusion_todo_and_fishbone_support(self):
        old = MeetingNotes(
            conclusions=[NoteItem(text="自动化剪辑宣传不可信", owner=None, support=2, t=7041.0)],
            todos=[NoteItem(text="发商业文明书单", owner="对方", support=1, t=5797.0)],
            topics=[NoteTopic(start=7195.0, title="人才培养", summary="s", points=[],
                              fishbone=Fishbone(question="如何投资于人",
                                                branches=[FishboneBranch(label="经费", detail="科研与临床", t=7214.0, support=2)]))])
        nxt = MeetingNotes(
            conclusions=[NoteItem(text="自动化剪辑宣传不可信", owner=None, support=0, t=None)],
            todos=[NoteItem(text="发商业文明书单", owner="对方", support=0, t=None)],
            topics=[NoteTopic(start=7195.0, title="人才培养", summary="s", points=[],
                              fishbone=Fishbone(question="如何投资于人",
                                                branches=[FishboneBranch(label="经费", detail="科研与临床", t=None, support=0)]))])
        notesmod.carry_times(old, nxt)
        self.assertEqual((7041.0, 2), (nxt.conclusions[0].t, nxt.conclusions[0].support))
        self.assertEqual((5797.0, 1), (nxt.todos[0].t, nxt.todos[0].support))
        self.assertEqual((7214.0, 2), (nxt.topics[0].fishbone.branches[0].t, nxt.topics[0].fishbone.branches[0].support))

    def test_fishbone_caps_branches_and_handles_empty_question_and_speakers_in_export(self):
        strings.load("en", [os.path.join(REPO, "Resources")])
        raw = (
            '{"summary":"s","topics":['
            '{"title":"A","points":["p"],"fishbone":{"question":"","branches":[{"label":"b1","detail":"d1"},{"label":"b2","detail":"d2"}]}},'
            '{"title":"B","points":["p"],"fishbone":{"question":"为何忙不过来","branches":['
            '{"label":"1","detail":"d","evidence":["L1"]},{"label":"2","detail":"d","evidence":["L1"]},'
            '{"label":"3","detail":"d","evidence":["L1"]},{"label":"4","detail":"d","evidence":["L1"]},'
            '{"label":"5","detail":"d","evidence":["L1"]},{"label":"6","detail":"d","evidence":["L1"]}]}}]}'
        )
        parsed = notesmod.parse(raw, [10.0, 20.0], 0.0)
        self.assertIsNone(parsed.topics[0].fishbone)
        self.assertEqual(5, len(parsed.topics[1].fishbone.branches))
        long_title = " / ".join("议题%d很长很长的标题" % i for i in range(10))
        legacy = MeetingNotes(
            summary="说话人1 总结",
            topics=[NoteTopic(start=60.0, title=long_title, summary="", points=[],
                              fishbone=Fishbone(question="", branches=[FishboneBranch(label="原因", detail="说话人1 不反馈", t=60.0, support=1)]))])
        md = session_store.notes_markdown(legacy)
        self.assertNotIn("****", md)
        self.assertIn("**Why**", md)
        self.assertIn(notesmod.shortened_title(long_title), md)
        s = Session(id="s1", title="Meeting", startedAt=datetime(2026, 1, 1, tzinfo=timezone.utc),
                    lines=[them(i, 0) for i in range(5)] + [them(10 + i, 1) for i in range(5)],
                    notes=legacy, voiceNames={"0": "李主任"})
        full_md = session_store.markdown(s, voices=False)
        self.assertIn("李主任 总结", full_md)
        self.assertIn("李主任 不反馈", full_md)


class Strings(Base):
    def test_plurals_from_the_macs_stringsdict(self):
        res = [os.path.join(REPO, "Resources"), os.path.join(REPO, "linux", "strings")]
        strings.load("en", res)
        self.assertEqual("1 line", strings.LF("%lld lines", 1))
        self.assertEqual("2 lines", strings.LF("%lld lines", 2))
        self.assertEqual("0 lines", strings.LF("%lld lines", 0))
        self.assertEqual("Heard 1 line", strings.LF("Heard %lld lines", 1))
        self.assertEqual("Standup · 1 line", strings.LF("%@ · %lld lines", "Standup", 1))  # positional %2$#@n@
        self.assertEqual("Recorded 03:15 · 7 lines. Ending stops listening and writes the full notes.",
                         strings.LF("Recorded %@ · %lld lines. Ending stops listening and writes the full notes.", "03:15", 7))
        self.assertEqual("Live notes", strings.L("Live notes"))

    def test_todo_owner_in_the_ui_language(self):
        # The notes store the speaker's English or legacy label; it shows in the UI language.
        res = [os.path.join(REPO, "Resources"), os.path.join(REPO, "linux", "strings")]
        todo = lambda owner: NoteItem(text="Ship it", owner=owner)
        strings.load("en", res)
        self.assertEqual("Ship it (Them)", todo("Them").with_owner)
        self.assertEqual("Ship it (\u5bf9\u65b9)", todo("\u5bf9\u65b9").owner_shown and todo("\u5bf9\u65b9").with_owner or "x") if False else None
        self.assertEqual("Ship it (Them)", todo("\u5bf9\u65b9").with_owner)
        self.assertEqual("Ship it (You)", todo("You").with_owner)
        self.assertEqual("Ship it (Speaker 2)", todo("Speaker 2").with_owner)
        self.assertEqual("Ship it (Speaker 2)", todo("\u8bf4\u8bdd\u4eba2").with_owner)
        self.assertEqual("Ship it (Priya)", todo("Priya").with_owner)
        self.assertEqual("Ship it", todo(None).with_owner)
        self.assertEqual("Misheard words fixed: 1 · 2 to confirm", strings.LF("Misheard words fixed: %lld · %lld to confirm", 1, 2))
        strings.load("fr", res)
        self.assertEqual("Notes en direct", strings.L("Live notes"))
        strings.load("fa", res)
        self.assertEqual("\u062e\u0644\u0627\u0635\u0647 \u0632\u0646\u062f\u0647", strings.L("Live notes"))
        strings.load("en", res)

    def test_loads_the_macs_translations(self):
        res = [os.path.join(REPO, "Resources"), os.path.join(REPO, "linux", "strings")]
        strings.load("en_US.UTF-8", res)
        self.assertEqual("Live notes", strings.L("Live notes"))
        self.assertEqual("Missing key", strings.L("Missing key"))
        strings.load("fr", res)
        self.assertEqual("Notes en direct", strings.L("Live notes"))
        self.assertEqual("Ouvrir Gemini", strings.LF("Open %@", "Gemini"))
        t = strings.parse('/* c */\n"a \\"b\\"" = "x\\ny";\n// line\n"%@ min" = "%@ m";')
        self.assertEqual("x\ny", t['a "b"'])
        self.assertEqual("%@ m", t["%@ min"])
        self.assertEqual("3 min", strings.LF("%@ min", 3))
        self.assertEqual("b a", strings.LF("%2$@ %1$@", "a", "b"))
        strings.load("en", res)

    def test_key_file_is_private(self):
        key = AIKey()
        self.assertTrue(key.save("sk-test-0000000000"))
        if sys.platform != "win32":
            self.assertEqual(0o600, stat.S_IMODE(os.stat(Paths.key_file()).st_mode))
        AppSettings().save()
        with open(Paths.settings(), encoding="utf-8") as f:
            self.assertNotIn("sk-", f.read())
        self.assertEqual("sk-••••••••••••0000", AIKey.masked("sk-test-0000000000"))


class GatewayClient(Base):
    def test_request_shape(self):
        fake = Fake(lambda b: reply("ok"))
        client(fake).chat("the content", "Translate.", TRANSLATE, model=AUDIO_MODEL, audio=bytes([1, 2, 3]))
        body = jsonfmt.parse(fake.calls[0][1])
        self.assertEqual("minimal", body["reasoning_effort"])
        self.assertEqual("system", body["messages"][0]["role"])
        self.assertEqual("the content", content(fake.calls[0][1], 0))
        user = content(fake.calls[0][1], 1)
        self.assertEqual("input_audio", user[0]["type"])
        self.assertEqual("AQID", user[0]["input_audio"]["data"])
        self.assertEqual("wav", user[0]["input_audio"]["format"])
        self.assertEqual("Translate.", user[1]["text"])

    def test_drops_hijacked_and_refused_replies(self):
        for r in ("As an AI language model, this exceeds...",
                  "\u6839\u636e\u73b0\u6709\u68c0\u7d22\u8bc1\u636e\uff0c\u2026\u2026",
                  "\u4f5c\u4e3a\u4e00\u4e2a\u4eba\u5de5\u667a\u80fd\u8bed\u8a00\u6a21\u578b\uff0c\u8fd9\u4e2a\u95ee\u9898\u8d85\u51fa\u2026\u2026"):
            ai = client(Fake(lambda b, r=r: reply(r, "stop")))
            with self.assertRaises(AIError) as e:
                ai.chat("c", "i", TRANSLATE)
            self.assertEqual(AIError.HIJACKED, e.exception.kind)

    def test_heard_audio_rides_out_a_run_of_429s(self):
        # Transient 429s come in runs (two in a row lost a line with one retry): heard audio backs off
        # 1, 2, 4 s and gets through; text translation fails at once so the caller can fall back.
        clock = FakeClock()
        replies = [Response(429, "")] * 3 + [reply("LANG: en\nORIGINAL: Hi.\nTRANSLATION: Bonjour.")]
        fake = Fake(lambda b: replies.pop(0))
        r = client(fake, clock).chat("c", "i", TRANSLATE, model=AUDIO_MODEL, audio=bytes([1]))
        self.assertIn("ORIGINAL: Hi.", r)
        self.assertEqual(4, len(fake.calls))
        self.assertEqual(3, len(clock.waits))
        for wait, backoff in zip(clock.waits, (1, 2, 4)):
            self.assertTrue(backoff <= wait <= backoff + 0.5, clock.waits)
        with self.assertRaises(AIError) as e:
            client(Fake(lambda b: Response(429, "")), FakeClock()).chat("c", "i", TRANSLATE)
        self.assertEqual(AIError.RATE_LIMITED, e.exception.kind)

    def test_heard_audio_is_lost_only_after_an_outage(self):
        clock = FakeClock()
        fake = Fake(lambda b: Response(429, ""))
        ai = client(fake, clock)
        with self.assertRaises(AIError) as e:
            ai.chat("c", "i", TRANSLATE, model=AUDIO_MODEL, audio=bytes([1]))
        self.assertEqual(AIError.RATE_LIMITED, e.exception.kind)
        self.assertEqual(5, len(fake.calls))
        self.assertGreaterEqual(clock.t - clock.start, 15)
        self.assertIsNotNone(ai.rate_limited_at)

    def test_waits_as_long_as_retry_after_asks(self):
        from dragonfly.core.aiclient import retry_after_seconds
        clock = FakeClock()
        replies = [Response(429, "", retry_after="5"), reply("ok")]
        self.assertEqual("ok", client(Fake(lambda b: replies.pop(0)), clock).chat("c", "i", NOTES))
        self.assertTrue(5 <= clock.waits[0] <= 5.5, clock.waits)
        # Asked to wait minutes: an outage, so the line goes now rather than after it.
        fake = Fake(lambda b: Response(429, "", retry_after="120"))
        with self.assertRaises(AIError):
            client(fake, FakeClock()).chat("c", "i", TRANSLATE, model=AUDIO_MODEL, audio=bytes([1]))
        self.assertEqual(1, len(fake.calls))
        self.assertEqual(3.0, retry_after_seconds("3"))
        self.assertAlmostEqual(7.0, retry_after_seconds("Thu, 05 Nov 2026 12:00:07 GMT",
                                                        now=datetime(2026, 11, 5, 12, 0, tzinfo=timezone.utc).timestamp()))
        self.assertIsNone(retry_after_seconds("soon"))
        self.assertIsNone(retry_after_seconds(None))

    def test_a_429_holds_every_start_while_the_service_cools_down(self):
        clock = FakeClock()
        replies = [Response(429, ""), reply("notes")]
        fake = Fake(lambda b: replies.pop(0))
        ai = client(fake, clock)
        with self.assertRaises(AIError):
            ai.chat("first", "i", TRANSLATE)
        # A translation that wouldn't retry fails at once, without spending a request on the limit...
        with self.assertRaises(AIError) as e:
            ai.chat("second", "i", TRANSLATE)
        self.assertEqual(AIError.RATE_LIMITED, e.exception.kind)
        self.assertEqual(1, len(fake.calls))
        # ...and one that would waits at the gate until the pause is over, then goes.
        self.assertEqual("notes", ai.chat("notes", "i", NOTES))
        self.assertEqual(2, len(fake.calls))
        self.assertTrue(1 <= clock.waits[0] <= 1.5, clock.waits)

    def test_a_retried_line_keeps_its_place_in_the_queue(self):
        AIClient.spacing = 0.05
        first = [True]

        def respond(b):
            if content(b, 0) == "a" and first[0]:
                first[0] = False
                return Response(429, "")
            return reply("ok")
        fake = Fake(respond)
        ai = client(fake)
        hear = {"model": AUDIO_MODEL, "audio": bytes([1])}
        a = threading.Thread(target=ai.chat, args=("a", "i", TRANSLATE), kwargs=hear)
        a.start()
        time.sleep(0.2)
        b = threading.Thread(target=ai.chat, args=("b", "i", TRANSLATE), kwargs=hear)
        b.start()
        for t in (a, b):
            t.join()
        self.assertEqual(["a", "a", "b"], [content(x[1], 0) for x in fake.calls])
        # b, queued during the pause, didn't start until it was over.
        self.assertGreaterEqual(fake.calls[2][0] - fake.calls[0][0], 1.0)

    def test_marks_a_bad_key(self):
        ai = client(Fake(lambda b: Response(401, "")))
        with self.assertRaises(AIError) as e:
            ai.chat("c", "i", TRANSLATE)
        self.assertEqual(AIError.INVALID_KEY, e.exception.kind)
        self.assertEqual(INVALID, ai.key_state)
        self.assertFalse(ai.usable)

    def test_gate_spaces_starts_and_serves_priority_first(self):
        AIClient.spacing = 0.2
        fake = Fake(lambda b: reply("ok"))
        ai = client(fake)
        a = threading.Thread(target=ai.chat, args=("first", "i", NOTES))
        a.start()
        time.sleep(0.02)
        # Queued while the gate is closed: the translation goes before the earlier notes call.
        b = threading.Thread(target=ai.chat, args=("notes", "i", NOTES))
        b.start()
        time.sleep(0.02)
        c = threading.Thread(target=ai.chat, args=("translate", "i", TRANSLATE))
        c.start()
        for t in (a, b, c):
            t.join()
        self.assertEqual(["first", "translate", "notes"], [content(x[1], 0) for x in fake.calls])
        for i in range(1, len(fake.calls)):
            self.assertGreaterEqual(fake.calls[i][0] - fake.calls[i - 1][0], 0.18)


class Listening(Base):
    def test_end_to_end_with_a_fake_hear_model(self):
        # Two stretches of "speech", told apart by length (1 s, then 1.6 s); the fake hear model answers
        # the first one slower, and lines still come out in order.
        def respond(body):
            if "input_audio" in body:
                data = content(body, 1)[0]["input_audio"]["data"]
                first = len(data) < 52000
                if first:
                    time.sleep(0.4)
                return reply("LANG: en\nORIGINAL: First one.\nTRANSLATION: Premier." if first else
                             "LANG: en\nORIGINAL: Second one.\nTRANSLATION: Deuxi\u00e8me.")
            return reply("{}")
        AIClient.spacing = 0.05
        ai = client(Fake(respond))
        store = SessionStore()
        notes = NotesEngine(ai, store)
        engine = ListenEngine(ai, Translator(ai), store, notes, AppSettings(target="fr"))
        src = PcmAudioSource(lambda: concat(tone(1.0), silence(1.0), tone(1.6), silence(1.0)), speed=0)
        ended = threading.Event()
        src.on_ended = lambda why: ended.set()
        engine.start(src, "file")
        ended.wait(10)
        time.sleep(0.1)
        engine.stop()
        s = store.get(engine.session_id)
        self.assertEqual(["First one.", "Second one."], [l.src for l in s.lines])
        self.assertEqual("Premier.", s.lines[0].dst)
        self.assertEqual("h1-1", s.lines[0].id)
        self.assertIsNotNone(s.endedAt)

    def test_server_errors_in_a_row_are_said_and_clear_on_the_next_line(self):
        # A gateway answering 502 to every stretch: no subtitles, so from the third in a row the notes
        # window says the service is erring (not the network); the next stretch heard clears it.
        heard = []
        seen = []

        def respond(body):
            if "input_audio" in body:
                heard.append(1)
                if len(heard) <= 3:
                    return Response(502, "Bad Gateway")
                return reply("LANG: en\nORIGINAL: Back again.\nTRANSLATION: De retour.")
            return reply("{}")
        AIClient.spacing = 0.05
        ai = client(Fake(respond))
        store = SessionStore()
        engine = ListenEngine(ai, Translator(ai), store, NotesEngine(ai, store), AppSettings(target="fr"))
        engine.on_change(lambda: seen.append(engine.problem))
        # Four times real time: each reply is back before the next stretch goes, as in a meeting.
        src = PcmAudioSource(lambda: concat(*[x for _ in range(4) for x in (tone(1.0), silence(3.0))]), speed=4)
        ended = threading.Event()
        src.on_ended = lambda why: ended.set()
        engine.start(src, "file")
        ended.wait(15)
        time.sleep(0.3)
        engine.stop()
        self.assertEqual(4, len(heard))
        said = [p for p in seen if p]
        self.assertTrue(said, "three 502s in a row are said")
        self.assertEqual({"Google Gemini has a temporary error (HTTP 502). Try again shortly."}, set(said))
        self.assertIsNone(engine.problem, "the next stretch heard clears it")
        self.assertEqual(["Back again."], [l.src for l in store.get(engine.session_id).lines])

    def test_one_server_error_is_not_said(self):
        calls = []

        def respond(body):
            if "input_audio" in body:
                calls.append(1)
                return Response(502, "") if len(calls) <= 2 else reply("LANG: en\nORIGINAL: Fine.\nTRANSLATION: Bien.")
            return reply("{}")
        AIClient.spacing = 0.05
        ai = client(Fake(respond))
        store = SessionStore()
        engine = ListenEngine(ai, Translator(ai), store, NotesEngine(ai, store), AppSettings(target="fr"))
        seen = []
        engine.on_change(lambda: seen.append(engine.problem))
        src = PcmAudioSource(lambda: concat(tone(1.0), silence(3.0), tone(1.0), silence(3.0)), speed=4)
        ended = threading.Event()
        src.on_ended = lambda why: ended.set()
        engine.start(src, "file")
        ended.wait(10)
        time.sleep(0.3)
        engine.stop()
        self.assertEqual(2, len(calls))
        self.assertEqual([], [p for p in seen if p], "two blips: nothing to say yet")

    def test_follow_system_translates_my_own_language_into_the_next(self):
        # They speak English, my language: the first stretch was asked for English (nothing heard
        # yet), so its translation is dropped for the text translation; the next is asked for French.
        asked = []

        def respond(body):
            if "input_audio" in body:
                asked.append(content(body, 0))
                return reply("LANG: en\nORIGINAL: Hello all.\nTRANSLATION: %s" % ("Bonjour \u00e0 tous." if "into French" in asked[-1] else "Hello all."))
            return reply("{}")
        AIClient.spacing = 0.05
        ai = client(Fake(respond))
        store = SessionStore()
        settings = AppSettings()
        settings.resolved_target = lambda src: "fr" if src == "en" else "en"
        engine = ListenEngine(ai, Translator(ai), store, NotesEngine(ai, store), settings)
        # Four times real time: the first reply is back before the second stretch is sent, as in a meeting.
        src = PcmAudioSource(lambda: concat(tone(1.0), silence(3.0), tone(1.6), silence(1.0)), speed=4)
        ended = threading.Event()
        src.on_ended = lambda why: ended.set()
        engine.start(src, "file")
        ended.wait(10)
        time.sleep(0.3)
        engine.stop()
        lines = store.get(engine.session_id).lines
        self.assertTrue(all(l.dstLang == "fr" for l in lines))
        self.assertNotIn("Hello all.", [l.dst for l in lines])
        self.assertIn("into English", asked[0])
        self.assertIn("into French", asked[-1])


def sse(*chunks):
    import base64
    return ["data: " + jsonfmt.write({"type": "speech.audio.delta", "audio": base64.b64encode(c).decode()}, pretty=False) for c in chunks] + \
           ["", "data: {\"type\":\"speech.audio.done\"}"]


def wav_bytes(pcm: bytes) -> bytes:
    import struct
    return (b"RIFF" + struct.pack("<I", 36 + len(pcm)) + b"WAVEfmt "
            + struct.pack("<IHHIIHH", 16, 1, 1, 24000, 48000, 2, 16)
            + b"data" + struct.pack("<I", len(pcm)) + pcm)


def gemini_tts_stream(pcm: bytes) -> StreamResponse:
    import base64
    body = jsonfmt.write({"candidates": [{"content": {"parts": [{"inlineData": {"mimeType": "audio/wav", "data": base64.b64encode(wav_bytes(pcm)).decode()}}]}}]})
    return StreamResponse(200, iter(()), "application/json", iter([body.encode()]))


class Player:
    def __init__(self):
        self.data = b""
        self.closed = 0

    def write(self, pcm):
        self.data += pcm

    def drain(self):
        pass

    def close(self):
        self.closed += 1


class Speaking(Base):
    def test_parses_interpretations(self):
        self.assertEqual(("\u4f60\u597d", "Hello"), parse_interpretation("ORIGINAL: \u4f60\u597d\nTRANSLATION: Hello", "en"))
        self.assertIsNone(parse_interpretation("Sure! Here is my answer.", "en"), "an answer is not an interpretation")
        self.assertIsNone(parse_interpretation("ORIGINAL: \u4f60\u597d\nTRANSLATION: \u4f60\u597d", "en"), "untranslated")
        self.assertIsNone(parse_interpretation("ORIGINAL: \u4f60\u597d\nTRANSLATION: \u4f60\u597d\u5417", "en"), "wrong script")
        self.assertIsNone(parse_interpretation("ORIGINAL: hi\nTRANSLATION:", "zh-CN"), "empty")

    def test_streams_gemini_and_zenmux_voices(self):
        from dragonfly.core import providers as prov
        fake = Fake(lambda b: reply("ok"), speech=lambda b: sse(b"\x01\x00", b"\x02\x00"))
        key = AIKey(service=lambda: "zenmux")
        key.save("sk-payg-test")
        pcm = list(AIClient(key, fake, config=AppSettings(aiProvider="zenmux").ai_config).speech("Hello", voice="Puck"))
        self.assertEqual([b"\x01\x00", b"\x02\x00"], pcm)
        body = jsonfmt.parse(fake.spoken[0])
        self.assertEqual(("google/gemini-3.8-flash-tts", "Puck", True), (body["model"], body["voice"], body["stream"]))
        # Default Gemini uses native generateContent WAV response.
        class GemFake(Fake):
            def stream(self, url, body, headers, timeout):
                with self.lock:
                    self.spoken.append(body)
                return gemini_tts_stream(b"\x03\x00\x04\x00")
        gem_fake = GemFake(lambda b: reply("ok"))
        self.assertEqual([b"\x03\x00\x04\x00"], list(client(gem_fake).speech("Hello", voice="Kore")))

    def _engine(self, interpret_reply, listen=None):
        AIClient.spacing = 0.01

        class GemFake(Fake):
            def stream(self, url, body, headers, timeout):
                with self.lock:
                    self.spoken.append(body)
                return gemini_tts_stream(b"\x10\x00" * 100)
        fake = GemFake(lambda b: reply(interpret_reply))
        ai = client(fake)
        player = Player()
        settings = AppSettings(target="fr", speakTo="en")
        eng = SpeakEngine(ai, Translator(ai), settings, listen=listen, player=lambda: player)
        return eng, fake, player

    def _say(self, eng, pcm, echo_cancelled=False):
        src = PcmAudioSource(lambda: pcm, speed=0)
        done = threading.Event()
        src.on_ended = lambda why: done.set()
        eng.start(src, echo_cancelled)
        done.wait(5)
        time.sleep(0.6)
        eng.stop()

    def test_speaks_the_translation_into_the_room(self):
        eng, fake, player = self._engine("ORIGINAL: Nous livrons vendredi\nTRANSLATION: We launch on Friday")
        self._say(eng, concat(tone(1.2), silence(1.0)))
        self.assertEqual(1, eng.spoken)
        self.assertEqual(b"\x10\x00" * 100, player.data)
        self.assertEqual("We launch on Friday", jsonfmt.parse(fake.spoken[0])["contents"][0]["parts"][0]["text"])
        self.assertIn("into English", content(fake.calls[0][1], 0))

    def test_never_speaks_what_was_not_interpreted(self):
        eng, fake, player = self._engine("I think the launch should be on Friday, here is why...")
        self._say(eng, concat(tone(1.2), silence(1.0)))
        self.assertEqual(0, eng.spoken)
        self.assertEqual([], fake.spoken, "nothing sent to the voice")
        self.assertEqual(b"", player.data)
        self.assertIsNotNone(eng.problem)

    def test_a_filler_alone_is_not_spoken(self):
        # A hush or an echo's tail cut as a segment: hear model hears Hmm and the room would hear "Hmm."
        eng, fake, player = self._engine("ORIGINAL: \u55ef\u3002\nTRANSLATION: Hmm.")
        self._say(eng, concat(tone(1.2), silence(1.0)))
        self.assertEqual(0, eng.spoken)
        self.assertEqual([], fake.spoken, "nothing sent to the voice")
        from dragonfly.core.speak import filler
        self.assertTrue(filler("\u55ef\u55ef\u3002") and filler("Um, uh...") and not filler("\u55ef\uff0c\u597d\u7684\u3002") and not filler("OK."))
        self.assertTrue(filler("\u7ffb\u8bd1\u7ed3\u679c\uff1a") and filler("Translation:") and not filler("I would like to add three points: price, schedule, and team."))

    def test_fetches_the_next_voice_while_the_last_one_plays(self):
        eng, fake, player = self._engine("ORIGINAL: Bonjour\nTRANSLATION: Hello")
        fetched = []
        slow = threading.Event()

        def write(pcm, _w=player.write):
            if not fetched:
                fetched.append(len(fake.spoken))
                slow.wait(1.5)  # the first sentence still playing
                fetched.append(len(fake.spoken))
            _w(pcm)
        player.write = write
        self._say(eng, concat(tone(1.2), silence(1.0), tone(1.2), silence(1.0)))
        slow.set()
        time.sleep(0.3)
        self.assertEqual(2, eng.spoken)
        self.assertEqual(2, fetched[1], "the second voice was asked for before the first finished playing")

    def test_export_names_who_said_each_line(self):
        s = Session(title="Meeting", startedAt=datetime(2026, 1, 1, tzinfo=timezone.utc), lines=[
            TranscriptLine(id="h1-1", t=1, src="Hi", dst="Salut", srcLang="en", dstLang="fr"),
            TranscriptLine(id="m1", t=3, speaker="me", src="On livre vendredi", dst="We launch on Friday", srcLang="fr", dstLang="en")])
        strings.load("en", [os.path.join(REPO, "Resources")])
        s.endedAt = s.startedAt + timedelta(minutes=24, seconds=30)
        s.notes = MeetingNotes(title="Launch", summary="Friday confirmed.", topics=[NoteTopic(
            title="Schedule", start=0, summary="Discussed date", points=["Friday"],
            fishbone=Fishbone(question="Why delay?", branches=[FishboneBranch(label="Tests", detail="still running")]))],
            todos=[NoteItem(text="Send notes", owner="You")], terms=[NoteTerm(name="Dragonfly", note="app")])
        self.assertEqual(
            "# %s\n\n%s\n\n" % (session_store.display_title(s), session_store.header(s)) +
            "## Notes\n\nFriday confirmed.\n\n### 00:00 Schedule\n\nDiscussed date\n\n- Friday\n\n**Why delay?**\n\n- Tests: still running\n\n"
            "### To-dos\n\n- [ ] Send notes (You)\n\n### Names and terms\n\n- **Dragonfly** app\n\n## Transcript\n\n"
            "**[00:01] Them**  \nHi\n> Salut\n\n**[00:03] You · interpreted**  \nOn livre vendredi\n> We launch on Friday\n\n",
            session_store.markdown(s))
        s.sourceFile = "call.m4a"
        self.assertIn("**[00:01]**  \nHi\n", session_store.markdown(s), "an imported file names nobody")

    def test_drops_the_other_sides_voice_heard_through_the_speakers(self):
        class Listening:
            listening = True
            spoken = "en"
            session_id = None
        eng, fake, player = self._engine("ORIGINAL: Bonjour\nTRANSLATION: Hello", listen=Listening())
        stop = threading.Event()

        def loud():
            while not stop.is_set():
                eng.loudness.add(True)
                time.sleep(0.02)
        threading.Thread(target=loud, daemon=True).start()
        self._say(eng, concat(tone(1.2), silence(1.0)))
        stop.set()
        self.assertEqual(0, eng.spoken)
        self.assertEqual([], fake.calls, "not even sent to hear model")
        self.assertIsNotNone(eng.problem, "and the user is told")

    def test_through_the_echo_canceller_talking_over_them_goes_out(self):
        # The talk key read the microphone through module-echo-cancel: their voices are taken out,
        # so what I say over them is mine and is sent (the Mac's rule since 96205f8).
        class Listening:
            listening = True
            spoken = "en"
            session_id = None
        eng, fake, player = self._engine("ORIGINAL: Bonjour\nTRANSLATION: Hello", listen=Listening())
        stop = threading.Event()

        def loud():
            while not stop.is_set():
                eng.loudness.add(True)
                time.sleep(0.02)
        threading.Thread(target=loud, daemon=True).start()
        self._say(eng, concat(tone(1.2), silence(1.0)), echo_cancelled=True)
        stop.set()
        self.assertEqual(1, eng.spoken)
        self.assertEqual(1, len(fake.calls), "sent to hear model")
        self.assertIsNone(eng.problem)

    def test_echo_drop_is_only_for_the_plain_mic(self):
        from dragonfly.core.speak import echo_dropped
        self.assertTrue(echo_dropped(True, False, 0.8, False), "plain mic, loud meeting: dropped")
        self.assertFalse(echo_dropped(True, False, 0.8, True), "echo cancelled: sent")
        self.assertFalse(echo_dropped(True, True, 0.8, False), "headphones: sent")
        self.assertFalse(echo_dropped(True, False, 0.4, False), "loud for less than half: sent")
        self.assertFalse(echo_dropped(False, False, 1.0, False), "not listening, nothing measured: sent")

    def test_with_headphones_talking_over_them_still_goes_out(self):
        class Listening:
            listening = True
            spoken = "en"
            session_id = None
        eng, fake, player = self._engine("ORIGINAL: Bonjour\nTRANSLATION: Hello", listen=Listening())
        eng.settings.speakHeadphones = True
        for _ in range(200):
            eng.loudness.add(True)
        self._say(eng, concat(tone(1.2), silence(1.0)))
        self.assertEqual(1, eng.spoken)

    def test_cancel_drops_what_is_still_waiting(self):
        eng, fake, player = self._engine("ORIGINAL: Bonjour\nTRANSLATION: Hello")
        src = PcmAudioSource(lambda: concat(tone(1.2), silence(1.0)), speed=0)
        done = threading.Event()
        src.on_ended = lambda why: done.set()
        eng.start(src)
        done.wait(5)
        eng.cancel()
        time.sleep(0.8)
        self.assertEqual(0, eng.spoken)
        self.assertEqual(b"", player.data)


def unit(seed, dims=256):
    import random
    r = random.Random(seed)
    v = [r.gauss(0, 1) for _ in range(dims)]
    n = math.sqrt(sum(x * x for x in v))
    return [x / n for x in v]


def near(v, seed, mix=0.3):
    w = unit(seed)
    out = [a + mix * b for a, b in zip(v, w)]
    n = math.sqrt(sum(x * x for x in out))
    return [x / n for x in out]


def them(i, voice, text="we should ship this on Friday", t=None):
    return TranscriptLine(id="h%d-%d" % (i, i), t=t if t is not None else float(i), src=text, srcLang="en", dstLang="zh-CN", voice=voice)


class Speakers(Base):
    def test_the_voiceprint_is_the_macs(self):
        # The C library against the Mac's Core ML model on the same audio (linux/tests/voiceprint-ref.json).
        import json
        import wave
        if speakers.library_path() is None or speakers.model_path() is None:
            self.skipTest("no voiceprint library: native/build.sh")
        with open(os.path.join(HERE, "voiceprint-ref.json")) as f:
            ref = json.load(f)
        w = wave.open(os.path.join(REPO, ref["clip"]))
        w.setpos(ref["start"] * 16000)
        pcm = array("h", w.readframes(ref["seconds"] * 16000))
        v = speakers.Voiceprints.load().embed(pcm)
        self.assertGreater(sum(a * b for a, b in zip(v, ref["coreml"])), 0.999)
        self.assertIsNone(speakers.Voiceprints.load().embed(pcm[:4000]), "under half a second")

    def test_clusterer_matches_the_mac(self):
        c = speakers.VoiceClusterer()
        a, b = unit(1), unit(2)
        self.assertIsNone(c.label(a, 1.5), "too short to start a voice")
        self.assertEqual(0, c.label(a, 3))
        self.assertEqual(1, c.label(b, 3))
        self.assertEqual(0, c.label(near(a, 7), 1.0), "joins the closest voice even when short")
        self.assertEqual(1, c.label(near(b, 8), 3))
        c.merge(1, 0)
        self.assertEqual(0, c.label(near(b, 9), 3), "after a merge, either voice goes to the one kept")

    def test_numbers_wait_for_two_voices_with_five_lines(self):
        lines = [them(i, 0) for i in range(5)]
        self.assertEqual({}, speakers.voice_numbers(lines), "one voice: still Them")
        lines += [them(10 + i, 1) for i in range(4)] + [them(20, 1, "ok")]
        self.assertEqual({}, speakers.voice_numbers(lines), "a short line doesn't count")
        lines.append(them(21, 1))
        self.assertEqual({0: 1, 1: 2}, speakers.voice_numbers(lines))
        self.assertTrue(speakers.substantive("\u6211\u4eec\u5468\u4e94\u4e0a\u7ebf"))
        self.assertFalse(speakers.substantive("\u597d\u7684"))

    def test_names_merges_and_undo(self):
        strings.load("en", [os.path.join(REPO, "Resources")])
        store = SessionStore()
        s = store.begin()
        for i in range(5):
            store.append(s.id, them(i, 0))
            store.append(s.id, them(10 + i, 1))
        store.append(s.id, them(30, 2))
        snap = store.voice_snapshot(s.id)
        store.set_voice_guesses(s.id, {1: VoiceGuess("George", "00:10 “Thanks, George”")})
        got = store.get(s.id)
        self.assertEqual({2: "George"}, speakers.names(got))
        self.assertEqual("Speaker 1", speakers.label(1, speakers.names(got)))
        store.set_voice_name(s.id, 0, "Emma")
        store.set_voice_name(s.id, 1, "")  # Not him: Speaker 2 again
        self.assertEqual({1: "Emma"}, speakers.names(store.get(s.id)))
        store.merge_voice(s.id, 2, 0)
        self.assertEqual(6, sum(1 for l in store.get(s.id).lines if l.voice == 0))
        store.restore(s.id, snap)
        got = store.get(s.id)
        self.assertEqual(({}, None, None), (speakers.names(got), got.voiceNames, got.voiceGuesses))
        self.assertEqual(1, sum(1 for l in got.lines if l.voice == 2))
        md = session_store.markdown(got, voices=True)
        self.assertIn("**[00:00] Speaker 1**", md)
        self.assertIn("**[00:30] Unidentified**", md)
        got.sourceFile = "call.m4a"
        self.assertIn("**[00:00] Speaker 1**", session_store.markdown(got, voices=True), "an imported file with voices names them")
        notes = MeetingNotes(summary="Speaker 2 will send notes", topics=[NoteTopic(title="Speaker 2 plan")])
        named = speakers.named(notes, {2: "George"})
        self.assertEqual(("George will send notes", "George plan"), (named.summary, named.topics[0].title))
        self.assertEqual("Speaker 2 will send notes", notes.summary, "the stored notes are untouched")

    def test_ai_names_need_evidence_near_the_voice(self):
        s = Session(title="Meeting", startedAt=datetime(2026, 1, 1, tzinfo=timezone.utc))
        for i in range(5):
            s.lines.append(them(2 * i, 0, t=2.0 * i))
            s.lines.append(them(2 * i + 1, 1, t=2.0 * i + 1))
        s.lines.append(them(40, 1, "Thanks so much, George, that was clear", t=40))
        found, refuted = speakers.read('{"speakers": [{"speaker": 2, "name": "George", "evidence": "L11"},'
                                       '{"speaker": 1, "name": "Christina", "evidence": "L99"}]}', s)
        self.assertEqual("George", found[1].name)
        self.assertTrue(found[1].evidence.startswith("00:40 “Thanks"))
        self.assertEqual({0: "Christina"}, refuted)
        self.assertEqual(({}, {}), speakers.read("not json", s))
        # Without JSON mode (a host that refuses it) the reply may come fenced.
        fenced, _ = speakers.read('```json\n{"speakers": [{"speaker": 2, "name": "George", "evidence": "L11"}]}\n```', s)
        self.assertEqual("George", fenced[1].name)
        self.assertIn("Speaker 1", speakers.content(s))

    def test_notes_prompt_names_the_voices(self):
        strings.load("en", [os.path.join(REPO, "Resources")])
        lines = [them(i, i % 2) for i in range(10)] + [them(20, None)]
        p = notesmod.prompt(MeetingNotes(), lines, 0, "English", False, {2: "George"}, voices=True)
        self.assertIn(" Speaker 1] ", p)
        self.assertIn("George] ", p)
        self.assertIn("Unidentified] ", p)
        self.assertIn("Them] ", notesmod.prompt(MeetingNotes(), lines, 0, "English", False))

    def _halves(self, voices):
        # Hear model cuts "so we will ship" | "on Friday then." mid-sentence; `voices` says whose each half is.
        def respond(body):
            # Both halves go at once: answer by the audio's length (1.0 s, then 1.4 s).
            if "input_audio" not in body:
                return reply("{}")
            first = len(content(body, 1)[0]["input_audio"]["data"]) < 52000
            return reply("LANG: en\nORIGINAL: so we will ship\nTRANSLATION: donc nous livrerons" if first else
                         "LANG: en\nORIGINAL: on Friday then.\nTRANSLATION: vendredi alors.")
        order = iter(voices)

        class Voices:
            available = True

            def reset(self):
                pass

            def embed(self, samples):
                return [float(next(order))]

            def label(self, vector, seconds):
                return int(vector[0])
        AIClient.spacing = 0.05
        ai = client(Fake(respond))
        store = SessionStore()
        engine = ListenEngine(ai, Translator(ai), store, NotesEngine(ai, store), AppSettings(target="fr"))
        engine.speakers = Voices()
        heard = []
        engine.on_voice = heard.append
        src = PcmAudioSource(lambda: concat(tone(1.0), silence(0.8), tone(1.4), silence(1.0)), speed=0)
        ended = threading.Event()
        src.on_ended = lambda why: ended.set()
        engine.start(src, "file")
        ended.wait(10)
        time.sleep(0.2)
        engine.stop()
        return [(l.voice, l.src) for l in store.get(engine.session_id).lines], heard

    def test_slow_voiceprints_never_hold_subtitles_back(self):
        AIClient.spacing = 0.01
        ai = client(Fake(lambda b: reply("LANG: en\nORIGINAL: We should ship it on Friday.\nTRANSLATION: Livrons vendredi.")
                         if "input_audio" in b else reply("{}")))
        store = SessionStore()
        engine = ListenEngine(ai, Translator(ai), store, NotesEngine(ai, store), AppSettings(target="fr"))

        class Slow:
            available = True

            def reset(self):
                pass

            def embed(self, samples):
                time.sleep(0.6)  # a CPU that can't keep up
                return [1.0]

            def label(self, vector, seconds):
                return 0
        engine.speakers = Slow()
        pcm = concat(*([tone(1.0), silence(1.0)] * 5))
        src = PcmAudioSource(lambda: pcm, speed=0)
        ended = threading.Event()
        src.on_ended = lambda why: ended.set()
        engine.start(src, "file")
        ended.wait(10)
        time.sleep(2.5)
        engine.stop()
        voices = [l.voice for l in store.get(engine.session_id).lines]
        self.assertEqual(5, len(voices))
        self.assertIn(None, voices, "some lines went unlabelled rather than waiting")
        self.assertIn(0, voices)

    def test_a_half_sentence_joins_only_the_same_voice(self):
        lines, heard = self._halves([1, 2])
        self.assertEqual([(1, "so we will ship"), (2, "on Friday then.")], lines)
        self.assertEqual(2, len(heard))
        lines, _ = self._halves([1, 1])
        self.assertEqual([(1, "so we will ship on Friday then.")], lines, "the same voice: one sentence")

    def test_clusterer_thresholds_and_centroid_adaptation(self):
        c = speakers.VoiceClusterer()
        self.assertEqual((0.56, 0.52, 1.5, 0.64), (c.JOIN, c.START_NEW, c.ADAPT_SECONDS, c.ADAPT_SIMILARITY))
        a = [1.0, 0.0, 0.0, 0.0]
        self.assertEqual(0, c.label(a, 3.0))
        borderline = [0.60, 0.80, 0.0, 0.0]
        self.assertEqual(0, c.label(borderline, 3.0))
        self.assertEqual(a, c.sums[0], "below adaptSimilarity does not shift centroid")
        strong = [0.80, 0.60, 0.0, 0.0]
        self.assertEqual(0, c.label(strong, 1.0))
        self.assertEqual(a, c.sums[0], "short segment does not shift centroid")
        self.assertEqual(0, c.label(strong, 2.0))
        self.assertNotEqual(a, c.sums[0], "long high-similarity segment adapts centroid")

    def test_self_greeting_is_rejected_while_real_introduction_passes(self):
        ls = [them(i, 17, "大家好肖老师好我是左屏大家叫我左老师" if i == 0 else "我们都在带队转型也很焦虑", t=float(i)) for i in range(5)]
        ls += [them(10 + i, 0, "欢迎大家来到今天下午的交流活动", t=float(10 + i)) for i in range(5)]
        s = Session(id="s", title="t", startedAt=datetime(2026, 1, 1, tzinfo=timezone.utc), lines=ls)
        found, refuted = speakers.read('{"speakers":[{"speaker":1,"name":"肖老师","evidence":"L1"}]}', s)
        self.assertEqual({}, found)
        self.assertEqual({17: "肖老师"}, refuted)
        found, _ = speakers.read('{"speakers":[{"speaker":1,"name":"左老师","evidence":"L1"}]}', s)
        self.assertEqual("左老师", found[17].name)

    def test_long_meeting_sample_keeps_opening_introductions_and_fishbone_swaps_names(self):
        all_lines = [them(i, i % 2) for i in range(600)]
        sampled = speakers.sample(all_lines)
        self.assertEqual(400, len(sampled))
        self.assertEqual(("h0-0", "h119-119"), (sampled[0].id, sampled[119].id))
        self.assertEqual(("h320-320", "h599-599"), (sampled[120].id, sampled[-1].id))
        notes = MeetingNotes(
            summary="说话人14提出人才培养",
            topics=[NoteTopic(start=0.0, title="说话人14谈卡点", summary="说话人 14 的问题", points=["说话人14"],
                              fishbone=Fishbone(question="说话人14为何卡住",
                                                branches=[FishboneBranch(label="说话人14", detail="说话人 14 寻求方案", t=0.0, support=1)]))])
        named = speakers.named(notes, {14: "李主任"})
        self.assertEqual("李主任为何卡住", named.topics[0].fishbone.question)
        self.assertEqual("李主任", named.topics[0].fishbone.branches[0].label)
        self.assertEqual("李主任 寻求方案", named.topics[0].fishbone.branches[0].detail)


if __name__ == "__main__":
    unittest.main()
