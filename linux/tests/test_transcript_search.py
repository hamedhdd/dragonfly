"""The search in a meeting's lines, shared by the notes window and the records window (the Mac's
TranscriptSearchTests)."""
from __future__ import annotations

import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

from dragonfly.core import transcript_search as ts  # noqa: E402
from dragonfly.core.models import NoteTerm, TranscriptLine  # noqa: E402


def line(id_, src, dst=None):
    return TranscriptLine(id=id_, t=0, speaker="them", src=src, dst=dst, srcLang="en", dstLang="fr")


class TranscriptSearchTests(unittest.TestCase):
    def test_a_name_also_finds_how_it_was_misheard(self):
        notes = [NoteTerm(name="Morpho", note="", heard=["Morfo"]), NoteTerm(name="Dragonfly", note="", heard=[])]
        self.assertEqual(ts.terms("Morpho", notes), ["Morpho", "Morfo"])
        # Searching the misheard form finds the right one too; an unrelated term stays out.
        self.assertEqual(ts.terms(" Morfo ", notes), ["Morfo", "Morpho"])
        self.assertEqual(ts.terms("  ", notes), [])
        # A query inside a name, and a name inside the query, both bring the forms in, case aside.
        self.assertEqual(ts.terms("dragonfly", notes), ["dragonfly", "Dragonfly"])
        self.assertEqual(ts.terms("Ask Morpho now", notes), ["Ask Morpho now", "Morpho", "Morfo"])

    def test_matches_look_in_both_languages_in_order(self):
        lines = [line("a", "Check the budget"), line("b", "Next week", "le budget demain"), line("c", "Okay")]
        self.assertEqual(ts.matches(lines, ["budget"]), ["a", "b"])
        self.assertEqual(ts.matches(lines, ["BUDGET"]), ["a", "b"])
        self.assertEqual(ts.matches(lines, ["check"]), ["a"])
        self.assertEqual(ts.matches(lines, ["demain", "check"]), ["a", "b"])
        self.assertEqual(ts.matches(lines, []), [])

    def test_a_misheard_name_is_found_in_the_meeting(self):
        notes = [NoteTerm(name="Morpho", note="", heard=["Morfo"])]
        lines = [line("a", "Morfo said so"), line("b", "nothing"), line("c", "Ask Morpho")]
        self.assertEqual(ts.matches(lines, ts.terms("Morpho", notes)), ["a", "c"])

    def test_every_occurrence_is_marked(self):
        self.assertEqual(ts.spans("Budget, budget, done", ["budget"]), [(0, 6), (8, 14)])
        # Overlapping terms mark one stretch.
        self.assertEqual(ts.spans("abcdef", ["abcd", "bcde"]), [(0, 5)])
        self.assertEqual(ts.spans("nothing", ["budget"]), [])


if __name__ == "__main__":
    unittest.main()
