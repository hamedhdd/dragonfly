package dragonfly

import kotlin.math.sqrt

/// Speaker recognition (diarization): telling the other side's voices apart.
/// Each heard line's audio becomes a voiceprint (WeSpeaker ResNet34-LM, VoxCeleb, CC BY 4.0),
/// voiceprints are grouped as they arrive, and a voice is only shown once it has enough lines
/// (SpeakerLabels). The thresholds are tuned on AMI meetings.
///
/// The model runs in linux/native/voiceprint.c, built into the app with the NDK (`libdragonfly-voice.so`):
/// the app provides a `Voiceprinter`; this plain-JVM side only groups. Without one the feature is
/// unavailable and listening carries on as before.
interface Voiceprinter {
    /// A unit-length voiceprint of 16 kHz mono samples, or null (too short, or it failed).
    fun embed(samples: ShortArray): FloatArray?
}

/// Groups voiceprints as lines arrive, never revising a line already labelled. A line joins the
/// closest voice when similar enough; a long line unlike every voice starts a new one; anything
/// else stays unlabelled ("Them").
class VoiceClusterer {
    private val sums = ArrayList<FloatArray>()

    /// The user said two voices are one: later lines like either go to `into`.
    fun merge(from: Int, into: Int) {
        if (from !in sums.indices || into !in sums.indices || from == into) return
        val a = sums[into]; val b = sums[from]
        for (i in a.indices) a[i] += b[i]
        b.fill(0f) // never the closest again
    }

    fun label(v: FloatArray, seconds: Double): Int? {
        var best = -1; var bestSim = -1f
        for ((i, s) in sums.withIndex()) {
            var dot = 0f; var sq = 0f
            for (k in s.indices) { dot += v[k] * s[k]; sq += s[k] * s[k] }
            val sim = dot / maxOf(sqrt(sq), 1.1920929e-07f)
            if (sim > bestSim) { bestSim = sim; best = i }
        }
        if (best >= 0 && bestSim >= JOIN) {
            if (seconds >= ADAPT_SECONDS && bestSim >= ADAPT_SIMILARITY) {
                val s = sums[best]
                for (k in s.indices) s[k] += v[k]
            }
            return best
        }
        if (seconds >= NEW_SECONDS && (sums.isEmpty() || bestSim < START_NEW)) {
            sums.add(v.copyOf())
            return sums.size - 1
        }
        return null
    }

    companion object {
        const val NEW_SECONDS = 2.0
        const val JOIN = 0.56f
        const val START_NEW = 0.52f
        const val ADAPT_SECONDS = 1.5
        const val ADAPT_SIMILARITY = 0.64f
    }
}

/// Voiceprints for listening: `embed` runs on the engine's voice thread while transcription runs;
/// `label` is called in segment order.
open class SpeakerTagger(private val voiceprints: Voiceprinter?) {
    private val gate = Any()
    private var clusterer = VoiceClusterer()

    val available: Boolean get() = voiceprints != null

    fun reset() = synchronized(gate) { clusterer = VoiceClusterer() }

    fun merge(from: Int, into: Int) = synchronized(gate) { clusterer.merge(from, into) }

    fun embed(samples: ShortArray): FloatArray? {
        if (samples.size < MIN_SECONDS * Segmenter.RATE) return null
        return voiceprints?.embed(samples)
    }

    open fun label(vector: FloatArray?, seconds: Double): Int? {
        vector ?: return null
        return synchronized(gate) { clusterer.label(vector, seconds) }
    }

    companion object { const val MIN_SECONDS = 0.5 }
}

/// Names from the conversation: asks the AI service once two voices are on show, again every 20
/// lines, and once more when the meeting ends. Guesses go straight into the meeting (`voiceGuesses`);
/// the user corrects them.
class SpeakerNamer(private val ai: AIClient, private val store: SessionStore) {
    private val gate = Any()
    private val busy = HashSet<String>()
    private val asked = HashMap<String, Int>()

    fun guess(id: String, force: Boolean = false) {
        val s = store.get(id) ?: return
        if (!ai.hasKey) return
        val text: String
        val lines: List<TranscriptLine>
        synchronized(gate) {
            lines = store.lines(id)
            if (id in busy || !(force || lines.size >= (asked[id] ?: -1000) + 20)) return
            text = content(lines) ?: return
            val numbers = SpeakerLabels.voiceNumbers(lines)
            if (numbers.keys.all { s.voiceNames?.get(it.toString()) != null }) return
            busy.add(id)
            asked[id] = lines.size
        }
        Thread({
            try {
                val reply = ai.chat(text, INSTRUCTION, Priority.Notes, json = true, maxTokens = 300)
                val (found, refuted) = read(reply, lines)
                for ((key, g) in s.voiceGuesses ?: emptyMap()) {
                    val v = key.toIntOrNull() ?: continue
                    if (v !in found && !holds(g, v, lines)) refuted[v] = g.name
                }
                store.setVoiceGuesses(id, found, refuted)
                Log.d("speakers: names ${found.size} found, ${refuted.size} without evidence")
            } catch (e: AIException) {
                Log.d("speakers: names, ai failed ${e.message}")
            } catch (e: Exception) {
                Log.d("speakers: names failed ${e.javaClass.simpleName}")
            } finally {
                synchronized(gate) { busy.remove(id) }
            }
        }, "SpeakerNames").apply { isDaemon = true }.start()
    }

    companion object {
        const val INSTRUCTION = "Who are the people labelled Speaker N? Name one only when the transcript makes it clear: they " +
            "introduce themselves on a line labelled with their own Speaker N; someone addresses them by name just " +
            "before or after they speak (\"Thanks, George\" right after Speaker 1's answer: Speaker 1 is George); " +
            "or others name them as they speak. Greeting someone else at the start of their own turn (\"Hi Sarah, " +
            "I'm Tom\" or \"大家好，肖老师好，我是左屏\") names the person greeted, not the speaker (the speaker is Tom / 左屏). " +
            "Never invent or extrapolate a nickname from a common word (e.g. \"庞杂\" is an adjective, not a name \"庞哥\"). " +
            "If two different people introduce themselves on lines with the same Speaker N, leave that Speaker N out. " +
            "A name on a Them line, or far from any line of Speaker N (an advert, " +
            "a clip, people introducing themselves on another show), is not theirs. Speech recognition writes " +
            "names by ear and often misspells them: for a public figure (an official, an executive, a presenter) " +
            "recognisable from the name and what is said, write the name as the news spells it (\"Jensen Hwang\" " +
            "-> \"Jensen Huang\"); otherwise as written. Leave out anyone " +
            "you are unsure of. Reply as JSON: {\"speakers\": [{\"speaker\": 2, \"name\": \"George\", \"evidence\": \"L12\"}]}, " +
            "the evidence being the line with the name; an empty list if none. Check each name's spelling before replying."

        /// "Okay, Amos, thank you" comes right after Amos's last words.
        const val EVIDENCE_REACH = 2

        fun sample(lines: List<TranscriptLine>): List<TranscriptLine> =
            if (lines.size <= 400) lines else lines.take(120) + lines.takeLast(280)

        fun isSelfGreeting(name: String, text: String): Boolean {
            if (!text.contains("${name}好")) return false
            return listOf("叫$name", "是$name", "叫我$name").none { text.contains(it) }
        }

        /// The transcript as the AI sees it, newest 400 lines, with speaker labels; null when no voices are shown.
        fun content(lines: List<TranscriptLine>): String? {
            val numbers = SpeakerLabels.voiceNumbers(lines)
            if (numbers.isEmpty()) return null
            val sb = StringBuilder(
                "Meeting transcript. Speakers: You = the user; Speaker N = one person on the other side, told apart by voice; " +
                    "Them = someone on the other side, not identified.\n",
            )
            for ((i, l) in sample(lines).withIndex()) {
                val n = if (l.speaker == "them") l.voice?.let { numbers[it] } else null
                val who = if (l.speaker == "me") "You" else if (n != null) "Speaker $n" else "Them"
                sb.append("[L${i + 1} ${Languages.clock(l.t)} $who] ${l.shown}\n")
            }
            return sb.toString()
        }

        /// (found: voice -> guess, refuted: voice -> name). A name given on a line the voice neither
        /// said nor spoke next to is refuted; a name given to two voices goes to the one with more lines.
        fun read(reply: String, all: List<TranscriptLine>): Pair<MutableMap<Int, VoiceGuess>, MutableMap<Int, String>> {
            val found = LinkedHashMap<Int, VoiceGuess>(); val refuted = LinkedHashMap<Int, String>()
            val a = reply.indexOf('{'); val z = reply.lastIndexOf('}')
            val list = (if (a in 0 until z) Json.parseObject(reply.substring(a, z + 1)) else null)?.get("speakers").arr() ?: return found to refuted
            val voiceOf = SpeakerLabels.voiceNumbers(all).entries.associate { (v, n) -> n to v }
            val lines = sample(all)
            fun count(v: Int) = all.count { it.voice == v }
            for (item in list) {
                val o = item.obj() ?: continue
                val n = o["speaker"]?.toString()?.removeSuffix(".0")?.toIntOrNull() ?: continue
                val v = voiceOf[n] ?: continue
                val name = o["name"].str()?.trim() ?: continue
                if (name.isEmpty() || name.length > 40) continue
                val e = o["evidence"]?.toString() ?: ""
                val i = (e.dropWhile { !it.isDigit() }.takeWhile { it.isDigit() }.toIntOrNull() ?: 0) - 1
                val near = if (i in lines.indices) lines.subList(maxOf(0, i - EVIDENCE_REACH), minOf(lines.size, i + EVIDENCE_REACH + 1)) else emptyList()
                if (i !in lines.indices || (lines[i].voice == v && isSelfGreeting(name, lines[i].shown)) || near.none { it.speaker == "them" && it.voice == v }) {
                    refuted[v] = name; continue
                }
                val other = found.entries.firstOrNull { it.value.name == name }?.key
                if (other != null) {
                    if (count(other) >= count(v)) continue
                    found.remove(other)
                }
                val l = lines[i]
                val quote = if (l.shown.length > 60) l.shown.take(60) + "\u2026" else l.shown
                found[v] = VoiceGuess(name, "${Languages.clock(l.t)} \u201c$quote\u201d")
            }
            return found to refuted
        }

        /// Whether a stored guess still stands: its evidence line is found again and the voice speaks there.
        fun holds(g: VoiceGuess, v: Int, lines: List<TranscriptLine>): Boolean {
            if (!g.evidence.contains("\u201c")) return true
            val at = g.evidence.substringBefore("\u201c").trim()
            val quote = g.evidence.substringAfter("\u201c").removeSuffix("\u201d").substringBefore("\u2026")
            for ((i, l) in lines.withIndex()) {
                if (Languages.clock(l.t) == at && l.shown.startsWith(quote))
                    return lines.subList(maxOf(0, i - EVIDENCE_REACH), minOf(lines.size, i + EVIDENCE_REACH + 1))
                        .any { it.speaker == "them" && it.voice == v }
            }
            return true
        }
    }
}
