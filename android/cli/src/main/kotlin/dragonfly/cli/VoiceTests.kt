// Speech voices (Voices.kt): catalog, default/fallback rules, and TTS request formatting.
// No network: AIClient runs against a fake transport.
package dragonfly.cli

import dragonfly.*
import java.io.ByteArrayInputStream
import java.util.Base64

object VoiceTests {
    val tests: List<Pair<String, () -> Unit>> = listOf(
        "voiceCatalogIsGeminiAndPhone" to ::catalog,
        "voiceDefaultIsTheServicesFirstElseThePhones" to ::defaults,
        "voiceAChoiceTheServiceCantSpeakFallsBack" to ::fallback,
        "voiceChoicesSurviveARestart" to ::settingsRoundTrip,
        "voiceGeminiNativeSpeechBody" to ::geminiBody,
        "voiceOpenRouterSpeechBody" to ::openRouterBody,
        "voiceNoSpeechModelThrowsNoKey" to ::noSpeechModelThrows,
        "voiceSamplePerLanguage" to ::samples,
    )

    private fun check(ok: Boolean, what: String) { if (!ok) throw AssertionError(what) }
    private fun <T> equal(expected: T, actual: T, what: String) { if (expected != actual) throw AssertionError("$what: expected «$expected», got «$actual»") }

    private val gemini = AppSettings(aiProvider = "gemini").aiConfig()
    private val parspack = AppSettings(aiProvider = "parspack").aiConfig()
    private val offline = AppSettings(aiProvider = "offline").aiConfig()
    private val openrouter = AppSettings(aiProvider = "openrouter").aiConfig()

    private fun client(fake: Transport, s: AppSettings, key: String? = "AIzaTest0000000000"): AIClient {
        val k = AIKey(PlainProtector, service = { s.aiProvider })
        k.remove()
        if (key != null) k.save(key)
        return AIClient(k, fake, config = s::aiConfig)
    }

    fun catalog() {
        equal(listOf("cloud:Kore", "cloud:Aoede", "cloud:Charon", "cloud:Puck", "phone"), VoiceCatalog.options("en", gemini).map { it.id }, "Gemini")
        equal(listOf("cloud:Kore", "cloud:Aoede", "cloud:Charon", "cloud:Puck", "phone"), VoiceCatalog.options("fa", gemini).map { it.id }, "Gemini fa")
        equal(listOf("cloud:Kore", "cloud:Aoede", "cloud:Charon", "cloud:Puck", "phone"), VoiceCatalog.options("fr", openrouter).map { it.id }, "OpenRouter")
        equal(listOf("phone"), VoiceCatalog.options("en", parspack).map { it.id }, "ParsPack has no cloud TTS")
        equal(listOf("phone"), VoiceCatalog.options("en", offline).map { it.id }, "Offline falls back to phone")
        val noVoice = AppSettings(aiProvider = "custom", aiCustomBase = "https://x.example/v1", aiModels = mutableMapOf("custom" to "m")).aiConfig()
        equal(listOf("phone"), VoiceCatalog.options("en", noVoice).map { it.id }, "no speech model")
        equal(listOf("Female"), VoiceCatalog.option("cloud:Kore", "en", gemini)?.tags, "tags")
    }

    fun defaults() {
        equal("cloud:Kore", VoiceCatalog.defaultId("en", gemini, speaks = true), "Gemini")
        equal("phone", VoiceCatalog.defaultId("en", gemini, speaks = false), "no key")
        equal("phone", VoiceCatalog.defaultId("en", parspack, speaks = true), "ParsPack")
        equal("cloud:Kore", VoiceCatalog.defaultId("fr", openrouter, speaks = true), "OpenRouter")
    }

    fun fallback() {
        val chosen = mapOf("en" to "cloud:Puck", "fa" to "phone")
        equal("cloud:Puck", VoiceCatalog.chosen(chosen, "en", gemini, speaks = true), "kept")
        equal("phone", VoiceCatalog.chosen(chosen, "fa", gemini, speaks = true), "phone chosen")
        equal("cloud:Puck", VoiceCatalog.chosen(chosen, "en", openrouter, speaks = true), "kept across cloud providers")
        equal("phone", VoiceCatalog.chosen(chosen, "en", parspack, speaks = true), "ParsPack falls back to phone")
        equal("phone", VoiceCatalog.chosen(chosen, "en", gemini, speaks = false), "no key: phone")
        equal("cloud:Kore", VoiceCatalog.chosen(emptyMap(), "en-US", gemini, speaks = true), "default")
    }

    fun settingsRoundTrip() {
        val s = AppSettings()
        s.speakVoices["en"] = "cloud:Puck"
        s.speakVoices["fa"] = "phone"
        s.save()
        equal(mapOf("en" to "cloud:Puck", "fa" to "phone"), AppSettings.load().speakVoices.toMap(), "speakVoices")
        check(Json.write(s.toJson()).contains("\"speakVoices\""), "the Mac's key")
    }

    fun geminiBody() {
        val urls = mutableListOf<String>()
        val bodies = mutableListOf<String>()
        val pcmB64 = Base64.getEncoder().encodeToString(byteArrayOf(1, 0, 2, 0))
        val respJson = Json.write(mapOf("candidates" to listOf(mapOf("content" to mapOf("parts" to listOf(
            mapOf("inlineData" to mapOf("mimeType" to "audio/L16;rate=24000", "data" to pcmB64)),
        ))))), pretty = false)
        val fake = object : Transport {
            override fun send(url: String, method: String, body: String?, headers: Map<String, String>, timeoutMs: Int): Transport.Response {
                urls.add(url); bodies.add(body ?: "")
                return Transport.Response(200, respJson)
            }
        }
        val ai = client(fake, AppSettings(aiProvider = "gemini"), key = "AIzaTest0000000000")
        val got = java.io.ByteArrayOutputStream()
        ai.speech("Bonjour", voice = "Puck") { got.write(it) }
        check(urls[0].contains("gemini-3.8-flash-tts:generateContent"), "Gemini TTS URL: ${urls[0]}")
        check(bodies[0].contains("\"AUDIO\"") && bodies[0].contains("\"Puck\""), "Gemini native TTS payload")
        equal(4, got.size(), "PCM decoded")
    }

    fun openRouterBody() {
        val streamed = mutableListOf<String>()
        val fake = object : Transport {
            override fun send(url: String, method: String, body: String?, headers: Map<String, String>, timeoutMs: Int) = Transport.Response(200, "{}")
            override fun stream(url: String, body: String, headers: Map<String, String>, timeoutMs: Int): Transport.Stream {
                streamed.add(body)
                return Transport.Stream(200, "application/octet-stream", ByteArrayInputStream(byteArrayOf(1, 0, 2, 0)))
            }
        }
        val ai = client(fake, AppSettings(aiProvider = "openrouter"), key = "sk-or-test-0000")
        val got = java.io.ByteArrayOutputStream()
        ai.speech("Bonjour", voice = "Charon") { got.write(it) }
        val b = Json.parse(streamed[0]).obj()!!
        equal("google/gemini-3.8-flash-tts", b["model"], "model")
        equal("Charon", b["voice"], "voice")
        equal("pcm", b["response_format"], "format")
        equal(4, got.size(), "raw PCM")
    }

    fun noSpeechModelThrows() {
        val fake = object : Transport {
            override fun send(url: String, method: String, body: String?, headers: Map<String, String>, timeoutMs: Int) = Transport.Response(200, "{}")
        }
        val ai = client(fake, AppSettings(aiProvider = "parspack"), key = "sk-pars-0000")
        try { ai.speech("Hello") {}; throw AssertionError("spoke") } catch (_: AIException) {}
    }

    fun samples() {
        check(VoiceCatalog.sample("en").isNotEmpty(), "en sample")
        check(VoiceCatalog.sample("fa").isNotEmpty(), "fa sample")
        check(VoiceCatalog.sample("fr").isNotEmpty(), "fr sample")
    }
}
