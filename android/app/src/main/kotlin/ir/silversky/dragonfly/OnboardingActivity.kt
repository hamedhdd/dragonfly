package ir.silversky.dragonfly

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import dragonfly.KeyState
import dragonfly.MeetingNotes
import dragonfly.Providers
import dragonfly.Strings
import dragonfly.Strings.L
import dragonfly.Strings.LF
import dragonfly.keepsSavedKey

/// First run, three screens, one job each, the main button pinned at the bottom: AI key -> what
/// Dragonfly can hear and the permissions for it -> try the sample meeting.
class OnboardingActivity : Activity() {
    private lateinit var ui: Ui
    private lateinit var host: FrameLayout
    private var step = 0
    private var unobserve: (() -> Unit)? = null
    private var shown: String? = null
    private var progressFill: View? = null
    private var progressClock: android.widget.TextView? = null
    // The sample's progress and clock move on their own; the rest re-renders when lines arrive.
    private val tick = object : Runnable {
        override fun run() {
            val l = dragonfly.listen
            val playing = l.listening && l.sourceKind == "file"
            progressFill?.let { fill ->
                val bar = fill.parent as View
                (fill.layoutParams as FrameLayout.LayoutParams).width = (bar.width * if (playing) (l.heardSeconds / 9.0).coerceIn(0.0, 1.0) else 0.0).toInt()
                fill.requestLayout()
            }
            progressClock?.text = if (playing) "0:%02d".format(l.heardSeconds.toInt().coerceAtMost(9)) else "0:09"
            dragonfly.main.postDelayed(this, 250)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ui = Ui(this)
        host = FrameLayout(this)
        setContentView(host)
        step = savedInstanceState?.getInt("step") ?: if (dragonfly.ai.hasKey && dragonfly.ai.keyState != KeyState.Invalid) 1 else 0
        render()
    }

    override fun onResume() { super.onResume(); unobserve = dragonfly.observe { if (step == 2) render(); checkShown?.invoke() }; shown = null; render(); dragonfly.main.post(tick) }

    /// The key step's (or its sheet's) check, redrawn when the AI client changes: the same step
    /// list as the settings, and on to the next step once it passes.
    private var checkShown: (() -> Unit)? = null
    private var checkKey: String? = null

    /// Fills `into` with the steps of a check this page started; true once it passed.
    private fun showCheck(into: LinearLayout): Boolean {
        val ai = dragonfly.ai
        val c = ai.aiCheck
        val key = c.summary + Strings.language
        if (key == checkKey) return c.passed
        checkKey = key
        into.removeAllViews()
        if (ai.hasKey && AiCheckViews.showSteps(c) && !c.passed)
            into.addView(ui.group(listOf(AiCheckViews.steps(this, ui, recheck = true) { dragonfly.key.remove(); dragonfly.aiChanged(check = false) })))
        return c.passed
    }
    override fun onPause() { super.onPause(); unobserve?.invoke(); unobserve = null; dragonfly.main.removeCallbacks(tick) }

    // Back goes to the previous step. Android 13+ delivers back through OnBackInvokedCallback.
    private val stepBack = android.window.OnBackInvokedCallback { step--; shown = null; render() }
    private var stepBackOn = false

    private fun syncBack() {
        if (Build.VERSION.SDK_INT < 33) return
        val want = step > 0
        if (want == stepBackOn) return
        stepBackOn = want
        if (want) onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, stepBack)
        else onBackInvokedDispatcher.unregisterOnBackInvokedCallback(stepBack)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() { if (step > 0) { step--; shown = null; render() } else @Suppress("DEPRECATION") super.onBackPressed() }

    override fun onSaveInstanceState(out: Bundle) { super.onSaveInstanceState(out); out.putInt("step", step) }

    private fun next() {
        step++
        if (step > 2) {
            dragonfly.settings.onboarded = true; dragonfly.saveSettings()
            if (isTaskRoot) startActivity(Intent(this, MainActivity::class.java))
            finish(); return
        }
        shown = null
        render()
    }

    private fun render() {
        val key = "$step|" + (if (step == 2) NotesViews.liveKey(dragonfly) + dragonfly.store.all().size else "") + (if (step == 1) perms() else "")
        if (key == shown) return
        shown = key
        syncBack()
        host.removeAllViews()
        host.addView(when (step) { 0 -> keyStep(); 1 -> hearStep(); else -> sampleStep() })
        // A view added after the first layout gets the system bars' insets only when asked.
        host.requestApplyInsets()
    }

    private fun perms() = listOf(micGranted, notifyGranted, dragonfly.canOverlay).joinToString()
    private val micGranted get() = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    private val notifyGranted get() = Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    /// The step's frame: progress (and a back arrow after the first), the content, the main button.
    private fun frame(content: View, button: View): View {
        val progress = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            contentDescription = "${step + 1} / 3"
            (0..2).forEach { i -> addView(View(context).apply { background = ui.rounded(if (i <= step) Palette.accent else Palette.outline, 2) },
                                          LinearLayout.LayoutParams(0, ui.dp(4), 1f).apply { if (i > 0) leftMargin = ui.dp(6) }) }
        }
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = ui.dp(56)
            setPadding(ui.dp(if (step > 0) 4 else 24), 0, ui.dp(24), 0)
            if (step > 0) addView(ui.iconButton(R.drawable.i_back, L("Back")) { step--; shown = null; render() }, LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)).apply { rightMargin = ui.dp(4) })
            addView(progress, ui.weight())
        }
        content.setPadding(ui.dp(24), ui.dp(16), ui.dp(24), ui.dp(24))
        val bottom = FrameLayout(this).apply { setPadding(ui.dp(24), ui.dp(12), ui.dp(24), ui.dp(20)); addView(button) }
        val root = ui.screen(this, null, back = false, ground = Palette.ground, body = content, bottom = bottom)
        window.navigationBarColor = Palette.ground
        bottom.setBackgroundColor(Palette.ground)
        val column = root.getChildAt(0) as LinearLayout
        column.removeViewAt(0)
        column.addView(topBar, 0)
        return root
    }

    private fun intro(title: String, lead: String) = ui.stack(8, ui.title(title), ui.text(lead, 16f, Palette.body).apply { leading(1.3f) })

    private fun keyStep(): View {
        val app = dragonfly
        val status = ui.text("", 13f, Palette.secondary)
        lateinit var submit: () -> Unit
        val box = ui.keyField { submit() }.apply { hint = "AIza… / AQ.…" }
        val field = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = ui.dp(56)
            background = ui.rounded(Palette.card, 16, Palette.outline, 2)
            setPadding(ui.dp(16), 0, ui.dp(6), 0)
            addView(box, ui.weight())
            addView(ui.button(L("Paste"), "quiet", R.drawable.i_clipboard, height = 44) { SettingsActivity.paste(box) })
        }
        fun showStatus(text: String, problem: Boolean) {
            status.text = text
            status.setTextColor(if (problem) Palette.link else Palette.secondary)
            status.setCompoundDrawablesRelative(if (problem) null else ui.drawable(R.drawable.i_lock, Palette.secondary).apply { setBounds(0, 0, ui.dp(14), ui.dp(14)) }, null, null, null)
            status.compoundDrawablePadding = ui.dp(6)
            field.background = ui.rounded(Palette.card, 16, if (problem) Palette.link else Palette.outline, 2)
            if (problem) status.announceForAccessibility(text)
        }
        showStatus(LF("Encrypted on this phone, sent only to %@", app.ai.serviceName), false)
        var imeShown = false
        box.viewTreeObserver.addOnGlobalLayoutListener {
            val ime = box.rootWindowInsets?.isVisible(android.view.WindowInsets.Type.ime()) == true
            if (ime && !imeShown && box.hasFocus()) {
                var p = box.parent
                while (p != null && p !is android.widget.ScrollView) p = p.parent
                (p as? android.widget.ScrollView)?.let { sv -> sv.post { sv.smoothScrollTo(0, sv.getChildAt(0).height) } }
            }
            imeShown = ime
        }
        // Another service's key pasted here: what it is, and switch to it with one tap.
        val other = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val steps = ui.stack(0)
        var tried = false
        checkKey = null
        checkShown = {
            if (step == 0 && tried && app.ai.hasKey) {
                if (showCheck(steps)) { tried = false; checkShown = null; next() }
                else if (!app.ai.aiCheck.running) showStatus(LF("Encrypted on this phone, sent only to %@", app.ai.serviceName), false)
            }
        }
        submit = submit@{
            val text = box.text.toString().trim()
            other.removeAllViews()
            // Onboarding never blocks: a key that was checked and failed still goes on (the steps say why).
            if (tried && !app.ai.aiCheck.running && (text.isEmpty() || text == app.ai.currentKey())) { checkShown = null; next(); return@submit }
            // The guide opened again with a working key saved: an empty field keeps it.
            if (!tried && keepsSavedKey(text, app.ai.currentKey(), app.ai.keyState)) { checkShown = null; next(); return@submit }
            if (AiServiceActivity.keyHint(ui, text, "gemini", status, other) { tried = true; checkKey = null; status.text = L("Checking…") }) {
                field.background = ui.rounded(Palette.card, 16, Palette.link, 2)
                return@submit
            }
            if (text.isEmpty()) { showStatus(L("Paste a Google Gemini API key (AIza… or AQ.…)"), true); return@submit }
            // Back on this page after choosing another service: a Gemini key switches back to Gemini.
            app.setAiProvider("gemini", check = false)
            app.key.save(text)
            app.ai.keyChanged()
            tried = true
            checkKey = null
            status.text = L("Checking…"); status.setTextColor(Palette.secondary)
            app.background.execute { app.ai.check() }
        }
        fun stepRow(n: Int, text: String, action: View? = null) = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = ui.dp(56)
            setPadding(ui.dp(16), ui.dp(8), ui.dp(if (action != null) 8 else 16), ui.dp(8))
            addView(ui.text("$n", 14f, Palette.ink, bold = true).apply { gravity = Gravity.CENTER; background = ui.rounded(Palette.ground, 14) }, LinearLayout.LayoutParams(ui.dp(28), ui.dp(28)))
            addView(ui.text(text, 15f, Palette.ink), ui.weight().apply { leftMargin = ui.dp(14) })
            if (action != null) addView(action)
        }
        val open = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = ui.dp(48)
            setPadding(ui.dp(12), 0, ui.dp(12), 0)
            addView(ui.text(L("Open"), 15f, Palette.link, bold = true))
            addView(ui.icon(R.drawable.i_external, 16, Palette.link), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { leftMargin = ui.dp(4) })
            contentDescription = L("Open Google AI Studio")
            ui.tappable(this, 24) { try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://aistudio.google.com/apikey"))) } catch (_: Exception) {} }
        }
        val content = ui.stack(20,
            ui.logo(64),
            intro(L("Connect Google Gemini"), L("Powers transcription, translation, and notes. Takes ~1 min.")),
            ui.group(listOf(
                stepRow(1, L("Open Google AI Studio"), open),
                stepRow(2, L("Create an API key and copy it (AIza… or AQ.…)")),
                stepRow(3, L("Come back and paste it here")),
            )),
            ui.stack(8, ui.text(L("Gemini API key"), 13f, Palette.body, bold = true).apply { setPadding(ui.dp(4), 0, 0, 0); labelFor = View.generateViewId().also { box.id = it } }, field, status.apply { setPadding(ui.dp(4), 0, 0, 0) }, other, steps),
            ui.textButton(L("Use another service"), Palette.link) { otherService() }.apply {
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            })
        return frame(content, ui.button(L("Continue"), "primary") { submit() })
    }

    /// Use another service: ParsPack AI Studio, Offline mode (local Whisper), OpenRouter, or ZenMux.
    /// A custom OpenAI-compatible address can be set up in Settings > AI Service.
    private fun otherService() {
        val app = dragonfly
        var chosen = app.settings.aiProvider.takeIf { it in listOf("parspack", "offline", "openrouter", "zenmux") } ?: "parspack"
        lateinit var dialog: android.app.Dialog
        val sheet = ui.stack(14)
        fun render() {
            sheet.removeAllViews()
            val p = Providers.named(chosen)
            val pName = AiServiceActivity.name(p)
            sheet.addView(ui.helper(L("Listening, notes and translation all work, with the models already chosen.")).apply { gravity = Gravity.CENTER })
            // Two rows of two choices so every provider name fits cleanly in English, Persian and French.
            val row1 = ui.segmented(listOf("parspack" to "ParsPack", "offline" to L("Offline")), chosen) { chosen = it; render() }
            val row2 = ui.segmented(listOf("openrouter" to "OpenRouter", "zenmux" to "ZenMux"), chosen) { chosen = it; render() }
            sheet.addView(ui.stack(8, row1, row2))

            if (p.id == "offline") {
                sheet.addView(ui.text(L("Runs locally with Whisper at http://127.0.0.1:18421/v1/. No API key needed."), 14f, Palette.body).apply {
                    background = ui.rounded(Palette.ground, 16)
                    setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(14))
                })
                sheet.addView(ui.button(L("Use Offline Mode"), "primary") {
                    app.setAiProvider("offline", check = true)
                    checkShown = null
                    dialog.dismiss()
                    next()
                })
            } else {
                val status = ui.text(LF("Encrypted on this phone, sent only to %@", pName), 13f, Palette.secondary)
                lateinit var check: (String) -> Unit
                lateinit var box: android.widget.EditText
                box = ui.keyField { check(box.text.toString().trim()) }.apply { hint = LF("Paste %@ key", pName) }
                fun problem(text: String) { status.text = text; status.setTextColor(Palette.link); status.announceForAccessibility(text) }
                val other = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
                val steps = ui.stack(0)
                val goOn = ui.textButton(L("Continue"), Palette.link) { checkShown = null; dialog.dismiss(); next() }.apply { visibility = View.GONE }
                fun watch() {
                    checkKey = null
                    checkShown = {
                        if (showCheck(steps)) { checkShown = null; dialog.dismiss(); next() }
                        else {
                            val c = app.ai.aiCheck
                            if (!c.running) status.text = LF("Encrypted on this phone, sent only to %@", app.ai.serviceName)
                            goOn.visibility = if (!c.running && c.failure != null) View.VISIBLE else View.GONE
                        }
                    }
                }
                check = check@{ text ->
                    other.removeAllViews()
                    if (AiServiceActivity.keyHint(ui, text, p.id, status, other) { status.text = L("Checking…"); watch() }) return@check
                    if ((p.id == "openrouter" || p.id == "zenmux") && !text.startsWith("sk-")) {
                        problem(LF("No key starting with sk- in clipboard. Copy one from %@ first.", pName))
                        return@check
                    }
                    if (text.isEmpty()) {
                        problem(LF("Paste %@ key", pName))
                        return@check
                    }
                    // The service and key stay as chosen even if the check fails: the steps say why.
                    app.setAiProvider(p.id, check = false)
                    app.key.save(text)
                    app.aiChanged(check = false)
                    status.text = L("Checking…"); status.setTextColor(Palette.secondary)
                    watch()
                    app.background.execute { app.ai.check() }
                }
                val field = LinearLayout(this).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    minimumHeight = ui.dp(56)
                    background = ui.rounded(Palette.ground, 16)
                    setPadding(ui.dp(16), 0, ui.dp(6), 0)
                    addView(box, ui.weight())
                }
                p.site?.let { site ->
                    val open = ui.listRow(LF("Open %@", pName), L("Sign up or log in, then create an API key"), trailing = ui.icon(R.drawable.i_external, 18, Palette.link), chevron = false) {
                        try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(site))) } catch (_: Exception) {}
                    }.apply { background = ui.rounded(Palette.ground, 16) }
                    sheet.addView(open)
                }
                sheet.addView(field)
                sheet.addView(status.apply { setPadding(ui.dp(4), 0, ui.dp(4), 0) })
                sheet.addView(other)
                sheet.addView(steps.apply { background = ui.rounded(Palette.ground, 16) })
                sheet.addView(goOn.apply { layoutParams = LinearLayout.LayoutParams(-2, -2).apply { gravity = Gravity.CENTER_HORIZONTAL } })
                sheet.addView(ui.button(L("Paste and Check"), "primary", R.drawable.i_clipboard) {
                    SettingsActivity.paste(box)
                    check(box.text.toString().trim())
                })
            }
            sheet.addView(ui.textButton(L("‹ Use Google Gemini instead"), Palette.link) { dialog.dismiss() }.apply {
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL }
            })
        }
        render()
        dialog = ui.sheet(this, L("Use another service"), android.widget.ScrollView(this).apply { addView(sheet) })
        dialog.window?.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        dialog.show()
    }

    private fun hearStep(): View {
        fun source(iconRes: Int, title: String, helper: String) = ui.stack(8, ui.icon(iconRes, 26, Palette.ink), ui.text(title, 15f, Palette.ink, bold = true), ui.helper(helper)).apply {
            background = ui.rounded(Palette.card, 20)
            setPadding(ui.dp(16), ui.dp(16), ui.dp(16), ui.dp(16))
        }
        val sources = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(source(R.drawable.i_speaker, L("Phone audio"), L("Videos, streams, online classes")), LinearLayout.LayoutParams(0, -1, 1f))
            addView(source(R.drawable.i_mic, L("In person"), L("In-person meetings; anyone online, put the meeting app on speaker")), LinearLayout.LayoutParams(0, -1, 1f).apply { leftMargin = ui.dp(10) })
        }
        val limit = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(ui.dp(4), 0, ui.dp(4), 0)
            addView(ui.icon(R.drawable.i_info, 18, Palette.secondary), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { topMargin = ui.dp(1) })
            addView(ui.helper(L("WhatsApp, Telegram, Teams and Zoom block audio capture. Put them on speaker and use In person.")), ui.weight().apply { leftMargin = ui.dp(10) })
        }
        fun perm(title: String, why: String, granted: Boolean, action: String, onAsk: () -> Unit): View {
            val trailing: View = if (granted) ui.row(4, ui.icon(R.drawable.i_check, 16, Palette.body), ui.text(L("Allowed"), 13f, Palette.body, bold = true))
                                 else ui.button(action, "tonal", height = 40) { onAsk() }
            return ui.listRow(title, why, trailing = trailing, chevron = false)
        }
        val list = ui.group(listOf(
            perm(L("Microphone"), L("Required by Android for both audio sources"), micGranted, L("Allow")) {
                requestPermissions(listOfNotNull(Manifest.permission.RECORD_AUDIO, if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null).toTypedArray(), 1)
            },
            perm(L("Notifications"), L("See listening status and end anytime from the lock screen"), notifyGranted, L("Allow")) {
                if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2)
            },
            perm(L("Display over other apps"), L("Show subtitles over videos (find Dragonfly in the list and turn it on)"), dragonfly.canOverlay, L("Settings")) {
                OverlayGuideActivity.open(this, direct = true)
            }))
        val content = ui.stack(16, intro(L("What Dragonfly can hear"), L("Two sources — pick either when you start listening")), sources, limit, ui.sectionLabel(L("Required permissions")), list)
        return frame(content, ui.button(L("Continue"), "primary") { next() })
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) { shown = null; render() }

    private fun sampleStep(): View {
        val app = dragonfly
        val listen = app.listen
        val playing = listen.listening && listen.sourceKind == "file"
        val heard = listen.sessionId?.let { app.store.get(it) }
        val player = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = ui.rounded(Palette.card, 20)
            setPadding(ui.dp(14), ui.dp(14), ui.dp(16), ui.dp(14))
            val button = android.widget.FrameLayout(context).apply {
                background = ui.rounded(Palette.ink, 24)
                addView(ui.icon(if (playing) R.drawable.i_stop else R.drawable.i_play, 20, android.graphics.Color.WHITE), FrameLayout.LayoutParams(ui.dp(20), ui.dp(20), Gravity.CENTER))
                contentDescription = if (playing) L("Stop") else L("Play sample")
                ui.tappable(this, 24, ui.rounded(Palette.ink, 24), dark = true) { if (playing) app.stopListening() else app.listenToFile(null, play = true) }
            }
            addView(button, LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)))
            val bar = FrameLayout(context).apply {
                background = ui.rounded(Palette.selected, 2)
                addView(View(context).apply { background = ui.rounded(Palette.accent, 2) }, FrameLayout.LayoutParams(0, -1).apply { width = 0 })
            }
            val texts = ui.stack(10, ui.text(L("Sample meeting · English"), 15f, Palette.ink, medium = true), bar.apply { layoutParams = LinearLayout.LayoutParams(-1, ui.dp(4)) })
            addView(texts, ui.weight().apply { leftMargin = ui.dp(14) })
            progressFill = bar.getChildAt(0)
            progressClock = ui.text("0:09", 13f, Palette.secondary)
            addView(progressClock, LinearLayout.LayoutParams(-2, -2).apply { leftMargin = ui.dp(12) })
        }
        val content = ui.stack(16, intro(L("Try it out"), L("Play a 9-second sample to see live subtitles and notes in action")), player)
        val lines = heard?.lines.orEmpty()
        val line = lines.lastOrNull()
        if (line != null) {
            val card = NotesViews.liveCard(ui, app, line, 20f, dots = playing)
            card.addView(ui.text(L("Subtitles"), 13f, Palette.secondary, bold = true), 0)
            (card.getChildAt(1).layoutParams as? LinearLayout.LayoutParams)?.topMargin = ui.dp(10)
            lines.dropLast(1).takeLast(2).forEachIndexed { i, l ->
                val row = ui.stack(2, ui.text(NotesViews.said(l), 13f, Palette.secondary))
                if (!l.dst.isNullOrEmpty() && l.dst != l.shown) row.addView(ui.text(l.dst!!, 15f, Palette.ink))
                card.addView(row, 1 + i, ui.lp(top = 10))
            }
            content.addView(card, ui.lp(top = 12))
            val notes = heard?.notes ?: if (app.notes.shownId == heard?.id) app.notes.notes else null
            val notesCard = ui.stack(8, ui.text(L("Notes"), 13f, Palette.secondary, bold = true),
                NotesViews.notesBody(ui, notes ?: MeetingNotes(), app.notes.status, true, compact = true)).apply {
                background = ui.rounded(Palette.card, 20)
                setPadding(ui.dp(18), ui.dp(16), ui.dp(18), ui.dp(16))
            }
            content.addView(notesCard, ui.lp(top = 12))
        } else if (playing) {
            content.addView(ui.stack(10, ui.text(L("Subtitles"), 13f, Palette.secondary, bold = true),
                LinearLayout(this).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    listOf(1f, 0.6f, 0.3f).forEach { a -> addView(ui.dot(Palette.accent, 6).apply { alpha = a }, LinearLayout.LayoutParams(ui.dp(6), ui.dp(6)).apply { rightMargin = ui.dp(5) }) }
                    addView(ui.text(L("Listening for next line…"), 15f, Palette.secondary), LinearLayout.LayoutParams(-2, -2).apply { leftMargin = ui.dp(4) })
                }).apply {
                background = ui.rounded(Palette.card, 20)
                setPadding(ui.dp(18), ui.dp(16), ui.dp(18), ui.dp(16))
            }, ui.lp(top = 12))
        } else {
            content.addView(LinearLayout(this).apply {
                layoutParams = ui.lp(top = 12)
                orientation = LinearLayout.HORIZONTAL
                setPadding(ui.dp(4), 0, ui.dp(4), 0)
                addView(ui.icon(R.drawable.i_eye_off, 18, Palette.secondary), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { topMargin = ui.dp(1) })
                addView(ui.helper(L("The floating window stays over other apps without blocking typing, and won't show in screenshots or recordings")), ui.weight().apply { leftMargin = ui.dp(10) })
            })
        }
        return frame(content, ui.button(L("Get Started"), "primary") { next() })
    }
}
