package dragonfly

import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/// Where Dragonfly keeps its files. On Android the app sets `root` to its private filesDir (the dev
/// build has its own app id, so its own folder) and `log` into its cache; tests and the CLI point
/// it at a temp folder, or DRAGONFLY_HOME.
object Paths {
    @Volatile var root: File = File(System.getenv("DRAGONFLY_HOME") ?: (System.getProperty("java.io.tmpdir") + "/dragonfly-cli"))
    @Volatile var log: File = File(System.getProperty("java.io.tmpdir"), "dragonfly-debug.log")
    val sessions get() = File(root, "Sessions")
    val settings get() = File(root, "settings.json")
    /// Word list, beside the records (not a secret).
    val vocabulary get() = File(root, "vocabulary.json")
    val keyFile get() = keyFile("gemini")
    /// One key file per AI service (`ai-key-<service>`).
    fun keyFile(service: String = "gemini") = File(root, "ai-key-$service")
}

/// The debug log: timings and states, never meeting text or the key.
object Log {
    private val gate = Any()
    @Volatile var echo = false
    /// Also handed to the platform log (logcat) when set.
    @Volatile var sink: ((String) -> Unit)? = null
    private val clock = object : ThreadLocal<SimpleDateFormat>() {
        override fun initialValue() = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)
    }

    fun d(message: String) {
        val line = "${clock.get()!!.format(Date())} $message"
        synchronized(gate) {
            try { Paths.log.appendText(line + "\n") } catch (_: Exception) {}
            if (echo) System.err.println(line)
        }
        sink?.invoke(message)
    }
}

data class Lang(val name: String, val code: String)

/// The languages Dragonfly offers, as translation codes (matching Windows Support.cs).
object Languages {
    val sources = listOf(
        Lang("English", "en"), Lang("فارسی", "fa"), Lang("Français", "fr"),
        Lang("Japanese", "ja"), Lang("Chinese", "zh-CN"), Lang("Korean", "ko"),
        Lang("Español", "es"), Lang("Deutsch", "de"), Lang("Português", "pt"),
    )

    val targets = listOf(
        Lang("English", "en"), Lang("فارسی", "fa"), Lang("Français", "fr"),
        Lang("Chinese (Simplified)", "zh-CN"), Lang("Chinese (Traditional)", "zh-TW"), Lang("Japanese", "ja"),
        Lang("Korean", "ko"), Lang("Español", "es"), Lang("Deutsch", "de"), Lang("Português", "pt"),
    )

    /// "Simplified Chinese", "Persian", "Japanese": the names prompts use.
    fun englishName(code: String): String = when (code) {
        "zh-CN" -> "Simplified Chinese"
        "zh-TW" -> "Traditional Chinese"
        "fa" -> "Persian"
        else -> Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH).ifEmpty { code }
    }

    /// A system UI language ("en-US", "fa-IR", "fr-FR", "zh-Hans-CN", "zh-TW") as a translation code.
    fun fromSystem(tag: String): String {
        val parts = tag.split('-', '_')
        if (parts[0] != "zh") return parts[0]
        if ("Hant" in parts) return "zh-TW"
        if ("Hans" in parts) return "zh-CN"
        return if (parts.any { it in setOf("TW", "HK", "MO") }) "zh-TW" else "zh-CN"
    }

    /// My language: the first preferred system language (English when none is set).
    fun myLanguage(prefs: List<String>): String = fromSystem(prefs.firstOrNull { it.isNotBlank() } ?: "en")

    /// Follow system target: my language, unless that is what they speak; then the next
    /// system language, or between English and Persian when the system has only one.
    fun followSystemTarget(source: String?, prefs: List<String>): String {
        val mine = myLanguage(prefs)
        if (source == null || source != mine) return mine
        return prefs.map(::fromSystem).firstOrNull { it != mine } ?: if (mine.startsWith("en")) "fa" else "en"
    }

    /// Normalizes what the hear model says the language is ("zh", "zh-Hans", "cmn", "fas", "per", "farsi") to a source code.
    fun normalize(reported: String?, fallback: String): String {
        if (reported.isNullOrBlank()) return fallback
        val r = reported.trim().trim('.', '`', '"')
        val head = r.split('-', '_')[0].lowercase()
        if (head == "zh" || head == "cmn" || head == "yue")
            return if (r.contains("TW", ignoreCase = true) || r.contains("Hant", ignoreCase = true)) "zh-TW" else "zh-CN"
        if (head in setOf("fa", "fas", "per", "persian", "farsi")) return "fa"
        if (head in setOf("fr", "fra", "fre", "french")) return "fr"
        return if (head.length == 2 || head.length == 3) head else fallback
    }

    private fun isCjk(cp: Int) = cp in 0x3040..0x9FFF || cp in 0xAC00..0xD7AF
    private fun isRtlCodePoint(cp: Int) = cp in 0x0590..0x06FF || cp in 0x0750..0x077F || cp in 0x08A0..0x08FF ||
        cp in 0xFB50..0xFDFF || cp in 0xFE70..0xFEFF

    /// True for right-to-left language codes (Persian, Arabic, Hebrew, Urdu).
    fun isRtlLanguage(code: String?): Boolean {
        if (code.isNullOrBlank()) return false
        val head = code.split('-', '_')[0].lowercase()
        return head in setOf("fa", "ar", "he", "iw", "ur")
    }

    /// True when `text` should render right-to-left (Persian/Arabic/Hebrew script leads or dominates).
    fun isRtlText(text: String?): Boolean {
        if (text.isNullOrEmpty()) return false
        var letters = 0; var rtl = 0; var firstRtl: Boolean? = null
        text.codePoints().forEach { cp ->
            if (!Character.isLetter(cp)) return@forEach
            letters++
            val isRtl = isRtlCodePoint(cp)
            if (firstRtl == null) firstRtl = isRtl
            if (isRtl) rtl++
        }
        return rtl > 0 && (firstRtl == true || rtl * 2 >= letters)
    }

    private fun count(text: String): Triple<Int, Int, Int> {
        var letters = 0; var cjk = 0; var rtl = 0
        text.codePoints().forEach { cp ->
            if (Character.isLetter(cp)) {
                letters++
                if (isCjk(cp)) cjk++
                else if (isRtlCodePoint(cp)) rtl++
            }
        }
        return Triple(letters, cjk, rtl)
    }

    /// Whether text is in the target's script: CJK targets need CJK, Persian/Arabic targets need RTL
    /// script, and Latin targets must not be mostly CJK or RTL.
    fun inScript(text: String, target: String): Boolean {
        val (letters, cjk, rtl) = count(text)
        if (letters == 0) return true
        if (isRtlLanguage(target)) return rtl > 0
        val wantsCjk = target.startsWith("zh") || target.startsWith("ja") || target.startsWith("ko")
        return if (wantsCjk) cjk > 0 else cjk * 2 <= letters && rtl * 2 <= letters
    }

    /// Notes' check: CJK and Persian languages need a fair share of their own script (names stay Latin).
    fun writtenIn(text: String, englishLanguage: String): Boolean {
        val (letters, cjk, rtl) = count(text)
        if (letters == 0) return true
        if (englishLanguage.contains("Persian", ignoreCase = true) ||
            englishLanguage.contains("Farsi", ignoreCase = true) ||
            englishLanguage.contains("Arabic", ignoreCase = true)) {
            return rtl * 5 >= letters
        }
        val wantsCjk = listOf("Chinese", "Japanese", "Korean").any { englishLanguage.contains(it) }
        return if (wantsCjk) cjk * 5 >= letters else cjk * 2 < letters && rtl * 2 < letters
    }

    fun clock(t: Double): String {
        val s = maxOf(0.0, t).toInt()
        return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%02d:%02d".format(s / 60, s % 60)
    }

    /// The same language for speaking purposes: "zh" and "zh-CN" are, "zh-CN" and "zh-TW" aren't.
    fun same(a: String, b: String): Boolean {
        if (a.equals(b, ignoreCase = true)) return true
        val (x, y) = a.substringBefore('-') to b.substringBefore('-')
        return x.equals(y, ignoreCase = true) && (!a.contains('-') || !b.contains('-'))
    }

    fun isCjkLanguage(code: String) = code.startsWith("zh") || code.startsWith("ja") || code.startsWith("ko")
}
