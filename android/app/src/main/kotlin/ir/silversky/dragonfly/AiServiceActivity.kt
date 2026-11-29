package ir.silversky.dragonfly

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import dragonfly.AICheck
import dragonfly.AIConfig
import dragonfly.AIKey
import dragonfly.Model
import dragonfly.Provider
import dragonfly.Providers
import dragonfly.Strings
import dragonfly.Strings.L
import dragonfly.Strings.LF

/// Settings > AI Service: which service, its key and how the check went, what works with it, and
/// the models, each a row that opens its choices. The recommended ones are already chosen, so most
/// people never open those.
class AiServiceActivity : Activity() {
    private lateinit var ui: Ui
    private lateinit var page: LinearLayout
    private var unobserve: (() -> Unit)? = null
    private var shown: String? = null
    /// A custom service's rows that are open (translation & notes, listening, interpreting voice);
    /// null until the page first decides.
    private var open: MutableSet<String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ui = Ui(this)
        page = ui.stack(0).apply { setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(24)) }
        setContentView(ui.screen(this, L("AI Service"), back = true, ground = Palette.ground, body = page))
    }

    override fun onResume() { super.onResume(); unobserve = dragonfly.observe(::build); shown = null; build() }
    override fun onPause() { super.onPause(); unobserve?.invoke(); unobserve = null }

    private fun value(text: String) = ui.text(text, 15f, Palette.secondary, lines = 1)

    private fun build() {
        val app = dragonfly
        val ai = app.ai
        val c = ai.config()
        val p = c.provider
        val key = listOf(ai.keyState, ai.currentKey()?.takeLast(4), ai.aiCheck.summary, ai.aiCheck.at?.let { it / 60_000 }, ai.lastVoice?.first,
                         ai.textCatalog.size, ai.hearCatalog.size, ai.notesCatalog.size, ai.notesHasOwnKey,
                         app.settings.toJson(), Strings.language, open).joinToString("|")
        if (key == shown) return
        shown = key
        page.removeAllViews()
        val name = name(p)
        if (p.id == "custom") { customPage(app, c); return }

        // The service and its key (or local mode note for offline).
        page.addView(ui.sectionLabel(L("Service")))
        val rows = mutableListOf<View>(choiceRow(L("Service"), Providers.ALL.map { it.id to label(it) }, p.id) { app.setAiProvider(it) })
        val k = ai.currentKey()
        val isOffline = p.id == "offline"
        if (isOffline) {
            rows.add(ui.listRow(L("No API key required (runs locally)"), status(app), leading = ui.icon(R.drawable.i_lock, 22, Palette.body), chevron = false))
        } else {
            val title = if (k == null) L("No API key yet") else AIKey.masked(k)
            val trailing = if (!k.isNullOrEmpty()) ui.text(L("Change"), 15f, Palette.link, bold = true, lines = 1) else null
            rows.add(ui.listRow(title, status(app), leading = ui.icon(R.drawable.i_lock, 22, Palette.body), trailing = trailing, chevron = k == null) {
                editKey(this, ui)
            })
            if (k == null && p.site != null) rows.add(ui.listRow(LF("Open %@", name), null, trailing = ui.icon(R.drawable.i_external, 18, Palette.link), chevron = false) {
                try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(p.site))) } catch (_: Exception) {}
            })
        }
        // Where it broke and the one thing that fixes it; all passed folds into the key's line.
        val check = ai.aiCheck
        if (k != null && AiCheckViews.showSteps(check)) rows.add(AiCheckViews.steps(this, ui, recheck = false) { editKey(this, ui) })
        check.balanceLine(name)?.let { low ->
            // Wraps: English runs two lines.
            rows.add(LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = ui.dp(56)
                setPadding(ui.dp(16), ui.dp(8), ui.dp(8), ui.dp(8))
                setBackgroundColor(AiCheckViews.warnPale)
                addView(ui.text(low, 15f, AiCheckViews.warn), ui.weight())
                addView(ui.textButton(L("Add credits")) { AiCheckViews.open(this@AiServiceActivity, AiCheckViews.topUp(p)) })
            })
        }
        if (k != null) rows.add(ui.listRow(if (check.running) L("Checking…") else L("Check again"), null,
            leading = ui.icon(R.drawable.i_restore, 22, if (check.running) Palette.tertiary else Palette.body), chevron = false,
            onClick = if (check.running) null else ({ app.recheck() })))
        page.addView(ui.group(rows))
        if (isOffline) {
            page.addView(ui.helper(L("Runs locally on this device or local network (127.0.0.1:18421).")).apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), 0) })
        } else {
            val host = ai.serviceHost.ifEmpty { c.base?.let { Uri.parse(it).host } ?: L("the URL you entered") }
            page.addView(ui.helper(LF("Encrypted on this phone, sent only to %1$@ (%2$@)", name, host)).apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), 0) })
        }

        page.addView(ui.sectionLabel(L("What works now")))
        page.addView(ui.group(usesRows(app, c, name)))

        page.addView(ui.sectionLabel(L("Choose models yourself")))
        page.addView(ui.group(modelRows(app, c)))
        val foot = if (isOffline) L("Runs on your own machine, with no usage charges. ") + LF("While listening, the audio is sent to %@.", name)
            else L("Billed by the models you choose. ") + LF("While listening, the audio is sent to %@.", name)
        page.addView(ui.helper(foot).apply { setPadding(ui.dp(16), ui.dp(12), ui.dp(16), 0) })
    }

    /// What works now: what each part of the app uses with this service.
    private fun usesRows(app: DragonflyApp, c: AIConfig, name: String): List<View> {
        val ai = app.ai
        // Only what the last result supports: when the service can't be reached (or the key
        // fails) nothing says "Uses ..."; a deaf hear model greys only what hears.
        val reason = ai.aiCheck.failure?.reason
        val down = ai.hasKey && reason in listOf(
            AICheck.Reason.Unreachable, AICheck.Reason.Blocked, AICheck.Reason.BadAddress,
            AICheck.Reason.InvalidKey, AICheck.Reason.ApiDisabled, AICheck.Reason.MgmtKey, AICheck.Reason.NoCredit,
        )
        val on = ai.usable && !down
        val uses = LF("Uses %@", name)
        val needKey = Triple(L("Needs key"), 0, L("Available once a key is set"))
        val off = Triple(L("Unavailable"), 0, when (reason) {
            AICheck.Reason.Unreachable, AICheck.Reason.Blocked -> LF("Available once %@ is reachable", name)
            else -> L("Available with a working key")
        })
        val notReady = if (down) off else needKey
        val deaf = Triple(L("Not yet"), 0, LF("%@ can't hear audio.", short(c.hearModel)))
        val hear = when {
            !on -> notReady
            ai.hears == false -> deaf
            else -> Triple(uses, 1, short(c.hearModel))
        }
        val notes = when {
            !on -> notReady
            reason == AICheck.Reason.NoModel -> Triple(L("Unavailable"), 0, L("Available with another model"))
            reason == AICheck.Reason.NoJSON -> Triple(L("Unavailable"), 0, L("This service doesn't support JSON"))
            ai.aiCheck.busy -> Triple(L("Busy"), 2, L("Retries automatically; notes may be a little late"))
            else -> Triple(uses, 1, L("Updated every 45 s during a meeting"))
        }
        val voice = cloudVoice(app)
        val say = when {
            !on -> notReady
            ai.hears == false -> deaf
            voice != null && ai.lastVoice?.first == false -> Triple(uses, 1, L("Silent last time; the phone's voice spoke instead"))
            voice != null && ai.lastVoice?.first == true -> Triple(uses, 1, LF("Read to them in %@'s voice", voice) + " · " + L("Worked last time it interpreted"))
            else -> Triple(uses, 1, if (voice != null) LF("Read to them in %@'s voice", voice) else L("Read to them in the phone's voice"))
        }
        // Fix misheard words: a text request per finished line, switched in Word list.
        val fix = when {
            !on -> notReady
            !app.settings.fixMisheard -> Triple(L("Off"), 0, L("Turn on in Word list"))
            else -> Triple(uses, 1, L("Sent with the translation, barely any extra cost"))
        }
        val rows = listOf(L("Listening") to hear, L("Live notes") to notes, L("Fix misheard words") to fix, L("Me · In person") to say)
        return rows.map { (title, u) ->
            val (tag, style, note) = u
            val (fg, bg) = when (style) { 1 -> Palette.ink to Palette.selected; 2 -> AiCheckViews.warn to AiCheckViews.warnPale; else -> Palette.secondary to Palette.ground }
            ui.listRow(title, note, trailing = ui.badge(tag, fg = fg, bg = bg), chevron = false)
        }
    }

    /// Choose models yourself: the hear, text and voice models.
    private fun modelRows(app: DragonflyApp, c: AIConfig): List<View> {
        val p = c.provider
        val rows = mutableListOf(
            modelRow(L("Listening model"), L("Used for Listen and for Speak"), p.hearModels, app.ai.hearCatalog, c.hearModel) { app.setAiModel("hear", it) },
            modelRow(L("Text model"), L("Notes and sentence translation"), p.textModels, app.ai.textCatalog, c.textModel) { app.setAiModel("text", it) },
        )
        if (p.hasVoices) rows.add(modelRow(L("Voice model"), L("Reads to them in person"), p.voiceModels, emptyList(), c.voiceModel ?: "") { app.setAiModel("voice", it) })
        return rows
    }

    // MARK: Own service

    /// Custom OpenAI-compatible service: one row per use, each at its own address if need be (a
    /// text model, an audio model and a speech model often run as separate servers), each opening
    /// to its fields and saying whether it works and how fast.
    private fun customPage(app: DragonflyApp, c: AIConfig) {
        val ai = app.ai
        val check = ai.aiCheck
        // A service that isn't set up yet, or doesn't work, opens where it needs filling in.
        val opened = open ?: mutableSetOf<String>().also {
            if (check.failure?.step == AICheck.StepID.Hear) it.add("hear") else if (!check.passed || check.slow) it.add("text")
            open = it
        }
        page.addView(ui.sectionLabel(L("Service")))
        page.addView(ui.group(listOf(choiceRow(L("Service"), Providers.ALL.map { it.id to label(it) }, c.provider.id) { app.setAiProvider(it) })))
        page.addView(ui.helper(L("Each can use a different machine; services on this phone or your local network can use http.")).apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), 0) })
        page.addView(ui.sectionLabel(L("By use")))
        val rows = mutableListOf<View>()
        textSection(app, c, opened, rows)
        hearSection(app, c, opened, rows)
        voiceSection(app, c, opened, rows)
        page.addView(ui.group(rows))
        page.addView(ui.group(listOf(onlyRow(app))).apply {
            layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = ui.dp(16) }
        })
        val host = c.base?.let { Uri.parse(it).host } ?: L("the URL you entered")
        page.addView(ui.helper(LF("Encrypted on this phone, sent only to %@", keyHosts(app, c))).apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), 0) })
        val nearby = c.base?.let(Providers::isNearby) ?: false
        val foot = (if (nearby) L("Runs on your own machine, with no usage charges. ") else L("Charges are set by this service. ")) +
            if (app.settings.aiCustomOnly) LF("Meeting audio and text go only to %@, never through Google or other outside services.", customHosts(c))
            else LF("While listening, the audio is sent to %@.", ai.hearHost.ifEmpty { host })
        page.addView(ui.helper(foot).apply { setPadding(ui.dp(16), ui.dp(12), ui.dp(16), 0) })
    }

    /// Send audio and text only to your service: Google is never asked.
    private fun onlyRow(app: DragonflyApp): View {
        val on = app.settings.aiCustomOnly
        val check = app.ai.aiCheck
        val failure = check.failure
        val down = on && app.ai.hasKey && !check.running && failure != null && failure.reason != AICheck.Reason.Busy
        val detail = if (down) L("Unreachable: new subtitles show the original only for now") else L("No Google Translate; translation appears after each sentence ends")
        return ui.switchRow(L("Send audio and text only to your service"), detail, on) { app.setCustomOnly(it) }
    }

    /// Where the custom service's audio and text go: one host when every use shares it.
    private fun customHosts(c: AIConfig): String =
        hostsLine(listOfNotNull(c.base, c.forNotes.base?.takeIf { c.notesApart }, c.hearBase, c.voiceBase?.takeIf { c.hasVoices }))

    /// Where the custom service's key is sent: every use's address, notes' only while shared.
    private fun keyHosts(app: DragonflyApp, c: AIConfig): String =
        hostsLine(listOfNotNull(c.base, c.forNotes.base?.takeIf { c.notesApart && !app.ai.notesHasOwnKey }, c.hearBase,
                                c.voiceBase?.takeIf { c.hasVoices }))

    /// One host, "a and b", or "the URL you entered" for more.
    private fun hostsLine(bases: List<String>): String {
        val hosts = bases.mapNotNull { Uri.parse(it).host }.distinct()
        return when (hosts.size) {
            1 -> hosts[0]
            2 -> LF("%@ and %@", hosts[0], hosts[1])
            else -> L("the URL you entered")
        }
    }

    /// A row that opens to its fields: a state dot, the use, what it runs on, and how it's doing.
    private fun useRow(id: String, open: MutableSet<String>, title: String, detail: String, dot: Int, trailing: String?,
                       trailingColor: Int = Palette.tertiary): View {
        val row = ui.listRow(title, detail, leading = ui.dot(dot), trailing = trailing?.let { ui.text(it, 13f, trailingColor, lines = 1).apply { fontFeatureSettings = "tnum" } }) {
            if (!open.remove(id)) open.add(id)
            build()
        }
        row.getChildAt(row.childCount - 1).rotation = if (id in open) 90f else 0f
        return row
    }

    /// The fields under an open row, indented under its title.
    private fun panel(vararg views: View?) = ui.stack(0).apply {
        setPadding(ui.dp(18), 0, 0, ui.dp(8))
        views.filterNotNull().forEach { addView(it) }
    }

    private fun note(text: String, color: Int) = ui.text(text, 13f, color).apply { setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(8)) }

    private fun badAddress(raw: String) =
        if (raw.isNotBlank() && Providers.customBase(raw) == null) note(L("The address must use https; services on this phone or your local network can use http."), Palette.link) else null

    /// An address as the row shows it: host and port ("192.168.1.20:8000").
    private fun where(raw: String): String {
        val u = Uri.parse(Providers.customBase(raw) ?: return raw)
        return (u.host ?: raw) + if (u.port > 0) ":${u.port}" else ""
    }

    private val grey = android.graphics.Color.parseColor("#C4C7CE")

    /// "192.168.1.20 · qwen-mt-turbo", then the notes' model, or their own server after a bar.
    private fun textDetail(c: AIConfig, host: String): String {
        if (host.isEmpty() || c.textModel.isEmpty()) return L("Add an address and a model")
        val line = "$host · ${short(c.textModel)}"
        if (!c.notesApart) return line
        val n = c.forNotes
        val notesHost = n.base?.let { Uri.parse(it).host }
        if (notesHost != null && n.base != c.base) return "$line | $notesHost · ${short(n.textModel)}"
        return if (n.textModel == c.textModel) line else "$line · ${short(n.textModel)}"
    }

    /// Translation and notes: translation's address, key and model, then notes on the same service
    /// (another model at most) or another one with its own address and key.
    private fun textSection(app: DragonflyApp, c: AIConfig, open: MutableSet<String>, rows: MutableList<View>) {
        val ai = app.ai
        val s = app.settings
        val check = ai.aiCheck
        val host = c.base?.let { Uri.parse(it).host }.orEmpty()
        val secs = check.translate?.let { "%.1f".format(Strings.locale, it.seconds) }
        // The hear model's own failure shows on its row: the text model may be fine.
        val failed = check.textFailure != null
        // Translation works but the notes' own model or server doesn't.
        val notesDown = !failed && check.notesFailed
        val trailing = when {
            check.running -> L("Checking…")
            failed && ai.hasKey -> status(app)
            notesDown -> L("Can't write notes")
            else -> secs?.let { LF("%@ s a sentence", it) }
        }
        val dot = when {
            !ai.hasKey -> grey
            check.running -> Palette.accent
            failed -> Palette.link
            check.slow || check.busy || check.notesFailed -> AiCheckViews.warn
            check.at != null && check[AICheck.StepID.Text] is AICheck.State.Ok -> AiCheckViews.ok
            else -> grey
        }
        rows.add(useRow("text", open, L("Translation and notes"), textDetail(c, host), dot, trailing,
            if (failed || notesDown) Palette.link else if (check.slow) AiCheckViews.warn else Palette.tertiary))
        if ("text" !in open) return
        val k = ai.currentKey()
        val keyLine = when {
            k == null -> L("No API key yet")
            k.isEmpty() -> L("Optional on this phone or your local network")
            else -> AIKey.masked(k)
        }
        val model = modelPicker(L("Model"), s.aiModels["custom"].orEmpty(), L("e.g. qwen3:14b"), null, host,
                                { ai.textCatalog }, { ai.fetchCatalog() }) { app.setAiModel("text", it) }
        val steps = k != null && (check.running || failed || (check.at != null && check.failure == null && !check.passed))
        val apart = c.notesApart && check.passed && check.translate != null
        val facts = if (!steps && !apart && check.at != null && check[AICheck.StepID.Text] is AICheck.State.Ok)
            listOfNotNull(L("Can write notes"), check.translate?.let { if (it.thinks) L("Thinks first") else L("Doesn't think") }).joinToString(" · ") else null
        val views = mutableListOf<View?>(
            groupTitle(L("Translation")),
            fieldRow(L("URL"), s.aiCustomBase, "http://192.168.1.20:8000/v1", null, shown = ::where) { s.aiCustomBase = it; s.save(); app.aiChanged() },
            badAddress(s.aiCustomBase),
            ui.listRow(L("API key"), keyLine, trailing = if (!k.isNullOrEmpty()) ui.text(L("Change"), 15f, Palette.link, bold = true, lines = 1) else null) { editKey(this, ui) },
            model,
            ui.divider().apply { layoutParams = LinearLayout.LayoutParams(-1, 1).apply { topMargin = ui.dp(4); bottomMargin = ui.dp(4); leftMargin = ui.dp(16) } },
        )
        views.addAll(notesGroup(app, c, host))
        views.addAll(listOf(
            ui.listRow(if (check.running) L("Checking…") else L("Check again"), null,
                leading = ui.icon(R.drawable.i_restore, 22, if (check.running) Palette.tertiary else Palette.body), chevron = false,
                onClick = if (check.running || k == null) null else ({ app.recheck() })),
            check.slowLine(app.translator.googleOff)?.let { note(it, AiCheckViews.warn) },
            if (steps) AiCheckViews.steps(this, ui, recheck = false) { editKey(this, ui) } else null,
            facts?.let { note(it, Palette.tertiary) },
            if (apart && !steps) checkRows(c, check) else null,
        ))
        rows.add(panel(*views.toTypedArray()))
    }

    private fun groupTitle(text: String) = ui.text(text, 13f, Palette.ink, bold = true, lines = 1).apply {
        setPadding(ui.dp(16), ui.dp(12), ui.dp(16), ui.dp(2))
        isAccessibilityHeading = true
    }

    /// Notes: the same service as translation (another model at most), or another one with its own
    /// address and key. Switching back keeps what was typed.
    private fun notesGroup(app: DragonflyApp, c: AIConfig, host: String): List<View?> {
        val ai = app.ai
        val s = app.settings
        val own = s.aiCustomNotesOwn
        val n = c.forNotes
        val notesHost = n.base?.let { Uri.parse(it).host } ?: host
        val shared = !ai.notesHasOwnKey
        val elsewhere = n.base != c.base
        val views = mutableListOf<View?>(
            groupTitle(L("Notes")),
            ui.segmented(listOf("same" to L("Same service"), "own" to L("Another service")), if (own) "own" else "same") { app.setNotesOwn(it == "own") }
                .apply { layoutParams = LinearLayout.LayoutParams(-1, -2).apply { leftMargin = ui.dp(16); rightMargin = ui.dp(16); topMargin = ui.dp(4); bottomMargin = ui.dp(4) } },
        )
        if (own) {
            val nk = if (shared) null else ai.notesKey()
            views.add(fieldRow(L("URL"), s.aiCustomNotesBase, L("Same as above"), null, L("Same as above"), ::where) { app.setNotesBase(it) })
            views.add(badAddress(s.aiCustomNotesBase))
            views.add(ui.listRow(L("API key"), if (nk.isNullOrEmpty()) L("Empty: the key above") else AIKey.masked(nk),
                trailing = if (!nk.isNullOrEmpty()) ui.text(L("Change"), 15f, Palette.link, bold = true, lines = 1) else null) { editNotesKey(app, notesHost) })
        }
        views.add(modelPicker(L("Model"), s.aiModels[Providers.NOTES_MODEL].orEmpty(), L("Same as translation"), L("Same as translation"), notesHost,
            { if (elsewhere) ai.notesCatalog else ai.textCatalog }, { if (elsewhere) ai.fetchNotesCatalog() else ai.fetchCatalog() }) {
            app.setAiModel("notes", it)
        })
        val problem = ai.aiCheck.notesLine(notesHost, n.textModel, sharedKey = shared)
        views.add(if (problem != null) note(problem, Palette.link) else note(L("For live notes and telling speakers apart. Same as translation unless you pick one."), Palette.tertiary))
        return views
    }

    /// After a check with notes apart: one row each, what it runs and how it did.
    private fun checkRows(c: AIConfig, check: AICheck): View {
        val t = check.translate!!
        val notes = check.notes
        val notesText = when (notes) {
            is AICheck.Notes.Ok -> LF("Writes notes · %@ s", "%.1f".format(Strings.locale, notes.seconds))
            is AICheck.Notes.Fail -> if (notes.why == AICheck.Reason.InvalidKey || notes.why == AICheck.Reason.MgmtKey) L("Wrong key") else L("Can't write notes")
            AICheck.Notes.Running -> L("Checking…")
            null -> ""
        }
        fun row(use: String, model: String, ok: Boolean, result: String) =
            ui.listRow(use, short(model), leading = ui.dot(if (ok) AiCheckViews.ok else Palette.link),
                       trailing = ui.text(result, 13f, if (ok) AiCheckViews.ok else Palette.link, lines = 1).apply { fontFeatureSettings = "tnum" }, chevron = false)
        val translate = LF("%@ s a sentence", "%.1f".format(Strings.locale, t.seconds)) + " · " + (if (t.thinks) L("Thinks first") else L("Doesn't think"))
        return ui.stack(0,
            row(L("Translation"), c.textModel, true, translate),
            row(L("Notes"), c.forNotes.textModel, notes?.ok ?: true, notesText))
    }

    /// The notes' own key (another service): paste, save, or remove it (back to the key above). It
    /// goes only to the notes' address.
    private fun editNotesKey(app: DragonflyApp, host: String) {
        lateinit var dialog: android.app.Dialog
        lateinit var submit: () -> Unit
        val status = ui.helper("")
        val box = ui.keyField { submit() }.apply { hint = L("Empty: the key above") }
        val field = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = ui.rounded(Palette.ground, 16)
            setPadding(ui.dp(16), ui.dp(4), ui.dp(4), ui.dp(4))
            addView(box, ui.weight())
            addView(ui.button(L("Paste"), "white", R.drawable.i_clipboard, height = 44) { SettingsActivity.paste(box) })
        }
        submit = submit@{
            val text = box.text.toString().trim()
            if (text.isEmpty()) { dialog.dismiss(); return@submit }
            if (!app.setNotesKey(text)) { status.text = L("Couldn't save"); return@submit }
            dialog.dismiss()
        }
        val body = ui.stack(10, field, status,
            LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                addView(ui.button(L("Cancel"), "quiet") { dialog.dismiss() }, ui.weight())
                addView(ui.button(L("Save"), "primary") { submit() }, ui.weight().apply { leftMargin = ui.dp(10) })
            })
        if (app.ai.notesHasOwnKey) body.addView(ui.textButton(L("Remove"), Palette.link) { app.setNotesKey(null); dialog.dismiss() })
        dialog = ui.sheet(this, LF("Paste %@ key", host), body)
        dialog.window?.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE or android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        dialog.show()
        box.requestFocus()
    }

    /// A custom service's model picker: the row shows it; tapping opens the names its `/models`
    /// lists, searchable, and takes a name it doesn't list. Without a list the sheet is a plain field.
    private fun modelPicker(label: String, current: String, placeholder: String, sameLabel: String?, host: String,
                            catalog: () -> List<String>, refetch: () -> Unit, pick: (String) -> Unit) =
        ui.listRow(label, null, trailing = value(if (current.isEmpty()) sameLabel ?: L("Not set") else short(current))) {
            pickModel(label, current, placeholder, sameLabel, host, catalog, refetch, pick)
        }

    private fun pickModel(title: String, current: String, placeholder: String, sameLabel: String?, host: String,
                          catalog: () -> List<String>, refetch: () -> Unit, pick: (String) -> Unit) {
        lateinit var d: android.app.Dialog
        fun choose(id: String) { d.dismiss(); if (id != current) pick(id) }
        val search = android.widget.EditText(this).apply {
            setSingleLine()
            // Model ids: ASCII, no autocorrect, the URL keyboard.
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_URI
            imeHintLocales = android.os.LocaleList(java.util.Locale.US)
            imeOptions = android.view.inputmethod.EditorInfo.IME_ACTION_DONE or android.view.inputmethod.EditorInfo.IME_FLAG_FORCE_ASCII
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 16f)
            background = ui.rounded(Palette.ground, 16)
            setPadding(ui.dp(16), 0, ui.dp(16), 0)
            minHeight = ui.dp(52)
        }
        val list = ui.stack(0)
        val scroll = android.widget.ScrollView(this).apply { addView(list) }
        val foot = ui.helper("")
        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(ui.button(L("Cancel"), "quiet") { d.dismiss() }, ui.weight())
            addView(ui.button(L("Save"), "primary") { choose(search.text.toString().trim()) }, ui.weight().apply { leftMargin = ui.dp(10) })
        }
        fun row(text: String, on: Boolean, action: () -> Unit) = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = ui.dp(48)
            setPadding(ui.dp(16), ui.dp(4), ui.dp(12), ui.dp(4))
            addView(ui.text(text, 15f, Palette.ink, bold = on, lines = 2), ui.weight())
            if (on) addView(ui.icon(R.drawable.i_check, 20, Palette.ink), LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)))
            contentDescription = text
            isSelected = on
            ui.tappable(this, 16, if (on) ui.rounded(Palette.ground, 16) else null) { action() }
        }
        var shape: Boolean? = null
        var listed = false
        fun render() {
            val all = catalog()
            val q = search.text.toString().trim()
            listed = all.isNotEmpty()
            if (shape != listed) {
                shape = listed
                search.hint = if (listed) L("Search or type a model") else placeholder
                scroll.visibility = if (listed) View.VISIBLE else View.GONE
                buttons.visibility = if (listed) View.GONE else View.VISIBLE
            }
            foot.text = if (listed) LF("%1$@ lists %2\$lld models", host, all.size) else L("This address lists no models. Type the name.")
            list.removeAllViews()
            if (!listed) return
            val matches = if (q.isEmpty()) all else all.filter { it.contains(q, ignoreCase = true) }
            if (q.isNotEmpty() && q !in all) list.addView(row(LF("Use %@ (not listed)", q), false) { choose(q) })
            if (sameLabel != null && q.isEmpty()) list.addView(row(sameLabel, current.isEmpty()) { choose("") })
            matches.take(300).forEach { id -> list.addView(row(id, id == current) { choose(id) }) }
        }
        search.setOnEditorActionListener { _, a, _ ->
            if (a != android.view.inputmethod.EditorInfo.IME_ACTION_DONE) return@setOnEditorActionListener false
            val q = search.text.toString().trim()
            val matches = catalog().filter { it.contains(q, ignoreCase = true) }
            if (listed && q.isNotEmpty() && matches.size == 1) choose(matches[0]) else if (q.isNotEmpty() || !listed) choose(q)
            true
        }
        search.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(t: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(t: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(e: android.text.Editable?) { render() }
        })
        val again = ui.textButton(L("Refresh")) {
            val app = dragonfly
            app.background.execute { refetch(); app.main.post { if (d.isShowing) render() } }
        }
        val footer = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(ui.dp(4), 0, ui.dp(4), 0)
            addView(foot, ui.weight())
            addView(again)
        }
        if (catalog().isEmpty()) search.setText(current)
        render()
        val body = ui.stack(10, search, scroll, footer, buttons)
        (scroll.layoutParams as LinearLayout.LayoutParams).height = ui.dp(48 * 6)
        d = ui.sheet(this, title, body)
        d.window?.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE or android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        d.show()
        search.requestFocus()
    }

    /// Listening: the hear model, which may run on its own server; its state is the check's hear step.
    private fun hearSection(app: DragonflyApp, c: AIConfig, open: MutableSet<String>, rows: MutableList<View>) {
        val ai = app.ai
        val s = app.settings
        val st = ai.aiCheck[AICheck.StepID.Hear]
        val detail = listOf(ai.hearHost, short(c.hearModel).ifEmpty { L("Not set") }).filter { it.isNotEmpty() }.joinToString(" · ")
        val (dot, trailing) = when {
            !ai.hasKey -> grey to null
            st == AICheck.State.Running -> Palette.accent to L("Checking…")
            st is AICheck.State.Ok -> AiCheckViews.ok to st.seconds?.let { LF("hearing %@ s", "%.1f".format(Strings.locale, it)) }
            st == AICheck.State.Busy -> AiCheckViews.warn to LF("%@ is busy right now", ai.serviceName)
            st is AICheck.State.Fail -> Palette.link to (if (st.reason == AICheck.Reason.Unreachable || st.reason == AICheck.Reason.Blocked) L("Can't connect right now") else L("The model doesn't work"))
            else -> grey to null
        }
        rows.add(useRow("hear", open, L("Listening"), detail, dot, trailing, if (st is AICheck.State.Fail) Palette.link else Palette.tertiary))
        if ("hear" !in open) return
        val problem = if (ai.aiCheck.failure?.step == AICheck.StepID.Hear) ai.checkMessage() else null
        rows.add(panel(
            fieldRow(L("Model"), s.aiHearModels["custom"].orEmpty(), L("e.g. qwen3-omni"), L("Must take audio in: used for Listen and for Speak")) { app.setAiModel("hear", it) },
            fieldRow(L("URL"), s.aiCustomHearBase, L("Same as above"), null, L("Same as above"), ::where) { s.aiCustomHearBase = it; s.save(); app.aiChanged() },
            badAddress(s.aiCustomHearBase),
            problem?.let { note(it, Palette.link) },
        ))
    }

    /// Interpreting voice: the speech model that reads what I say to the other side; empty uses the phone's voice.
    private fun voiceSection(app: DragonflyApp, c: AIConfig, open: MutableSet<String>, rows: MutableList<View>) {
        val ai = app.ai
        val s = app.settings
        val voiceModel = s.aiVoiceModels["custom"].orEmpty()
        val host = c.voiceBase?.let { Uri.parse(it).host }.orEmpty()
        val detail = if (voiceModel.isEmpty()) L("Not set: the phone's voice") else listOf(host, voiceModel, s.aiCustomVoice).filter { it.isNotEmpty() }.joinToString(" · ")
        val last = ai.lastVoice?.first
        val dot = if (voiceModel.isEmpty() || last == null) grey else if (last) AiCheckViews.ok else Palette.link
        val trailing = if (voiceModel.isEmpty()) null else last?.let { if (it) L("Worked last time") else L("Silent last time") }
        rows.add(useRow("voice", open, L("Interpreting voice"), detail, dot, trailing, if (last == false) Palette.link else Palette.tertiary))
        if ("voice" !in open) return
        rows.add(panel(
            fieldRow(L("Model"), voiceModel, L("e.g. kokoro"), L("Must support /audio/speech. Leave empty to use the phone's voice")) { app.setAiModel("voice", it) },
            fieldRow(L("Voice"), s.aiCustomVoice, L("e.g. af_heart"), null) { s.aiCustomVoice = it; s.save(); app.aiChanged(check = false) },
            fieldRow(L("URL"), s.aiCustomVoiceBase, L("Same as above"), null, L("Same as above"), ::where) { s.aiCustomVoiceBase = it; s.save(); app.aiChanged(check = false) },
            badAddress(s.aiCustomVoiceBase),
        ))
    }

    /// Recommended models first, with why, then everything else the service lists.
    private fun modelRow(label: String, helper: String?, recommended: List<Model>, listed: List<String>, current: String, pick: (String) -> Unit): View {
        val options = recommended.map { it.id to (it.id + if (it.note.isNotEmpty()) " · " + L(it.note) else "") }.toMutableList()
        for (id in listed) if (options.none { it.first == id }) options.add(id to id)
        if (current.isNotEmpty() && options.none { it.first == current }) options.add(current to current)
        return ui.listRow(label, helper, trailing = value(short(current))) {
            ui.choose(this, label, options, current) { pick(it) }
        }
    }

    private fun choiceRow(label: String, options: List<Pair<String, String>>, selected: String, helper: String? = null, changed: (String) -> Unit) =
        ui.listRow(label, helper, trailing = value(options.firstOrNull { it.first == selected }?.second ?: selected)) {
            ui.choose(this, label, options, selected) { changed(it) }
        }

    /// A typed value (a custom service's address and models): the row shows it, tapping edits it.
    private fun fieldRow(label: String, current: String, hint: String, helper: String?, empty: String = L("Not set"),
                         shown: (String) -> String = ::short, save: (String) -> Unit) =
        ui.listRow(label, helper, trailing = value(if (current.isEmpty()) empty else shown(current))) {
            // Addresses, model ids and voice names: ASCII, no autocorrect, the URL keyboard.
            ui.input(this, label, current, helper = helper, hint = hint,
                     type = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_URI) { if (it != current) save(it) }
        }

    companion object {
        fun name(p: Provider) = if (p.id == "custom" || p.id == "offline") L(p.name) else p.name
        fun label(p: Provider) = if (p.id == "gemini") "Google Gemini" + L(" (Recommended)") else name(p)

        /// A model id without its vendor ("gemini-3.5-flash-lite"): the rows are narrow.
        fun short(id: String) = id.substringAfterLast('/')

        /// The service's own voice for speaking aloud (e.g. Gemini), or null for the phone's voice.
        fun cloudVoice(app: DragonflyApp): String? {
            val c = app.ai.config()
            if (!app.ai.speaks) return null
            val m = c.voiceModel ?: return null
            return if ("gemini" in m.lowercase()) "Gemini" else short(m)
        }

        /// How the service is doing, under its key; null when there's nothing to say.
        fun status(app: DragonflyApp): String? {
            val ai = app.ai
            val check = ai.aiCheck
            if (!ai.hasKey) return null
            if (check.running) return L("Checking…")
            // Named after the step that failed: a missing model is not a connection problem.
            check.failure?.takeIf { it.reason != AICheck.Reason.Busy }?.let {
                return when {
                    it.reason == AICheck.Reason.Blocked -> L("Blocked on this network")
                    it.reason == AICheck.Reason.ApiDisabled -> L("API disabled for this key")
                    it.step == AICheck.StepID.Reach -> L("Can't connect right now")
                    it.step == AICheck.StepID.Key -> L("This key doesn't work")
                    else -> L("The model doesn't work")
                }
            }
            if (check.busy) return LF("%@ is busy right now", ai.serviceName)
            return AiCheckViews.summary(check)
        }

        /// The Settings row's line: connected (and what that costs in delay), or what's wrong.
        fun summary(app: DragonflyApp): String {
            val ai = app.ai
            val k = ai.currentKey() ?: return L("No API key yet")
            val check = ai.aiCheck
            if (check.failure != null || check.busy) return ai.checkMessage() ?: status(app) ?: if (k.isEmpty()) L("Local") else AIKey.masked(k)
            if (ai.provider.id == "offline") return status(app) ?: L("Local")
            return status(app) ?: L("Connected")
        }

        /// The prefix says whose key it is: a management key can't call models, and another
        /// service's key goes there with one tap ("Switch to %@" into `into`), never a silent switch.
        /// True when the key isn't for `service`: don't save it here.
        fun keyHint(ui: Ui, key: String, service: String, status: android.widget.TextView, into: LinearLayout, switched: () -> Unit): Boolean {
            val (owner, management) = AICheck.owner(key) ?: return false
            if (management) {
                status.text = L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg.")
            } else if (owner != service) {
                val name = Providers.named(owner).name
                status.text = LF("This key is for %@.", name)
                into.addView(ui.button(LF("Switch to %@", name), "primary", height = 44) {
                    into.removeAllViews()
                    ui.context.dragonfly.switchService(owner, key)
                    switched()
                })
            } else return false
            status.setTextColor(Palette.link)
            status.setCompoundDrawablesRelative(null, null, null, null)
            status.announceForAccessibility(status.text)
            return true
        }

        /// Change or remove the key of the service in use: a sheet with the field, Paste, and Delete.
        fun editKey(activity: Activity, ui: Ui) {
            val app = activity.dragonfly
            val p = app.ai.provider
            if (p.id == "offline") return
            val status = ui.helper("")
            lateinit var dialog: android.app.Dialog
            lateinit var submit: () -> Unit
            val box = ui.keyField { submit() }
            val base = app.ai.config().base
            box.hint = when {
                p.id == "custom" && base != null && Providers.isNearby(base) -> L("Optional on this phone or your local network")
                p.id == "gemini" -> "AIza… / AQ.…"
                p.id == "openrouter" -> "sk-or-…"
                p.id == "zenmux" -> "sk-payg…"
                else -> L("API key")
            }
            val field = LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                background = ui.rounded(Palette.ground, 16)
                setPadding(ui.dp(16), ui.dp(4), ui.dp(4), ui.dp(4))
                addView(box, ui.weight())
                addView(ui.button(L("Paste"), "white", R.drawable.i_clipboard, height = 44) { SettingsActivity.paste(box) })
            }
            val other = LinearLayout(activity).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_HORIZONTAL }
            submit = submit@{
                val text = box.text.toString().trim()
                other.removeAllViews()
                if (keyHint(ui, text, p.id, status, other) { dialog.dismiss() }) return@submit
                if (text.isEmpty()) return@submit
                if (!app.key.save(text)) { status.text = L("Couldn't save"); return@submit }
                app.aiChanged()
                dialog.dismiss()
            }
            val body = ui.stack(10, field, status, other,
                LinearLayout(activity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    addView(ui.button(L("Cancel"), "quiet") { dialog.dismiss() }, ui.weight())
                    addView(ui.button(L("Save"), "primary") { submit() }, ui.weight().apply { leftMargin = ui.dp(10) })
                })
            if (app.key.read() != null)
                body.addView(ui.textButton(L("Delete"), Palette.link) { app.key.remove(); app.aiChanged(); dialog.dismiss() })
            dialog = ui.sheet(activity, LF("Paste %@ key", name(p)), body)
            dialog.window?.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE or android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
            dialog.show()
            box.requestFocus()
        }
    }
}
