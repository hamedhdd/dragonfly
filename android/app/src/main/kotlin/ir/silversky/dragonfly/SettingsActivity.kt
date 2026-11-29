package ir.silversky.dragonfly

import android.app.Activity
import android.content.ClipboardManager
import android.content.Intent
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import dragonfly.Languages
import dragonfly.Log
import dragonfly.Strings
import dragonfly.Strings.L
import dragonfly.VoiceCatalog

/// Settings, a top-level screen beside Meetings (the floating navigation): grouped rows (AI
/// Service, Language, Listening, Me · In person, ...), each a value that opens its choices in a
/// sheet, or a switch whose effect is described underneath.
class SettingsActivity : Activity() {
    private lateinit var ui: Ui
    private lateinit var page: LinearLayout
    private var unobserve: (() -> Unit)? = null
    private var shown: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ui = Ui(this)
        page = ui.stack(0).apply { setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(24)) }
        builtTitle = L("Settings")
        setContentView(ui.screen(this, builtTitle, back = false, ground = Palette.ground, body = page, bottom = ui.nav(this, "settings")))
    }

    private var builtTitle = ""

    // Brought back to the front by the nav, so rebuild if the language changed meanwhile.
    override fun onResume() { super.onResume(); if (L("Settings") != builtTitle) { recreate(); return }; unobserve = dragonfly.observe(::build); shown = null; build()
        if (pickFolder) { pickFolder = false; FolderExportViews.pick(this) }
    }
    override fun onPause() { super.onPause(); unobserve?.invoke(); unobserve = null }

    private fun value(text: String) = ui.text(text, 15f, Palette.secondary, lines = 1)

    private fun build() {
        val app = dragonfly
        val s = app.settings
        val key = listOf(app.ai.keyState, app.ai.currentKey()?.takeLast(4), app.ai.aiCheck.summary, s.toJson(), app.canOverlay, Strings.language, app.updates.available?.version, app.updates.manual, app.vocabulary.terms.size, app.folderExport.stateKey()).joinToString("|")
        if (key == shown) return
        shown = key
        page.removeAllViews()

        // AI Service: the service and how it is doing; its key, capabilities and models are on their own page.
        page.addView(ui.sectionLabel(L("AI Service")))
        page.addView(ui.group(listOf(ui.listRow(L("Service"), AiServiceActivity.summary(app), leading = ui.icon(R.drawable.i_lock, 22, Palette.body),
                                                trailing = value(AiServiceActivity.name(app.ai.provider))) {
            startActivity(Intent(this, AiServiceActivity::class.java))
        })))

        page.addView(ui.sectionLabel(L("Language")))
        val targets = listOf("system" to L("Follow system")) + Languages.targets.map { it.code to it.name }
        page.addView(ui.group(listOf(
            choiceRow(L("Translate to"), targets, s.target) { s.target = it; app.saveSettings() },
            choiceRow(L("Notes language"), listOf("system" to L("Same as subtitles")) + Languages.targets.map { it.code to it.name }, s.notesLanguage) { s.notesLanguage = it; app.saveSettings() },
            choiceRow(L("App language"), listOf("system" to L("Follow system"), "en" to "English", "fa" to "فارسی", "fr" to "Français"), s.uiLanguage) {
                s.uiLanguage = it; app.saveSettings(); app.loadStrings(); shown = null; recreate()
            })))

        // Listening switches: speaker identification runs locally on-device when native voiceprint library loads.
        page.addView(ui.sectionLabel(L("Listening")))
        val voicesHere = app.listen.speakers?.available == true
        page.addView(ui.group(listOf(
            ui.switchRow(L("Speaker identification"), if (voicesHere) L("Labels lines Speaker 1, 2… by voice, on this phone only") else L("Shows speakers told apart on Mac and Windows. This phone can't tell voices apart yet."),
                      s.speakerVoices) { s.speakerVoices = it; app.saveSettings() },
            ui.switchRow(L("Save meeting audio"), L("Kept on this phone only. Play it back in the record."), s.recordAudio) { s.recordAudio = it; app.saveSettings() },
            // Fix misheard words: switches and the word list.
            ui.listRow(L("Word list"), if (s.fixMisheard && app.ai.usable) L("Fix misheard words live") else L("Off"),
                       trailing = value(if (app.vocabulary.terms.isEmpty()) "" else "${app.vocabulary.terms.size}")) {
                startActivity(Intent(this, WordListActivity::class.java))
            })))

        // Voice they hear: the voice for the language they speak now, chosen per language on its own page.
        page.addView(ui.sectionLabel(L("Me · In person")))
        val their = app.listen.theirLanguage
        val theirVoice = VoiceCatalog.option(app.voiceId(their), their, app.ai.config())
        val english = VoiceCatalog.option(app.voiceId("en"), "en", app.ai.config())
        page.addView(ui.group(listOf(
            ui.switchRow(L("Translate what I say for them"), L("Hold to speak; let go and it's read aloud in their language"), s.speakBack) { s.speakBack = it; app.saveSettings() },
            ui.listRow(L("Voice they hear"), if (app.ai.usable) L("Each language remembers its voice") else L("Add an AI Service key for a more natural voice"),
                       trailing = value(theirVoice?.let { VoicesActivity.name(it) } ?: L("Phone voice"))) {
                startActivity(Intent(this, VoicesActivity::class.java).putExtra("id", their))
            },
            ui.listRow(L("Try it"), when (english?.id) {
                           null, VoiceCatalog.PHONE -> L("Hear an English sentence in the phone's voice")
                           else -> Strings.LF("Hear an English sentence in %@'s voice", english.name)
                       },
                       trailing = ui.icon(R.drawable.i_play, 20, Palette.ink), chevron = false) { tryVoice() })))

        page.addView(ui.sectionLabel(L("Over other apps")))
        val rows = mutableListOf<View>(
            ui.switchRow(L("Floating window"), L("Show subtitles or notes when using other apps"), s.overlay) { s.overlay = it; app.saveSettings(); if (!it) app.overlay.hide() },
            choiceRow(L("Style"), listOf("notes" to L("Live notes"), "subtitles" to L("Subtitle bar")), s.view) { app.setView(it) },
            ui.switchRow(L("Show when sharing screen"), L("When off, the floating window is hidden from screenshots and recordings"), s.showInCapture) { s.showInCapture = it; app.saveSettings(); app.overlay.rebuild() })
        if (!app.canOverlay) rows.add(0, ui.listRow(L("Allow “Display over other apps”"), null, leading = ui.icon(R.drawable.i_pip, 22, Palette.link)) {
            OverlayGuideActivity.open(this, direct = true)
        })
        page.addView(ui.group(rows))

        // Silence-based automatic meeting end (Android cannot observe another app's microphone).
        page.addView(ui.sectionLabel(L("End Meeting")))
        val endRows = mutableListOf<View>(
            choiceRow(L("When no one speaks"), listOf("prompt" to L("Ask, then end"), "end" to L("End"), "off" to L("Keep going")), s.silenceEnd,
                      helper = L("Counts recognized words, not background music")) { s.silenceEnd = it; app.saveSettings() })
        if (s.silenceEnd != "off") endRows.add(choiceRow(L("Silent for"), listOf(5, 10, 15, 30).map { "$it" to Strings.LF("%lld min", it) },
                                                       "${s.silenceMinutes.toInt()}") { s.silenceMinutes = it.toDouble(); app.saveSettings() })
        page.addView(ui.group(endRows))

        // After the meeting: save to folder (FolderExportViews).
        FolderExportViews.section(this, ui, page)

        page.addView(ui.sectionLabel(L("Other")))
        page.addView(ui.group(listOf(
            ui.listRow(L("Import a recording or video"), L("Turn it into a meeting record")) { startActivity(Intent(this, ImportActivity::class.java)) },
            ui.listRow(L("Replay intro guide")) { startActivity(Intent(this, OnboardingActivity::class.java)) }) +
            // Android 13+ can add the tile from here; older versions edit Quick Settings by hand.
            (if (android.os.Build.VERSION.SDK_INT >= 33) listOf(ui.listRow(L("Add to Quick Settings"), L("Pull down from the top to start or end listening in one tap")) { addTile() }) else emptyList()) +
            listOf(updateRow())))
        val version = packageManager.getPackageInfo(packageName, 0).versionName
        page.addView(ui.helper("${L("Dragonfly")} $version · Android").apply { gravity = Gravity.CENTER; setPadding(0, ui.dp(20), 0, 0) })
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == FolderExportViews.PICK) { shown = null; FolderExportViews.picked(this, resultCode, data) }
    }

    /// Check for updates: its answer on the right; with a new version found, tapping downloads it.
    private fun updateRow(): View {
        val u = dragonfly.updates
        val found = u.available
        val trailing = when {
            found != null -> ui.text(Strings.LF("Version %@ is available", found.version), 15f, Palette.link, bold = true, lines = 1)
            u.manual != null -> value(u.manual!!)
            else -> null
        }
        return ui.listRow(L("Check for Updates"), trailing = trailing, chevron = false) { if (found != null) u.download() else u.checkNow() }
    }

    private fun addTile() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        getSystemService(android.app.StatusBarManager::class.java).requestAddTileService(
            android.content.ComponentName(this, ListenTile::class.java), L("Dragonfly"),
            android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_notification), mainExecutor) { result ->
            Log.d("tile: add request result $result")
        }
    }

    /// A row showing its current value; tapping lists the choices.
    private fun choiceRow(label: String, options: List<Pair<String, String>>, selected: String, helper: String? = null, changed: (String) -> Unit) =
        ui.listRow(label, helper, trailing = value(options.firstOrNull { it.first == selected }?.second ?: selected)) {
            ui.choose(this, label, options, selected) { changed(it); shown = null; build() }
        }

    /// A sample of how my words will sound to them, in English's voice.
    private fun tryVoice() {
        val app = dragonfly
        app.previewVoice(app.voiceId("en"), "en", SAMPLE) { android.widget.Toast.makeText(this, it, android.widget.Toast.LENGTH_SHORT).show() }
    }

    companion object {
        const val SAMPLE = "Could you send the revised quote by Friday? We can sign next week."

        /// Debug (`export pick`): open the folder picker once settings is in front.
        var pickFolder = false

        fun paste(box: android.widget.EditText) {
            val clip = box.context.getSystemService(ClipboardManager::class.java).primaryClip
            val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(box.context)?.toString()?.trim()
            if (!text.isNullOrEmpty()) {
                box.setText(text); box.setSelection(text.length)
                // A secret: don't leave API keys on the clipboard for the next app (or keyboard history).
                if (text.startsWith("sk-") || text.startsWith("AIza") || text.startsWith("AQ.")) {
                    try { box.context.getSystemService(ClipboardManager::class.java).clearPrimaryClip() } catch (_: Exception) {}
                }
            }
        }
    }
}
