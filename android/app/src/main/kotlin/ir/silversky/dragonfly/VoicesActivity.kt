package ir.silversky.dragonfly

import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import dragonfly.Strings
import dragonfly.Strings.L
import dragonfly.VoiceCatalog
import dragonfly.VoiceOption

/// Voice they hear (Settings > Me · In person): each language remembers its own voice
/// (`speakVoices`); the list shows the AI service's voices, then the phone's voice, each with a
/// preview button. Opened on the language they speak now (`id` extra); the pill switches language.
class VoicesActivity : Activity() {
    private lateinit var ui: Ui
    private lateinit var page: LinearLayout
    private var unobserve: (() -> Unit)? = null
    private var shown: String? = null
    private lateinit var language: String

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ui = Ui(this)
        language = intent.getStringExtra("id") ?: dragonfly.listen.theirLanguage
        page = ui.stack(0).apply { setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(24)) }
        setContentView(ui.screen(this, L("Voice they hear"), back = true, ground = Palette.ground, body = page))
    }

    override fun onResume() { super.onResume(); unobserve = dragonfly.observe(::build); shown = null; build() }
    override fun onPause() { super.onPause(); unobserve?.invoke(); unobserve = null }

    private val now get() = dragonfly.listen.theirLanguage

    private fun build() {
        val app = dragonfly
        val ai = app.ai
        val chosen = app.voiceId(language)
        val key = listOf(language, chosen, app.previewing, ai.keyState, ai.provider.id, ai.speaks, app.settings.speakVoices, Strings.language).joinToString("|")
        if (key == shown) return
        shown = key
        page.removeAllViews()

        val current = VoiceCatalog.key(language) == VoiceCatalog.key(now)
        val head = ui.row(10,
            ui.helper(if (current) L("Each language remembers its voice") else Strings.LF("Used when they speak %@", VoiceCatalog.title(language))).apply { layoutParams = ui.weight() },
            pill(VoiceCatalog.title(language) + if (current) L(" (now)") else ""))
        head.setPadding(ui.dp(4), ui.dp(4), 0, ui.dp(10))
        page.addView(head)

        val rows = VoiceCatalog.options(language, ai.config()).map { voiceRow(it, chosen) }
        page.addView(ui.group(rows))
        page.addView(ui.helper(footnote(), Palette.tertiary).apply { setPadding(ui.dp(4), ui.dp(10), ui.dp(4), 0) })
    }

    /// The language menu: the language they speak now is marked.
    private fun pill(label: String) = ui.row(6,
        ui.text(label, 14f, Palette.ink, medium = true, lines = 1),
        ui.icon(R.drawable.i_chevron_down, 16, Palette.tertiary)).apply {
        setPadding(ui.dp(14), ui.dp(8), ui.dp(12), ui.dp(8))
        minimumHeight = ui.dp(40)
        contentDescription = label
        ui.tappable(this, 20, ui.rounded(Palette.card, 20, stroke = Palette.line)) {
            val nowKey = VoiceCatalog.key(now)
            ui.choose(this@VoicesActivity, L("Voice they hear"),
                      VoiceCatalog.languages.map { (k, t) -> k to t + if (k == nowKey) L(" (now)") else "" },
                      VoiceCatalog.key(language)) { language = if (it == "zh") "zh-CN" else it; shown = null; build() }
        }
    }

    private fun voiceRow(v: VoiceOption, chosen: String): View {
        val app = dragonfly
        val selected = v.id == chosen
        val usable = v.id == VoiceCatalog.PHONE || app.ai.speaks
        val row = ui.listRow(name(v), if (usable) VoicesActivity.summary(v) else L("Needs key"),
                             leading = playButton(v.id, selected, usable), trailing = radio(selected), chevron = false) {
            if (!usable) return@listRow
            app.settings.speakVoices[VoiceCatalog.key(language)] = v.id
            app.saveSettings()
            shown = null; build()
        }
        if (selected) row.background = ui.ripple(GradientDrawable().apply { setColor(Palette.accentPale) })
        if (!usable) row.alpha = 0.5f
        row.isSelected = selected
        return row
    }

    /// Preview: a round play button (accent when the voice is chosen), a spinner while it plays.
    private fun playButton(id: String, highlighted: Boolean, enabled: Boolean): View {
        val app = dragonfly
        val playing = app.previewing == id
        return FrameLayout(this).apply {
            contentDescription = L("Preview")
            background = ui.rounded(if (highlighted) Palette.accent else Palette.ground, 18)
            if (playing) addView(ProgressBar(context, null, android.R.attr.progressBarStyleSmall).apply {
                indeterminateTintList = ColorStateList.valueOf(if (highlighted) Color.WHITE else Palette.accent)
            }, FrameLayout.LayoutParams(ui.dp(18), ui.dp(18), Gravity.CENTER))
            else addView(ui.icon(R.drawable.i_play, 16, if (highlighted) Color.WHITE else Palette.ink), FrameLayout.LayoutParams(ui.dp(16), ui.dp(16), Gravity.CENTER))
            layoutParams = LinearLayout.LayoutParams(ui.dp(36), ui.dp(36))
            if (enabled && !playing) ui.tappable(this, 18, background) {
                app.previewVoice(id, language) { android.widget.Toast.makeText(this@VoicesActivity, it, android.widget.Toast.LENGTH_SHORT).show() }
            }
        }
    }

    private fun radio(on: Boolean) = FrameLayout(this).apply {
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setStroke(ui.dp(2), if (on) Palette.accent else Palette.outline) }
        if (on) addView(ui.dot(Palette.accent, 10), FrameLayout.LayoutParams(ui.dp(10), ui.dp(10), Gravity.CENTER))
        minimumWidth = ui.dp(20); minimumHeight = ui.dp(20)
        layoutParams = LinearLayout.LayoutParams(ui.dp(20), ui.dp(20))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    private fun footnote(): String {
        val ai = dragonfly.ai
        return if (ai.speaks) Strings.LF("Falls back to the phone's voice if %@ is unavailable", ai.serviceName)
        else L("This service has no voice; using the phone's voice")
    }

    companion object {
        /// The name a voice shows by (the phone's voice is localized UI text).
        fun name(v: VoiceOption): String = if (v.id == VoiceCatalog.PHONE) L(v.name) else v.name

        /// Voice tags joined with a dot ("Female · Gemini" or "On-device · Fastest").
        fun summary(v: VoiceOption): String = when {
            v.id == VoiceCatalog.PHONE -> listOf(L("On-device"), L("Fastest")).joinToString(" · ")
            else -> v.tags.map { L(it) }.joinToString(" · ")
        }
    }
}
