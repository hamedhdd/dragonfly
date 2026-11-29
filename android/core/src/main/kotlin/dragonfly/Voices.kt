package dragonfly

/// A voice for in-person interpreting: one of the AI service's cloud speech voices, or the phone's
/// built-in text-to-speech. `id` is what settings keep: "cloud:Kore" or "phone".
data class VoiceOption(val id: String, val name: String, /** English UI keys, localized where shown. */ val tags: List<String>)

/// Which voices to offer for each language the other side may hear. The phone's own voice always
/// follows, so there is always a local fallback without an API key or cloud TTS model.
object VoiceCatalog {
    const val PHONE = "phone"
    const val CLOUD = "cloud:"

    /// The picker's languages (key, title). The key is the code without region.
    val languages = listOf(
        "en" to "English", "fa" to "فارسی", "fr" to "Français",
        "es" to "Español", "de" to "Deutsch", "pt" to "Português",
        "ja" to "Japanese", "zh" to "Chinese", "ko" to "Korean",
    )

    fun key(code: String): String = code.substringBefore('-').ifEmpty { "en" }

    fun title(code: String): String = languages.firstOrNull { it.first == key(code) }?.second ?: code

    /// The service's own cloud voices for a language (the same voice names in every language),
    /// or empty when the service has no speech model.
    fun remote(language: String, config: AIConfig): List<VoiceOption> =
        if (!config.hasVoices) emptyList()
        else config.voices.map { VoiceOption(CLOUD + it.id, it.id, listOf(it.gender).filter { g -> g.isNotEmpty() }) }

    val phone = VoiceOption(PHONE, "Phone voice", listOf("On-device"))

    fun options(language: String, config: AIConfig): List<VoiceOption> = remote(language, config) + phone

    /// What a language uses until the user picks: the service's first voice once it can speak,
    /// else the phone's.
    fun defaultId(language: String, config: AIConfig, speaks: Boolean): String =
        (if (speaks) remote(language, config).firstOrNull()?.id else null) ?: PHONE

    /// The chosen voice for a language, or its default: a choice the service in use can't speak
    /// falls back to the default, and comes back when that service is chosen again.
    fun chosen(voices: Map<String, String>, language: String, config: AIConfig, speaks: Boolean): String {
        val fallback = defaultId(language, config, speaks)
        val id = voices[key(language)] ?: return fallback
        return when {
            id == PHONE -> id
            speaks && remote(language, config).any { it.id == id } -> id
            else -> fallback
        }
    }

    fun option(id: String, language: String, config: AIConfig): VoiceOption? =
        options(language, config).firstOrNull { it.id == id }

    /// A short line to try a voice with, in the language it will speak.
    fun sample(language: String): String = when (key(language)) {
        "fa" -> "ممنون از همه. بیایید برنامه انتشار را بررسی کنیم و ببینیم چه کسی مسئول تست میکروفون است."
        "fr" -> "Merci à tous. Regardons ensemble le calendrier de lancement."
        "es" -> "Gracias a todos. Revisemos el calendario de lanzamiento."
        "de" -> "Danke an alle. Schauen wir uns den Zeitplan für den Start an."
        "pt" -> "Obrigado a todos. Vamos ver o cronograma de lançamento."
        "ja" -> "\u7686さん、ありがとうございます。\u767a\u58f2スケジュールを\u78ba\u8a8dしましょう。"
        "ko" -> "감사합니다. 출시 일정을 함께 확인해 보겠습니다."
        else -> "Thanks everyone. Let's look at the launch timeline and decide who owns the microphone tests."
    }
}
