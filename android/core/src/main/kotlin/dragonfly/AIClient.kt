package dragonfly

import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder
import java.util.Base64

/// Turns the key into bytes on disk and back. Android wraps it with a Keystore key (this app
/// only); the plain one is for the CLI and tests.
interface KeyProtector {
    val tag: String
    fun protect(data: ByteArray): ByteArray
    fun unprotect(data: ByteArray): ByteArray
}

object PlainProtector : KeyProtector {
    override val tag = "plain"
    override fun protect(data: ByteArray) = data
    override fun unprotect(data: ByteArray) = data
}

/// The user's AI keys, one file per service in the app's private folder (`ai-key-<service>`):
/// never in settings, logs or exports. `service` says which one is in use; switching services keeps
/// the others' keys. On Android each file holds "keystore:" + base64 of the Keystore-sealed bytes.
/// `file` pins one file (used by the CLI).
class AIKey(private val protector: KeyProtector, private val file: File? = null, var service: () -> String = { "gemini" }) {
    val path: File get() = file ?: Paths.keyFile(service())
    private val cache = HashMap<String, String?>()

    @Synchronized fun read(): String? {
        val p = path
        if (cache.containsKey(p.path)) return cache[p.path]
        val value = try {
            if (!p.isFile) null else {
                var text = p.readText().trim()
                if (text.startsWith("keystore:"))
                    text = String(protector.unprotect(Base64.getDecoder().decode(text.removePrefix("keystore:"))), Charsets.UTF_8)
                text.trim().ifEmpty { null }
            }
        } catch (e: Exception) {
            Log.d("ai key: read failed ${e.javaClass.simpleName}")
            null
        }
        cache[p.path] = value
        return value
    }

    @Synchronized fun save(key: String): Boolean {
        val k = key.trim()
        val p = path
        return try {
            p.parentFile?.mkdirs()
            val body = if (protector.tag == "plain") k else "keystore:" + Base64.getEncoder().encodeToString(protector.protect(k.toByteArray()))
            p.writeText(body)
            p.setReadable(false, false); p.setReadable(true, true)
            p.setWritable(false, false); p.setWritable(true, true)
            cache[p.path] = k
            true
        } catch (e: Exception) {
            Log.d("ai key: save failed ${e.javaClass.simpleName}")
            false
        }
    }

    @Synchronized fun remove() {
        val p = path
        p.delete()
        cache[p.path] = null
    }

    /// Reads the files again (a dev build's key pushed in with adb).
    @Synchronized fun reload() { cache.clear() }

    /// Another key file in the same store, sealed the same way (the custom service's notes key).
    fun sibling(service: String) = AIKey(protector, service = { service })

    companion object {
        /// "AIz••••••••••••3f9a" or "sk-••••••••••••3f9a" for display.
        fun masked(key: String) = if (key.length <= 8) key.take(3) + "…" else key.take(3) + "•".repeat(12) + key.takeLast(4)
    }
}

enum class Priority { Speak, Translate, Notes }

enum class KeyState { None, Unchecked, Checking, Ok, Invalid, Unreachable }

/// Continuing on the key step with a key already saved (the guide opened again from Settings): an
/// empty field, or the saved key again, keeps it, unless it was found invalid. Onboarding opens
/// past the key step on the same condition.
fun keepsSavedKey(typed: String, saved: String?, state: KeyState) =
    saved != null && state != KeyState.Invalid && (typed.isEmpty() || typed == saved)

/// `retryAfter`: seconds the service asked us to wait (a 429's Retry-After), when it said.
class AIException(val kind: Kind, val status: Int = 0, val retryAfter: Double? = null) : Exception(if (kind == Kind.Http) "http$status" else kind.name) {
    enum class Kind { NoKey, InvalidKey, ApiDisabled, RegionBlocked, RateLimited, Hijacked, Timeout, Http, Network, Parse }
}

/// Time for AIClient's start gate, in ms; tests hand in one that moves on by itself.
open class GateClock {
    open fun now(): Long = System.currentTimeMillis()
    /// Waits on `lock` (held) for `ms`, or until notified; 0 is until notified.
    open fun wait(lock: Object, ms: Long) = lock.wait(ms)
}

/// How requests leave the app: HttpURLConnection, or a fake in tests.
interface Transport {
    /// `retryAfter`: the Retry-After header, as sent.
    class Response(val status: Int, val body: String, val retryAfter: String? = null, val contentType: String = "application/json")
    /// A reply read as it arrives (speech): its type and the open body, which the caller closes.
    class Stream(val status: Int, val contentType: String, val body: InputStream)
    /// Throws SocketTimeoutException on a timeout and IOException when the network fails.
    fun send(url: String, method: String, body: String?, headers: Map<String, String>, timeoutMs: Int): Response
    fun stream(url: String, body: String, headers: Map<String, String>, timeoutMs: Int): Stream =
        send(url, "POST", body, headers, timeoutMs).let { Stream(it.status, it.contentType, it.body.byteInputStream()) }
}

object UrlTransport : Transport {
    override fun send(url: String, method: String, body: String?, headers: Map<String, String>, timeoutMs: Int): Transport.Response {
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            c.requestMethod = method
            c.connectTimeout = minOf(timeoutMs, 10_000)
            c.readTimeout = timeoutMs
            headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
            if (body != null) {
                c.doOutput = true
                c.outputStream.use { it.write(body.toByteArray()) }
            }
            val status = c.responseCode
            val stream = if (status in 200..299) c.inputStream else c.errorStream
            val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
            return Transport.Response(status, text, c.getHeaderField("Retry-After"), c.contentType ?: "")
        } finally { c.disconnect() }
    }

    override fun stream(url: String, body: String, headers: Map<String, String>, timeoutMs: Int): Transport.Stream {
        val c = URL(url).openConnection() as HttpURLConnection
        c.requestMethod = "POST"
        c.connectTimeout = minOf(timeoutMs, 10_000)
        c.readTimeout = timeoutMs
        headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
        c.doOutput = true
        c.outputStream.use { it.write(body.toByteArray()) }
        val status = c.responseCode
        val contentType = c.contentType ?: ""
        if (status !in 200..299) {
            val err = try { c.errorStream?.use { it.readBytes() } ?: ByteArray(0) } catch (_: Exception) { ByteArray(0) }
            c.disconnect()
            return Transport.Stream(status, contentType, err.inputStream())
        }
        val input = c.inputStream
        return Transport.Stream(status, contentType, object : java.io.FilterInputStream(input) {
            override fun close() { try { super.close() } finally { c.disconnect() } }
        })
    }
}

/// One instance for the app, for whichever AI service the settings name (`config`, read on every
/// call). Request *starts* go through one gate in priority order. Content goes in the system
/// message with a fixed user instruction so replies stay focused; search-style refusal replies are
/// dropped. Supports Google Gemini AI Studio (`AIza...`), Vertex AI Express Mode (`AQ....`),
/// native Gemini TTS, ParsPack AI Studio, local Offline Whisper, OpenRouter, ZenMux, and custom
/// OpenAI-compatible gateways. Calls block: run them off the main thread.
class AIClient(
    private val key: AIKey,
    private val transport: Transport = UrlTransport,
    val config: () -> AIConfig = { Providers.configFrom(AppSettings()) },
    private val clock: GateClock = GateClock(),
    /** The custom service's notes server's own key: `ai-key-custom-notes`. */
    private val notesKeys: AIKey = key.sibling(NOTES_KEY),
) {
    companion object {
        /// The key file of the custom service's notes server.
        const val NOTES_KEY = "custom-notes"
        val BASE = Providers.GEMINI.base!!
        val DEFAULT_MODEL = Providers.GEMINI.textModels[0].id
        val AUDIO_MODEL = Providers.GEMINI.hearModels[0].id

        /// True when using a Google Cloud Vertex AI Express Mode API key (`AQ....`) with Google Gemini.
        fun isVertexExpress(c: AIConfig, k: String): Boolean =
            c.provider.id == "gemini" && k.trim().startsWith("AQ.")

        /// A chat reply's text holds a JSON object (a fence or a sentence around it is fine).
        fun answersJSON(text: String?): Boolean {
            if (text == null) return false
            val a = text.indexOf('{'); val z = text.lastIndexOf('}')
            return a in 0 until z && Json.parseObject(text.substring(a, z + 1)) != null
        }

        /// Seconds before each retry of a 429. Notes and heard audio retry with backoff; quick
        /// speak calls retry once so responses stay timely. `patient` (final notes) keeps retrying
        /// up to ~1 minute so meeting summaries complete cleanly.
        fun retryWaits(priority: Priority, audio: Boolean = false, patient: Boolean = false): List<Double> = when {
            priority == Priority.Notes -> if (patient) listOf(1.0, 2.0, 4.0, 8.0, 16.0, 30.0) else listOf(1.0, 2.0, 4.0)
            audio -> if (priority == Priority.Translate) listOf(1.0, 2.0, 4.0, 8.0) else listOf(1.0)
            else -> emptyList()
        }

        /// Longest Retry-After worth waiting for; longer is an outage, not a busy moment.
        const val MAX_PAUSE = 30.0

        /// A Retry-After header in seconds: a number, or an HTTP date. Null when absent or unreadable.
        fun retryAfterSeconds(value: String?, nowMs: Long = System.currentTimeMillis()): Double? {
            val v = value?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            v.toDoubleOrNull()?.let { return maxOf(0.0, it) }
            return try {
                val at = java.time.ZonedDateTime.parse(v, java.time.format.DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toEpochMilli()
                maxOf(0.0, (at - nowMs) / 1000.0)
            } catch (_: java.time.format.DateTimeParseException) { null }
        }

        /// Gemini TTS and Kokoro speak 24 kHz mono 16-bit PCM.
        const val TTS_RATE = 24000

        /// Failures of a model rather than of the service or the key: the key still works.
        val MODEL_REASONS = setOf(AICheck.Reason.Busy, AICheck.Reason.Deaf, AICheck.Reason.NoModel, AICheck.Reason.NoJSON)

        // Canned refusal and search-essay prefixes (English + escaped CJK equivalents).
        private val HIJACK_PREFIXES = listOf(
            "As an AI language model",
            "I cannot provide",
            "\u6839\u636e\u73b0\u6709\u68c0\u7d22\u8bc1\u636e",
            "\u6682\u672a\u627e\u5230\u8db3\u591f\u53ef\u9760\u7684\u4fe1\u606f",
            "\u6839\u636e\u68c0\u7d22",
            "\u4f5c\u4e3a\u4e00\u4e2a\u4eba\u5de5\u667a\u80fd\u8bed\u8a00\u6a21\u578b",
        )

        /// Tests only: overrides the service's spacing.
        @Volatile var spacing: Double? = null

        /// A short quiet WAV (16 kHz mono 16-bit), to ask a model whether it takes audio at all.
        fun silenceWav(seconds: Double = 0.5): ByteArray = Wav.bytes(ShortArray((16000 * seconds).toInt()))

        /// The samples of a WAV (its `data` chunk); the bytes themselves when there's no header.
        fun pcmFromWav(wav: ByteArray): ByteArray {
            if (wav.size < 12 || String(wav, 0, 4, Charsets.US_ASCII) != "RIFF") return wav
            var at = 12
            while (at + 8 <= wav.size) {
                val size = (wav[at + 4].toInt() and 0xff) or ((wav[at + 5].toInt() and 0xff) shl 8) or
                    ((wav[at + 6].toInt() and 0xff) shl 16) or ((wav[at + 7].toInt() and 0xff) shl 24)
                if (String(wav, at, 4, Charsets.US_ASCII) == "data") return wav.copyOfRange(at + 8, minOf(wav.size, at + 8 + size))
                at += 8 + size + (size and 1)
            }
            return ByteArray(0)
        }

        /// Classifies an HTTP 403 reply so regional/network blocks (HTML 403, "User location is not supported")
        /// and disabled Google Cloud project APIs (`SERVICE_DISABLED`) are never misreported as invalid keys.
        fun classifyForbidden(contentType: String, body: String): AIException {
            if (!contentType.contains("json", ignoreCase = true) ||
                body.contains("User location is not supported", ignoreCase = true) ||
                body.contains("not available in your country", ignoreCase = true) ||
                body.contains("Your client does not have permission to get URL", ignoreCase = true)) {
                Log.d("ai: HTTP 403 -> RegionBlocked (ct=$contentType)")
                return AIException(AIException.Kind.RegionBlocked, 403)
            }
            if (body.contains("SERVICE_DISABLED", ignoreCase = true) ||
                body.contains("has not been used in project", ignoreCase = true) ||
                body.contains("API has not been used", ignoreCase = true) ||
                body.contains("is disabled", ignoreCase = true)) {
                Log.d("ai: HTTP 403 -> ApiDisabled")
                return AIException(AIException.Kind.ApiDisabled, 403)
            }
            Log.d("ai: HTTP 403 -> InvalidKey")
            return AIException(AIException.Kind.InvalidKey, 403)
        }

        /// Translates an OpenAI-style chat payload (including `input_audio` WAV parts and JSON mode)
        /// into Google's native Gemini `generateContent` JSON body for Vertex AI Express Mode (`AQ....` keys).
        fun geminiNativeBody(body: Map<String, Any?>): Map<String, Any?> {
            val native = LinkedHashMap<String, Any?>()
            val contents = ArrayList<Map<String, Any?>>()
            for (raw in body["messages"].arr()) {
                val msg = raw.obj() ?: continue
                val role = msg["role"].str() ?: "user"
                val parts = ArrayList<Map<String, Any?>>()
                val content = msg["content"]
                if (content is String) {
                    parts.add(mapOf("text" to content))
                } else if (content is List<*>) {
                    for (entry in content) {
                        val item = entry.obj() ?: continue
                        val type = item["type"].str()
                        if (type == "text") {
                            item["text"].str()?.let { parts.add(mapOf("text" to it)) }
                        } else if (type == "input_audio") {
                            val audio = item["input_audio"].obj() ?: continue
                            val data = audio["data"].str()?.takeIf { it.isNotEmpty() } ?: continue
                            val b64 = if (data.startsWith("data:", ignoreCase = true) && ',' in data) data.substringAfter(',') else data
                            val fmt = audio["format"].str() ?: "wav"
                            parts.add(mapOf("inlineData" to mapOf("mimeType" to "audio/$fmt", "data" to b64)))
                        }
                    }
                }
                if (parts.isEmpty()) continue
                if (role == "system") native["systemInstruction"] = mapOf("parts" to parts)
                else contents.add(mapOf("role" to (if (role == "assistant") "model" else "user"), "parts" to parts))
            }
            native["contents"] = contents
            val gen = LinkedHashMap<String, Any?>()
            body["max_tokens"].int()?.let { gen["maxOutputTokens"] = it }
            body["temperature"].num()?.let { gen["temperature"] = it }
            if (body["response_format"].obj()?.get("type").str() == "json_object") gen["responseMimeType"] = "application/json"
            if (gen.isNotEmpty()) native["generationConfig"] = gen
            return native
        }

        /// Converts a native Gemini `generateContent` JSON reply into OpenAI-shaped chat completion JSON.
        fun fromGeminiNative(root: Map<String, Any?>): Map<String, Any?> {
            val parts = root["candidates"].arr().firstOrNull().obj()?.get("content").obj()?.get("parts").arr()
            val text = if (parts.isEmpty()) null else parts.mapNotNull { it.obj() }
                .filter { it["thought"].bool() != true }
                .mapNotNull { it["text"].str() }
                .joinToString("")
            val res = LinkedHashMap<String, Any?>()
            res["choices"] = listOf(mapOf("message" to mapOf("role" to "assistant", "content" to text)))
            root["usageMetadata"].obj()?.let { u ->
                val usage = LinkedHashMap<String, Any?>()
                u["promptTokenCount"].int()?.let { usage["prompt_tokens"] = it }
                u["candidatesTokenCount"].int()?.let { usage["completion_tokens"] = it }
                if (usage.isNotEmpty()) res["usage"] = usage
            }
            return res
        }

        /// Native Gemini REST TTS body (`generateContent` with `responseModalities: ["AUDIO"]`),
        /// returning 24 kHz 16-bit mono PCM in `candidates[0].content.parts[0].inlineData.data`.
        fun geminiSpeechBody(c: AIConfig, text: String, voice: String?): Map<String, Any?> {
            val ids = c.voices.map { it.id }
            val picked = if (voice != null && voice in ids) voice else ids.firstOrNull() ?: "Kore"
            return mapOf(
                "contents" to listOf(mapOf("parts" to listOf(mapOf("text" to text)))),
                "generationConfig" to mapOf(
                    "responseModalities" to listOf("AUDIO"),
                    "speechConfig" to mapOf(
                        "voiceConfig" to mapOf(
                            "prebuiltVoiceConfig" to mapOf("voiceName" to picked),
                        ),
                    ),
                ),
            )
        }
    }

    @Volatile var keyState = if (currentKey() == null) KeyState.None else KeyState.Unchecked; private set
    @Volatile var rateLimitedAt: Long? = null; private set
    /// Step by step, where the service stands (`keyState` is its short form for older callers).
    @Volatile var aiCheck = AICheck(); private set
    /// The last time the service's voice spoke (or failed to) for Me/Speak: (ok, epoch ms).
    @Volatile var lastVoice: Pair<Boolean, Long>? = null; private set
    @Volatile var textCatalog: List<String> = emptyList(); private set
    @Volatile var hearCatalog: List<String> = emptyList(); private set
    /// Every listed model id from the last `/models` response, for `recommended()`.
    @Volatile private var listedIds: Set<String>? = null
    /// Reads this phone's proxy settings to word the "can't reach" hint (never used to connect).
    @Volatile var proxyHint: (() -> AICheck.ProxyHint)? = null
    /// Debug control only: the next checks end this way (for screenshots of every state).
    @Volatile var simulateCheck: AICheck.Reason? = null
    /// Debug control only: report this OpenRouter balance instead of the real one.
    @Volatile var simulateBalance: Double? = null
    private val checkLock = Any()
    /// Which servers refused `chat_template_kwargs` once (by host): leave it out there until settings change.
    @Volatile private var noTemplateKwargs: Set<String> = emptySet()
    /// Notes' own server's text models from its `/models` (empty while notes share translation's address).
    @Volatile var notesCatalog: List<String> = emptyList(); private set
    private val listeners = mutableListOf<() -> Unit>()

    fun onChange(listener: () -> Unit) { synchronized(listeners) { listeners.add(listener) } }
    private fun changed() { synchronized(listeners) { listeners.toList() }.forEach { it() } }

    val provider: Provider get() = config().provider

    /// The key for the service in use. A service on this phone or the local network (offline or custom) needs none: "".
    fun currentKey(): String? {
        val c = config()
        val k = key.read()
        if (k == null && c.base != null && Providers.isNearby(c.base)) return ""
        return k
    }

    val hasKey get() = currentKey() != null

    /// The key notes are sent with: with a separate notes server, their own key file if there is
    /// one, else the translation key.
    fun notesKey(): String? {
        if (config().notesOwnService) notesKeys.read()?.let { return it }
        return currentKey()
    }
    /// Notes have a key file of their own (separate notes server only).
    val notesHasOwnKey get() = config().notesOwnService && notesKeys.read() != null
    /// Notes' own key (separate notes server), saved; the caller checks again.
    fun setNotesKey(raw: String): Boolean = raw.trim().isNotEmpty() && notesKeys.save(raw)
    /// Notes go back to the translation key.
    fun removeNotesKey() = notesKeys.remove()
    val usable get() = hasKey && keyState != KeyState.Invalid
    /// The service's own voice reads my words to the other side (otherwise the phone's voice).
    val speaks get() = usable && config().hasVoices
    /// Whether the hear model takes audio: false once it refused (a check or a meeting), true once
    /// it heard, null until then.
    val hears: Boolean? get() = when (val s = aiCheck[AICheck.StepID.Hear]) {
        is AICheck.State.Ok, AICheck.State.Busy -> true
        is AICheck.State.Fail -> if (s.reason == AICheck.Reason.Deaf) false else null
        else -> null
    }
    /// How long the last good check's newest request took, in seconds.
    val seconds: Double? get() = aiCheck.steps.mapNotNull { (it.state as? AICheck.State.Ok)?.seconds }.lastOrNull()
    /// Listening and Me/Speak can work: the hear model wasn't found to refuse audio.
    val canHear get() = usable && hears != false && config().let { it.hearModel.isNotEmpty() && it.hearBase != null }

    /// The service's name for messages ("this service" for a custom address, localized) and its host.
    val serviceName: String get() = provider.let {
        when (it.id) {
            "custom" -> Strings.L("this service")
            "offline" -> Strings.L(it.name)
            else -> it.name
        }
    }
    val serviceHost: String get() {
        val c = config()
        val k = currentKey()
        if (k != null && isVertexExpress(c, k)) return "aiplatform.googleapis.com"
        return host(c.base ?: provider.base)
    }
    /// Who a status line names: a custom service by its address, which says more than "this service"
    /// and reads right in "The ... key doesn't work".
    val serviceLabel: String get() = serviceHost.let { if (provider.id == "custom" && it.isNotEmpty()) it else serviceName }
    /// Where the hear model is asked: the service's host unless a custom service names its own.
    val hearHost: String get() = config().let { c -> if (c.hearsElsewhere) host(c.hearBase) else serviceHost }
    /// Who a line about hearing names: a custom service by the address it hears at.
    val hearName: String get() = if (provider.id == "custom") hearHost.ifEmpty { serviceName } else serviceName

    private fun host(base: String?) = base?.let { try { java.net.URI(it).host } catch (_: Exception) { null } } ?: ""

    /// The failed (or busy) step's sentence, for the screens; a hear model on its own server that
    /// can't be reached names that server.
    fun checkMessage(): String? = config().let {
        val host = if (aiCheck.failure?.step == AICheck.StepID.Hear) hearHost else serviceHost
        aiCheck.message(serviceLabel, host, it.textModel, it.hearModel)
    }

    /// The server that can't be reached is on this phone or the local network: a proxy has nothing
    /// to do with it, so there's no proxy hint.
    fun unreachableNearby(r: AICheck = aiCheck): Boolean {
        val c = config()
        val base = if (r.failure?.step == AICheck.StepID.Hear) c.hearBase else c.base
        val why = r.failure?.reason
        return (why == AICheck.Reason.Unreachable || why == AICheck.Reason.Blocked) && base != null && Providers.isNearby(base)
    }

    /// One tap on "Use Recommended": prefers a recommended model present in the live catalog,
    /// falling back to the first live catalog model (e.g. restricted ParsPack AI Studio keys).
    fun recommended(step: AICheck.StepID): String? {
        val c = config()
        val models = if (step == AICheck.StepID.Hear) c.provider.hearModels else c.provider.textModels
        val catalog = if (step == AICheck.StepID.Hear) hearCatalog else textCatalog
        val current = if (step == AICheck.StepID.Hear) c.hearModel else c.textModel
        val live = listedIds
        if (live != null && live.isNotEmpty()) {
            models.firstOrNull { it.id in live && it.id != current }?.id?.let { return it }
            catalog.firstOrNull { it in live && it != current }?.let { return it }
        }
        return models.firstOrNull()?.id?.takeIf { it != current }
    }

    /// Something only the user can fix, in one line: the listening notification and the live screens.
    /// Null without a key (onboarding asks for it).
    val blocking: String? get() {
        if (!hasKey) return null
        val (what, stops) = config().let { aiCheck.blocking(serviceLabel, it.textModel, it.hearModel) } ?: return null
        return what.trimEnd('.', '\u3002') + " · " + stops
    }

    /// The key, the service or its models changed: forget what the last check found.
    fun keyChanged() {
        key.reload()
        notesKeys.reload()
        noTemplateKwargs = emptySet()
        notesCatalog = emptyList()
        listedIds = null
        keyState = if (currentKey() == null) KeyState.None else KeyState.Unchecked
        synchronized(checkLock) { aiCheck = AICheck() }
        lastVoice = null
        textCatalog = emptyList(); hearCatalog = emptyList()
        changed()
    }

    /// The cheapest requests that prove each step: one token from the text model (OpenRouter also
    /// reads its key info and credits, for the balance), half a second of silence to prove the hear
    /// model takes audio, JSON output for custom services, and the model list when available.
    fun check(): KeyState {
        synchronized(checkRun) {
            checking++
            try { return runCheck() } finally { checking-- }
        }
    }

    private val checkRun = Any()
    @Volatile private var checking = 0

    private fun runCheck(): KeyState {
        val c = config()
        val k = currentKey()
        if (k == null) { keyState = KeyState.None; synchronized(checkLock) { aiCheck = AICheck() }; changed(); return keyState }
        keyState = KeyState.Checking
        var r = AICheck().with(AICheck.StepID.Reach, AICheck.State.Running)
        synchronized(checkLock) { aiCheck = r }
        changed()
        simulateCheck?.let { return finishCheck(AICheck.simulated(it), c) }
        if (c.provider.id == "custom" && c.base == null)
            return finishCheck(r.fail(AICheck.StepID.Reach, AICheck.Reason.BadAddress, reached = false), c)
        if (AICheck.owner(k)?.second == true)
            return finishCheck(r.fail(AICheck.StepID.Key, AICheck.Reason.MgmtKey, reached = false), c)
        // The probes below go through chat(), which reports to observe(): it waits while running.
        var step = AICheck.StepID.Text
        try {
            var started = System.nanoTime()
            if (c.textModel.isEmpty()) throw AIException(AIException.Kind.Http, 404)
            if (c.provider.id == "custom") {
                // A real sentence, the way a meeting translates: one token says nothing about a
                // model that thinks for six seconds before every answer.
                var thinks = false
                var answered = false
                try {
                    chat(
                        "Translate the text into French. Reply with the translation only.\n\nWe will ship the new version on Friday after the design review.",
                        "Translate.", Priority.Speak, maxTokens = 120, timeout = 30.0,
                    ) { answered = true; thinks = AIConfig.thought(it) }
                } catch (e: AIException) {
                    if (!answered || (e.kind != AIException.Kind.Parse && e.kind != AIException.Kind.Hijacked)) throw e
                }
                val seconds = (System.nanoTime() - started) / 1e9
                r = r.pass(AICheck.StepID.Text, seconds).copy(translate = AICheck.Speed(seconds, thinks))
            } else {
                chat("Reply with OK.", "Reply.", Priority.Speak, maxTokens = 5, timeout = 20.0)
                r = r.pass(AICheck.StepID.Text, (System.nanoTime() - started) / 1e9)
            }
            if (c.provider.id == "openrouter") r = r.copy(balance = openRouterBalance(c, k))
            if (c.notesApart) {
                // Notes at their own model or server: their failure is theirs, translation goes on.
                r = r.copy(notes = AICheck.Notes.Running)
                synchronized(checkLock) { aiCheck = r }
                changed()
                r = r.copy(notes = checkNotes(c))
            } else if (c.provider.id == "custom") {
                val ask = "Reply with the JSON object {\"ok\": true}."
                try {
                    chat(ask, "Reply.", Priority.Speak, json = true, maxTokens = 20, timeout = 30.0, jsonFallback = false)
                } catch (e: AIException) {
                    if (e.kind != AIException.Kind.Http) throw e
                    val said = try { chat(ask, "Reply.", Priority.Speak, maxTokens = 20, timeout = 30.0) } catch (_: AIException) { null }
                    if (!answersJSON(said)) r = r.fail(AICheck.StepID.Text, AICheck.Reason.NoJSON, e.status)
                }
            }
            if (r.failure == null) {
                step = AICheck.StepID.Hear
                started = System.nanoTime()
                if (c.hearModel.isEmpty()) throw AIException(AIException.Kind.Http, 404)
                if (c.hearBase == null) return finishCheck(r.fail(AICheck.StepID.Hear, AICheck.Reason.BadAddress, reached = false), c)
                try {
                    chat(
                        "Transcribe the audio.", "Reply with what is said, or NONE.", Priority.Speak, maxTokens = 10, timeout = 20.0,
                        model = c.hearModel, audio = silenceWav(),
                    )
                } catch (e: AIException) {
                    // Heard, and answered with something we drop anyway: it takes audio.
                    if (e.kind != AIException.Kind.Hijacked && e.kind != AIException.Kind.Parse) throw e
                }
                r = r.pass(AICheck.StepID.Hear, (System.nanoTime() - started) / 1e9)
            }
        } catch (e: AIException) {
            val f = AICheck.classify(e, step, c.hearsElsewhere)
            if (f != null) {
                r = if (f.reason == AICheck.Reason.Busy) r.pass(f.step, null).with(f.step, AICheck.State.Busy) else r.fail(f.step, f.reason, f.code)
            } else if (e.kind == AIException.Kind.Hijacked || e.kind == AIException.Kind.Parse) {
                // A reply came back: the service and key are fine, the words just weren't usable.
                r = r.pass(step, null)
            }
        } catch (e: InterruptedException) {
            throw e
        } catch (_: Exception) {
            r = r.fail(AICheck.StepID.Reach, AICheck.Reason.Unreachable)
        }
        if (r.failure == null) {
            val listed = fetchCatalog()
            val hearOwn = hearListed
            if (listed != null) {
                val hearing = if (c.hearsElsewhere) hearOwn else listed.second
                val proven = (c.provider.id == "custom" || c.provider.id == "gemini" || c.provider.id == "parspack") &&
                    r[AICheck.StepID.Text] is AICheck.State.Ok
                if (!proven && c.textModel !in listed.first) r = r.fail(AICheck.StepID.Text, AICheck.Reason.NoModel)
                else if (hearing != null && c.hearModel !in hearing) r = r.fail(AICheck.StepID.Hear, AICheck.Reason.Deaf)
            }
        }
        return finishCheck(r, c)
    }

    /// Notes' own model or server: one JSON request the way a meeting's notes ask (straight to the
    /// server: a check doesn't wait out 429s), then, at another address, its model list for the menu.
    private fun checkNotes(config: AIConfig): AICheck.Notes {
        if (config.notesBadAddress) return AICheck.Notes.Fail(AICheck.Reason.BadAddress)
        val c = config.forNotes
        val k = notesKey()
        val base = c.base
        if (k == null || base == null) return AICheck.Notes.Fail(AICheck.Reason.InvalidKey)
        val url = base + "chat/completions"
        val json = linkedMapOf<String, Any?>(
            "model" to c.textModel,
            "messages" to listOf(
                mapOf("role" to "system", "content" to "Reply with the JSON object {\"ok\": true}."),
                mapOf("role" to "user", "content" to "Reply."),
            ),
        )
        c.shape(json, 20, templateKwargs = host(base) !in noTemplateKwargs)
        json["response_format"] = mapOf("type" to "json_object")
        val started = System.nanoTime()
        fun seconds() = (System.nanoTime() - started) / 1e9
        val result = try {
            postChat(c, url, json, k, 60.0, notes = true)
            AICheck.Notes.Ok(seconds())
        } catch (e: AIException) {
            if (e.kind == AIException.Kind.Http && (e.status == 400 || e.status == 422)) {
                json.remove("response_format")
                val said = try {
                    postChat(c, url, json, k, 60.0, notes = true)["choices"].arr().firstOrNull().obj()?.get("message").obj()?.get("content").str()
                } catch (_: AIException) { null }
                if (answersJSON(said)) AICheck.Notes.Ok(seconds()) else AICheck.Notes.Fail(AICheck.Reason.NoJSON, e.status)
            } else {
                val f = AICheck.classify(e, AICheck.StepID.Text)
                AICheck.Notes.Fail(f?.reason ?: AICheck.Reason.ServerError, f?.code)
            }
        } catch (e: InterruptedException) {
            throw e
        } catch (_: Exception) {
            AICheck.Notes.Fail(AICheck.Reason.Unreachable)
        }
        if (c.base != config.base) fetchNotesCatalog()
        return result
    }

    private fun finishCheck(result: AICheck, c: AIConfig): KeyState {
        var r = result
        val why = r.failure?.reason
        if ((why == AICheck.Reason.Unreachable || why == AICheck.Reason.Blocked) && r.proxy == null && !unreachableNearby(r))
            r = r.copy(proxy = proxyHint?.invoke())
        simulateBalance?.let { r = r.copy(balance = it) }
        r = r.copy(at = System.currentTimeMillis())
        synchronized(checkLock) { aiCheck = r }
        syncKeyState()
        Log.d("ai ${c.provider.id}: check -> ${r.summary}")
        changed()
        return keyState
    }

    /// OpenRouter's dollars left; null when it can't tell (never fails the check).
    private fun openRouterBalance(c: AIConfig, k: String): Double? {
        val base = c.base ?: return null
        fun get(path: String) = try {
            transport.send(base + path, "GET", null, headers(k), 10_000).takeIf { it.status == 200 }?.let { Json.parseObject(it.body) }
        } catch (_: Exception) { null }
        return AICheck.balance(get("key"), get("credits"))
    }

    /// The short form older callers read: Invalid stops every request; Unreachable is any failure
    /// of the service itself. A missing or deaf model is a model problem: the key still works.
    private fun syncKeyState() {
        if (!hasKey) { keyState = KeyState.None; return }
        val c = aiCheck
        val f = c.failure
        keyState = when {
            f != null && (f.reason == AICheck.Reason.InvalidKey || f.reason == AICheck.Reason.ApiDisabled || f.reason == AICheck.Reason.MgmtKey) -> KeyState.Invalid
            f != null && f.reason !in MODEL_REASONS -> KeyState.Unreachable
            c.running -> KeyState.Checking
            else -> KeyState.Ok
        }
    }

    /// A real request (hearing, notes, translation) came back: keep the steps current without a
    /// check. One server error in a meeting isn't worth repainting the settings for.
    private fun observe(failure: AIException?, seconds: Double = 0.0, audio: Boolean = false, notes: Boolean = false) {
        if (!hasKey || simulateCheck != null) return
        if (notes) {
            val now = if (failure != null) {
                val f = AICheck.classify(failure, AICheck.StepID.Text) ?: return
                if (f.reason == AICheck.Reason.ServerError) return
                AICheck.Notes.Fail(f.reason, f.code)
            } else AICheck.Notes.Ok(seconds)
            synchronized(checkLock) {
                val before = aiCheck
                if (before.running || checking > 0) return
                if (before.notes?.ok == true && now.ok) return
                aiCheck = before.copy(notes = now)
            }
            Log.d("ai: notes from a real request -> $now")
            changed()
            return
        }
        val step = if (audio) AICheck.StepID.Hear else AICheck.StepID.Text
        val now: AICheck
        val wasUnreachable: Boolean
        synchronized(checkLock) {
            val before = aiCheck
            if (before.running || checking > 0) return
            var r = before
            if (failure != null) {
                val f = AICheck.classify(failure, step, config().hearsElsewhere) ?: return
                if (f.reason == AICheck.Reason.ServerError) return
                r = if (f.reason == AICheck.Reason.Busy) r.pass(AICheck.StepID.Key, null).with(f.step, AICheck.State.Busy) else r.fail(f.step, f.reason, f.code)
            } else {
                r = r.pass(step, seconds)
            }
            r = r.copy(at = System.currentTimeMillis(), passive = true)
            val nowWhy = r.failure?.reason
            if (nowWhy != AICheck.Reason.Unreachable && nowWhy != AICheck.Reason.Blocked) r = r.copy(proxy = null)
            wasUnreachable = before.failure?.reason == AICheck.Reason.Unreachable || before.failure?.reason == AICheck.Reason.Blocked
            if (r.steps == before.steps && before.passive) { aiCheck = before.copy(at = r.at); return }
            aiCheck = r
            now = r
        }
        syncKeyState()
        Log.d("ai: from a real request -> ${now.summary}")
        changed()
        val hint = proxyHint
        val nowWhy = now.failure?.reason
        if ((nowWhy == AICheck.Reason.Unreachable || nowWhy == AICheck.Reason.Blocked) && !wasUnreachable && hint != null && !unreachableNearby(now)) {
            val p = hint()
            synchronized(checkLock) {
                val w = aiCheck.failure?.reason
                if (w == AICheck.Reason.Unreachable || w == AICheck.Reason.Blocked) aiCheck = aiCheck.copy(proxy = p)
            }
            changed()
        }
    }

    /// The network came back (or changed) while the service was unreachable or blocked: look again. Blocks.
    fun networkChanged() {
        val why = aiCheck.failure?.reason
        if (!hasKey || (why != AICheck.Reason.Unreachable && why != AICheck.Reason.Blocked) || aiCheck.running) return
        Log.d("ai: network changed while unreachable/blocked, checking again")
        check()
    }

    /// The service's models, for the model pickers: those that chat, and those that hear. Quietly
    /// just the recommended ones when the service has no `/models` (e.g. Vertex AI Express `AQ....` keys).
    fun fetchCatalog(): Pair<Set<String>, Set<String>?>? {
        val c = config()
        val k = currentKey() ?: return null
        if (c.base == null || isVertexExpress(c, k)) return null
        hearListed = null
        val hearBody = if (c.hearsElsewhere && c.hearBase != null) models(c.hearBase, k) else null
        if (hearBody != null) {
            hearCatalog = Providers.catalog(hearBody, c.provider.hearModels.map { it.id }, hears = true)
            hearListed = AICheck.listedHearing(hearBody)
        }
        val body = models(c.base, k) ?: return null
        textCatalog = Providers.catalog(body, c.provider.textModels.map { it.id }, hears = false)
        if (!c.hearsElsewhere) hearCatalog = Providers.catalog(body, c.provider.hearModels.map { it.id }, hears = true)
        val listed = AICheck.listedModels(body)
        listedIds = listed
        Log.d("ai ${c.provider.id}: ${textCatalog.size} models, ${hearCatalog.size} hear")
        changed()
        if (listed == null) return null
        return listed to AICheck.listedHearing(body)
    }

    /// Notes' own address's text models, for its menu. Quietly empty when it has no `/models`.
    fun fetchNotesCatalog() {
        val c = config()
        val base = c.forNotes.base
        val k = notesKey()
        if (!c.notesApart || base == null || base == c.base || k == null) return
        val body = models(base, k) ?: return
        notesCatalog = Providers.catalog(body, emptyList(), hears = false)
        Log.d("ai notes: ${notesCatalog.size} models")
        changed()
    }

    @Volatile private var hearListed: Set<String>? = null

    private fun models(base: String, k: String): String? {
        val res = try { transport.send(base + "models", "GET", null, headers(k), 20_000) } catch (_: Exception) { return null }
        return if (res.status == 200) res.body else null
    }

    /// One chat completion. `content` goes in the system message, `instruction` is the fixed user
    /// message, `audio` (WAV) goes before it for the hear model. Notes and heard audio retry 429s
    /// with backoff (`retryWaits`); the rest fail fast so the caller can fall back.
    fun chat(
        content: String, instruction: String, priority: Priority, json: Boolean = false,
        maxTokens: Int = 1024, timeout: Double = 30.0, model: String? = null, audio: ByteArray? = null,
        audioType: String = "audio/wav", patient: Boolean = false, jsonFallback: Boolean = true,
        reply: ((Map<String, Any?>) -> Unit)? = null,
    ): String {
        val all = config()
        val notesSide = priority == Priority.Notes && audio == null && all.notesApart
        if (notesSide && all.notesBadAddress) throw AIException(AIException.Kind.NoKey)
        val c = if (notesSide) all.forNotes else all
        val k = (if (notesSide) notesKey() else currentKey()) ?: throw AIException(AIException.Kind.NoKey)
        if (if (notesSide) aiCheck.notes?.reason in setOf(AICheck.Reason.InvalidKey, AICheck.Reason.ApiDisabled, AICheck.Reason.MgmtKey) else keyState == KeyState.Invalid)
            throw AIException(AIException.Kind.InvalidKey)
        val base = (if (audio != null) c.hearBase else c.base) ?: throw AIException(AIException.Kind.NoKey)
        val gate = gate(base)
        val m = model ?: c.textModel
        val user: Any = if (audio == null) instruction else listOf(c.audioPart(audio, m, audioType), mapOf("type" to "text", "text" to instruction))
        val body = linkedMapOf<String, Any?>(
            "model" to m,
            "messages" to listOf(mapOf("role" to "system", "content" to content), mapOf("role" to "user", "content" to user)),
            "stream" to false,
        )
        c.shape(body, maxTokens, templateKwargs = host(base) !in noTemplateKwargs)
        if (json) body["response_format"] = mapOf("type" to "json_object")

        val waits = retryWaits(priority, audio != null, patient)
        var attempt = 1
        var ticket: Long? = null
        while (true) {
            ticket = acquire(priority, c.provider.spacing, gate, ticket, failIfPaused = waits.isEmpty())
            val started = System.nanoTime()
            try {
                val root = try {
                    postChat(c, base + "chat/completions", body, k, timeout, notesSide)
                } catch (e: AIException) {
                    if (!jsonFallback || e.kind != AIException.Kind.Http || e.status != 400 || body.remove("response_format") == null) throw e
                    Log.d("ai: $priority JSON mode refused (400), asking again without it")
                    postChat(c, base + "chat/completions", body, k, timeout, notesSide)
                }
                reply?.invoke(root)
                val choice = root["choices"].arr().firstOrNull().obj()
                val text = choice?.get("message").obj()?.get("content").str() ?: throw AIException(AIException.Kind.Parse)
                val trimmed = text.trim()
                if (HIJACK_PREFIXES.any { trimmed.startsWith(it) }) {
                    Log.d("ai: $priority search-style reply dropped")
                    throw AIException(AIException.Kind.Hijacked)
                }
                val usage = root["usage"].obj()
                Log.d("ai ${c.provider.id}: $priority ok ${(System.nanoTime() - started) / 1_000_000} ms tokens=${usage?.get("prompt_tokens")}/${usage?.get("completion_tokens")}")
                if (rateLimitedAt != null) { rateLimitedAt = null; changed() }
                observe(null, (System.nanoTime() - started) / 1e9, audio = audio != null, notes = notesSide)
                return trimmed
            } catch (e: AIException) {
                observe(e.takeIf { it.kind != AIException.Kind.Hijacked }, audio = audio != null, notes = notesSide)
                if (e.kind != AIException.Kind.RateLimited) throw e
                val wait = rateLimited(if (waits.isEmpty()) 1.0 else waits[minOf(attempt, waits.size) - 1], e.retryAfter, gate)
                if (attempt > waits.size || wait == null) { rateLimitedAt = System.currentTimeMillis(); changed(); throw e }
                Log.d("ai: $priority 429, retry in ${"%.1f".format(wait)} s")
                attempt++
            }
        }
    }

    /// The service's voice for `text`, handed to `onPcm` as raw 24 kHz mono 16-bit PCM while it
    /// arrives. Replies come three ways and all are read: server-sent base64 chunks (ZenMux),
    /// raw PCM (OpenRouter), or JSON audio (Gemini native TTS or OpenAI-compatible JSON).
    fun speech(text: String, voice: String? = null, timeout: Double = 20.0, onPcm: (ByteArray) -> Unit) {
        try {
            speak(text, voice, timeout, onPcm)
            lastVoice = true to System.currentTimeMillis(); changed()
        } catch (e: AIException) {
            lastVoice = false to System.currentTimeMillis(); changed()
            throw e
        }
    }

    private fun speak(text: String, voice: String?, timeout: Double, onPcm: (ByteArray) -> Unit) {
        val k = currentKey() ?: throw AIException(AIException.Kind.NoKey)
        val c = config()
        val voiceBase = c.voiceBase
        val voiceModel = c.voiceModel
        if (!c.hasVoices || voiceBase == null || voiceModel == null) throw AIException(AIException.Kind.NoKey)
        val isGemini = c.provider.id == "gemini"
        val body: Map<String, Any?> = if (isGemini) {
            geminiSpeechBody(c, text, voice)
        } else {
            val m = linkedMapOf<String, Any?>("model" to voiceModel, "input" to text, "response_format" to "pcm")
            if (c.provider.id != "openrouter") m["stream"] = true
            val ids = c.voices.map { it.id }
            m["voice"] = if (voice in ids) voice else ids.firstOrNull() ?: c.customVoice ?: "Kore"
            m
        }
        val speechUrl = if (isGemini) {
            val encModel = URLEncoder.encode(voiceModel, "UTF-8")
            if (isVertexExpress(c, k)) "https://aiplatform.googleapis.com/v1/publishers/google/models/$encModel:generateContent"
            else "https://generativelanguage.googleapis.com/v1beta/models/$encModel:generateContent"
        } else {
            voiceBase + "audio/speech"
        }
        acquire(Priority.Speak, c.provider.spacing, gate(voiceBase))
        val started = System.nanoTime()
        val res = try {
            transport.stream(speechUrl, Json.write(body, pretty = false), headers(k, useGoogleApiKeyHeader = isGemini), (timeout * 1000).toInt())
        } catch (_: SocketTimeoutException) {
            throw AIException(AIException.Kind.Timeout)
        } catch (_: java.io.IOException) {
            throw AIException(AIException.Kind.Network)
        }
        res.body.use { input ->
            when (res.status) {
                200 -> {}
                401 -> {
                    val ex = AIException(AIException.Kind.InvalidKey, 401)
                    keyState = KeyState.Invalid; observe(ex, audio = false); changed()
                    throw ex
                }
                403 -> {
                    val errText = try { input.readBytes().toString(Charsets.UTF_8) } catch (_: Exception) { "" }
                    val ex = classifyForbidden(res.contentType, errText)
                    if (ex.kind == AIException.Kind.InvalidKey || ex.kind == AIException.Kind.ApiDisabled) keyState = KeyState.Invalid
                    observe(ex, audio = false); changed()
                    throw ex
                }
                429 -> throw AIException(AIException.Kind.RateLimited)
                else -> { Log.d("ai ${c.provider.id}: speech HTTP ${res.status}"); throw AIException(AIException.Kind.Http, res.status) }
            }
            var bytes = 0L
            try {
                when {
                    "event-stream" in res.contentType -> {
                        for (line in input.bufferedReader().lineSequence()) {
                            if (!line.startsWith("data:")) continue
                            val o = Json.parseObject(line.substring(5).trim()) ?: continue
                            if (o["type"] == "speech.audio.done") break
                            val audio = o["audio"].str()
                            if (!audio.isNullOrEmpty()) { val pcm = Base64.getDecoder().decode(audio); bytes += pcm.size; onPcm(pcm) }
                        }
                    }
                    "json" in res.contentType -> {
                        val o = Json.parseObject(input.readBytes().toString(Charsets.UTF_8))
                        val audio = if (isGemini) {
                            o?.get("candidates").arr().firstOrNull().obj()?.get("content").obj()?.get("parts").arr()
                                .mapNotNull { it.obj()?.get("inlineData").obj()?.get("data").str() }
                                .firstOrNull { it.isNotEmpty() }
                        } else {
                            o?.get("audio").str()
                        } ?: throw AIException(AIException.Kind.Parse)
                        val pcm = pcmFromWav(Base64.getDecoder().decode(audio)); bytes += pcm.size; onPcm(pcm)
                    }
                    else -> {
                        val buf = ByteArray(4800) // 0.1 s at 24 kHz: playback starts early
                        var odd: Byte? = null
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            if (n == 0) continue
                            var chunk = if (odd != null) byteArrayOf(odd) + buf.copyOf(n) else buf.copyOf(n)
                            odd = if (chunk.size % 2 == 1) chunk.last() else null
                            if (odd != null) chunk = chunk.copyOf(chunk.size - 1)
                            if (chunk.isNotEmpty()) { bytes += chunk.size; onPcm(chunk) }
                        }
                    }
                }
            } catch (_: SocketTimeoutException) {
                throw AIException(AIException.Kind.Timeout)
            } catch (_: java.io.IOException) {
                throw AIException(AIException.Kind.Network)
            }
            Log.d("ai ${c.provider.id}: speech ${"%.1f".format(bytes / (TTS_RATE * 2.0))} s in ${(System.nanoTime() - started) / 1_000_000} ms")
        }
    }

    private fun headers(k: String, useGoogleApiKeyHeader: Boolean = false): Map<String, String> {
        val h = linkedMapOf("Content-Type" to "application/json", "User-Agent" to "Dragonfly-Android/1.0")
        if (k.isNotEmpty()) {
            if (useGoogleApiKeyHeader) h["x-goog-api-key"] = k
            else h["Authorization"] = "Bearer $k"
        }
        return h
    }

    /// A chat completion. Vertex AI Express Mode (`AQ....` keys under Google Gemini) is routed to
    /// `aiplatform.googleapis.com/v1/publishers/google/models/{model}:generateContent` with
    /// `x-goog-api-key`. A strict custom server answering 400 or 422 to `chat_template_kwargs` is
    /// retried without it and remembered until settings change.
    private fun postChat(c: AIConfig, url: String, body: Map<String, Any?>, k: String, timeout: Double, notes: Boolean = false): Map<String, Any?> {
        if (isVertexExpress(c, k) && host(url).equals("generativelanguage.googleapis.com", ignoreCase = true)) {
            val model = body["model"].str() ?: c.textModel
            val vertexUrl = "https://aiplatform.googleapis.com/v1/publishers/google/models/${URLEncoder.encode(model, "UTF-8")}:generateContent"
            val root = post(vertexUrl, Json.write(geminiNativeBody(body), pretty = false), k, timeout, notes, useGoogleApiKeyHeader = true)
            return fromGeminiNative(root)
        }
        try {
            return post(url, Json.write(body, pretty = false), k, timeout, notes)
        } catch (e: AIException) {
            if (e.kind != AIException.Kind.Http || e.status !in listOf(400, 422) || "chat_template_kwargs" !in body) throw e
            val plain = LinkedHashMap(body).apply { remove("chat_template_kwargs") }
            val root = try { post(url, Json.write(plain, pretty = false), k, timeout, notes) } catch (_: AIException) { throw e }
            val h = host(url)
            if (h !in noTemplateKwargs) Log.d("ai custom: chat_template_kwargs refused by $h (HTTP ${e.status}), sent without it from now on")
            noTemplateKwargs = noTemplateKwargs + h
            return root
        }
    }

    private fun post(url: String, payload: String, k: String, timeout: Double, notes: Boolean = false, useGoogleApiKeyHeader: Boolean = false): Map<String, Any?> {
        val res = try {
            transport.send(url, "POST", payload, headers(k, useGoogleApiKeyHeader), (timeout * 1000).toInt())
        } catch (_: SocketTimeoutException) {
            throw AIException(AIException.Kind.Timeout)
        } catch (e: java.io.IOException) {
            Log.d("ai: network error ${e.javaClass.simpleName}")
            throw AIException(AIException.Kind.Network)
        }
        when (res.status) {
            200 -> {}
            401 -> {
                if (!notes && keyState != KeyState.Invalid) { keyState = KeyState.Invalid; changed() }
                throw AIException(AIException.Kind.InvalidKey, 401)
            }
            403 -> {
                val ex = classifyForbidden(res.contentType, res.body)
                if (!notes && (ex.kind == AIException.Kind.InvalidKey || ex.kind == AIException.Kind.ApiDisabled) && keyState != KeyState.Invalid) {
                    keyState = KeyState.Invalid; changed()
                }
                throw ex
            }
            429 -> throw AIException(AIException.Kind.RateLimited, 429, retryAfterSeconds(res.retryAfter))
            else -> {
                Log.d("ai: HTTP ${res.status}")
                throw AIException(AIException.Kind.Http, res.status)
            }
        }
        return try { Json.parse(res.body).obj() } catch (_: Json.ParseException) { null } ?: throw AIException(AIException.Kind.Parse)
    }

    // Start gate: request starts >= `spacing` apart, the most urgent waiting one first, none while
    // the server is cooling down after a 429. One per server (by host).

    private class Ticket(val priority: Priority, val seq: Long)
    private class StartGate {
        val lock = Object()
        val waiting = mutableListOf<Ticket>()
        var lastStart = Long.MIN_VALUE / 2
        /// After a 429 no request starts here before this (`rateLimited`).
        var pausedUntil = 0L
    }
    private val gates = HashMap<String, StartGate>()
    private val seq = java.util.concurrent.atomic.AtomicLong()

    /// The gate of the server at `base`.
    private fun gate(base: String?): StartGate = synchronized(gates) { gates.getOrPut(host(base)) { StartGate() } }

    /// Waits for this request's turn to start. `ticket` is a retry's first one, which keeps its
    /// place ahead of requests queued after it. Returns the ticket.
    private fun acquire(priority: Priority, serviceSpacing: Double, g: StartGate, ticket: Long? = null, failIfPaused: Boolean = false): Long {
        val spacing = AIClient.spacing ?: serviceSpacing
        synchronized(g.lock) {
            if (failIfPaused && g.pausedUntil > clock.now()) throw AIException(AIException.Kind.RateLimited)
            val me = Ticket(priority, ticket ?: seq.incrementAndGet())
            g.waiting.add(me)
            try {
                while (true) {
                    val head = g.waiting.minWith(compareBy<Ticket>({ it.priority.ordinal }, { it.seq }))
                    val now = clock.now()
                    val wait = maxOf((spacing * 1000).toLong() - (now - g.lastStart), g.pausedUntil - now)
                    if (head === me && wait <= 0) {
                        g.waiting.remove(me)
                        g.lastStart = now
                        g.lock.notifyAll()
                        return me.seq
                    }
                    clock.wait(g.lock, if (head === me) wait else 0)
                }
            } catch (e: InterruptedException) {
                g.waiting.remove(me); g.lock.notifyAll(); throw e
            }
        }
    }

    /// After a 429: no request starts at that server for `backoff` seconds, or as long as it asked
    /// (Retry-After), plus a little jitter. Null when that is over MAX_PAUSE.
    private fun rateLimited(backoff: Double, retryAfter: Double?, g: StartGate): Double? {
        val wait = maxOf(backoff, retryAfter ?: 0.0) + Math.random() * 0.5
        synchronized(g.lock) {
            g.pausedUntil = maxOf(g.pausedUntil, clock.now() + (minOf(wait, MAX_PAUSE) * 1000).toLong())
            g.lock.notifyAll()
        }
        return if (wait <= MAX_PAUSE) wait else null
    }
}
