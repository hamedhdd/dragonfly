// Fix misheard words: the Mac's CorrectionTests, VocabularyTests and LiveFixesTests (cases from a
// 21-minute meeting recording), and records with fixes read and written as the Mac does.
package dragonfly.cli

import dragonfly.*

object FixTests {
    val tests: List<Pair<String, () -> Unit>> = listOf(
        "fixesReadAndWrittenLikeTheMac" to ::recordWithFixes,
        "editsThatArentAWordForAWordTeachNothing" to ::editsThatArentAWordForAWordTeachNothing,
        "editAroundTheHeardWordsFixesTheLineButTeachesNothing" to ::editAroundTheHeardWordsFixesTheLineButTeachesNothing,
        "yesFixesTheRestOfTheMeetingHeardTheSameWayAtOnce" to ::yesFixesTheRestOfTheMeetingHeardTheSameWayAtOnce,
        "recordFormatUnchangedWithoutFixes" to ::recordFormatUnchangedWithoutFixes,
        "exportsShowTheFixedText" to ::exportsShowTheFixedText,
        "applyReplacesAndMarks" to ::applyReplacesAndMarks,
        "applyKeepsEarlierMarksWhenLaterFixesShift" to ::applyKeepsEarlierMarks,
        "fixWhoseWordsWentAwayIsSkipped" to ::fixWhoseWordsWentAwayIsSkipped,
        "soundAlikeChineseIsApplied" to ::soundAlikeChineseIsApplied,
        "confidentButUnlikeSoundIsDropped" to ::confidentButUnlikeSoundIsDropped,
        "lowConfidenceIsDropped" to ::lowConfidenceIsDropped,
        "spellingFixNeedsHighConfidence" to ::spellingFixNeedsHighConfidence,
        "newNamesAreAsked" to ::newNamesAreAsked,
        "learnedWordsStayWhole" to ::learnedWordsStayWhole,
        "translationsAreNotAsked" to ::translationsAreNotAsked,
        "confirmedHeardFormIsApplied" to ::confirmedHeardFormIsApplied,
        "rejectedIsDropped" to ::rejectedIsDropped,
        "coreDropsSharedEnds" to ::coreDropsSharedEnds,
        "parseReply" to ::parseReply,
        "mergeKeepsRefusals" to ::mergeKeepsRefusals,
        "recheckTakesBackWhatItNoLongerProposesButNotTheUsers" to ::recheckTakesBack,
        "userEditOnTopOfAFix" to ::userEditOnTopOfAFix,
        "labelNamesAnAddedWordWhole" to ::labelNamesAnAddedWordWhole,
        "droppedWordKeepsBothSidesOfTheFix" to ::droppedWordKeepsBothSidesOfTheFix,
        "editRevertEditRevertGoesBack" to ::editRevertEditRevertGoesBack,
        "addedWordStaysOnItsLineAndNeverMatchesPunctuation" to ::addedWordStaysOnItsLineAndNeverMatchesPunctuation,
        "vocabImportLinesWithHeardForms" to ::importLinesWithHeardForms,
        "vocabSameWordWhateverWidthOrCase" to ::sameWordWhateverWidthOrCase,
        "vocabAYesNeverTeachesATranslation" to ::aYesNeverTeachesATranslation,
        "vocabConfirmAndForget" to ::confirmAndForget,
        "vocabPromptPutsRecentFirst" to ::promptPutsRecentFirst,
        "vocabSavesAndLoads" to ::savesAndLoads,
        "vocabRenameKeepsHeardFormsAndMerges" to ::renameKeepsHeardFormsAndMerges,
        "vocabOwnersAndPreview" to ::ownersAndPreview,
        "fixesRecheckTakesBackAGuessButKeepsTheUsersYes" to ::recheckTakesBackAGuessButKeepsTheUsersYes,
        "fixesConfirmedHeardFormsApplyWithoutTheService" to ::confirmedHeardFormsApplyWithoutTheService,
        "fixesEditEverywhereTeachesTheListAndUndoPutsItBack" to ::editEverywhereTeachesTheListAndUndoPutsItBack,
        "fixesOneOffEditDoesNotTeachTheList" to ::oneOffEditDoesNotTeachTheList,
        "fixesLaterTakesItOffTheCardButKeepsItWaiting" to ::laterTakesItOffTheCardButKeepsItWaiting,
        "fixesRevertStaysRevertedThroughTheRecheck" to ::revertStaysRevertedThroughTheRecheck,
        "fixesRideOnTheSentenceTranslation" to ::fixesRideOnTheSentenceTranslation,
        "aLineHearModelTranslatedIsFixedByOneMoreRequest" to ::aLineHearModelTranslatedIsFixed,
        "reconcileNarrowsToCoreAndDropsResolvedFixes" to ::reconcileNarrowsToCoreAndDropsResolvedFixes,
    )

    /// The Mac's own transform for each character (generated with CFStringTransform, as
    /// Correction.swift reads it); the phone's ICU "Han-Latin; Latin-ASCII" gives the same syllables.
    private val table: Map<Char, String> by lazy {
        FixTests::class.java.getResourceAsStream("/pinyin.tsv")!!.bufferedReader().readLines()
            .mapNotNull { l -> l.split('\t').takeIf { it.size == 2 && it[0].length == 1 }?.let { it[0][0] to it[1] } }.toMap()
    }

    fun usePinyinTable() { Correction.pinyinOf = { table[it] ?: "" } }

    private fun check(ok: Boolean, what: String) { if (!ok) throw AssertionError(what) }
    private fun <T> equal(expected: T, actual: T, what: String) { if (expected != actual) throw AssertionError("$what: expected «$expected», got «$actual»") }

    // MARK: Records

    /// As the Mac writes a line with fixes (JSONEncoder, sorted keys, nil left out).
    val MAC_WITH_FIXES = """
{
  "endedAt" : "2026-11-07T08:24:12Z",
  "hasAudio" : false,
  "id" : "20261107-031639",
  "lines" : [
    {
      "dst" : "I explained Morpho, and Curve.",
      "dstLang" : "en",
      "fixes" : [
        {
          "from" : "\u83ab\u62c9",
          "to" : "Morpho",
          "user" : true
        },
        {
          "ask" : true,
          "from" : "\u5f00\u5e03\u7279",
          "to" : "Curve"
        },
        {
          "from" : "\u8d28\u538b",
          "off" : true,
          "to" : "\u8d28\u62bc"
        }
      ],
      "id" : "h1-1",
      "speaker" : "them",
      "src" : "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279",
      "srcLang" : "zh-CN",
      "t" : 2.5
    },
    {
      "dst" : "Fine.",
      "dstLang" : "en",
      "id" : "h2-2",
      "speaker" : "them",
      "src" : "\u597d\u7684\u3002",
      "srcLang" : "zh-CN",
      "t" : 6
    }
  ],
  "startedAt" : "2026-11-07T08:16:39Z",
  "title" : "\u4f1a\u8bae 11\u67087\u65e5 03:16"
}""".trimStart()

    fun recordWithFixes() {
        val s = Session.read(MAC_WITH_FIXES)!!
        val l = s.lines[0]
        equal(3, l.fixes!!.size, "fixes read")
        equal(LineFix("\u5f00\u5e03\u7279", "Curve", ask = true), l.fixes!![1], "a waiting fix")
        equal("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279", l.src, "src stays what was heard")
        equal("\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279", l.shown, "shown: applied fixes only")
        equal(null, s.lines[1].fixes, "a line without fixes has none")
        equal(Json.write(Json.parse(MAC_WITH_FIXES)), Json.write(s.toJson()), "written back byte for byte")
        // A copy (what the screens read) keeps them, apart from the record's own.
        val c = l.copy(); c.fixes!![0].off = true
        equal(null, l.fixes!![0].off, "copies are deep")
    }

    fun recordFormatUnchangedWithoutFixes() {
        val line = TranscriptLine(id = "1", src = "a", srcLang = "zh", dstLang = "en")
        check(!Json.write(line.toJson()).contains("fixes"), "no fixes key")
        line.fixes = mutableListOf(LineFix("a", "b"))
        val back = TranscriptLine.from(Json.parseObject(Json.write(line.toJson()))!!)
        equal("b", back.shown, "shown")
        equal("a", back.src, "src")
    }

    fun exportsShowTheFixedText() {
        val s = Session.read(MAC_WITH_FIXES)!!
        check(TranscriptExport.markdown(s).contains("\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279\n> I explained Morpho, and Curve.\n"), "markdown")
        check(TranscriptExport.srt(s).contains("\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279\nI explained"), "srt")
    }

    fun applyReplacesAndMarks() {
        val fixes = listOf(LineFix("\u83ab\u62c9", "Morpho"), LineFix("\u8d28\u538b", "\u8d28\u62bc"), LineFix("\u5f00\u5e03\u7279", "Curve", ask = true), LineFix("ropax", "RoPax", off = true))
        val a = Correction.apply(fixes, "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u538b\u548c\u5f00\u5e03\u7279\uff0cropax")
        equal("\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684\uff0c\u8d28\u62bc\u548c\u5f00\u5e03\u7279\uff0cropax", a.text, "text")
        equal(listOf("Morpho", "\u8d28\u62bc"), a.marks.map { a.text.substring(it.first, it.last + 1) }, "marks")
    }

    fun applyKeepsEarlierMarks() {
        val a = Correction.apply(listOf(LineFix("\u8d28\u538b", "\u8d28\u62bc"), LineFix("\u83ab\u62c9", "Morpho")), "\u83ab\u62c9\u8bf4\u8d28\u538b")
        equal("Morpho\u8bf4\u8d28\u62bc", a.text, "text")
        equal(listOf("Morpho", "\u8d28\u62bc"), a.marks.map { a.text.substring(it.first, it.last + 1) }, "marks")
    }

    fun fixWhoseWordsWentAwayIsSkipped() {
        equal("\u89e3\u91ca\u8fd9\u4e2a\u6469\u6258\u7684", Correction.apply(listOf(LineFix("\u83ab\u62c9", "Morpho")), "\u89e3\u91ca\u8fd9\u4e2a\u6469\u6258\u7684").text, "skipped")
    }

    // MARK: The gate (CorrectionTests.swift)

    private fun verdict(from: String, to: String, c: Double, known: List<Pair<String, String>> = emptyList(),
                        rejected: List<Pair<String, String>> = emptyList()): Correction.Verdict {
        usePinyinTable()
        return Correction.decide(Correction.Edit(from, to, c), known = { a, b -> (a to b) in known }, rejected = { a, b -> (a to b) in rejected })
    }
    private val A = Correction.Verdict.Apply; private val D = Correction.Verdict.Drop; private val Q = Correction.Verdict.Ask

    fun soundAlikeChineseIsApplied() {
        equal(A, verdict("\u89e3\u9664\u8d28\u538b", "\u89e3\u9664\u8d28\u62bc", 0.9), "\u8d28\u538b")
        check(verdict("\u8df3\u4fbf\u662f", "\u8df3\u53d8", 0.9) != A, "a word dropped: not a sound fix")
        equal(A, verdict("\u4e24\u4e2a\u4ee3\u7b14", "\u4e24\u4e2a\u4ee3\u5e01", 0.9), "\u4ee3\u7b14")
        equal(A, verdict("\u7ba1\u7406\u623f", "\u7ba1\u7406\u65b9", 0.9), "\u7ba1\u7406\u623f")
        equal(A, verdict("\u8ffd\u538b", "\u8d28\u62bc", 0.85), "\u8ffd\u538b")
        // Only the changed part is compared: \u82b1/\u6982 share nothing, though the phrase around them does.
        equal(D, verdict("\u82b1\u4e86\u5927\u82b1", "\u82b1\u4e86\u5927\u6982", 0.85), "\u82b1\u4e86\u5927\u82b1")
        equal(A, verdict("FFT\u5236\u62bc", "FFT\u8d28\u62bc", 0.9), "FFT\u5236\u62bc")
    }

    fun confidentButUnlikeSoundIsDropped() {
        equal(D, verdict("\u5feb\u9500", "\u533a\u5757", 0.85), "\u5feb\u9500")
        equal(D, verdict("\u82cd\u8747", "\u65b9\u5411", 0.85), "\u82cd\u8747")
        equal(D, verdict("\u673a\u5f55", "\u673a\u4f1a", 0.8), "\u673a\u5f55")
    }

    fun lowConfidenceIsDropped() = equal(D, verdict("\u8d28\u538b", "\u8d28\u62bc", 0.5), "low")

    fun spellingFixNeedsHighConfidence() {
        equal(A, verdict("cransfer", "transfer", 0.85), "near spelling")
        equal(D, verdict("cransfer", "transfer", 0.7), "not sure enough")
        equal(D, verdict("bos", "BOS", 0.9), "case only")
    }

    fun newNamesAreAsked() {
        equal(Q, verdict("\u83ab\u62c9", "Morpho", 0.85), "\u83ab\u62c9")
        equal(Q, verdict("\u5f00\u5e03\u7279", "Curve", 0.8), "\u5f00\u5e03\u7279")
        equal(Q, verdict("Ero", "Euler", 0.85), "Ero")
        equal(D, verdict("\u83ab\u7eb3", "Morpho", 0.7), "\u83ab\u7eb3")
    }

    /// A learned "S\u5e73 → X\u5e73" never reaches into "iOS\u5e73\u53f0"; on its own it still applies.
    fun learnedWordsStayWhole() {
        equal(null, Correction.word("S\u5e73", "iOS\u5e73\u53f0\u5f88\u597d"), "inside iOS")
        equal(null, Correction.word("A\u5de5", "DATA\u5de5\u5177"), "inside DATA")
        check(Correction.word("S\u5e73", "\u5728S\u5e73\u53f0\u4e0a") != null, "on its own")
        check(Correction.word("S\u5e73", "iOS\u5e73\u53f0\u548cS\u5e73\u53f0") != null, "the second one")
        check(Correction.word("\u83ab\u62c9", "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684") != null, "Chinese")
        equal("iOS\u5e73\u53f0\u548cX\u5e73\u53f0", Correction.apply(listOf(LineFix("S\u5e73", "X\u5e73")), "iOS\u5e73\u53f0\u548cS\u5e73\u53f0").text, "apply")
    }

    /// A translation isn't a misheard name: one Yes to "X\u5e73\u53f0 → X platform" taught \u5e73\u53f0 → platform.
    fun translationsAreNotAsked() {
        equal(D, verdict("X\u5e73\u53f0", "X platform", 0.9), "X\u5e73\u53f0")
        equal(D, verdict("\u5e73\u53f0", "platform", 0.95), "\u5e73\u53f0")
        equal(D, verdict("respons", "responsible", 0.85), "respons")
        equal(Q, verdict("GPT\u56db", "GPT4", 0.85), "GPT\u56db")
        check(Correction.translation("\u5e73\u53f0", "platform"), "a translation")
        check(!Correction.translation("\u83ab\u62c9", "Morpho"), "a name")
    }

    fun confirmedHeardFormIsApplied() {
        equal(A, verdict("\u83ab\u62c9", "Morpho", 0.5, known = listOf("\u83ab\u62c9" to "Morpho")), "known")
        equal(A, verdict("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684", "\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684", 0.5, known = listOf("\u83ab\u62c9" to "Morpho")), "known in a phrase")
    }

    fun rejectedIsDropped() {
        equal(D, verdict("\u8d28\u538b", "\u8d28\u62bc", 0.95, rejected = listOf("\u8d28\u538b" to "\u8d28\u62bc")), "rejected")
        equal(D, verdict("\u83ab\u62c9", "Morpho", 0.95, known = listOf("\u83ab\u62c9" to "Morpho"), rejected = listOf("\u83ab\u62c9" to "Morpho")), "rejected beats known")
    }

    fun coreDropsSharedEnds() {
        equal("\u8d28\u538b" to "\u8d28\u62bc", Correction.core("\u89e3\u9664\u8d28\u538b", "\u89e3\u9664\u8d28\u62bc"), "shared ends")
        equal("Un450P\u4e09" to "Uniswap V3", Correction.core("Un450P\u4e09", "Uniswap V3"), "a Latin word stays whole")
        equal("\u83ab\u62c9" to "Morpho", Correction.core("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684", "\u89e3\u91ca\u8fd9\u4e2aMorpho\u7684"), "name")
        equal("cransfer" to "transfer", Correction.core("\u627e\u4e86cransfer\u8bb0\u5f55", "\u627e\u4e86transfer\u8bb0\u5f55"), "word")
        equal("\u5236\u62bc" to "\u8d28\u62bc", Correction.core("FFT\u5236\u62bc", "FFT\u8d28\u62bc"), "a Chinese change next to a Latin word leaves the word out")
    }

    fun parseReply() {
        val reply = """
        {"translation": "I explained Morpho.", "fixes": [{"from": "\u83ab\u62c9", "to": "Morpho", "confidence": 0.85},
         {"from": "\u4e0d\u5728\u539f\u6587", "to": "x", "confidence": 0.9}]}
        """
        val p = Correction.parse(reply, "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\u3002")
        equal("I explained Morpho.", p?.first, "translation")
        equal(listOf(Correction.Edit("\u83ab\u62c9", "Morpho", 0.85)), p?.second, "edits in the subtitle only")
        equal(null, Correction.parse("I explained Mora.", "x"), "not JSON")
        equal("Hi", Correction.parse("```json\n{\"translation\": \"Hi\"}\n```", "x")?.first, "fenced")
    }

    fun mergeKeepsRefusals() {
        val old = listOf(LineFix("\u83ab\u62c9", "Morpho", off = true), LineFix("\u8d28\u538b", "\u8d28\u62bc"))
        val new = listOf(LineFix("\u83ab\u62c9", "Morpho"), LineFix("\u5bfb\u68c0", "\u5de1\u68c0"))
        equal(listOf(LineFix("\u83ab\u62c9", "Morpho", off = true), LineFix("\u5bfb\u68c0", "\u5de1\u68c0")), Correction.merge(old, new), "merge")
    }

    fun recheckTakesBack() {
        val old = listOf(LineFix("\u8dd1\u597d\u7684", "\u8dd1\u8dd1\u7684"), LineFix("\u5f00\u5e03\u7279", "Curve", user = true))
        equal(listOf(LineFix("\u5f00\u5e03\u7279", "Curve", user = true)), Correction.merge(old, emptyList()), "the guess goes, the user's yes stays")
        equal(listOf(LineFix("\u5f00\u5e03\u7279", "Curve", user = true)), Correction.merge(old, listOf(LineFix("\u5f00\u5e03\u7279", "Cobalt"))), "nor overridden")
    }

    fun userEditOnTopOfAFix() {
        val fixes = listOf(LineFix("\u83ab\u7eb3", "Morpho"))
        val src = "\u6269\u5c55\u5230\u8fd9\u4e2a\u83ab\u7eb3\u7684 Link"
        val shown = Correction.apply(fixes, src).text
        val e = Correction.userEdit(shown, "\u6269\u5c55\u5230\u8fd9\u4e2aMonad\u7684 Link", src, fixes)
        equal(LineFix("Morpho", "Monad", user = true), e?.fix, "fix on the fix")
        equal("\u83ab\u7eb3", e?.heard, "heard form")
        equal("\u6269\u5c55\u5230\u8fd9\u4e2aMonad\u7684 Link", Correction.apply(fixes + e!!.fix, src).text, "shown")
        equal("\u6728\u5a1c", Correction.userEdit("\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", "\u6211\u5728 Monad \u627e\u4e86\u4e00\u4e2a", "\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", emptyList())?.heard, "plain heard word")
        equal(null, Correction.userEdit("a", " a ", "a", emptyList()), "unchanged")
    }

    // MARK: \u8bcd\u8868 (VocabularyTests.swift)

    fun importLinesWithHeardForms() {
        val v = Vocabulary(null)
        val r = v.importText("Uniswap V3\nMorpho = \u83ab\u62c9\u3001\u83ab\u6cd5\n\n" + "\u957f".repeat(41) + "\n\u5de1\u68c0=\u5bfb\u68c0,\u5de1\u7ec3")
        equal(Vocabulary.ImportResult(3, 0, mutableListOf(4)), r, "result")
        check(v.knows("\u83ab\u6cd5", "morpho"), "heard form, any case")
        equal(listOf("\u5bfb\u68c0", "\u5de1\u7ec3"), v.terms.first { it.word == "\u5de1\u68c0" }.heard, "heard forms")
    }

    fun sameWordWhateverWidthOrCase() {
        val v = Vocabulary(null)
        v.importText("Aave")
        val r = v.importText("\uff21\uff21\uff36\uff25 = \u963f\u97e6")
        check(r.updated == 1 && r.added == 0, "updated")
        equal(1, v.terms.size, "one word")
        check(v.knows("\u963f\u97e6", "Aave"), "knows")
    }

    fun editsThatArentAWordForAWordTeachNothing() {
        val v = Vocabulary(null)
        v.confirm("\u6301\u3002", "\u8bb2\u3002")
        check(v.knows("\u6301", "\u8bb2"), "trimmed of the full stop")
        v.confirm("\u6211\u6765", "OK\u6211\u6765", "user")
        v.confirm("\u7136\u540e\uff0c", "\u7136\u540e")
        equal(listOf("\u8bb2"), v.terms.map { it.word }, "words added around, or only punctuation, teach nothing")
        v.confirm("\u6728\u5a1c", "Monad", "user")
        v.confirm("Uni\u65af\u56fe V\u4e09", "Uniswap V3")
        check(v.knows("\u6728\u5a1c", "Monad") && v.knows("Uni\u65af\u56fe V\u4e09", "Uniswap V3"), "a word for a word is learned")
    }

    fun editAroundTheHeardWordsFixesTheLineButTeachesNothing() {
        val t = setup("\u6211\u6765\u770b\u4e00\u4e0b", "\u6211\u6765\u5427")
        equal(1, t.fx.sameHeard("l0", t.id, "OK\u6211\u6765\u770b\u4e00\u4e0b")?.count, "an added word offers this line only")
        equal(1, t.fx.edit("l0", t.id, "OK\u6211\u6765\u770b\u4e00\u4e0b", everywhere = true, keep = true), "edited")
        equal("OK\u6211\u6765\u770b\u4e00\u4e0b", t.line("l0").shown, "the edit applies")
        equal("\u6211\u6765\u5427", t.line("l1").shown, "and stays on its line")
        check(t.fx.vocabulary.terms.isEmpty(), "not taught")
        equal("Changed 1: \u6211 \u2192 OK\u6211", t.fx.toastNow()?.text, "the toast shows the span the added word changed")
        val u = setup("lock that in.")
        u.fx.edit("l0", u.id, "lock that in now.", everywhere = true, keep = true)
        equal("Changed 1: in \u2192 in now", u.fx.toastNow()?.text, "an added word at the end")
        val s = setup("\u6211\u6728\u5a1c\u627e\u4e86")
        s.fx.edit("l0", s.id, "\u6211Monad\u627e\u4e86", everywhere = true, keep = true)
        equal("Changed 1: \u6728\u5a1c \u2192 Monad \u00b7 Saved to Word list", s.fx.toastNow()?.text, "a swap reads as the words swapped")
    }

    fun droppedWordKeepsBothSidesOfTheFix() {
        val line = "Great, let's lock that in now."
        val e = Correction.userEdit(line, "Great, let's lock that in.", line, emptyList())!!
        check(e.fix.from.isNotEmpty() && e.fix.to.isNotEmpty(), "both sides: ${e.fix}")
        equal("Great, let's lock that in.", Correction.apply(listOf(e.fix), line).text, "applied")
        val l = Correction.label(e.fix)
        check(l.first.isNotEmpty() && l.second.isNotEmpty(), "label both sides: $l")
    }

    fun editRevertEditRevertGoesBack() {
        val t = setup("Great, let's lock that in.", "Design signs off by Friday.")
        repeat(2) { i ->
            t.fx.edit("l0", t.id, "Great, let's lock that in now.", everywhere = true, keep = true)
            equal("Great, let's lock that in now.", t.line("l0").shown, "edited, round ${i + 1}")
            t.fx.revert(t.line("l0").fixes!!.first { it.applied }, "l0", t.id)
            equal("Great, let's lock that in.", t.line("l0").shown, "reverted, round ${i + 1}")
        }
        equal(1, t.line("l0").fixes!!.size, "one copy of the fix")
        equal(null, t.line("l1").fixes, "the other line untouched")
    }

    fun labelNamesAnAddedWordWhole() {
        equal("in" to "in now", Correction.label(LineFix("in", "in now", user = true)), "added at the end")
        equal("Great" to "OK Great", Correction.label(LineFix("Great", "OK Great", user = true)), "added at the start")
        equal("\u8d28\u538b" to "\u8d28\u62bc", Correction.label(LineFix("\u89e3\u9664\u8d28\u538b", "\u89e3\u9664\u8d28\u62bc")), "a swap names the changed words")
        // \u6539\u56de says the whole span too.
        val t = setup("lock that in.")
        t.fx.edit("l0", t.id, "lock that in now.", everywhere = false, keep = false)
        t.fx.revert(t.line("l0").fixes!!.first(), "l0", t.id)
        equal("Reverted to in for this meeting", t.fx.toastNow()?.text, "revert toast")
    }

    fun addedWordStaysOnItsLineAndNeverMatchesPunctuation() {
        val line = "Great, let's lock that in."
        // "now" added before the full stop: the fix is the last word, unique in the line, not ".".
        val e = Correction.userEdit(line, "Great, let's lock that in now.", line, emptyList())!!
        equal("in", e.fix.from, "from"); equal("in now", e.fix.to, "to"); equal(false, e.swap, "not a swap")
        equal("Great, let's lock that in now.", Correction.apply(listOf(e.fix), line).text, "applied")
        // A word added at the start.
        val s = Correction.userEdit(line, "OK Great, let's lock that in.", line, emptyList())!!
        equal("Great", s.fix.from, "start from"); equal("OK Great", s.fix.to, "start to"); equal(false, s.swap, "start not a swap")
        equal("OK Great, let's lock that in.", Correction.apply(listOf(s.fix), line).text, "start applied")
        // A word that appears twice: grown until the span is unique.
        val r = "in the room in the hall"
        val t = Correction.userEdit(r, "in the room inside the hall", r, emptyList())!!
        equal("in the room inside the hall", Correction.apply(listOf(t.fix), r).text, "unique span")
        // Chinese: an inserted word takes its neighbour.
        val c = Correction.userEdit("\u597d\u7684\u6211\u6765\u770b\u4e00\u4e0b", "\u597d\u7684OK\u6211\u6765\u770b\u4e00\u4e0b", "\u597d\u7684\u6211\u6765\u770b\u4e00\u4e0b", emptyList())!!
        equal("\u597d\u7684OK\u6211\u6765\u770b\u4e00\u4e0b", Correction.apply(listOf(c.fix), "\u597d\u7684\u6211\u6765\u770b\u4e00\u4e0b").text, "Chinese applied")
        equal(false, c.swap, "Chinese not a swap")
        // A real swap is still a swap.
        equal(true, Correction.userEdit("\u6211\u6728\u5a1c\u627e\u4e86", "\u6211Monad\u627e\u4e86", "\u6211\u6728\u5a1c\u627e\u4e86", emptyList())?.swap, "swap")
    }

    fun aYesNeverTeachesATranslation() {
        val v = Vocabulary(null)
        v.confirm("\u5e73\u53f0", "platform")
        check(v.terms.isEmpty(), "a yes teaches no translation")
        v.confirm("\u5e73\u53f0", "platform", source = "user")
        check(v.knows("\u5e73\u53f0", "platform"), "the user's own does")
    }

    fun confirmAndForget() {
        val v = Vocabulary(null)
        v.confirm("\u5f00\u5e03\u7279", "Curve")
        equal(listOf(Vocabulary.Term("Curve", listOf("\u5f00\u5e03\u7279"), "live")), v.terms, "confirmed")
        v.forget("\u5f00\u5e03\u7279", "Curve")
        check(!v.knows("\u5f00\u5e03\u7279", "Curve"), "forgotten")
    }

    fun promptPutsRecentFirst() {
        val v = Vocabulary(null)
        v.importText("A\nB = b")
        v.used("B", java.time.Instant.ofEpochSecond(100))
        equal(listOf("B (heard as b)", "A"), v.promptLines(), "prompt")
    }

    fun savesAndLoads() {
        val f = java.io.File(Paths.root, "vocab-test.json")
        try {
            Vocabulary(f).apply { importText("Morpho = \u83ab\u62c9"); used("Morpho", java.time.Instant.parse("2026-11-07T08:00:00Z")) }
            val back = Vocabulary(f)
            check(back.knows("\u83ab\u62c9", "Morpho"), "read back")
            equal(java.time.Instant.parse("2026-11-07T08:00:00Z"), back.terms[0].used, "date read back")
            check(f.readText().contains("\"used\" : \"2026-11-07T08:00:00Z\""), "ISO-8601 dates, as on the Mac")
        } finally { f.delete() }
    }

    fun renameKeepsHeardFormsAndMerges() {
        val v = Vocabulary(null)
        v.importText("Morfo = \u83ab\u62c9\nMorpho = \u83ab\u6cd5")
        v.rename("Morfo", "Morpho")
        equal(1, v.terms.size, "merged")
        check(v.knows("\u83ab\u62c9", "Morpho") && v.knows("\u83ab\u6cd5", "Morpho"), "both heard forms")
    }

    fun ownersAndPreview() {
        val v = Vocabulary(null)
        v.importText("Morpho = \u83ab\u62c9")
        equal(listOf("Morpho"), v.owners("\u83ab\u62c9", "Mora"), "owner")
        check(v.owners("\u83ab\u62c9", "Morpho").isEmpty(), "not its own")
        equal(Vocabulary.ImportResult(1, 1, mutableListOf(3)), v.preview("Morpho = \u83ab\u6cd5\nPendle\n" + "\u957f".repeat(41)), "preview")
        equal(1, v.terms.size, "preview changes nothing")
    }

    // MARK: Who wins on a line (LiveFixesTests.swift)

    private class Setup(val fx: LiveFixes, val store: SessionStore, val id: String) {
        fun line(l: String) = store.line(id, l)!!
    }

    private fun setup(vararg lines: String): Setup {
        usePinyinTable()
        val store = SessionStore(loadNow = false)
        val s = store.begin()
        lines.forEachIndexed { i, t -> store.append(s.id, TranscriptLine(id = "l$i", t = i.toDouble(), src = t, srcLang = "zh-CN", dstLang = "en")) }
        val settings = AppSettings(fixMisheard = true, askNames = true)
        return Setup(LiveFixes(store, Vocabulary(null), settings), store, s.id)
    }

    fun recheckTakesBackAGuessButKeepsTheUsersYes() {
        val t = setup("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86\uff0c\u8fd9\u4e2a\u662f\u8dd1\u597d\u7684\u6d4b\u8bd5")
        val text = t.line("l0").src
        t.fx.received(text, listOf(Correction.Edit("\u5f00\u5e03\u7279", "Curve", 0.9), Correction.Edit("\u8dd1\u597d\u7684", "\u8dd1\u8dd1\u7684", 0.9)))
        check(t.line("l0").shown.contains("\u8dd1\u8dd1\u7684"), "sound-alike applied")
        t.fx.answer(t.fx.pending(t.id)[0].fix, true, t.id)
        equal("\u6700\u8fd1\u90a3\u4e2aCurve\u63d0\u4e86\uff0c\u8fd9\u4e2a\u662f\u8dd1\u8dd1\u7684\u6d4b\u8bd5", t.line("l0").shown, "after yes")
        t.fx.received(text, emptyList())
        equal("\u6700\u8fd1\u90a3\u4e2aCurve\u63d0\u4e86\uff0c\u8fd9\u4e2a\u662f\u8dd1\u597d\u7684\u6d4b\u8bd5", t.line("l0").shown, "the recheck takes back the guess only")
    }

    fun confirmedHeardFormsApplyWithoutTheService() {
        val t = setup("\u6269\u5c55\u5230\u8fd9\u4e2a\u83ab\u62c9\u7684\u94fe", "\u5355\u4e2a\u7684\u62c9\u4e0d\u6539")
        t.fx.vocabulary.confirm("\u83ab\u62c9", "Morpho")
        t.fx.applyKnown("l0", t.id); t.fx.applyKnown("l1", t.id)
        equal("\u6269\u5c55\u5230\u8fd9\u4e2aMorpho\u7684\u94fe", t.line("l0").shown, "known form")
        equal(null, t.line("l1").fixes, "one character never")
    }

    fun editEverywhereTeachesTheListAndUndoPutsItBack() {
        val t = setup("\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", "\u6728\u5a1c\u90a3\u8fb9\u4e5f\u6709", "\u522b\u7684")
        equal(2, t.fx.sameHeard("l0", t.id, "\u6211Monad\u627e\u4e86\u4e00\u4e2a")?.count, "same heard")
        equal(2, t.fx.edit("l0", t.id, "\u6211Monad\u627e\u4e86\u4e00\u4e2a", everywhere = true, keep = true), "edited")
        equal("Monad\u90a3\u8fb9\u4e5f\u6709", t.line("l1").shown, "everywhere")
        check(t.fx.vocabulary.knows("\u6728\u5a1c", "Monad"), "taught")
        t.fx.received(t.line("l1").src, listOf(Correction.Edit("\u6728\u5a1c", "Mona", 0.95)))
        equal("Monad\u90a3\u8fb9\u4e5f\u6709", t.line("l1").shown, "a later pass can't override the user")
        t.fx.undo()
        equal("\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", t.line("l0").shown, "undone")
        check(!t.fx.vocabulary.knows("\u6728\u5a1c", "Monad"), "list undone")
    }

    fun oneOffEditDoesNotTeachTheList() {
        val t = setup("\u6211\u6728\u5a1c\u627e\u4e86\u4e00\u4e2a", "\u6728\u5a1c\u90a3\u8fb9\u4e5f\u6709")
        t.fx.edit("l0", t.id, "\u6211Monad\u627e\u4e86\u4e00\u4e2a", everywhere = false, keep = true)
        equal("\u6728\u5a1c\u90a3\u8fb9\u4e5f\u6709", t.line("l1").shown, "one line only")
        check(t.fx.vocabulary.terms.isEmpty(), "not taught")
    }

    fun yesFixesTheRestOfTheMeetingHeardTheSameWayAtOnce() {
        val t = setup("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86", "\u5f00\u5e03\u7279\u90a3\u8fb9\u4e5f\u6709", "\u522b\u7684")
        t.fx.received(t.line("l0").src, listOf(Correction.Edit("\u5f00\u5e03\u7279", "Curve", 0.9)))
        t.fx.answer(t.fx.asking(t.id)!!.fix, true, t.id)
        equal("Curve\u90a3\u8fb9\u4e5f\u6709", t.line("l1").shown, "the other line follows at once")
        equal(null, t.line("l2").fixes, "a line without it untouched")
        t.fx.undo()
        equal("\u5f00\u5e03\u7279\u90a3\u8fb9\u4e5f\u6709", t.line("l1").shown, "undo takes it back too")
        equal("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86", t.line("l0").shown, "and the asked line")
    }

    fun laterTakesItOffTheCardButKeepsItWaiting() {
        val t = setup("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86")
        t.fx.received("\u6700\u8fd1\u90a3\u4e2a\u5f00\u5e03\u7279\u63d0\u4e86", listOf(Correction.Edit("\u5f00\u5e03\u7279", "Curve", 0.9)))
        val a = t.fx.asking(t.id)!!
        t.fx.later(a.fix, t.id)
        equal(null, t.fx.asking(t.id), "off the card")
        equal(1, t.fx.pending(t.id).size, "still waiting")
        t.fx.undo()
        check(t.fx.asking(t.id) != null, "undo puts it back")
    }

    fun revertStaysRevertedThroughTheRecheck() {
        val t = setup("\u4f46\u8d28\u538b\u8fd9\u79cd")
        t.fx.received("\u4f46\u8d28\u538b\u8fd9\u79cd", listOf(Correction.Edit("\u8d28\u538b", "\u8d28\u62bc", 0.9)))
        t.fx.revert(t.line("l0").fixes!![0], "l0", t.id)
        t.fx.received("\u4f46\u8d28\u538b\u8fd9\u79cd", listOf(Correction.Edit("\u8d28\u538b", "\u8d28\u62bc", 0.9)))
        equal("\u4f46\u8d28\u538b\u8fd9\u79cd", t.line("l0").shown, "stays reverted")
    }

    /// The sentence's translation request carries the word list and the lines before it, and the
    /// fixes in its reply reach the line (Translator → LiveFixes), with no JSON mode.
    fun fixesRideOnTheSentenceTranslation() {
        val t = setup("\u6211\u4eec\u5148\u770b\u8fd9\u4e2a", "\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u538b\u5f88\u9ad8")
        t.fx.vocabulary.importText("Morpho = \u83ab\u6cd5")
        var sent = ""
        val fake = Tests.Fake { body -> sent = body; Tests.reply("""{"translation": "Explain Morpho; the staking is high.", "fixes": [{"from": "\u83ab\u62c9", "to": "Morpho", "confidence": 0.9}, {"from": "\u8d28\u538b", "to": "\u8d28\u62bc", "confidence": 0.9}]}""") }
        val tr = Translator(Tests.client(fake))
        tr.googleOff = true
        tr.fixContext = { t.fx.context(it) }
        tr.onFixes = { text, edits -> t.fx.received(text, edits) }
        val out = tr.translate("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u538b\u5f88\u9ad8", "zh-CN", "en", Translator.Kind.Sentence)
        equal("Explain Morpho; the staking is high.", out, "translation")
        check(sent.contains("The user's word list (spellings to use): Morpho (heard as \u83ab\u6cd5)"), "word list sent")
        check(sent.contains("Lines just before:\\n\u6211\u4eec\u5148\u770b\u8fd9\u4e2a"), "lines before sent")
        check(!sent.contains("response_format"), "no JSON mode")
        equal("\u89e3\u91ca\u8fd9\u4e2a\u83ab\u62c9\u7684\uff0c\u8d28\u62bc\u5f88\u9ad8", t.line("l1").shown, "the sound-alike applied, the name waits")
        equal(1, t.fx.pending(t.id).size, "the name asked about")
    }

    /// The path a real meeting takes: the hear model hears and translates a stretch, then (fixing on) the text
    /// model translates the line again with the misheard words pointed out. Its translation replaces
    /// the hear model's and its fixes reach the record; with fixing off, no second request.
    fun aLineHearModelTranslatedIsFixed() {
        usePinyinTable()
        for (on in listOf(true, false)) {
            val texts = java.util.Collections.synchronizedList(mutableListOf<String>())
            val fake = Tests.Fake { body ->
                if (body.contains("\"input_audio\"")) Tests.reply("LANG: zh-CN\nORIGINAL: \u6700\u8fd1\u8d28\u538b\u7387\u4e5f\u5f88\u9ad8\u3002\nTRANSLATION: The pledge rate is high lately.")
                else if (body.contains("point out words the speech recognizer got wrong")) {
                    texts.add(body)
                    Tests.reply("""{"translation": "The staking rate is high lately.", "fixes": [{"from": "\u8d28\u538b\u7387", "to": "\u8d28\u62bc\u7387", "confidence": 0.9}]}""")
                } else Tests.reply("{}")
            }
            val old = AIClient.spacing
            AIClient.spacing = 0.05
            try {
                val ai = Tests.client(fake)
                val store = SessionStore(loadNow = false)
                val settings = AppSettings(target = "en", fixMisheard = on)
                val tr = Translator(ai)
                val engine = ListenEngine(ai, tr, store, NotesEngine(ai, store), settings)
                val fx = LiveFixes(store, Vocabulary(null), settings)
                engine.fixes = fx
                tr.fixContext = { fx.context(it) }
                tr.onFixes = { text, edits -> fx.received(text, edits) }
                val src = PcmAudioSource({ Tests.concat(Tests.tone(1.2), Tests.silence(1.0)) }, speed = 0.0)
                val ended = java.util.concurrent.CountDownLatch(1)
                src.onEnded = { ended.countDown() }
                engine.start(src, "file")
                ended.await()
                // No wait: stop() itself waits for the line's fixing request.
                engine.stop()
                val l = store.get(engine.sessionId!!)!!.lines.single()
                if (on) {
                    equal(1, texts.size, "one more text request")
                    equal("The staking rate is high lately.", l.dst, "the fixed line's translation replaces the hear model's")
                    equal("\u6700\u8fd1\u8d28\u62bc\u7387\u4e5f\u5f88\u9ad8\u3002", l.shown, "the sound-alike fix is in the record")
                    equal("\u6700\u8fd1\u8d28\u538b\u7387\u4e5f\u5f88\u9ad8\u3002", l.src, "src stays what was heard")
                } else {
                    equal(0, texts.size, "fixing off: no extra request")
                    equal("The pledge rate is high lately.", l.dst, "the hear model's translation")
                    equal(null, l.fixes, "no fixes")
                }
            } finally { AIClient.spacing = old }
        }
    }

    fun reconcileNarrowsToCoreAndDropsResolvedFixes() {
        val t = setup("这个莫拉的协议和质压率")
        t.store.setFixes(t.id, "l0", listOf(
            LineFix("这个莫拉的", "这个Morpho的"),
            LineFix("质压率", "质押率"),
            LineFix("旧词", "新词", off = true),
        ))
        val updated = t.line("l0").copy().apply { src = "那个莫拉协议和质押率" }
        t.store.replace(t.id, updated)
        t.fx.reconcile("l0", t.id)
        val after = t.line("l0")
        equal(listOf(LineFix("莫拉", "Morpho")), after.fixes, "context fix narrowed to core; resolved and absent-off fixes dropped")
        equal("那个Morpho协议和质押率", after.shown, "narrowed fix still applies")
    }
}
