package dragonfly

import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/// Listening end to end: audio -> segments -> the AI service's hear model (language, original,
/// translation in one call) -> lines in the record, plus live notes. UI-free; the app shows the
/// record and listens to `onChange` (called on worker threads: post to the main thread).
class ListenEngine(
    private val ai: AIClient,
    private val translator: Translator,
    private val store: SessionStore,
    private val notes: NotesEngine,
    private val settings: AppSettings,
) {
    private val gate = Any()
    private val pool = Executors.newCachedThreadPool { r -> Thread(r, "Listen").apply { isDaemon = true } }
    private var source: AudioSource? = null
    private var audio: LinkedBlockingQueue<ShortArray>? = null
    private var worker: Thread? = null
    private val done = HashMap<Int, Heard?>()
    private val segments = HashMap<Int, Segment>()
    private val inFlight = mutableListOf<Future<*>>()
    private var nextToDeliver = 1
    private var lineCount = 0
    private var last: TranscriptLine? = null
    private var lastEnd = 0.0
    private var hint: String? = null
    private var candidate: String? = null
    private var candidateVotes = 0
    private val listeners = mutableListOf<() -> Unit>()
    /// One thread records delivered lines, so lines (and their voices) go in strictly in segment order.
    private val deliverLock = Any()

    /// Speaker recognition (Speakers.kt), set by the app; null or unavailable leaves every line "Them".
    @Volatile var speakers: SpeakerTagger? = null
    /// Live misheard-word fixes, set by the app: word list forms applied as lines arrive, plus AI proposals.
    @Volatile var fixes: LiveFixes? = null
    /// A line got a voice (the meeting's id): the app asks the AI service for speaker names.
    @Volatile var onVoice: ((String) -> Unit)? = null
    /// Voiceprints one at a time beside transcription (each already uses up to four cores).
    private val voicePool = Executors.newSingleThreadExecutor { r -> Thread(r, "Voiceprints").apply { isDaemon = true } }
    private val voiceprints = HashMap<Int, Future<FloatArray?>>()
    private var voicesWaiting = 0
    private val voicesOn: Boolean get() = settings.speakerVoices && speakers?.available == true

    @Volatile var listening = false; private set
    @Volatile var sessionId: String? = null; private set
    /// What this meeting is heard from ("playback", "mic", "file").
    @Volatile var sourceKind: String? = null; private set
    /// The meeting's language so far (null until speech has been heard).
    val spoken: String? get() = synchronized(gate) { hint }
    /// Segments sent and not yet back: the UI shows "..." while this is above zero.
    val pending: Int get() = synchronized(gate) { segments.size }
    /// The last error worth showing, cleared by the next good reply.
    @Volatile var problem: String? = null; private set
    /// What kind it is ("key", "busy", "network"), for the screens to pick an icon by.
    @Volatile var problemKind: String? = null; private set
    /// Stretches in a row the service answered with a 5xx (under `gate`).
    private var serverErrors = 0
    @Volatile var level = 0.0; private set
    /// Seconds of audio heard this meeting (the capture is alive while this grows).
    @Volatile var heardSeconds = 0.0; private set
    /// The loudest recent level: 0 for a while means the source is silent (e.g. an app that blocks capture).
    @Volatile var peak = 0.0; private set

    init {
        translator.glossary = { notes.glossary() }
        notes.language = { Languages.englishName(settings.notesCode) }
    }

    fun onChange(listener: () -> Unit) { synchronized(listeners) { listeners.add(listener) } }
    private fun changed() { synchronized(listeners) { listeners.toList() }.forEach { it() } }

    val target: String get() = settings.targetCode

    private val END = ShortArray(0)
    private val HOLD = ShortArray(0)
    private val RELEASE = ShortArray(0)

    // MARK: Me / Speak (In-person only): hold, say something, release -> transcribe & translate -> read aloud.

    /// Words were recognised, theirs or mine (a line arrived or grew): what MeetingEndWatch counts.
    var onWords: (() -> Unit)? = null

    /// Speaks my words to the person in front of me: `text` is always a translation (see `speakable`).
    var onSaid: ((text: String, lang: String) -> Unit)? = null
    /// The hold-to-speak button is down.
    @Volatile var holding = false; private set
    /// My words are being transcribed and translated.
    @Volatile var saying = false; private set
    /// Set while the phone speaks: the mic would hear the translation as the other side, so the
    /// segmenter gets silence instead.
    @Volatile var muted = false
    /// Why the last press said nothing; cleared by the next press.
    @Volatile var sayProblem: String? = null; private set
    private val mine = ArrayList<ShortArray>()
    private var holdStart = 0.0
    private var saidCount = 0

    val canSay: Boolean get() = listening && sourceKind == "mic"

    /// Who I'm talking to speaks the meeting's language; before they have said anything (or when
    /// it is mine), English, or Persian for an English speaker.
    val theirLanguage: String get() {
        val me = target
        val heard = spoken
        if (heard != null && !Languages.same(heard, me)) return heard
        return if (me.startsWith("en")) "fa" else "en"
    }

    fun hold() {
        if (!canSay || holding) return
        holding = true
        sayProblem = null
        audio?.offer(HOLD)
        changed()
    }

    /// The app couldn't speak a translation.
    fun sayFailed(why: String) { sayProblem = why; changed() }

    /// Debug: audio as if the source had just delivered it (the emulator's microphone is silent).
    fun inject(pcm: ShortArray) {
        var i = 0
        while (i < pcm.size) { audio?.offer(pcm.copyOfRange(i, minOf(pcm.size, i + 1600))); i += 1600 }
    }

    /// Debug: a finished sentence as if the hear model gave it untranslated, in a meeting listening
    /// to SilentAudioSource. The record, its translation and fixes, and the screens all follow.
    fun debugHeard(text: String, lang: String? = null) {
        val id = sessionId ?: return
        if (!listening) return
        val at = store.get(id)?.let { (System.currentTimeMillis() - it.startedAt.toEpochMilli()) / 1000.0 } ?: 0.0
        val seg = Segment(0, Math.round(at * 10) / 10.0, ShortArray(0))
        pool.execute { synchronized(deliverLock) { record(seg, Heard(lang ?: spoken ?: "en", text, null), null) }; changed() }
    }

    fun release() {
        if (!holding) return
        holding = false
        audio?.offer(RELEASE)
        changed()
    }

    /// Sees every buffer as heard, on the audio thread (recording, import progress).
    @Volatile var tap: ((ShortArray) -> Unit)? = null

    fun start(from: AudioSource, kind: String) {
        if (listening) return
        val session = store.begin()
        sessionId = session.id
        sourceKind = kind
        synchronized(gate) {
            done.clear(); segments.clear(); inFlight.clear(); voiceprints.clear()
            nextToDeliver = 1; lineCount = 0; last = null; lastEnd = 0.0
            hint = null; candidate = null; candidateVotes = 0; problem = null; problemKind = null; serverErrors = 0
        }
        holding = false; saying = false; muted = false; sayProblem = null; saidCount = 0
        heardSeconds = 0.0; peak = 0.0
        notes.begin(session.id)
        speakers?.reset()
        fixes?.meetingStarted()
        // In-person: adaptive gate follows the room noise floor.
        val segmenter = Segmenter(if (kind == "mic") VoiceGate() else null)
        segmenter.onSegment = ::send
        val queue = LinkedBlockingQueue<ShortArray>()
        audio = queue
        worker = Thread({
            var mineOpen = false
            while (true) {
                val buf = queue.take()
                if (buf === END) break
                if (buf === HOLD) { mineOpen = true; synchronized(mine) { mine.clear() }; holdStart = heardSeconds; continue }
                if (buf === RELEASE) { if (mineOpen) { mineOpen = false; finishSaying() }; continue }
                if (mineOpen) synchronized(mine) { mine.add(buf) }
                // Silence, not nothing, so the segmenter's clock keeps step with the meeting's.
                segmenter.feed(if (mineOpen || muted) ShortArray(buf.size) else buf)
                level = Wav.rms(buf)
                peak = maxOf(peak * 0.995, level)
                heardSeconds += buf.size / Segmenter.RATE.toDouble()
            }
            segmenter.flush()
        }, "ListenWorker").apply { isDaemon = true; start() }
        source = from
        from.onSamples = { tap?.invoke(it); queue.offer(it) }
        listening = true
        from.start()
        Log.d("listen: started ${session.id} source=$kind target=$target")
        changed()
    }

    /// Stops listening, waits briefly for segments in flight, ends the record and starts final notes.
    /// Blocks until the record is saved: call off the main thread.
    fun stop(endedAt: java.time.Instant? = null) {
        if (!listening) return
        val id = sessionId ?: return
        listening = false
        source?.let { it.onSamples = null; it.stop() }
        audio?.offer(END)
        worker?.join(5000)
        val deadline = System.currentTimeMillis() + 15_000
        while (System.currentTimeMillis() < deadline) {
            val waiting = synchronized(gate) { inFlight.filter { !it.isDone } }
            if (waiting.isEmpty()) break
            for (f in waiting) {
                try { f.get(maxOf(1, deadline - System.currentTimeMillis()), TimeUnit.MILLISECONDS) } catch (_: Exception) {}
            }
        }
        store.end(id, endedAt)
        Log.d("listen: stopped $id, $lineCount lines")
        changed()
        pool.execute { notes.finish() }
    }

    private fun finishSaying() {
        val pcm = synchronized(mine) {
            val all = ShortArray(mine.sumOf { it.size }); var at = 0
            for (b in mine) { b.copyInto(all, at); at += b.size }
            mine.clear(); all
        }
        if (pcm.size < Segmenter.RATE / 2 || !PressSpeech.spoken(pcm)) {
            sayProblem = if (pcm.size < Segmenter.RATE / 2) Strings.L("Hold until you've finished speaking") else Strings.L("Didn't hear anything. Move closer and try again")
            changed(); return
        }
        saying = true
        changed()
        val t = Math.round(holdStart * 1000) / 1000.0
        pool.execute { say(pcm, t) }
    }

    private fun say(pcm: ShortArray, t: Double) {
        val id = sessionId ?: run { saying = false; return }
        val their = theirLanguage
        val me = target
        try {
            val heard = translator.hear(Clip.wav(pcm), their, me, pcm.size / Segmenter.RATE.toDouble())
            if (heard == null) { sayProblem = Strings.L("Didn't catch that. Try again"); return }
            if (PressSpeech.filler(heard.original)) { Log.d("listen: only a filler heard, not said"); return }
            var dst = heard.translation
            if (dst == null && !Languages.same(heard.lang, their)) dst = translator.translate(heard.original, heard.lang, their, Translator.Kind.Speak)
            val sameLanguage = Languages.same(heard.lang, their)
            val probe = TranscriptLine(speaker = "me", src = heard.original, dst = dst, srcLang = heard.lang, dstLang = their)
            val text = speakable(probe)
            Log.d("listen: said ${heard.lang} -> $their, ${if (text != null) "speaking" else "not spoken"}")
            if (text == null && !sameLanguage) { sayProblem = Strings.L("This line wasn't translated · nothing was said"); return }
            val n = synchronized(gate) { ++saidCount }
            val line = TranscriptLine(
                id = "m$n", t = t, speaker = "me", src = heard.original, dst = dst,
                srcLang = heard.lang, dstLang = their,
            )
            synchronized(gate) { last = null }
            store.append(id, line.copy())
            onWords?.invoke()
            if (text != null) onSaid?.invoke(text, their) else sayProblem = Strings.L("That's already in their language")
        } catch (e: AIException) {
            val name = ai.hearName
            sayProblem = when {
                e.kind == AIException.Kind.Http && e.status in listOf(400, 404, 415, 422) -> Strings.L("This model can't take audio. Choose one that accepts audio input")
                e.kind == AIException.Kind.NoKey || e.kind == AIException.Kind.InvalidKey || e.kind == AIException.Kind.ApiDisabled ->
                    Strings.LF("%@ key is invalid", Strings.L(name))
                e.kind == AIException.Kind.Network || e.kind == AIException.Kind.Timeout || e.kind == AIException.Kind.RegionBlocked ->
                    Strings.LF("This line wasn't said · can't reach %@", Strings.L(name))
                else -> Strings.L("Didn't catch that. Try again")
            }
            Log.d("listen: saying failed ${e.message}")
        } catch (e: Exception) {
            sayProblem = Strings.L("Didn't catch that. Try again")
            Log.d("listen: saying failed ${e.javaClass.simpleName}")
        } finally {
            saying = false
            changed()
        }
    }

    private fun send(seg: Segment) {
        if (voicesOn) {
            val behind = synchronized(gate) { (voicesWaiting >= 2).also { if (!it) voicesWaiting++ } }
            if (behind) Log.d("speakers: voiceprints behind, segment ${seg.index} left unlabelled")
            else {
                val f = voicePool.submit<FloatArray?> {
                    val started = System.currentTimeMillis()
                    try {
                        speakers?.embed(seg.samples).also {
                            Log.d("speakers: segment ${seg.index} ${"%.1f".format(seg.seconds)}s voiceprint in ${System.currentTimeMillis() - started} ms")
                        }
                    } finally { synchronized(gate) { voicesWaiting-- } }
                }
                synchronized(gate) { voiceprints[seg.index] = f }
            }
        }
        val lang = synchronized(gate) { segments[seg.index] = seg; hint }
        Log.d("listen: segment ${seg.index} sent at ${"%.2f".format(seg.start)}+${"%.2f".format(seg.seconds)}")
        changed()
        val future = pool.submit {
            var heard: Heard? = null
            val started = System.currentTimeMillis()
            try {
                val clip = Clip.wav(seg.samples)
                val asked = settings.targetFor(lang)
                heard = translator.hear(clip, asked, lang, seg.seconds)?.let { h ->
                    if (settings.targetFor(h.lang) == asked) h else h.copy(translation = null)
                }
                synchronized(gate) { serverErrors = 0 }
                problem = null; problemKind = null
            } catch (e: AIException) {
                val shown = synchronized(gate) {
                    serverErrors = if (serverError(e)) serverErrors + 1 else 0
                    !serverError(e) || serverErrors >= SERVER_ERRORS_SHOWN
                }
                if (shown) {
                    val (kind, text) = problem(e, ai.hearName)
                    problemKind = kind; problem = text
                }
                Log.d("listen: segment ${seg.index} failed ${e.message}")
            } catch (e: Exception) {
                Log.d("listen: segment ${seg.index} failed ${e.javaClass.simpleName}")
            }
            Log.d("listen: segment ${seg.index} ${"%.1f".format(seg.seconds)}s -> ${heard?.lang ?: "nothing"} in ${System.currentTimeMillis() - started} ms")
            synchronized(gate) { done[seg.index] = heard }
            deliver()
        }
        synchronized(gate) { inFlight.add(future); inFlight.removeAll { it.isDone } }
    }

    /// Hands finished segments on in order: one slow reply holds back those after it.
    private fun deliver() {
        val ready = mutableListOf<Pair<Segment, Heard?>>()
        synchronized(deliverLock) {
            synchronized(gate) {
                while (done.containsKey(nextToDeliver)) {
                    val heard = done.remove(nextToDeliver)
                    ready.add(segments.remove(nextToDeliver)!! to heard)
                    nextToDeliver++
                }
            }
            for ((seg, heard) in ready) {
                val print = synchronized(gate) { voiceprints.remove(seg.index) }
                if (heard != null) record(seg, heard, voice(print, seg, heard))
            }
        }
        if (ready.isNotEmpty()) changed()
    }

    /// The segment's voice, or null when unsure. A line with hardly a letter gets no voiceprint.
    private fun voice(print: Future<FloatArray?>?, seg: Segment, heard: Heard): Int? {
        if (print == null || heard.original.count { it.isLetter() } < 2) return null
        val vector = try { print.get(20, TimeUnit.SECONDS) } catch (e: Exception) {
            Log.d("speakers: voiceprint failed ${e.javaClass.simpleName}"); return null
        }
        return speakers?.label(vector, seg.seconds)
    }

    private fun record(seg: Segment, heard: Heard, voice: Int?) {
        val id = sessionId ?: return
        val target = settings.targetFor(heard.lang)
        synchronized(gate) {
            val h = hint
            if (h == null) hint = heard.lang
            else if (heard.lang != h) {
                if (candidate == heard.lang) candidateVotes++ else { candidate = heard.lang; candidateVotes = 1 }
                if (candidateVotes >= 2) { hint = candidate; candidate = null; candidateVotes = 0 }
            } else { candidate = null; candidateVotes = 0 }
        }

        val line: TranscriptLine
        var joined = false
        synchronized(gate) {
            val prev = last
            if (prev != null && continues(prev, seg.start - lastEnd, heard) && (voice == null || prev.voice == null || voice == prev.voice)) {
                prev.src = join(prev.src, heard.original, heard.lang)
                prev.dst = if (prev.dst == null || heard.translation == null) null else join(prev.dst!!, heard.translation, target)
                line = prev
                joined = true
            } else {
                line = TranscriptLine(
                    id = "h${++lineCount}-${seg.index}", t = seg.start, speaker = "them",
                    src = heard.original, dst = heard.translation, srcLang = heard.lang, dstLang = target, voice = voice,
                )
                last = line
            }
            lastEnd = seg.start + seg.seconds
        }
        val copy = synchronized(gate) { line.copy() }
        if (!joined && heard.translation != null) translator.sentencesUntranslated = false
        if (joined) store.replace(id, copy) else store.append(id, copy)
        fixes?.applyKnown(copy.id, id)
        if (voice != null) onVoice?.invoke(id)
        onWords?.invoke()

        if (!joined && line.dst != null && line.srcLang != target && fixes != null) {
            val src = line.src
            val f = pool.submit {
                val dst = translator.fixLine(src, line.srcLang, target) ?: return@submit
                val updated = synchronized(gate) {
                    if (line.src != src) return@submit
                    line.dst = dst
                    line.copy()
                }
                store.replace(id, updated)
                changed()
            }
            synchronized(gate) { inFlight.add(f) }
        }
        if ((joined || line.dst == null) && line.srcLang != target) {
            val src = line.src
            pool.execute {
                val dst = translator.translate(src, line.srcLang, target, Translator.Kind.Sentence)
                if (dst == null) { changed(); return@execute }
                val updated = synchronized(gate) {
                    if (line.src != src) return@execute
                    line.dst = dst
                    line.copy()
                }
                store.replace(id, updated)
                changed()
            }
        }
    }

    companion object {
        /// Server errors in a row before listening says so.
        const val SERVER_ERRORS_SHOWN = 3

        fun serverError(e: AIException) = e.kind == AIException.Kind.Http && e.status >= 500

        /// (kind, what to say) for a stretch that couldn't be heard.
        fun problem(e: AIException, service: String): Pair<String?, String?> {
            if (e.kind == AIException.Kind.Http && e.status in listOf(400, 404, 415, 422))
                return "key" to Strings.L("This model can't take audio. Choose one that accepts audio input")
            val name = Strings.L(service)
            if (serverError(e)) return "busy" to Strings.LF("%@ has a temporary error (HTTP %lld). Try again shortly.", name, e.status)
            val kind = when (e.kind) {
                AIException.Kind.NoKey, AIException.Kind.InvalidKey, AIException.Kind.ApiDisabled -> "key"
                AIException.Kind.RateLimited -> "busy"
                AIException.Kind.Network, AIException.Kind.Timeout, AIException.Kind.RegionBlocked -> "network"
                else -> null
            }
            val text = when (e.kind) {
                AIException.Kind.NoKey -> Strings.LF("Needs a %@ key to listen", name)
                AIException.Kind.InvalidKey, AIException.Kind.ApiDisabled -> Strings.LF("%@ key is invalid", name)
                AIException.Kind.RateLimited -> Strings.LF("%@ is busy. Try again shortly", name)
                AIException.Kind.RegionBlocked -> Strings.LF("%@ blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.", name)
                AIException.Kind.Network, AIException.Kind.Timeout -> Strings.LF("Subtitles and notes wait for %@ · they resume once it's back", name)
                else -> null
            }
            return kind to text
        }

        /// What may be spoken into the room for a line: my words' translation, never my own words.
        fun speakable(line: TranscriptLine): String? {
            val dst = line.dst?.trim() ?: return null
            if (line.speaker != "me" || dst.isEmpty() || Languages.same(line.srcLang, line.dstLang) || dst == line.src.trim()) return null
            return dst
        }

        /// A segment continues the last line when the cut came mid-sentence: no sentence end on the
        /// last line, a short gap, the same language, and the joined line not too long to read.
        fun continues(last: TranscriptLine, gap: Double, next: Heard): Boolean {
            if (gap > 0.8 || last.srcLang != next.lang) return false
            val text = last.src.trimEnd()
            if (text.isEmpty() || ".!?\u3002\uff01\uff1f\u2026".contains(text.last())) return false
            val cjk = Languages.isCjkLanguage(next.lang)
            val size = if (cjk) text.length + next.original.length else "$text ${next.original}".split(' ').count { it.isNotEmpty() }
            return size <= if (cjk) 80 else 45
        }

        fun join(a: String, b: String, lang: String): String {
            val cjk = lang.startsWith("zh") || lang.startsWith("ja")
            return if (cjk) a.trimEnd() + b.trimStart() else a.trimEnd() + " " + b.trimStart()
        }
    }
}

/** Whether anyone spoke during a hold: 0.3 s of 30 ms frames over three times the hold's own quiet
 *  (its quietest tenth), between -44 and -36 dBFS. A result that is only fillers isn't said either. */
object PressSpeech {
    private const val FRAME = 480
    private const val NEEDED = 0.3
    private val fillers = setOf(
        "\u55ef", "\u554a", "\u5443", "\u54e6", "\u5514", "\u989d", "\u5662", "\u54ce",
        "um", "uh", "hmm", "hm", "mm", "mhm", "ah", "oh", "er",
        "\u3048\u30fc", "\u3042\u306e", "\uc74c", "\uc5b4",
    )

    fun spoken(pcm: ShortArray): Boolean {
        if (pcm.size < FRAME) return false
        val levels = ArrayList<Double>()
        var i = 0
        while (i + FRAME <= pcm.size) {
            var sum = 0.0
            for (k in i until i + FRAME) { val v = pcm[k] / 32768.0; sum += v * v }
            levels.add(Math.sqrt(sum / FRAME))
            i += FRAME
        }
        val floor = levels.sorted()[levels.size / 10]
        val line = minOf(0.016, maxOf(0.0063, floor * 3))
        return levels.count { it >= line } * FRAME / 16000.0 >= NEEDED
    }

    /** Nothing but fillers (um, hmm...), whatever the punctuation. */
    fun filler(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.length in 1..12 && (trimmed.last() == ':' || trimmed.last() == '\uff1a')) return true
        val words = text.lowercase().split(Regex("[^\\p{L}]+")).filter { it.isNotEmpty() }
        return words.isEmpty() || words.all { w -> w in fillers || (w.length > 1 && w.toSet().size == 1 && w.substring(0, 1) in fillers) }
    }
}
