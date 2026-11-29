// Meeting search tests: TranscriptSearchTests parity and match range marking.
package dragonfly.cli

import dragonfly.*

object SearchTests {
    val tests: List<Pair<String, () -> Unit>> = listOf(
        "aNameAlsoFindsHowItWasMisheard" to ::aNameAlsoFindsHowItWasMisheard,
        "matchesLookInBothLanguagesInOrder" to ::matchesLookInBothLanguagesInOrder,
        "everyOccurrenceIsMarked" to ::everyOccurrenceIsMarked,
    )

    private fun line(id: String, src: String, dst: String? = null) = TranscriptLine(id = id, src = src, dst = dst, srcLang = "en", dstLang = "fr")
    private fun equal(want: Any?, got: Any?, what: String) { if (want != got) throw AssertionError("$what: want $want, got $got") }

    private fun aNameAlsoFindsHowItWasMisheard() {
        val notes = listOf(NoteTerm("\u6c5f\u5145", "", mutableListOf("\u6c5f\u677e")), NoteTerm("Dragonfly", "", mutableListOf()))
        equal(listOf("\u6c5f\u5145", "\u6c5f\u677e"), TranscriptSearch.terms("\u6c5f\u5145", notes), "name")
        // Searching the misheard form finds the right one too; an unrelated term stays out.
        equal(listOf("\u6c5f\u677e", "\u6c5f\u5145"), TranscriptSearch.terms(" \u6c5f\u677e ", notes), "misheard")
        equal(emptyList<String>(), TranscriptSearch.terms("  ", notes), "blank")
        equal(listOf("dragonfly", "Dragonfly"), TranscriptSearch.terms("dragonfly", notes), "case")
    }

    private fun matchesLookInBothLanguagesInOrder() {
        val lines = listOf(
            line("a", "let us review the budget"),
            line("b", "on en parle la semaine prochaine", "the budget next week"),
            line("c", "okay"),
        )
        equal(listOf("a"), TranscriptSearch.matches(lines, listOf("review")), "original")
        equal(listOf("b"), TranscriptSearch.matches(lines, listOf("NEXT WEEK")), "translation")
        equal(listOf("a", "b"), TranscriptSearch.matches(lines, listOf("budget")), "both")
        equal(emptyList<String>(), TranscriptSearch.matches(lines, emptyList()), "none")
    }

    private fun everyOccurrenceIsMarked() {
        val text = "Budget, budget, done"
        equal(listOf("Budget", "budget"), TranscriptSearch.ranges(text, listOf("budget")).map { text.substring(it) }, "marks")
        // Terms that overlap mark the text once.
        equal(listOf(0..5, 8..13), TranscriptSearch.ranges(text, listOf("budget", "udge")), "overlap")
        equal(emptyList<IntRange>(), TranscriptSearch.ranges(text, listOf("")), "empty term")
    }
}
