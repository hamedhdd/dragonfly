package dragonfly

import java.net.URI
import java.util.Base64

/// The AI services Dragonfly can use (matching Windows AIProviders.cs).
/// Recommended models come first in every menu and are the defaults. For hearing, the first is the
/// one that writes nothing for a clip without speech: a made-up line ends up in the notes and,
/// in-person, read aloud to the other side.
data class Model(val id: String, /** Why it is recommended: an English UI key, localized where shown. */ val note: String = "")

data class CloudVoice(val id: String, /** "Female" / "Male" (an English UI key) or "". */ val gender: String)

class Provider(
    val id: String,
    val name: String,
    /** Null for "custom": the user's address. */
    val base: String?,
    /** Where to create a key. */
    val site: String?,
    val textModels: List<Model> = emptyList(),
    val hearModels: List<Model> = emptyList(),
    /** Empty: this service can't speak to the other side here. */
    val voiceModels: List<Model> = emptyList(),
    /** Of `voiceModels` (Gemini TTS: the same names in every language). */
    val voices: List<CloudVoice> = emptyList(),
    val spacing: Double = 0.1,
) {
    val hasVoices get() = voiceModels.isNotEmpty()
}

object Providers {
    val GEMINI_VOICES = listOf(
        CloudVoice("Kore", "Female"), CloudVoice("Aoede", "Female"),
        CloudVoice("Charon", "Male"), CloudVoice("Puck", "Male"),
    )

    /// Google Gemini direct API (AI Studio `AIza...` OpenAI-compatible + Vertex AI Express `AQ....` native + Gemini TTS).
    val GEMINI = Provider(
        "gemini", "Google Gemini", "https://generativelanguage.googleapis.com/v1beta/openai/", "https://aistudio.google.com/apikey",
        textModels = listOf(
            Model("gemini-3.5-flash-lite", "Faster, lower cost"),
            Model("gemini-3.8-flash", "More accurate"),
            Model("gemini-3.1-flash-lite", "Fastest"),
        ),
        hearModels = listOf(
            Model("gemini-3.5-flash-lite", "Stays quiet during silence"),
            Model("gemini-3.8-flash", "More accurate"),
            Model("gemini-3.1-flash-lite", "Fastest"),
        ),
        voiceModels = listOf(
            Model("gemini-3.8-flash-tts", "Best value"),
            Model("gemini-3.8-flash-lite-tts", "Lower cost"),
        ),
        voices = GEMINI_VOICES, spacing = 0.2,
    )

    /// ParsPack AI Studio (OpenAI-compatible gateway, https://docs.parspack.com/ai-studio/api-keys/).
    val PARSPACK = Provider(
        "parspack", "ParsPack AI Studio", "https://ai.parspack.com/v1/", "https://docs.parspack.com/ai-studio/api-keys/",
        textModels = listOf(
            Model("gemini-2.5-flash", "Faster, lower cost"),
            Model("gpt-4o-mini", "Fast fallback"),
            Model("gemini-2.5-pro", "More accurate"),
        ),
        hearModels = listOf(
            Model("gemini-2.5-flash", "Audio & text"),
            Model("gpt-4o-audio-preview", "Audio input"),
        ),
        voiceModels = emptyList(), voices = emptyList(), spacing = 0.15,
    )

    /// Zero-API-key local mode backed by a local Whisper + translation server (http://127.0.0.1:18421/v1/).
    val OFFLINE = Provider(
        "offline", "Offline mode (local Whisper)", "http://127.0.0.1:18421/v1/", null,
        textModels = listOf(Model("offline-local", "Local")),
        hearModels = listOf(
            Model("whisper-small", "Balanced"),
            Model("whisper-base", "Fastest"),
            Model("whisper-medium", "More accurate"),
            Model("tinyasr-en-fa", "TinyASR Persian + English (fast, 36 MB)"),
            Model("tinyasr-fa", "TinyASR Persian (fast, 34 MB)"),
        ),
        voiceModels = emptyList(), voices = emptyList(), spacing = 0.05,
    )

    val OPENROUTER = Provider(
        "openrouter", "OpenRouter", "https://openrouter.ai/api/v1/", "https://openrouter.ai/settings/keys",
        textModels = listOf(
            Model("google/gemini-3.5-flash-lite", "Faster, lower cost"),
            Model("qwen/qwen3.8-flash", "Strong multilingual"),
        ),
        hearModels = listOf(
            Model("qwen/qwen3.8-omni-flash", "Stays quiet during silence"),
            Model("google/gemini-3.1-flash-lite", "Fastest, occasionally transcribes noise"),
        ),
        voiceModels = listOf(
            Model("google/gemini-3.8-flash-tts", "Best value"),
            Model("google/gemini-3.8-flash-lite-tts", "Lower cost"),
        ),
        voices = GEMINI_VOICES,
    )

    val ZENMUX = Provider(
        "zenmux", "ZenMux", "https://zenmux.ai/api/v1/", "https://zenmux.ai/settings/keys",
        textModels = listOf(
            Model("google/gemini-3.5-flash-lite", "Faster, lower cost"),
            Model("qwen/qwen3.8-flash", "Strong multilingual"),
        ),
        hearModels = listOf(
            Model("qwen/qwen3.8-omni-flash", "Stays quiet during silence"),
            Model("bytedance/doubao-seed-2.0-mini", "Faster"),
            Model("google/gemini-3.1-flash-lite", "Fastest, occasionally transcribes noise"),
        ),
        voiceModels = listOf(
            Model("google/gemini-3.8-flash-tts", "Best value"),
            Model("google/gemini-3.8-flash-lite-tts", "Lower cost"),
        ),
        voices = GEMINI_VOICES,
    )

    /// Any OpenAI-compatible address (a company gateway, Ollama...). Its hear model must take audio
    /// in; voices only when the user names a speech model.
    val CUSTOM = Provider("custom", "Other (OpenAI-compatible)", null, null)

    val ALL = listOf(GEMINI, PARSPACK, OFFLINE, OPENROUTER, ZENMUX, CUSTOM)

    /// A service never named, unknown, or legacy defaults to Google Gemini.
    fun named(raw: String?): Provider = ALL.firstOrNull { it.id == raw } ?: GEMINI

    /// The custom service's notes model in `aiModels`: empty is the translation model.
    const val NOTES_MODEL = "custom.notes"

    /// This phone itself: a model running locally (Termux / local Whisper).
    fun isLocal(hostOrUrl: String): Boolean = host(hostOrUrl) in listOf("localhost", "127.0.0.1", "::1")

    /// This phone or the local network: plain http is allowed and a key isn't needed.
    /// Private IPv4 (10/8, 172.16/12, 192.168/16), link-local, Tailscale's 100.64/10,
    /// IPv6 unique and link-local addresses, and `.local` names.
    fun isNearby(hostOrUrl: String): Boolean {
        val h = host(hostOrUrl).lowercase()
        if (isLocal(h) || h.endsWith(".local")) return true
        val labels = h.split('.')
        val parts = labels.mapNotNull { it.toIntOrNull() }
        if (labels.size == 4 && parts.size == 4 && parts.all { it in 0..255 }) {
            val (a, b) = parts
            return a == 10 || (a == 192 && b == 168) || (a == 169 && b == 254) || (a == 172 && b in 16..31) || (a == 100 && b in 64..127)
        }
        if (':' in h) return h.startsWith("fc") || h.startsWith("fd") || h.startsWith("fe80")
        return false
    }

    private fun host(hostOrUrl: String): String {
        val s = hostOrUrl.trim()
        val u = if ("://" in s) s else "http://$s"
        val host = try { URI(u).host } catch (_: Exception) { null } ?: s
        return host.trim('[', ']')
    }

    /// The address as typed, normalized: https, or http only on this phone or the local network;
    /// ends in "/".
    fun customBase(raw: String?): String? {
        var s = raw?.trim() ?: return null
        if (s.isEmpty()) return null
        if ("://" !in s) s = (if (isNearby(s)) "http://" else "https://") + s
        if (!s.endsWith("/")) s += "/"
        val uri = try { URI(s) } catch (_: Exception) { return null }
        val host = uri.host ?: return null
        return when (uri.scheme) {
            "https" -> s
            "http" -> if (isNearby(host)) s else null
            else -> null
        }
    }

    /// The service, its address and models from the app's settings.
    fun configFrom(s: AppSettings): AIConfig {
        val p = named(s.aiProvider)
        if (p.id == "custom") {
            val base = customBase(s.aiCustomBase)
            val voice = s.aiVoiceModels["custom"]?.trim().orEmpty()
            val voiceBase = if (s.aiCustomVoiceBase.isNotBlank()) customBase(s.aiCustomVoiceBase) else base
            val name = s.aiCustomVoice.trim()
            val hearBase = if (s.aiCustomHearBase.isNotBlank()) customBase(s.aiCustomHearBase) else base
            val textModel = s.aiModels["custom"]?.trim().orEmpty()
            val notesModel = s.aiModels[NOTES_MODEL]?.trim().orEmpty()
            val notesAddress = if (s.aiCustomNotesOwn) s.aiCustomNotesBase.trim() else ""
            val notesBase = if (notesAddress.isEmpty()) null else customBase(notesAddress)
            return AIConfig(
                p, base, textModel, s.aiHearModels["custom"]?.trim().orEmpty(),
                voice.ifEmpty { null }, if (voice.isNotEmpty()) voiceBase else null, name.ifEmpty { null }, hearBase,
                notesModel = notesModel.takeIf { it.isNotEmpty() && it != textModel },
                notesBase = notesBase.takeIf { it != base }, notesOwnService = s.aiCustomNotesOwn,
                notesBadAddress = notesAddress.isNotEmpty() && notesBase == null,
            )
        }
        var textPicked = s.aiModels[p.id]?.trim().orEmpty()
        var hearPicked = s.aiHearModels[p.id]?.trim().orEmpty()
        if (p.id == "gemini") {
            // Transparently migrate saved Gemini 2.5 defaults to Gemini 3.5 Flash-Lite.
            if (textPicked == "gemini-2.5-flash" || textPicked == "gemini-2.5-flash-lite") textPicked = p.textModels[0].id
            if (hearPicked == "gemini-2.5-flash" || hearPicked == "gemini-2.5-flash-lite") hearPicked = p.hearModels[0].id
        }
        val textModel = textPicked.ifEmpty { p.textModels.firstOrNull()?.id.orEmpty() }
        val hearModel = hearPicked.ifEmpty { p.hearModels.firstOrNull()?.id.orEmpty() }
        val voiceModel = s.aiVoiceModels[p.id]?.trim()?.ifEmpty { null } ?: p.voiceModels.firstOrNull()?.id
        return AIConfig(p, p.base, textModel, hearModel, voiceModel, if (voiceModel != null) p.base else null, hearBase = p.base)
    }

    private val NOT_CHAT = Regex("(embed|whisper|tts|asr|transcribe|dall-e|image|moderation|realtime|sora|search|video|seedance|wan\\d)")

    /// Model ids from a `/models` reply, recommended ones first: those that answer in text, and for
    /// `hears` only those that take audio in. ZenMux lists modalities at the top level, OpenRouter
    /// under `architecture`; a service that omits modalities (e.g. ParsPack AI Studio, Ollama) keeps
    /// all non-excluded chat models so the user can choose from live catalog IDs.
    fun catalog(body: String, recommended: List<String>, hears: Boolean): List<String> {
        val root = Json.parseObject(body) ?: return recommended
        val models = root["data"].arr().mapNotNull { it.obj() }
        val hasModalities = models.any { m ->
            val a = m["architecture"].obj()
            (m["input_modalities"] ?: a?.get("input_modalities")).arr().any { it.str() != null }
        }
        val ids = mutableListOf<String>()
        for (m in models) {
            val rawId = m["id"].str() ?: continue
            if (rawId.isEmpty() || rawId.endsWith(":batch")) continue
            val id = rawId.removePrefix("models/")
            val a = m["architecture"].obj()
            val ins = (m["input_modalities"] ?: a?.get("input_modalities")).arr().mapNotNull { it.str() }
            val outs = (m["output_modalities"] ?: a?.get("output_modalities")).arr().mapNotNull { it.str() }
            if (outs.isNotEmpty() && "text" !in outs) continue
            if (ins == listOf("audio")) continue // speech-to-text only: no prompt, no translation
            if (hears && hasModalities && "audio" !in ins) continue
            if (outs.isEmpty() && NOT_CHAT.containsMatchIn(id)) continue
            ids.add(id)
        }
        val rest = ids.filter { it !in recommended }.distinct()
        if (hears) {
            fun audioLikely(id: String) = id.contains("gemini", ignoreCase = true) ||
                id.contains("audio", ignoreCase = true) ||
                id.contains("omni", ignoreCase = true)
            return recommended + rest.sortedWith(compareByDescending<String> { audioLikely(it) }.thenBy { it })
        }
        return recommended + rest.sorted()
    }
}

/// What one call needs to know about the service in use, resolved from settings each time.
class AIConfig(
    val provider: Provider,
    /** Null: a custom service without a valid address yet. */
    val base: String?,
    val textModel: String,
    val hearModel: String,
    /** Null: no voices with this service. */
    val voiceModel: String? = null,
    val voiceBase: String? = null,
    val customVoice: String? = null,
    /** Where the hear model is asked (a custom service may name its own; null: not a valid address). */
    val hearBase: String? = base,
    /** A custom service's notes: another model, and with a separate server its own key. Null: same as translation. */
    val notesModel: String? = null,
    val notesBase: String? = null,
    /** Separate notes server is picked: notes use their own key file when there is one. */
    val notesOwnService: Boolean = false,
    /** Separate notes server with an address that can't be used (http to the internet): notes fail the check. */
    val notesBadAddress: Boolean = false,
) {
    /// Notes go somewhere translation doesn't: they get their own check, result and start gate.
    val notesApart get() = provider.id == "custom" && (notesModel != null || notesBase != null || notesOwnService)

    /// What a notes call is sent with: notes' model at notes' address, the rest as translation.
    val forNotes: AIConfig get() = if (!notesApart) this else
        AIConfig(
            provider, notesBase ?: base, notesModel ?: textModel, hearModel, voiceModel, voiceBase, customVoice, hearBase,
            notesModel, notesBase, notesOwnService, notesBadAddress,
        )

    val hasVoices get() = voiceModel != null && voiceBase != null

    /// Localized display name for "custom" and "offline"; brand name otherwise.
    val name: String get() = if (provider.id == "custom" || provider.id == "offline") Strings.L(provider.name) else provider.name

    /// The cloud voices the other side can be read to in with this service.
    val voices: List<CloudVoice> get() = when {
        !hasVoices -> emptyList()
        provider.id == "custom" -> customVoice?.let { listOf(CloudVoice(it, "")) } ?: emptyList()
        else -> provider.voices
    }

    /// The hear model is on another server than the text model.
    val hearsElsewhere get() = hearBase != base

    /// Each service configures thinking its own way. A custom service gets `chat_template_kwargs`
    /// (vLLM, SGLang and llama.cpp pass it to the chat template, which is how Qwen3 turns thinking
    /// off); `templateKwargs` false leaves it out for a server that refused it.
    fun shape(body: MutableMap<String, Any?>, maxTokens: Int, templateKwargs: Boolean = true) {
        body["max_tokens"] = maxTokens
        body["temperature"] = 0.2
        when (provider.id) {
            "gemini" -> {
                val model = body["model"].str() ?: textModel
                if ("2.5" in model) {
                    body["reasoning_effort"] = "none"
                } else {
                    // Gemini 3 rejects "none": flash-lite supports "minimal", full Flash/Pro uses "low".
                    body["reasoning_effort"] = if (model.contains("flash-lite", ignoreCase = true)) "minimal" else "low"
                    // Thinking tokens count toward max_tokens on Gemini 3; ensure short check probes have headroom.
                    if (maxTokens < 256) body["max_tokens"] = 256
                }
            }
            "openrouter", "zenmux" -> body["reasoning"] = mapOf("enabled" to false)
            "custom" -> if (templateKwargs) body["chat_template_kwargs"] = mapOf("enable_thinking" to false)
        }
    }

    companion object {
        /// The model thought before answering, which makes every translation slow: a
        /// `reasoning_content` (or `reasoning`) field, reasoning tokens in the usage, or a `<think>`
        /// block in the answer.
        fun thought(root: Map<String, Any?>): Boolean {
            val message = root["choices"].arr().firstOrNull().obj()?.get("message").obj()
            for (k in listOf("reasoning_content", "reasoning")) if (!message?.get(k).str().isNullOrBlank()) return true
            val n = root["usage"].obj()?.get("completion_tokens_details").obj()?.get("reasoning_tokens").num()
            if (n != null && n > 0) return true
            return message?.get("content").str()?.contains("<think>") == true
        }
    }

    /// One WAV clip in a user message: standard `input_audio` WAV, except Qwen's omni models want
    /// a data URL inside it (DashScope's form).
    fun audioPart(audio: ByteArray, model: String, type: String = "audio/wav"): Map<String, Any?> {
        val b64 = Base64.getEncoder().encodeToString(audio)
        val data = if (model.substringAfterLast('/').startsWith("qwen")) "data:$type;base64,$b64" else b64
        return mapOf("type" to "input_audio", "input_audio" to mapOf("data" to data, "format" to "wav"))
    }
}
