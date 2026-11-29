package dragonfly

import java.util.Locale

/// The app's settings, in settings.json beside the records (never API keys: those have their own files).
class AppSettings(
    /// What subtitles translate into; "system" follows the phone's language.
    var target: String = "system",
    /// Notes language code; "system" is the same as the subtitles'.
    var notesLanguage: String = "system",
    /// Legacy default text model field (per-service models live in aiModels).
    var model: String = AIClient.DEFAULT_MODEL,
    /// AI service: "gemini", "parspack", "offline", "openrouter", "zenmux", or "custom".
    var aiProvider: String = "gemini",
    var aiModels: MutableMap<String, String> = mutableMapOf(),
    var aiHearModels: MutableMap<String, String> = mutableMapOf(),
    var aiVoiceModels: MutableMap<String, String> = mutableMapOf(),
    var aiCustomBase: String = "",
    var aiCustomVoiceBase: String = "",
    var aiCustomVoice: String = "",
    /// The custom service's hear model's own address; empty: the text model's.
    var aiCustomHearBase: String = "",
    /// Custom-only mode: with the custom service, Google Translate is never asked. Kept when
    /// another service is picked, but only acts on the custom one (`customOnly`).
    var aiCustomOnly: Boolean = false,
    /// Custom service's separate notes server (own address + own key file `ai-key-custom-notes`).
    var aiCustomNotesOwn: Boolean = false,
    var aiCustomNotesBase: String = "",
    /// "notes" (live notes, default) or "subtitles" (the subtitle bar), for the floating window.
    var view: String = "notes",
    /// Allow the floating window to appear in screenshots and screen recording.
    var showInCapture: Boolean = false,
    var onboarded: Boolean = false,
    /// The UI language: "system", "en", "fa", or "fr".
    var uiLanguage: String = "system",
    /// Where listening hears from: "playback" (phone audio) or "mic" (in person).
    var source: String = "playback",
    /// Whether the floating window shows while listening (needs "Display over other apps").
    var overlay: Boolean = true,
    /// When no one speaks: "prompt" (count down, then end), "end" (end at once) or "off" (keep recording).
    var silenceEnd: String = "prompt",
    /// How long before silence triggers, in minutes: 5, 10, 15 or 30.
    var silenceMinutes: Double = 10.0,
    /// Speaker recognition: tell the other side's voices apart and number them.
    var speakerVoices: Boolean = true,
    /// Save meeting audio as system.m4a beside the record.
    var recordAudio: Boolean = true,
    /// In-person interpreting: hold to speak and read aloud in their language.
    var speakBack: Boolean = true,
    /// Speech voice per language key ("en", "fa", "fr"): "cloud:Kore" or "phone".
    /// A language not in it uses VoiceCatalog.defaultId.
    var speakVoices: MutableMap<String, String> = mutableMapOf(),
    /// Fix misheard words during meetings: finished sentences carry the word list to the AI service.
    var fixMisheard: Boolean = true,
    /// Ask before fixing an unfamiliar name or term.
    var askNames: Boolean = true,
    /// Save to folder: settled meetings are also written as Markdown into `exportFolder` (SAF tree URI).
    var exportOn: Boolean = false,
    var exportFolder: String = "",
    var exportName: String = "",
    /// When GitHub Releases last answered an update check (epoch ms; UpdateChecker).
    var updateLastChecked: Long? = null,
    /// The newest version a notification was posted for, so each one is announced once.
    var updateNotified: String? = null,
) {
    /// My language: the translate-to choice, or under "follow system" the phone's primary language.
    val targetCode: String get() = if (target == "system") Languages.myLanguage(systemLanguages()) else target
    val notesCode: String get() = if (notesLanguage == "system") targetCode else notesLanguage

    /// What subtitles translate `source` into: under "follow system", my language unless that is
    /// what they speak, then the next system language.
    fun targetFor(source: String?): String =
        if (target == "system") Languages.followSystemTarget(source, systemLanguages()) else target

    /// The AI service in use, its address and models (what AIClient calls with).
    fun aiConfig(): AIConfig = Providers.configFrom(this)

    /// Custom-only mode in effect: on, and the custom service in use.
    val customOnly: Boolean get() = aiCustomOnly && aiProvider == "custom"

    fun toJson(): Map<String, Any?> = mapOf(
        "target" to target, "notesLanguage" to notesLanguage, "model" to model, "view" to view,
        "aiProvider" to aiProvider, "aiModels" to aiModels.toSortedMap(), "aiHearModels" to aiHearModels.toSortedMap(),
        "aiVoiceModels" to aiVoiceModels.toSortedMap(), "aiCustomBase" to aiCustomBase,
        "aiCustomVoiceBase" to aiCustomVoiceBase, "aiCustomVoice" to aiCustomVoice,
        "aiCustomHearBase" to aiCustomHearBase, "aiCustomOnly" to aiCustomOnly,
        "aiCustomNotesOwn" to aiCustomNotesOwn, "aiCustomNotesBase" to aiCustomNotesBase,
        "showInCapture" to showInCapture, "onboarded" to onboarded, "uiLanguage" to uiLanguage,
        "source" to source, "overlay" to overlay, "silenceEnd" to silenceEnd, "silenceMinutes" to silenceMinutes,
        "speakerVoices" to speakerVoices, "recordAudio" to recordAudio, "speakBack" to speakBack,
        "speakVoices" to speakVoices.toSortedMap(), "fixMisheard" to fixMisheard, "askNames" to askNames,
        "exportOn" to exportOn, "exportFolder" to exportFolder, "exportName" to exportName,
        "updateLastChecked" to updateLastChecked, "updateNotified" to updateNotified,
    )

    fun save() {
        try {
            Paths.root.mkdirs()
            Paths.settings.writeText(Json.write(toJson()))
        } catch (e: Exception) { Log.d("settings: save failed ${e.javaClass.simpleName}") }
    }

    companion object {
        /// The phone's languages, most preferred first (the app reads the system's list; the
        /// JVM's default locale stands in for tests and the CLI).
        @Volatile var systemLanguages: () -> List<String> = { listOf(Locale.getDefault().toLanguageTag()) }

        fun load(): AppSettings {
            try {
                if (Paths.settings.isFile) {
                    val o = Json.parseObject(Paths.settings.readText())
                    if (o != null) {
                        val d = AppSettings()
                        val rawProvider = o["aiProvider"].str() ?: d.aiProvider
                        val provider = Providers.named(rawProvider).id
                        return AppSettings(
                            target = o["target"].str() ?: d.target, notesLanguage = o["notesLanguage"].str() ?: d.notesLanguage,
                            model = o["model"].str() ?: d.model, view = o["view"].str() ?: d.view,
                            aiProvider = provider,
                            aiModels = strings(o["aiModels"]), aiHearModels = strings(o["aiHearModels"]),
                            aiVoiceModels = strings(o["aiVoiceModels"]), aiCustomBase = o["aiCustomBase"].str() ?: "",
                            aiCustomVoiceBase = o["aiCustomVoiceBase"].str() ?: "", aiCustomVoice = o["aiCustomVoice"].str() ?: "",
                            aiCustomHearBase = o["aiCustomHearBase"].str() ?: "", aiCustomOnly = o["aiCustomOnly"].bool() ?: false,
                            aiCustomNotesOwn = o["aiCustomNotesOwn"].bool() ?: false, aiCustomNotesBase = o["aiCustomNotesBase"].str() ?: "",
                            showInCapture = o["showInCapture"].bool() ?: false, onboarded = o["onboarded"].bool() ?: false,
                            uiLanguage = o["uiLanguage"].str() ?: d.uiLanguage, source = o["source"].str() ?: d.source,
                            overlay = o["overlay"].bool() ?: true,
                            silenceEnd = o["silenceEnd"].str() ?: d.silenceEnd,
                            silenceMinutes = (o["silenceMinutes"] as? Number)?.toDouble() ?: d.silenceMinutes,
                            speakerVoices = o["speakerVoices"].bool() ?: true, recordAudio = o["recordAudio"].bool() ?: true,
                            speakBack = o["speakBack"].bool() ?: true, speakVoices = strings(o["speakVoices"]),
                            fixMisheard = o["fixMisheard"].bool() ?: true, askNames = o["askNames"].bool() ?: true,
                            exportOn = o["exportOn"].bool() ?: false, exportFolder = o["exportFolder"].str() ?: "",
                            exportName = o["exportName"].str() ?: "",
                            updateLastChecked = (o["updateLastChecked"] as? Number)?.toLong(), updateNotified = o["updateNotified"].str(),
                        )
                    }
                }
            } catch (e: Exception) { Log.d("settings: unreadable, defaults used (${e.javaClass.simpleName})") }
            return AppSettings()
        }

        private fun strings(v: Any?): MutableMap<String, String> =
            v.obj()?.mapNotNull { (k, x) -> x.str()?.let { k to it } }?.toMap(mutableMapOf()) ?: mutableMapOf()
    }
}
