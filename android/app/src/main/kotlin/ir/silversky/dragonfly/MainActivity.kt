package ir.silversky.dragonfly

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import dragonfly.Languages
import dragonfly.Session
import dragonfly.SessionStore
import dragonfly.Strings.L
import dragonfly.Strings.LF
import dragonfly.UpdateChecker
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/// Home is Meetings (as on iOS): the large title, the card that starts listening (what the phone
/// plays, or In-person) or shows the meeting going on, then the meetings by day. Meetings / Settings and
/// search float at the bottom;  is the round button by the title.
class MainActivity : Activity() {
    private lateinit var ui: Ui
    private lateinit var top: FrameLayout
    private lateinit var recent: FrameLayout
    private var shownTop: String? = null
    private var shownRecent: String? = null
    private var clockText: TextView? = null
    private var unobserve: (() -> Unit)? = null
    private val tick = object : Runnable {
        override fun run() { clockText?.text = NotesViews.status(dragonfly); renderTop(); dragonfly.main.postDelayed(this, 1000) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ui = Ui(this)
        if (!dragonfly.settings.onboarded) startActivity(Intent(this, OnboardingActivity::class.java))
        startFromTile = intent?.getStringExtra("start")
        top = FrameLayout(this); recent = FrameLayout(this)
        val body = ui.stack(8, top, recent).apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), ui.dp(24)) }
        builtTitle = L("Meetings")
        setContentView(ui.screen(this, builtTitle, back = false, ground = Palette.ground, body = body, bottom = ui.nav(this, "records"),
            actions = listOf(ui.roundButton(R.drawable.i_import, L("Import a recording or video")) { startActivity(Intent(this, ImportActivity::class.java)) })))
    }

    private var builtTitle = ""
    /// The Quick Settings tile's , held back by a known AI service failure: say why here.
    private var startFromTile: String? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        startFromTile = intent.getStringExtra("start")
    }

    override fun onResume() {
        super.onResume()
        // The nav brings this screen back to the front rather than making a new one, so a language
        // changed in Settings meanwhile would leave the title and nav in the old one.
        if (L("Meetings") != builtTitle) { recreate(); return }
        unobserve = dragonfly.observe(::render)
        shownTop = null; shownRecent = null
        render()
        dragonfly.updates.checkIfDue(UpdateChecker.STALE)
        dragonfly.main.postDelayed(tick, 1000)
        startFromTile?.let { kind -> startFromTile = null; AiCheckViews.start(this, kind) }
    }

    override fun onPause() {
        super.onPause()
        unobserve?.invoke(); unobserve = null
        dragonfly.main.removeCallbacks(tick)
    }

    private fun render() { renderTop(); renderRecent() }

    private val micDenied get() = checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED

    private fun renderTop() {
        val app = dragonfly
        val file = app.importing
        val key = listOf(NotesViews.liveKey(app), app.autoEnded, app.settings.source, app.settings.target, app.canOverlay, app.settings.overlay, micDenied, app.listen.spoken,
                         app.startProblem, file?.done?.toInt(), app.updates.available?.version, AiCheckViews.cardWords(app)).joinToString("|")
        if (key == shownTop) return
        shownTop = key
        top.removeAllViews()
        val column = ui.stack(12)
        column.addView(when {
            file != null -> importCard(file)
            app.listen.listening -> liveCard()
            else -> startCard()
        })
        if (app.settings.overlay && !app.canOverlay && file == null) column.addView(tipCard())
        // The AI service needs the user (a phone has no tray): where the update card goes.
        if (file == null && !app.listen.listening) AiCheckViews.card(this, ui)?.let { column.addView(it) }
        // A new version, under the start card; never while a meeting or a file is going on.
        app.updates.available?.takeIf { file == null && !app.listen.listening }?.let { column.addView(updateCard(it)) }
        top.addView(column)
    }

    /// A meeting is going on: where it is and a way back to it.
    private fun liveCard(): LinearLayout {
        val app = dragonfly
        val status = ui.text(NotesViews.status(app), 15f, Palette.link, bold = true)
        clockText = status
        val card = ui.card(ui.row(8, ui.dot(Palette.accent), status), gap = 12)
        card.addView(ui.helper(NotesViews.sourceLine(app)), ui.lp(top = 4))
        NotesViews.currentLines(app).lastOrNull()?.let { l -> card.addView(ui.text(l.dst?.takeIf { it.isNotEmpty() && it != l.src } ?: l.shown, 18f, Palette.ink, bold = true, lines = 3).apply { leading(1.4f) }, ui.lp(top = 12)) }
        card.addView(ui.button(L("Back to listening"), "primary", R.drawable.i_waves) { app.openLive() }, ui.lp(top = 16))
        return card
    }

    /// A file being transcribed: its name and how far it is.
    private fun importCard(file: FileSource): LinearLayout {
        clockText = null
        val app = dragonfly
        val name = app.listen.sessionId?.let { app.store.get(it) }?.sourceFile ?: ""
        val card = ui.card(gap = 10)
        card.addView(ui.row(8, ui.dot(Palette.accent), ui.text(L("Transcribing"), 15f, Palette.link, bold = true), ui.text(name, 15f, Palette.ink, lines = 1).apply { layoutParams = ui.weight() }))
        card.addView(NotesViews.progress(ui, file), ui.lp(top = 6))
        card.addView(ui.button(L("View progress"), "quiet") { startActivity(Intent(this, ImportActivity::class.java)) }, ui.lp(top = 10))
        return card
    }

    private fun startCard(): LinearLayout {
        val app = dragonfly
        val pb = app.settings.source != "mic"
        clockText = null
        val card = ui.card(gap = 16)
        // The last meeting ended by itself (as the Mac's menu says , not ).
        if (app.autoEnded) card.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.dot(Palette.outline, 8))
            addView(ui.text(L("Meeting ended by itself"), 15f, Palette.ink, bold = true), ui.weight().apply { leftMargin = ui.dp(10) })
            app.listen.sessionId?.takeIf { app.store.get(it) != null }?.let { id ->
                addView(ui.textButton(L("View notes")) { startActivity(Intent(this@MainActivity, RecordActivity::class.java).putExtra("id", id)) })
            }
        }, ui.lp(top = 0).apply { bottomMargin = ui.dp(12) })
        card.addView(ui.segmented(listOf("playback" to L("Phone audio"), "mic" to L("In person")), app.settings.source) {
            app.settings.source = it; app.saveSettings(); shownTop = null; renderTop()
        })
        val desc = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.logo(44))
            addView(ui.stack(2,
                ui.text(if (pb) L("Videos, streams, and online classes") else L("Hear people around you with the mic"), 17f, Palette.ink, bold = true),
                ui.helper(if (pb) L("Call and meeting apps block audio capture. Use In person instead.") else L("In-person meetings; anyone online, put the meeting app on speaker"))), ui.weight().apply { leftMargin = ui.dp(12) })
        }
        card.addView(desc, ui.lp(top = 16))
        // The language pair: what is heard (found by itself) → what subtitles read in.
        val lang = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = ui.dp(44)
            setPadding(ui.dp(16), 0, ui.dp(12), 0)
            addView(ui.text(L("Auto-detect"), 15f, Palette.secondary))
            addView(ui.icon(R.drawable.i_arrow_right, 16, Palette.secondary), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { leftMargin = ui.dp(8); rightMargin = ui.dp(8) })
            addView(ui.text(NotesViews.languageName(app.settings.targetCode), 15f, Palette.ink, medium = true))
            addView(ui.icon(R.drawable.i_chevron_down, 18, Palette.tertiary), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { leftMargin = ui.dp(6) })
            contentDescription = L("Translate to") + " " + NotesViews.languageName(app.settings.targetCode)
            ui.tappable(this, 22, ui.rounded(Palette.ground, 22)) { chooseTarget() }
        }
        card.addView(lang, ui.lp(top = 16))
        app.startProblem?.let { card.addView(ui.text(it, 14f, Palette.link).apply { accessibilityLiveRegion = 1 }, ui.lp(top = 16)) }
        if (micDenied && app.startProblem != null)
            card.addView(ui.textButton(L("Allow microphone in system settings")) {
                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
            }.apply { gravity = Gravity.START or Gravity.CENTER_VERTICAL; setPadding(ui.dp(4), 0, ui.dp(4), 0) }, ui.lp(top = 4, width = -2))
        card.addView(ui.button(L("Start listening"), "primary", R.drawable.i_waves) { app.startListening(this, app.settings.source) }, ui.lp(top = 16))
        return card
    }

    private fun tipCard() = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        background = ui.rounded(Palette.card, 22)
        setPadding(ui.dp(16), ui.dp(12), ui.dp(8), ui.dp(12))
        addView(ui.tile(R.drawable.i_pip, 40, Palette.accentPale, Palette.link).apply { background = ui.rounded(Palette.accentPale, 20) })
        addView(ui.stack(2, ui.text(L("See subtitles right over videos"), 15f, Palette.ink, medium = true), ui.helper(L("Allow “Display over other apps”"))),
                ui.weight().apply { leftMargin = ui.dp(12) })
        addView(ui.textButton(L("Turn On")) { OverlayGuideActivity.open(this@MainActivity, direct = true) })
    }

    /// : Update downloads the APK in the browser, the words open the release notes.
    private fun updateCard(u: UpdateChecker.Update) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        background = ui.rounded(Palette.card, 22)
        setPadding(ui.dp(16), ui.dp(12), ui.dp(8), ui.dp(12))
        addView(ui.tile(R.drawable.i_update, 40, Palette.accentPale, Palette.link).apply { background = ui.rounded(Palette.accentPale, 20) })
        // The words open the release notes (a bigger target than the grey line alone).
        val texts = ui.stack(2, ui.text(LF("Version %@ is available", u.version), 15f, Palette.ink, medium = true), ui.helper(L("Release Notes"))).apply {
            setPadding(ui.dp(6), ui.dp(4), ui.dp(6), ui.dp(4))
            contentDescription = LF("Version %@ is available", u.version) + "" + L("Release Notes")
            ui.tappable(this, 12) { dragonfly.updates.openNotes() }
        }
        addView(texts, ui.weight().apply { leftMargin = ui.dp(6) })
        addView(ui.textButton(L("Update")) { dragonfly.updates.download() })
    }

    /// The meetings, newest first, under  /  / the date (the last 60; search finds the rest).
    private fun renderRecent() {
        val app = dragonfly
        val sessions = app.store.all().take(60)
        val liveId = if (app.listen.listening) app.listen.sessionId else null
        val key = sessions.joinToString { "${it.id}:${SessionStore.displayTitle(it)}:${it.lines.size}:${it.endedAt}:${it.notes?.todos?.size}" } + liveId + app.store.loaded
        if (key == shownRecent) return
        shownRecent = key
        recent.removeAllViews()
        val column = ui.stack(0)
        if (sessions.isEmpty() && !app.store.loaded) column.addView(android.widget.ProgressBar(this).apply { isIndeterminate = true; contentDescription = L("Loading…") }, ui.lp(top = 16, width = ui.dp(32), height = ui.dp(32)))
        else if (sessions.isEmpty()) column.addView(ui.helper(L("No meeting records yet")).apply { setPadding(ui.dp(16), ui.dp(20), 0, 0) })
        val days = LinkedHashMap<String, MutableList<Session>>()
        for (s in sessions) days.getOrPut(day(s.startedAt)) { mutableListOf() }.add(s)
        for ((d, items) in days) {
            column.addView(ui.sectionLabel(d))
            column.addView(ui.group(items.map { recordRow(this, ui, it, it.id == liveId) }))
        }
        recent.addView(column)
    }

    private fun chooseTarget() {
        val app = dragonfly
        val options = listOf("system" to L("Follow system")) + Languages.targets.map { it.code to it.name }
        ui.choose(this, L("Translate to"), options, app.settings.target) { app.settings.target = it; app.saveSettings(); shownTop = null; renderTop() }
    }

    companion object {
        /// " 20:54" / " 09:02" / "111 15:30".
        fun day(at: Instant): String {
            val local = at.atZone(ZoneId.systemDefault())
            val d = local.toLocalDate()
            val today = LocalDate.now()
            val label = when (d) {
                today -> L("Today")
                today.minusDays(1) -> L("Yesterday")
                else -> DateTimeFormatter.ofPattern(L("MMM d"), dragonfly.Strings.locale).format(local)
            }
            return label
        }

        fun time(at: Instant): String = DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneId.systemDefault()).format(at)

        /// The meeting's name without its date (lists and rename show the date apart).
        fun name(s: Session): String =
            if (s.renamed ?: (!s.title.startsWith("Meeting ") && !s.title.startsWith("\u4f1a\u8bae "))) s.title else s.notes?.title?.takeIf { it.isNotEmpty() } ?: SessionStore.displayTitle(s)

        /// One meeting in a list: title (and Listening), when, how long, how many lines, to-dos.
        /// `query`: found by Meetings's search, the record opens at the lines found (#33).
        fun recordRow(activity: Activity, ui: Ui, s: Session, live: Boolean, query: String = ""): LinearLayout {
            // The line under it says when: the title is just the meeting's name.
            val title = name(s)
            val titleView = LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                if (live) addView(ui.badge(if (activity.dragonfly.importing != null) L("Transcribing") else L("Listening"), dot = true), LinearLayout.LayoutParams(-2, -2).apply { rightMargin = ui.dp(8) })
                addView(ui.text(title, 16f, Palette.ink, bold = true, lines = 1), ui.weight())
            }
            // Under a day's heading: the time, how long, how many lines, and where it came from.
            val from = s.sourceFile?.let { L("Import") }
            val meta = if (live) "${time(s.startedAt)} · ${Languages.clock(s.durationSeconds)}"
                       else listOfNotNull("${time(s.startedAt)}", Languages.clock(s.durationSeconds), LF("%lld lines", s.lines.size), from).joinToString(" · ")
            val todos = s.notes?.todos?.size ?: 0
            val trailing = if (todos > 0) ui.badge(LF("To-dos: %@", todos), Palette.body, Palette.ground) else null
            return ui.listRow(title, meta, trailing = trailing, titleView = titleView) {
                activity.startActivity(Intent(activity, if (live) ListeningActivity::class.java else RecordActivity::class.java).putExtra("id", s.id)
                    .apply { if (query.isNotEmpty() && !live) putExtra("query", query) })
            }
        }
    }
}
