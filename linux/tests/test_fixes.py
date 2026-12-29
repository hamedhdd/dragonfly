"""Fix misheard words: the record's fixes, read and written as the Mac does (mac-fixes-session.json is a record
the Mac dev build wrote), and the line as shown in display, search and export.
    python3 -m unittest discover -s linux/tests      (scripts/test.sh)"""
from __future__ import annotations

import os
import shutil
import sys
import tempfile
import unittest
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

from dragonfly.core import correction, jsonfmt, session_store  # noqa: E402
from dragonfly.core.correction import APPLY, ASK, DROP, Edit, apply  # noqa: E402
from dragonfly.core.live_fixes import FixContext, LiveFixes  # noqa: E402
from dragonfly.core.models import LineFix, Session, TranscriptLine  # noqa: E402
from dragonfly.core.settings import AppSettings  # noqa: E402
from dragonfly.core.support import Paths  # noqa: E402
from dragonfly.core.translator import Translator  # noqa: E402
from dragonfly.core.vocabulary import Term, Vocabulary  # noqa: E402


class Base(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="dragonfly-fixes-")
        Paths.home_override = self.home
        Paths.log_override = os.path.join(self.home, "debug.log")

    def tearDown(self):
        Paths.home_override = None
        Paths.log_override = None
        shutil.rmtree(self.home, ignore_errors=True)


class RecordFormat(Base):
    def test_mac_record_with_fixes_round_trips_byte_for_byte(self):
        with open(os.path.join(HERE, "mac-fixes-session.json"), encoding="utf-8") as f:
            text = f.read()
        s = Session.read(text)
        self.assertEqual(s.lines[0].fixes, [LineFix("\u5f00\u5e03\u7279", "Curve", user=True)])
        self.assertIsNone(s.lines[1].fixes)
        self.assertEqual(s.lines[0].src, "\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86\u597d\u51e0\u6b21\u4ed6\u4eec\u90a3\u4e2a\u534f\u8bae\u7684\u66f4\u65b0\u6162\u3002")
        self.assertEqual(s.lines[0].shown, "\u6700\u8fd1\u90a3\u4e2aCurve\u63d0\u4e86\u597d\u51e0\u6b21\u4ed6\u4eec\u90a3\u4e2a\u534f\u8bae\u7684\u66f4\u65b0\u6162\u3002")
        self.assertEqual(s.lines[2].shown, "\u5c31\u662f\u4f60\u4e0d\u66f4\u65b0\u5b83\u6570\u91cf\u5c31\u4e0d\u53d8\u4f46\u8d28\u62bc\u8fd9\u79cd\u57fa\u672c\u4e0d\u600e\u4e48\u53d8\u3002")
        self.assertEqual(s.write(), text)

    def test_unchanged_without_fixes(self):
        line = TranscriptLine(id="1", t=0, speaker="them", src="a", srcLang="zh", dstLang="en")
        s = Session(id="x", title="t", lines=[line])
        self.assertNotIn("fixes", s.write())
        line.fixes = []
        self.assertNotIn("fixes", s.write())  # none is absent, as the Mac stores nil
        line.fixes = [LineFix("a", "b")]
        back = Session.read(s.write()).lines[0]
        self.assertEqual(back.shown, "b")
        self.assertEqual(back.src, "a")
        self.assertIn('"fixes" : [\n        {\n          "from" : "a",\n          "to" : "b"\n        }\n      ]', s.write())

    def test_copy_keeps_fixes_apart(self):
        line = TranscriptLine(id="1", src="\u8d28\u538b", fixes=[LineFix("\u8d28\u538b", "\u8d28\u62bc")])
        c = line.copy()
        c.fixes[0].off = True
        self.assertEqual(line.shown, "\u8d28\u62bc")
        self.assertEqual(c.shown, "\u8d28\u538b")

    def test_export_uses_the_shown_text(self):
        with open(os.path.join(HERE, "mac-fixes-session.json"), encoding="utf-8") as f:
            s = Session.read(f.read())
        md = session_store.markdown(s)
        self.assertIn("\u6700\u8fd1\u90a3\u4e2aCurve\u63d0\u4e86", md)
        self.assertNotIn("\u5f00\u5e03\u7279", md)

    def test_store_keeps_fixes_when_the_engine_replaces_a_line(self):
        store = session_store.SessionStore()
        s = store.begin()
        store.append(s.id, TranscriptLine(id="l0", src="\u4f46\u8d28\u538b\u8fd9\u79cd", fixes=[LineFix("\u8d28\u538b", "\u8d28\u62bc")]))
        store.replace(s.id, TranscriptLine(id="l0", src="\u4f46\u8d28\u538b\u8fd9\u79cd", dst="But staking"))
        self.assertEqual(store.get(s.id).lines[0].shown, "\u4f46\u8d28\u62bc\u8fd9\u79cd")


class Applying(unittest.TestCase):
    def test_apply_replaces_and_marks(self):
        fixes = [LineFix("\u83ab\u62c9", "Morpho"), LineFix("\u8d28\u538b", "\u8d28\u62bc"), LineFix("\u5f00\u5e03\u7279", "Curve", ask=True),
                 LineFix("ropax", "RoPax", off=True)]
        text, marks = apply(fixes, "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279\uff0cropax")
        self.assertEqual(text, "\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684\uff0c\u8d28\u62bc\u548c\u5f00\u5e03\u7279\uff0cropax")
        self.assertEqual([text[a:b] for a, b in marks], ["Morpho", "\u8d28\u62bc"])

    def test_apply_keeps_earlier_marks_when_later_fixes_shift(self):
        text, marks = apply([LineFix("\u8d28\u538b", "\u8d28\u62bc"), LineFix("\u83ab\u62c9", "Morpho")], "\u83ab\u62c9\u8bf4\u8d28\u538b")
        self.assertEqual(text, "Morpho\u8bf4\u8d28\u62bc")
        self.assertEqual([text[a:b] for a, b in marks], ["Morpho", "\u8d28\u62bc"])

    def test_fix_whose_words_went_away_is_skipped(self):
        self.assertEqual(apply([LineFix("\u83ab\u62c9", "Morpho")], "\u89e3\u91ca\u8fd9\u4e2a\u6469\u6258\u7684")[0], "\u89e3\u91ca\u8fd9\u4e2a\u6469\u6258\u7684")


def verdict(frm, to, c, known=(), rejected=()):
    return correction.decide(Edit(frm, to, c), lambda a, b: (a, b) in known, lambda a, b: (a, b) in rejected)


class Correction(unittest.TestCase):
    """The Mac's CorrectionTests: cases from a 21-minute meeting recording (a DeFi team's weekly)."""

    def test_sound_alike_chinese_is_applied(self):
        self.assertEqual(verdict("\u89e3\u9664\u8d28\u538b", "\u89e3\u9664\u8d28\u62bc", 0.9), APPLY)
        self.assertNotEqual(verdict("\u8df3\u4fbf\u662f", "\u8df3\u53d8", 0.9), APPLY)  # a word dropped: not a sound fix
        self.assertEqual(verdict("\u4e24\u4e2a\u4ee3\u7b14", "\u4e24\u4e2a\u4ee3\u5e01", 0.9), APPLY)
        self.assertEqual(verdict("\u7ba1\u7406\u623f", "\u7ba1\u7406\u65b9", 0.9), APPLY)
        self.assertEqual(verdict("\u8ffd\u538b", "\u8d28\u62bc", 0.85), APPLY)
        # Only the changed part is compared: two differing chars share nothing, though the phrase around them does.
        self.assertEqual(verdict("\u82b1\u4e86\u5927\u82b1", "\u82b1\u4e86\u5927\u6982", 0.85), DROP)
        self.assertEqual(verdict("FFT\u5236\u62bc", "FFT\u8d28\u62bc", 0.9), APPLY)

    def test_confident_but_unlike_sound_is_dropped(self):
        self.assertEqual(verdict("\u5feb\u9500", "\u533a\u5757", 0.85), DROP)
        self.assertEqual(verdict("\u82cd\u8747", "\u65b9\u5411", 0.85), DROP)
        self.assertEqual(verdict("\u673a\u5f55", "\u673a\u4f1a", 0.8), DROP)

    def test_low_confidence_is_dropped(self):
        self.assertEqual(verdict("\u8d28\u538b", "\u8d28\u62bc", 0.5), DROP)

    def test_spelling_fix_needs_high_confidence(self):
        self.assertEqual(verdict("cransfer", "transfer", 0.85), APPLY)
        self.assertEqual(verdict("cransfer", "transfer", 0.7), DROP)
        self.assertEqual(verdict("bos", "BOS", 0.9), DROP)  # case only

    def test_new_names_are_asked(self):
        self.assertEqual(verdict("\u83ab\u62c9", "Morpho", 0.85), ASK)
        self.assertEqual(verdict("\u5f00\u5e03\u7279", "Curve", 0.8), ASK)
        self.assertEqual(verdict("Ero", "Euler", 0.85), ASK)
        self.assertEqual(verdict("\u83ab\u7eb3", "Morpho", 0.7), DROP)

    def test_learned_words_stay_whole(self):
        """A learned whole-word fix never reaches into another compound word; on its own it still applies."""
        self.assertEqual(correction.word("S\u5e73", "iOS\u5e73\u53f0\u5f88\u597d"), -1)
        self.assertEqual(correction.word("A\u5de5", "DATA\u5de5\u5177"), -1)
        self.assertNotEqual(correction.word("S\u5e73", "\u5728S\u5e73\u53f0\u4e0a"), -1)
        self.assertNotEqual(correction.word("S\u5e73", "iOS\u5e73\u53f0\u548cS\u5e73\u53f0"), -1)
        self.assertNotEqual(correction.word("\u83ab\u62c9", "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684"), -1)
        self.assertEqual(apply([LineFix("S\u5e73", "X\u5e73")], "iOS\u5e73\u53f0\u548cS\u5e73\u53f0")[0], "iOS\u5e73\u53f0\u548cX\u5e73\u53f0")

    def test_translations_are_not_asked(self):
        """A translation isn't a misheard name."""
        self.assertEqual(verdict("X\u5e73\u53f0", "X platform", 0.9), DROP)
        self.assertEqual(verdict("\u5e73\u53f0", "platform", 0.95), DROP)
        self.assertEqual(verdict("respons", "responsible", 0.85), DROP)
        self.assertEqual(verdict("GPT\u56db", "GPT4", 0.85), ASK)
        self.assertTrue(correction.translation("\u5e73\u53f0", "platform"))
        self.assertFalse(correction.translation("\u83ab\u62c9", "Morpho"))

    def test_confirmed_heard_form_is_applied(self):
        self.assertEqual(verdict("\u83ab\u62c9", "Morpho", 0.5, known=[("\u83ab\u62c9", "Morpho")]), APPLY)
        self.assertEqual(verdict("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684", "\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684", 0.5, known=[("\u83ab\u62c9", "Morpho")]), APPLY)

    def test_rejected_is_dropped(self):
        self.assertEqual(verdict("\u8d28\u538b", "\u8d28\u62bc", 0.95, rejected=[("\u8d28\u538b", "\u8d28\u62bc")]), DROP)
        self.assertEqual(verdict("\u83ab\u62c9", "Morpho", 0.95, known=[("\u83ab\u62c9", "Morpho")], rejected=[("\u83ab\u62c9", "Morpho")]), DROP)

    def test_core_drops_shared_ends(self):
        core = correction.core
        self.assertEqual(core("\u89e3\u9664\u8d28\u538b", "\u89e3\u9664\u8d28\u62bc"), ("\u8d28\u538b", "\u8d28\u62bc"))
        self.assertEqual(core("Un450P\u4e09", "Uniswap V3"), ("Un450P\u4e09", "Uniswap V3"))
        self.assertEqual(core("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684", "\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684"), ("\u83ab\u62c9", "Morpho"))
        self.assertEqual(core("\u627e\u4e86cransfer\u8bb0\u5f55", "\u627e\u4e86transfer\u8bb0\u5f55"), ("cransfer", "transfer"))
        # A Chinese change next to a Latin word leaves the word out.
        self.assertEqual(core("FFT\u5236\u62bc", "FFT\u8d28\u62bc"), ("\u5236\u62bc", "\u8d28\u62bc"))

    def test_pinyin_is_the_macs(self):
        self.assertEqual(correction.pinyin("\u8d28\u62bc\u8ffd\u9500\u5973"), ["zhi", "ya", "zhui", "xiao", "nu"])
        self.assertEqual(correction.pinyin("a"), ["a"])

    def test_parse_reply(self):
        reply = ('{"translation": "I explained Morpho.", "fixes": [{"from": "\u83ab\u62c9", "to": "Morpho", "confidence": 0.85},\n'
                 ' {"from": "\u4e0d\u5728\u539f\u6587", "to": "x", "confidence": 0.9}]}')
        translation, edits = correction.parse(reply, "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\u3002")
        self.assertEqual(translation, "I explained Morpho.")
        self.assertEqual(edits, [Edit("\u83ab\u62c9", "Morpho", 0.85)])
        self.assertIsNone(correction.parse("I explained Mora.", "x"))
        self.assertEqual(correction.parse('```json\n{"translation": "Hi"}\n```', "x")[0], "Hi")

    def test_merge_keeps_refusals(self):
        old = [LineFix("\u83ab\u62c9", "Morpho", off=True), LineFix("\u8d28\u538b", "\u8d28\u62bc")]
        new = [LineFix("\u83ab\u62c9", "Morpho"), LineFix("\u5bfb\u68c0", "\u5de1\u68c0")]
        self.assertEqual(correction.merge(old, new), [LineFix("\u83ab\u62c9", "Morpho", off=True), LineFix("\u5bfb\u68c0", "\u5de1\u68c0")])

    def test_recheck_takes_back_what_it_no_longer_proposes_but_not_the_users(self):
        old = [LineFix("\u8dd1\u597d\u7684", "\u8dd1\u8dd1\u7684"), LineFix("\u5f00\u5e03\u7279", "Curve", user=True)]
        self.assertEqual(correction.merge(old, []), [LineFix("\u5f00\u5e03\u7279", "Curve", user=True)])
        self.assertEqual(correction.merge(old, [LineFix("\u5f00\u5e03\u7279", "Cobalt")]), [LineFix("\u5f00\u5e03\u7279", "Curve", user=True)])

    def test_user_edit_on_top_of_a_fix(self):
        fixes = [LineFix("\u83ab\u7eb3", "Morpho")]
        src = "\u6269\u5c55\u5230\u8fd9\u4e2a\u83ab\u7eb3\u7684 Link"
        shown = apply(fixes, src)[0]
        fix, heard, swap = correction.user_edit(shown, "\u6269\u5c55\u5230\u8fd9\u4e2aMonad\u7684 Link", src, fixes)
        self.assertTrue(swap)
        self.assertEqual(fix, LineFix("Morpho", "Monad", user=True))
        self.assertEqual(heard, "\u83ab\u7eb3")
        self.assertEqual(apply(fixes + [fix], src)[0], "\u6269\u5c55\u5230\u8fd9\u4e2aMonad\u7684 Link")
        self.assertEqual(correction.user_edit("\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", "\u6211\u5728 Monad \u627e\u4e86\u4e00\u4e2a", "\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", [])[1], "\u6728\u5a1c")
        self.assertIsNone(correction.user_edit("a", " a ", "a", []))

    def test_dropped_word_keeps_both_sides_of_the_fix(self):
        line = "Great, let's lock that in now."
        fix = correction.user_edit(line, "Great, let's lock that in.", line, [])[0]
        self.assertTrue(fix.from_ and fix.to)
        self.assertEqual(apply([fix], line)[0], "Great, let's lock that in.")
        self.assertTrue(all(correction.label(fix)))

    def test_label_names_an_added_word_whole(self):
        self.assertEqual(correction.label(LineFix("in", "in now", user=True)), ("in", "in now"))
        self.assertEqual(correction.label(LineFix("Great", "OK Great", user=True)), ("Great", "OK Great"))
        self.assertEqual(correction.label(LineFix("\u89e3\u9664\u8d28\u538b", "\u89e3\u9664\u8d28\u62bc")), ("\u8d28\u538b", "\u8d28\u62bc"))

    def test_added_word_stays_on_its_line_and_never_matches_punctuation(self):
        # "now" added before the full stop: the fix is the last word, unique in the line, not ".".
        line = "Great, let's lock that in."
        fix, _, swap = correction.user_edit(line, "Great, let's lock that in now.", line, [])
        self.assertEqual((fix.from_, fix.to, swap), ("in", "in now", False))
        self.assertEqual(apply([fix], line)[0], "Great, let's lock that in now.")
        # A word added at the start.
        fix, _, swap = correction.user_edit(line, "OK Great, let's lock that in.", line, [])
        self.assertEqual((fix.from_, fix.to, swap), ("Great", "OK Great", False))
        # A word that appears twice: grown until the span is unique.
        line = "in the room in the hall"
        fix = correction.user_edit(line, "in the room inside the hall", line, [])[0]
        self.assertEqual(apply([fix], line)[0], "in the room inside the hall")
        # Chinese: an inserted word takes its neighbour.
        line = "\u597d\u7684\u6211\u6765\u770b\u4e00\u4e0b"
        fix, _, swap = correction.user_edit(line, "\u597d\u7684OK\u6211\u6765\u770b\u4e00\u4e0b", line, [])
        self.assertEqual(apply([fix], line)[0], "\u597d\u7684OK\u6211\u6765\u770b\u4e00\u4e0b")
        self.assertFalse(swap)
        # A real swap is still a swap.
        self.assertTrue(correction.user_edit("\u6211\u6728\u5a1c\u627e\u4e86", "\u6211Monad\u627e\u4e86", "\u6211\u6728\u5a1c\u627e\u4e86", [])[2])


class Vocab(Base):
    """The Mac's VocabularyTests."""

    def test_import_lines_with_heard_forms(self):
        v = Vocabulary(None)
        r = v.import_text("Uniswap V3\nMorpho = \u83ab\u62c9\u3001\u83ab\u6cd5\n\n" + "\u957f" * 41 + "\n\u5de1\u68c0=\u5bfb\u68c0,\u5de1\u7ec3")
        self.assertEqual((r.added, r.updated, r.skipped), (3, 0, [4]))
        self.assertTrue(v.knows("\u83ab\u6cd5", "morpho"))
        self.assertEqual(next(t for t in v.terms if t.word == "\u5de1\u68c0").heard, ["\u5bfb\u68c0", "\u5de1\u7ec3"])

    def test_same_word_whatever_width_or_case(self):
        v = Vocabulary(None)
        v.import_text("Aave")
        r = v.import_text("\uff21\uff21\uff36\uff25 = \u963f\u97e6")
        self.assertEqual((r.updated, r.added), (1, 0))
        self.assertEqual(len(v.terms), 1)
        self.assertTrue(v.knows("\u963f\u97e6", "Aave"))

    def test_a_yes_never_teaches_a_translation(self):
        v = Vocabulary(None)
        v.confirm("\u5e73\u53f0", "platform")
        self.assertEqual(v.terms, [])
        v.confirm("\u5e73\u53f0", "platform", source="user")
        self.assertTrue(v.knows("\u5e73\u53f0", "platform"))

    def test_confirm_and_forget(self):
        v = Vocabulary(None)
        v.confirm("\u5f00\u5e03\u7279", "Curve")
        self.assertEqual(v.terms, [Term("Curve", ["\u5f00\u5e03\u7279"], "live")])
        v.forget("\u5f00\u5e03\u7279", "Curve")
        self.assertFalse(v.knows("\u5f00\u5e03\u7279", "Curve"))

    def test_edits_that_arent_a_word_for_a_word_teach_nothing(self):
        v = Vocabulary(None)
        v.confirm("\u6301\u3002", "\u8bb2\u3002")
        self.assertTrue(v.knows("\u6301", "\u8bb2"))
        v.confirm("\u6211\u6765", "OK\u6211\u6765", source="user")
        v.confirm("\u7136\u540e\uff0c", "\u7136\u540e")
        self.assertEqual([t.word for t in v.terms], ["\u8bb2"])
        v.confirm("\u6728\u5a1c", "Monad", source="user")
        v.confirm("Uni\u65af\u56fe V\u4e09", "Uniswap V3")
        self.assertTrue(v.knows("\u6728\u5a1c", "Monad") and v.knows("Uni\u65af\u56fe V\u4e09", "Uniswap V3"))

    def test_prompt_puts_recent_first(self):
        v = Vocabulary(None)
        v.import_text("A\nB = b")
        v.used("B", at=datetime.fromtimestamp(100, timezone.utc))
        self.assertEqual(v.prompt_lines(), ["B (heard as b)", "A"])

    def test_saves_and_loads_as_the_mac_writes_it(self):
        path = os.path.join(self.home, "vocabulary.json")
        v = Vocabulary(path)
        v.import_text("Morpho = \u83ab\u62c9\nA/B")
        v.used("Morpho", at=datetime(2026, 11, 7, 7, 8, 1, tzinfo=timezone.utc))
        self.assertTrue(Vocabulary(path).knows("\u83ab\u62c9", "Morpho"))
        with open(path, encoding="utf-8") as f:
            text = f.read()
        self.assertTrue(text.startswith('[\n  {\n    "fixes" : 1,\n    "heard" : [\n      "\u83ab\u62c9"\n    ],\n    "source" : "user",\n'
                                        '    "used" : "2026-11-07T07:08:01Z",\n    "word" : "Morpho"\n  },'))
        self.assertIn('"word" : "A/B"', text)  # slashes unescaped, as the Mac's encoder writes them
        self.assertIn('"heard" : [\n\n    ]', text)

    def test_reads_the_macs_file(self):
        mac = ('[\n  {\n    "fixes" : 2,\n    "heard" : [\n      "Un450P\u4e09",\n      "Uniswet V\u4e09"\n    ],\n    "source" : "user",\n'
               '    "used" : "2026-11-07T07:08:01Z",\n    "word" : "Uniswap V3"\n  }\n]')
        path = os.path.join(self.home, "vocabulary.json")
        with open(path, "w", encoding="utf-8") as f:
            f.write(mac)
        v = Vocabulary(path)
        self.assertEqual(v.terms[0].fixes, 2)
        self.assertTrue(v.knows("Uniswet V\u4e09", "Uniswap V3"))
        v._save()
        with open(path, encoding="utf-8") as f:
            self.assertEqual(f.read(), mac)

    def test_rename_keeps_heard_forms_and_merges(self):
        v = Vocabulary(None)
        v.import_text("Morfo = \u83ab\u62c9\nMorpho = \u83ab\u6cd5")
        v.rename("Morfo", "Morpho")
        self.assertEqual(len(v.terms), 1)
        self.assertTrue(v.knows("\u83ab\u62c9", "Morpho") and v.knows("\u83ab\u6cd5", "Morpho"))

    def test_owners_and_preview(self):
        v = Vocabulary(None)
        v.import_text("Morpho = \u83ab\u62c9")
        self.assertEqual(v.owners("\u83ab\u62c9", "Mora"), ["Morpho"])
        self.assertEqual(v.owners("\u83ab\u62c9", "Morpho"), [])
        r = v.preview("Morpho = \u83ab\u6cd5\nPendle\n" + "\u957f" * 41)
        self.assertEqual((r.added, r.updated, r.skipped), (1, 1, [3]))
        self.assertEqual(len(v.terms), 1)


class Live(Base):
    """The Mac's LiveFixesTests: who wins on a line, the user's decisions, then the word list, then the
    recheck, then the first guess."""

    def setup(self, texts):
        store = session_store.SessionStore()
        s = store.begin()
        for i, t in enumerate(texts):
            store.append(s.id, TranscriptLine(id="l%d" % i, t=float(i), src=t, srcLang="zh-CN", dstLang="en"))
        settings = AppSettings(fixMisheard=True, askNames=True)
        return LiveFixes(store, Vocabulary(None), settings), store, s.id

    def test_recheck_takes_back_a_guess_but_keeps_the_users_yes(self):
        fx, store, sid = self.setup(["\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86\uff0c\u8fd9\u4e2a\u662f\u8dd1\u597d\u7684\u6d4b\u8bd5"])
        text = store.line(sid, "l0").src
        fx.received(text, [Edit("\u5f00\u5e03\u7279", "Curve", 0.9), Edit("\u8dd1\u597d\u7684", "\u8dd1\u8dd1\u7684", 0.9)])
        self.assertIn("\u8dd1\u8dd1\u7684", store.line(sid, "l0").shown)
        fx.answer(fx.pending(sid)[0][1], True, sid)
        self.assertEqual(store.line(sid, "l0").shown, "\u6700\u8fd1\u90a3\u4e2aCurve\u63d0\u4e86\uff0c\u8fd9\u4e2a\u662f\u8dd1\u8dd1\u7684\u6d4b\u8bd5")
        fx.received(text, [])
        self.assertEqual(store.line(sid, "l0").shown, "\u6700\u8fd1\u90a3\u4e2aCurve\u63d0\u4e86\uff0c\u8fd9\u4e2a\u662f\u8dd1\u597d\u7684\u6d4b\u8bd5")

    def test_confirmed_heard_forms_apply_without_the_service(self):
        fx, store, sid = self.setup(["\u6269\u5c55\u5230\u8fd9\u4e2a\u83ab\u62c9\u7684\u94fe", "\u5355\u4e2a\u7684\u62c9\u4e0d\u6539"])
        fx.vocabulary.confirm("\u83ab\u62c9", "Morpho")
        fx.apply_known("l0", sid)
        fx.apply_known("l1", sid)
        self.assertEqual(store.line(sid, "l0").shown, "\u6269\u5c55\u5230\u8fd9\u4e2aMorpho\u7684\u94fe")
        self.assertIsNone(store.line(sid, "l1").fixes)

    def test_edit_everywhere_teaches_the_list_and_undo_puts_it_back(self):
        fx, store, sid = self.setup(["\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", "\u6728\u5a1c\u90a3\u8fb9\u4e5f\u6709", "\u522b\u7684"])
        self.assertEqual(fx.same_heard("l0", sid, "\u6211Monad\u627e\u4e86\u4e00\u4e2a")[1], 2)
        self.assertEqual(fx.edit("l0", sid, "\u6211Monad\u627e\u4e86\u4e00\u4e2a", everywhere=True, remember=True), 2)
        self.assertEqual(store.line(sid, "l1").shown, "Monad\u90a3\u8fb9\u4e5f\u6709")
        self.assertTrue(fx.vocabulary.knows("\u6728\u5a1c", "Monad"))
        # A later pass can't override what the user wrote.
        fx.received(store.line(sid, "l1").src, [Edit("\u6728\u5a1c", "Mona", 0.95)])
        self.assertEqual(store.line(sid, "l1").shown, "Monad\u90a3\u8fb9\u4e5f\u6709")
        fx.undo()
        self.assertEqual(store.line(sid, "l0").shown, "\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a")
        self.assertFalse(fx.vocabulary.knows("\u6728\u5a1c", "Monad"))

    def test_edit_that_adds_words_around_is_applied_but_not_learned(self):
        fx, store, sid = self.setup(["\u6211\u6765\u8bf4\u4e00\u4e0b", "\u522b\u7684"])
        fx.edit("l0", sid, "OK\u6211\u6765\u8bf4\u4e00\u4e0b", everywhere=True, remember=True)
        self.assertEqual(store.line(sid, "l0").shown, "OK\u6211\u6765\u8bf4\u4e00\u4e0b")
        self.assertEqual(fx.vocabulary.terms, [])
        self.assertNotIn("Word list", fx.toast_text())

    def test_added_word_is_never_offered_for_the_whole_meeting(self):
        fx, store, sid = self.setup(["Great, let's lock that in.", "We are in.", "Fine."])
        self.assertEqual(fx.same_heard("l0", sid, "Great, let's lock that in now.")[1:], (1, False))
        self.assertEqual(fx.edit("l0", sid, "Great, let's lock that in now.", everywhere=True, remember=True), 1)
        self.assertEqual(store.line(sid, "l0").shown, "Great, let's lock that in now.")
        self.assertEqual(store.line(sid, "l1").shown, "We are in.")
        self.assertEqual(store.line(sid, "l2").shown, "Fine.")
        self.assertEqual(fx.vocabulary.terms, [])
        self.assertEqual(fx.toast_text(), "Changed 1: in \u2192 in now")
        fx.revert(store.line(sid, "l0").fixes[-1], "l0", sid)
        self.assertEqual(fx.toast_text(), "Reverted to in for this meeting")

    def test_edit_revert_edit_revert_goes_back(self):
        fx, store, sid = self.setup(["Great, let's lock that in.", "Design signs off by Friday."])
        for _ in range(2):
            fx.edit("l0", sid, "Great, let's lock that in now.", everywhere=True, remember=True)
            self.assertEqual(store.line(sid, "l0").shown, "Great, let's lock that in now.")
            f = next(f for f in store.line(sid, "l0").fixes if f.applied)
            fx.revert(f, "l0", sid)
            self.assertEqual(store.line(sid, "l0").shown, "Great, let's lock that in.")
        self.assertEqual(len(store.line(sid, "l0").fixes), 1)
        self.assertIsNone(store.line(sid, "l1").fixes)

    def test_one_off_edit_does_not_teach_the_list(self):
        fx, store, sid = self.setup(["\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", "\u6728\u5a1c\u90a3\u8fb9\u4e5f\u6709"])
        fx.edit("l0", sid, "\u6211Monad\u627e\u4e86\u4e00\u4e2a", everywhere=False, remember=True)
        self.assertEqual(store.line(sid, "l1").shown, "\u6728\u5a1c\u90a3\u8fb9\u4e5f\u6709")
        self.assertEqual(fx.vocabulary.terms, [])

    def test_later_takes_it_off_the_card_but_keeps_it_waiting(self):
        fx, store, sid = self.setup(["\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86"])
        fx.received("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86", [Edit("\u5f00\u5e03\u7279", "Curve", 0.9)])
        a = fx.asking(sid)
        fx.later(a[1], sid)
        self.assertIsNone(fx.asking(sid))
        self.assertEqual(len(fx.pending(sid)), 1)
        fx.undo()
        self.assertIsNotNone(fx.asking(sid))

    def test_revert_stays_reverted_through_the_recheck(self):
        fx, store, sid = self.setup(["\u4f46\u8d28\u538b\u8fd9\u79cd"])
        fx.received("\u4f46\u8d28\u538b\u8fd9\u79cd", [Edit("\u8d28\u538b", "\u8d28\u62bc", 0.9)])
        f = store.line(sid, "l0").fixes[0]
        fx.revert(f, "l0", sid)
        fx.received("\u4f46\u8d28\u538b\u8fd9\u79cd", [Edit("\u8d28\u538b", "\u8d28\u62bc", 0.9)])
        self.assertEqual(store.line(sid, "l0").shown, "\u4f46\u8d28\u538b\u8fd9\u79cd")

    def test_yes_fixes_the_rest_of_the_meeting_at_once(self):
        fx, store, sid = self.setup(["\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86", "\u5f00\u5e03\u7279\u90a3\u8fb9\u4e5f\u8bf4\u4e86"])
        fx.received("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86", [Edit("\u5f00\u5e03\u7279", "Curve", 0.9)])
        fx.answer(fx.pending(sid)[0][1], True, sid)
        self.assertEqual(store.line(sid, "l1").shown, "Curve\u90a3\u8fb9\u4e5f\u8bf4\u4e86")
        fx.undo()
        self.assertEqual(store.line(sid, "l1").shown, "\u5f00\u5e03\u7279\u90a3\u8fb9\u4e5f\u8bf4\u4e86")

    def test_toast_says_what_was_done(self):
        fx, store, sid = self.setup(["\u4f46\u8d28\u538b\u8fd9\u79cd"])
        fx.received("\u4f46\u8d28\u538b\u8fd9\u79cd", [Edit("\u8d28\u538b", "\u8d28\u62bc", 0.9)])
        fx.revert(store.line(sid, "l0").fixes[0], "l0", sid)
        self.assertEqual(fx.toast_text(), "Reverted to \u8d28\u538b for this meeting")
        self.assertTrue(fx.can_undo)

    def test_reconcile_narrows_core_and_drops_resolved_fixes(self):
        fx, store, sid = self.setup(["这个是我目钱的卡店", "我毕业于光环管理学院"])
        fx.received("这个是我目钱的卡店", [Edit("钱的卡店", "钱的卡点", 0.9)])
        fx.received("我毕业于光环管理学院", [Edit("光环管理学院", "光华管理学院", 0.9)])
        self.assertEqual(store.line(sid, "l0").shown, "这个是我目钱的卡点")
        self.assertEqual(store.line(sid, "l1").shown, "我毕业于光华管理学院")
        l0 = store.line(sid, "l0")
        l0.src = "这个是我目前的卡店"
        store.replace(sid, l0)
        l1 = store.line(sid, "l1")
        l1.src = "我毕业于光华管理学院"
        store.replace(sid, l1)
        fx.reconcile("l0", sid)
        fx.reconcile("l1", sid)
        self.assertEqual(store.line(sid, "l0").shown, "这个是我目前的卡点")
        self.assertEqual(store.line(sid, "l0").fixes, [LineFix("卡店", "卡点")])
        self.assertIsNone(store.line(sid, "l1").fixes)


class Request(Base):
    """The translation request with fixes: the Mac's prompt word for word, no JSON mode, and a reply
    that isn't the JSON asked for falls through like a failed one."""

    def test_prompt_and_reply(self):
        from test_core import Fake, client, reply
        bodies = []

        def respond(body):
            bodies.append(body)
            if "translate_a" in body or not body:
                return reply("")
            return reply('{"translation": "Staking.", "fixes": [{"from": "\u8d28\u538b", "to": "\u8d28\u62bc", "confidence": 0.9}]}')
        fake = Fake(respond)
        t = Translator(client(fake))
        got = []
        t.fix_context = lambda text: FixContext(["Morpho (heard as \u83ab\u62c9)"], topic="Weekly", recent=["Previous line"])
        t.on_fixes = lambda text, edits: got.append((text, edits))
        self.assertEqual(t.fix("\u8d28\u538b\u3002", "zh-CN", "en"), "Staking.")
        self.assertEqual(got, [("\u8d28\u538b\u3002", [Edit("\u8d28\u538b", "\u8d28\u62bc", 0.9)])])
        system = jsonfmt.parse(bodies[0])["messages"][0]["content"]
        self.assertTrue(system.startswith("You translate live meeting subtitles from Simplified Chinese into English, and point out"))
        self.assertIn('Reply with only this JSON object, starting with {, no analysis: {"translation": "...", "fixes": '
                      '[{"from": "exact words from the subtitle", "to": "what was said", "confidence": 0.0-1.0}]}\nMeeting: Weekly\n'
                      "The user's word list (spellings to use): Morpho (heard as \u83ab\u62c9)\nLines just before:\nPrevious line\nSubtitle: \u8d28\u538b\u3002", system)
        self.assertNotIn("response_format", bodies[0])
        self.assertEqual(jsonfmt.parse(bodies[0])["messages"][1]["content"], "JSON only.")

    def test_not_json_is_no_translation(self):
        from test_core import Fake, client, reply
        t = Translator(client(Fake(lambda body: reply("Let me analyze this subtitle first."))))
        t.fix_context = lambda text: FixContext([])
        self.assertIsNone(t.fix("\u8d28\u538b\u3002", "zh-CN", "en"))


if __name__ == "__main__":
    unittest.main()
