package ir.silversky.dragonfly

import android.app.Application
import android.content.Context
import android.content.Intent
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import dragonfly.AICheck
import dragonfly.AIClient
import dragonfly.AIKey
import dragonfly.AppSettings
import dragonfly.AudioSource
import dragonfly.Correction
import dragonfly.ListenEngine
import dragonfly.LiveFixes
import dragonfly.Log
import dragonfly.MeetingEndWatch
import dragonfly.NotesEngine
import dragonfly.Paths
import dragonfly.PcmAudioSource
import dragonfly.Providers
import dragonfly.SessionStore
import dragonfly.ShareClient
import dragonfly.SpeakerLabels
import dragonfly.SpeakerNamer
import dragonfly.SpeakerTagger
import dragonfly.Strings
import dragonfly.Translator
import dragonfly.Vocabulary
import dragonfly.VoiceCatalog
import dragonfly.Wav
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors

/// The application process: wires the engines together and tells the screens when something
/// changed. Engine events arrive on worker threads; `observe` callbacks run on the main thread,
/// coalesced to one per frame.
class DragonflyApp : Application() {
    lateinit var settings: AppSettings
    lateinit var key: AIKey
    lateinit var ai: AIClient
    lateinit var store: SessionStore
    lateinit var notes: NotesEngine
    lateinit var translator: Translator
    lateinit var listen: ListenEngine
    lateinit var vocabulary: Vocabulary
    lateinit var fixes: LiveFixes
    lateinit var namer: SpeakerNamer
    lateinit var overlay: Overlay
    lateinit var voice: Voice
    lateinit var updates: AppUpdates
    /// Save to folder (Settings > After the meeting).
    lateinit var folderExport: FolderExporter
    /// Share service on silversky.ir/dragonfly (Share.kt). Its version without "-dev".
    val share by lazy {
        ShareClient("android", (packageManager.getPackageInfo(packageName, 0).versionName ?: "0.0.0").substringBefore('-'))
    }
    val main = Handler(Looper.getMainLooper())
    val background = Executors.newCachedThreadPool { r -> Thread(r, "App").apply { isDaemon = true } }
    private val observers = LinkedHashSet<() -> Unit>()
    private var refreshQueued = false
    private var tileListening = false
    private var samplePlayer: MediaPlayer? = null
    /// Why the last listening couldn't start or ended early, shown on the main screen.
    @Volatile var startProblem: String? = null
    /// Dragonfly's own screens in front: the floating window is for other apps, so it waits.
    private var resumed = 0
    /// One of Dragonfly's screens is in front.
    val foreground get() = resumed > 0
    /// Android silenced our recording: a phone call, or another app holding the microphone.
    @Volatile var micSilenced = false
    /// The user closed the floating window (x) for this meeting.
    var overlayClosed = false
    /// "Over video" asked for it in this meeting, whatever the floating window setting is.
    var overlayThisMeeting = false
    /// Save meeting audio: the meeting's recorder while one runs.
    private var recorder: Recorder? = null
    /// Import a recording or video: the file being transcribed, while it is.
    @Volatile var importing: FileSource? = null; private set

    override fun onCreate() {
        super.onCreate()
        shared = this
        Paths.root = filesDir
        Paths.log = File(cacheDir, if (BuildConfig.DEBUG) "dragonfly-dev-debug.log" else "dragonfly-debug.log")
        if (BuildConfig.DEBUG) Log.sink = { android.util.Log.d("Dragonfly", it) }
        settings = AppSettings.load()
        SpeakerLabels.voices = settings.speakerVoices
        // The phone's whole language list, not the app's own locale: "follow system" falls back to
        // the next one when they speak mine.
        AppSettings.systemLanguages = {
            val list = android.content.res.Resources.getSystem().configuration.locales
            (0 until list.size()).map { list[it].toLanguageTag() }
        }
        loadStrings()
        // The AI service in use (Settings > AI Service): its key file, address and models, read on every call.
        key = AIKey(KeystoreProtector, service = { settings.aiProvider })
        ai = AIClient(key, config = { settings.aiConfig() })
        ai.proxyHint = { AiCheckViews.proxyHint(this) }
        watchNetwork()
        store = SessionStore(loadNow = false)
        folderExport = FolderExporter(this)
        background.execute { val t = System.currentTimeMillis(); store.load(); Log.d("store: loaded ${store.all().size} in ${System.currentTimeMillis() - t} ms") }
        notes = NotesEngine(ai, store)
        translator = Translator(ai)
        translator.googleOff = settings.customOnly
        listen = ListenEngine(ai, translator, store, notes, settings)
        // Fix misheard words: the phone's ICU gives the pinyin the sound check compares.
        Correction.pinyinOf = Pinyin::of
        vocabulary = Vocabulary()
        fixes = LiveFixes(store, vocabulary, settings)
        listen.fixes = fixes
        translator.fixContext = { fixes.context(it) }
        translator.onFixes = { text, edits -> fixes.received(text, edits) }
        fixes.onChange(::changed)
        vocabulary.onChange(::changed)
        // Speaker identification: voiceprints on the phone, names from the AI once two voices appear.
        listen.speakers = SpeakerTagger(NativeVoiceprints.create(this))
        namer = SpeakerNamer(ai, store)
        listen.onVoice = { namer.guess(it) }
        overlay = Overlay(this)
        voice = Voice(this)
        listen.onSaid = ::speakAloud
        listen.onWords = { main.post { endWatch?.heard(now()); setEnding(endWatch?.pending) } }
        listen.onChange(::changed)
        notes.onChange(::changed)
        store.onChange { changed() }
        // Save to folder: written once a record is settled, rewritten when it changes, forgotten (not
        // deleted) with it. "" is the records read at launch: try what was waiting.
        store.onChange { id -> main.post {
            if (id.isEmpty()) folderExport.retry()
            else if (store.get(id) == null) folderExport.deleted(id) else folderExport.saved(id)
        } }
        notes.finalDone = { id -> main.post { folderExport.settled(id) } }
        main.post { folderExport.retry() } // the records may have been read before the listener was in
        ai.onChange(::changed)
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            // Meetings are private: the recent-apps preview shows a blank card, not the transcript
            // (Android 13+). Screenshots of the app itself still work.
            override fun onActivityPreCreated(a: android.app.Activity, b: android.os.Bundle?) {
                if (Build.VERSION.SDK_INT >= 33 && a !is ProjectionActivity) a.setRecentsScreenshotEnabled(false)
            }
            override fun onActivityResumed(a: android.app.Activity) {
                // Coming back from elsewhere (a grant fixed, storage back): folder export tries again.
                if (resumed++ == 0) folderExport.retry()
                updateOverlay()
            }
            // Moving between Dragonfly's own screens pauses one before resuming the next: wait a beat.
            override fun onActivityPaused(a: android.app.Activity) { resumed--; main.postDelayed(::updateOverlay, 400) }
            override fun onActivityCreated(a: android.app.Activity, b: android.os.Bundle?) {}
            override fun onActivityStarted(a: android.app.Activity) {}
            override fun onActivityStopped(a: android.app.Activity) {}
            override fun onActivitySaveInstanceState(a: android.app.Activity, b: android.os.Bundle) {}
            override fun onActivityDestroyed(a: android.app.Activity) {}
        })
        Log.d("app: launch ${if (BuildConfig.DEBUG) "dev" else "release"} sdk=${Build.VERSION.SDK_INT}")
        if (ai.hasKey) background.execute { ai.check() }
        updates = AppUpdates(this)
        updates.start()
    }

    fun loadStrings() {
        val ui = if (settings.uiLanguage == "system") Locale.getDefault().toLanguageTag() else settings.uiLanguage
        Strings.load(ui) { rel -> try { assets.open("Resources/$rel").use { it.readBytes().toString(Charsets.UTF_8) } } catch (_: Exception) { null } }
    }

    // MARK: Changes

    fun observe(observer: () -> Unit): () -> Unit {
        observers.add(observer)
        return { observers.remove(observer) }
    }

    fun changed() {
        main.post {
            if (refreshQueued) return@post
            refreshQueued = true
            main.postDelayed({
                refreshQueued = false
                updateOverlay()
                overlay.refresh()
                if (listen.listening != tileListening) { tileListening = listen.listening; ListenTile.refresh(this) }
                ListenService.refresh(this)
                observers.toList().forEach { it() }
            }, 16)
        }
    }

    // MARK: Listening

    val canOverlay get() = Settings.canDrawOverlays(this)

    /// Playback capture needs the projection consent first: ProjectionActivity asks, then hands
    /// the result to ListenService. The microphone and files start straight away.
    /// Between Start Listening and the service starting (permissions, the consent dialog): further taps wait.
    @Volatile var starting = 0L

    /// From a screen, a known AI service failure first gets its sheet (AiCheckViews.start).
    fun startListening(context: Context, kind: String, gate: Boolean = true) {
        if (gate && context is android.app.Activity && !listen.listening && ai.hasKey) { AiCheckViews.start(context, kind); return }
        startIntent(context, kind, gate = false)?.let { context.startActivity(it) }
    }

    /// What starting takes: the permissions and consent screen, or onboarding without a key. Null
    /// while already listening or starting (a second tap). The Quick Settings tile opens it itself;
    /// a known failure sends it to the home screen, which says why (`gate`).
    fun startIntent(context: Context, kind: String, gate: Boolean = true): Intent? {
        if (listen.listening) return null
        if (System.currentTimeMillis() - starting < 60_000) return null
        startProblem = null
        if (!ai.hasKey) return Intent(context, OnboardingActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (gate && AiCheckViews.blocks(this))
            return Intent(context, MainActivity::class.java).putExtra("start", kind).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        starting = System.currentTimeMillis()
        return Intent(context, ProjectionActivity::class.java).putExtra("kind", kind).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    /// Called by ListenService once it is in the foreground, with the source it made.
    fun began(source: AudioSource, kind: String) {
        starting = 0
        micSilenced = false
        (source as? RecordSource)?.onSilenced = { silenced -> if (silenced != micSilenced) { micSilenced = silenced; changed() } }
        source.onEnded = { reason ->
            if (reason != null) {
                Log.d("listen: source ended $reason")
                startProblem = Strings.L("The sound source stopped")
                stopListening()
            }
        }
        overlayClosed = false
        overlayThisMeeting = false
        overlay.collapsed = false
        listen.start(source, kind)
        startRecording()
        watchEnd()
        if (kind == "mic") background.execute { voice.warm() }
        openLive()
    }

    // MARK: In-person speak back

    fun holdToSay() {
        // Pressing again while the phone still speaks: stop it, it's my turn.
        if (voice.speaking) { voice.stop(); listen.muted = false }
        listen.hold()
    }

    fun releaseToSay() = listen.release()

    /// Voice they hear for a language: the one chosen in settings, or its default (VoiceCatalog.chosen).
    fun voiceId(lang: String): String =
        VoiceCatalog.chosen(settings.speakVoices, lang, ai.config(), ai.speaks)

    /// Reads `text` in a cloud voice id (not the phone's). Failed lets the caller fall back.
    private fun speakIn(id: String, text: String, onStart: () -> Unit, onEnd: () -> Unit): Voice.Result =
        voice.speakCloud(ai, text, id.removePrefix(VoiceCatalog.CLOUD), onStart, onEnd)

    /// My words in their language, out of the phone's speaker. The mic is muted for the segmenter
    /// meanwhile (and a beat after, for the room's echo) so the phone doesn't hear itself as them.
    /// The voice chosen for their language reads them; the phone's voice reads them when chosen or
    /// when a cloud voice fails.
    private fun speakAloud(text: String, lang: String) {
        listen.muted = true
        changed()
        val id = voiceId(lang)
        Log.d("voice: $lang in $id")
        if (id != VoiceCatalog.PHONE) {
            background.execute {
                val r = speakIn(id, text, onStart = { changed() }, onEnd = {})
                if (r == Voice.Result.Spoken) main.postDelayed({ if (!voice.speaking) { listen.muted = false; changed() } }, 400)
                else speakWithPhone(text, lang)
            }
            return
        }
        speakWithPhone(text, lang)
    }

    /// The voice being previewed, shown as a spinner on its row.
    @Volatile var previewing: String? = null; private set

    /// Plays a voice on the speaker with a sample line in `lang`; not a meeting line, so nothing is
    /// muted. `failed` comes on the main thread with why nothing played.
    fun previewVoice(id: String, lang: String, text: String = VoiceCatalog.sample(lang), failed: (String) -> Unit = {}) {
        voice.stop()
        previewing = id
        changed()
        fun done() = main.post { if (previewing == id) previewing = null; changed() }
        if (id == VoiceCatalog.PHONE) {
            background.execute {
                val r = voice.speak(text, lang, onStart = {}, onEnd = { done() })
                if (r != Voice.Result.Spoken) {
                    done()
                    main.post { failed(Strings.L(if (r == Voice.Result.NoVoice) "This phone can't speak that language" else "Couldn't read it aloud")) }
                }
            }
            return
        }
        background.execute {
            val r = speakIn(id, text, onStart = {}, onEnd = { done() })
            Log.d("voice: preview $id $lang ${r.name}")
            if (r != Voice.Result.Spoken) main.post { failed(Strings.L("Couldn't read it aloud")) }
        }
    }

    private fun speakWithPhone(text: String, lang: String) {
        val r = voice.speak(text, lang, onStart = { changed() }, onEnd = {
            main.postDelayed({ if (!voice.speaking) { listen.muted = false; changed() } }, 400)
        })
        // A TTS engine that drops the utterance never calls back: don't stay deaf to the other side.
        if (r == Voice.Result.Spoken) main.postDelayed({ if (listen.muted && !voice.speaking) { listen.muted = false; changed() } }, 3_000L + text.length * 150L)
        if (r != Voice.Result.Spoken) {
            listen.muted = false
            listen.sayFailed(if (r == Voice.Result.NoVoice) Strings.L("This phone can't speak that language") else Strings.L("Couldn't read it aloud"))
        }
    }

    // MARK: Meeting end (on Android only "nobody spoke", since no app may see another's microphone)

    /// The meeting ends at `deadline` unless someone keeps it going: the live strip, the floating
    /// window and the notification show it.
    @Volatile var ending: MeetingEndWatch.Pending? = null; private set
    /// The last meeting ended by itself: home says "Meeting ended by itself" instead of nothing.
    @Volatile var autoEnded = false; private set
    private var endWatch: MeetingEndWatch? = null
    /// Debug (`endtimes <silence> <countdown>`): seconds instead of minutes, to test it.
    var endTimesOverride: Pair<Double, Double>? = null

    private fun now() = System.currentTimeMillis() / 1000.0

    private val endConfig: MeetingEndWatch.Config get() = MeetingEndWatch.Config(
        followApps = false,
        silence = MeetingEndWatch.Silence.of(settings.silenceEnd),
        silenceAfter = endTimesOverride?.first ?: (settings.silenceMinutes * 60),
        countdown = endTimesOverride?.second ?: 60.0,
    )

    private val endTick = object : Runnable {
        override fun run() {
            val w = endWatch ?: return
            if (!listen.listening) return
            w.config = endConfig
            val said = listen.sessionId?.let { store.lines(it).isNotEmpty() } ?: false
            val reason = w.tick(now(), emptyMap(), said)
            setEnding(w.pending)
            if (reason != null) { autoEnd(reason, w); return }
            // Every second while counting down (the seconds left show), else every 2 s.
            main.postDelayed(this, if (w.pending != null) 1000 else 2000)
        }
    }

    private fun watchEnd() {
        autoEnded = false
        endWatch = MeetingEndWatch(endConfig, now())
        main.removeCallbacks(endTick)
        main.postDelayed(endTick, 2000)
    }

    private fun setEnding(p: MeetingEndWatch.Pending?) {
        if (p == ending) { if (p != null) changed(); return }
        if (p != null) Log.d("meeting end: pending ${p.reason}, ends in ${(p.deadline - now()).toInt()} s")
        else if (ending != null) Log.d("meeting end: pending cleared")
        ending = p
        changed()
    }

    fun endingTitle(p: MeetingEndWatch.Pending): String = when (val r = p.reason) {
        is MeetingEndWatch.Reason.AppLeft -> Strings.LF("%@ hung up", r.name)
        else -> Strings.LF("No one has spoken for %lld min", maxOf(1, Math.round(endConfig.silenceAfter / 60).toInt()))
    }

    fun endingLeft(p: MeetingEndWatch.Pending) = maxOf(0, Math.round(p.deadline - now()).toInt())

    fun endingDetail(p: MeetingEndWatch.Pending) = Strings.LF("Ending in %lld s and writing up the notes", endingLeft(p))

    /// "Keep Recording" on the ending prompt.
    fun keepRecording() {
        endWatch?.keepGoing(now())
        setEnding(null)
        Log.d("meeting end: kept going")
    }

    /// Ends where the meeting really ended: a little after the last words. Never before a line
    /// that was kept (`lastSpeech` is when the newest line arrived).
    private fun autoEnd(reason: MeetingEndWatch.Reason, w: MeetingEndWatch) {
        if (reason == MeetingEndWatch.Reason.NobodySpoke) {
            // Nothing to keep or summarize: back to Start Listening, not "Meeting ended by itself".
            Log.d("meeting end: nobody spoke for ${w.config.silenceAfter.toInt()} s, stopped")
            stopListening()
            return
        }
        val at = java.time.Instant.ofEpochMilli(((w.lastSpeech + 5) * 1000).toLong())
        Log.d("meeting end: ended by itself ($reason), end time ${(now() - w.lastSpeech - 5).toInt()} s ago")
        stopListening(endedAt = at) { autoEnded = true; changed() }
    }

    /// The live listening screen, brought to the front.
    fun openLive() {
        startActivity(Intent(this, ListeningActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
    }

    fun stopListening(endedAt: java.time.Instant? = null, then: (() -> Unit)? = null) {
        voice.stop()
        autoEnded = false
        endWatch = null
        setEnding(null)
        val rec = recorder; recorder = null; listen.tap = null
        val recId = listen.sessionId
        val imported = importing; importing = null
        background.execute {
            listen.stop(endedAt)
            // The whole meeting read once more for names.
            recId?.let { namer.guess(it, force = true) }
            if (imported != null && recId != null) store.update(recId) { it.importing = null }
            // A meeting or an imported file is over: folder export writes it once its notes are ready.
            recId?.let { id -> main.post { folderExport.ended(id) } }
            rec?.finish { ok -> if (ok && recId != null && store.get(recId) != null) store.update(recId) { it.hasAudio = true } }
            main.post {
                starting = 0
                micSilenced = false
                stopService(Intent(this, ListenService::class.java))
                samplePlayer?.release(); samplePlayer = null
                changed()
                then?.invoke()
            }
        }
    }

    /// A WAV (16 kHz or any PCM16) heard as if it were playing: the sample meeting and `feed`.
    fun listenToFile(file: File?, play: Boolean, showLive: Boolean = !play) {
        if (listen.listening) return
        if (!ai.hasKey) { startProblem = noKeyText(); changed(); return }
        val source = if (file != null) PcmAudioSource(file) else PcmAudioSource({ assets.open("sample.wav").use { Wav.read(it) } })
        source.onEnded = { reason ->
            // A file that finished: give the last segment's reply a moment, then end the meeting.
            main.postDelayed({ if (listen.listening && listen.sourceKind == "file") stopListening() }, if (reason == null) 3000 else 0)
        }
        overlayClosed = false
        overlayThisMeeting = false
        overlay.collapsed = false
        listen.start(source, "file")
        startRecording()
        watchEnd()
        if (showLive) openLive()
        if (play) {
            try {
                val fd = assets.openFd("sample.wav")
                samplePlayer = MediaPlayer().apply {
                    setDataSource(fd.fileDescriptor, fd.startOffset, fd.length)
                    prepare(); start()
                }
            } catch (e: Exception) { Log.d("sample: play failed ${e.javaClass.simpleName}") }
        }
        changed()
    }

    /// The floating window shows while listening with another app in front (unless turned off
    /// or closed), and goes when listening ends: inside Dragonfly the screens show the same.
    fun updateOverlay() {
        val want = listen.listening && (settings.overlay || overlayThisMeeting) && canOverlay && resumed == 0 && !overlayClosed
        if (want) overlay.show() else if (!overlay.forced) overlay.hide()
    }

    fun setView(view: String) {
        settings.view = view; settings.save()
        overlay.rebuild()
        changed()
    }

    fun saveSettings() { settings.save(); SpeakerLabels.voices = settings.speakerVoices; changed() }

    // MARK: AI Service

    /// "Needs a %@ key to listen" with the current service named.
    fun noKeyText(): String = Strings.LF("Needs a %@ key to listen", ai.serviceName)

    /// Settings > AI Service: another service, with its own key file and models; checked again (`check`).
    fun setAiProvider(id: String, check: Boolean = true) {
        if (Providers.named(id).id != id || id == settings.aiProvider) return
        settings.aiProvider = id
        settings.save()
        Log.d("ai: provider $id")
        aiChanged(check)
    }

    /// A model chosen over the recommended one ("text", "hear", "voice", or "notes"; "" goes back to default).
    fun setAiModel(kind: String, model: String) {
        val s = settings
        val p = s.aiProvider
        if (kind == "notes") {
            // The custom service's notes model; empty: the translation model.
            if (model.isNotEmpty()) s.aiModels[Providers.NOTES_MODEL] = model else s.aiModels.remove(Providers.NOTES_MODEL)
        } else {
            val table = when (kind) { "text" -> s.aiModels; "hear" -> s.aiHearModels; "voice" -> s.aiVoiceModels; else -> return }
            if (model.isNotEmpty()) table[p] = model else table.remove(p)
        }
        s.save()
        aiChanged()
    }

    /// Notes > Same service / Another service (the custom service): off keeps the typed address.
    fun setNotesOwn(on: Boolean) {
        settings.aiCustomNotesOwn = on
        settings.save()
        aiChanged()
    }

    fun setNotesBase(raw: String) {
        settings.aiCustomNotesBase = raw.trim()
        settings.save()
        aiChanged()
    }

    /// Notes' own key (another service), sealed like the others; null removes it (back to the key above).
    fun setNotesKey(raw: String?): Boolean {
        val ok = if (raw == null) { ai.removeNotesKey(); true } else ai.setNotesKey(raw)
        if (ok) aiChanged()
        return ok
    }

    /// The service, its address, models or key changed: forget the old check and check again.
    fun aiChanged(check: Boolean = true) {
        // "Send audio and text only to your service" acts on the custom service only.
        translator.googleOff = settings.customOnly
        ai.keyChanged()
        if (check && ai.hasKey) background.execute { ai.check() }
        changed()
    }

    /// "Send audio and text only to your service": kept for every service, in effect for custom only.
    fun setCustomOnly(on: Boolean) {
        settings.aiCustomOnly = on
        settings.save()
        translator.googleOff = settings.customOnly
        Log.d("ai: custom only ${if (on) "on" else "off"}")
        changed()
    }

    /// Check again.
    fun recheck() { if (ai.hasKey && !ai.aiCheck.running) background.execute { ai.check() } }

    /// One tap on "Use recommended" ("text" or "hear"): prefers a recommended model present in the
    /// live catalog, then runs a fresh check. Never done without that tap.
    fun useRecommended(kind: String) {
        val step = if (kind == "hear") AICheck.StepID.Hear else AICheck.StepID.Text
        val rec = ai.recommended(step) ?: return
        val p = ai.provider
        val defaultId = (if (kind == "hear") p.hearModels else p.textModels).firstOrNull()?.id
        Log.d("ai: recommended $kind model chosen")
        setAiModel(kind, if (rec == defaultId) "" else rec)
    }

    /// A key pasted for one service that belongs to another: switch, save it there, and check.
    fun switchService(id: String, key: String) {
        settings.aiProvider = id
        settings.save()
        translator.googleOff = settings.customOnly
        Log.d("ai: provider $id (the key's own)")
        if (!this.key.save(key)) return
        aiChanged()
    }

    /// Any change of route (Wi-Fi back, a VPN or proxy turned on) waits 3 s for the network to
    /// settle, then the client looks again if the service was unreachable. No timer: nothing is
    /// checked while the network stays the same.
    private fun watchNetwork() {
        val cm = getSystemService(android.net.ConnectivityManager::class.java) ?: return
        val recheck = Runnable { background.execute { ai.networkChanged() } }
        fun later() { main.removeCallbacks(recheck); main.postDelayed(recheck, 3000) }
        try {
            cm.registerDefaultNetworkCallback(object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) = later()
                override fun onLinkPropertiesChanged(network: android.net.Network, lp: android.net.LinkProperties) = later()
            })
        } catch (e: Exception) { Log.d("ai: no network callback ${e.javaClass.simpleName}") }
    }

    /// Save meeting audio: what is heard goes to system.m4a as it comes.
    private fun startRecording() {
        val id = listen.sessionId ?: return
        if (!settings.recordAudio) return
        val rec = Recorder(store.audioFile(id))
        recorder = rec
        listen.tap = { rec.write(it) }
    }

    // MARK: Import a recording or video

    /// From Home's Import button or another app's Share to Dragonfly: the file is transcribed as a
    /// meeting in the foreground service, so it continues in the background.
    fun importFile(context: Context, uri: android.net.Uri) {
        if (listen.listening) { startProblem = Strings.L("Can't import while listening. End this meeting first."); changed(); return }
        if (!ai.hasKey) { context.startActivity(Intent(context, OnboardingActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); return }
        startProblem = null
        try { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) {}
        val intent = Intent(context, ListenService::class.java).putExtra("kind", "import").setData(uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startForegroundService(intent)
    }

    /// Called by ListenService once it is in the foreground.
    fun beginImport(uri: android.net.Uri) {
        if (listen.listening) return
        val name = FileSource.name(this, uri)
        val source = FileSource(this, uri)
        source.onEnded = { reason ->
            if (reason != null) main.post { startProblem = Strings.L("Couldn't read any sound from this file"); changed() }
            // A file that finished: give the last segments' replies a moment, then end the meeting.
            // The record lasts as long as the file, not as long as transcribing it took.
            main.postDelayed({
                if (!listen.listening || importing !== source) return@postDelayed
                val start = listen.sessionId?.let { store.get(it) }?.startedAt
                stopListening(endedAt = start?.plusMillis((source.done * 1000).toLong()))
            }, if (reason == null) 3000 else 0)
        }
        overlayClosed = true
        importing = source
        listen.start(source, "file")
        listen.sessionId?.let { id -> store.update(id) { it.sourceFile = name; it.importing = true } }
        startRecording()
        Log.d("import: started")
        changed()
        // Progress for the screens and the notification, a few times a second.
        val tick = object : Runnable {
            override fun run() { if (importing === source) { changed(); main.postDelayed(this, 500) } }
        }
        main.postDelayed(tick, 500)
    }

    /// The system language, or this app's own in Settings > App languages (Android 13+), changed:
    /// the screens are recreated, and they read the new table.
    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        if (settings.uiLanguage == "system") { loadStrings(); changed() }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        store.flush()
    }

    companion object {
        lateinit var shared: DragonflyApp
    }
}

val Context.dragonfly: DragonflyApp get() = applicationContext as DragonflyApp
