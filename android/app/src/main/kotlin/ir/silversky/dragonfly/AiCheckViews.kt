package ir.silversky.dragonfly

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.ConnectivityManager
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import dragonfly.AICheck
import dragonfly.AICheck.Reason
import dragonfly.AICheck.State
import dragonfly.AICheck.StepID
import dragonfly.Provider
import dragonfly.Strings
import dragonfly.Strings.L
import dragonfly.Strings.LF

/// The AI service's check, step by step: Settings > AI Service and onboarding show the same list;
/// the home card and the Start Listening sheet say the same in fewer words. Every step that ran
/// shows its result; the one that failed says why in one line and offers the one thing that fixes it.
object AiCheckViews {
    /// "Busy, retrying": a passing state that still deserves a word.
    val warn = Color.parseColor("#8A5900")
    val warnPale = Color.parseColor("#FFF4D6")
    val ok = Color.parseColor("#1E7B45")
    val okPale = Color.parseColor("#E3F3E8")

    /// The steps show while something is wrong or being checked; all passed folds into one line.
    fun showSteps(c: AICheck) = c.running || c.failure != null || c.busy || (c.at != null && !c.passed)

    /// The list of steps. `recheck`: "Check again" in the failed step (onboarding; settings have
    /// their own row). `changeKey` opens the key field.
    fun steps(a: Activity, ui: Ui, recheck: Boolean, changeKey: () -> Unit): LinearLayout {
        val app = a.dragonfly
        val ai = app.ai
        val c = ai.aiCheck
        val cfg = ai.config()
        val box = ui.stack(0)
        c.steps.forEachIndexed { i, step ->
            val st = step.state
            val row = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(ui.dp(16), ui.dp(12), ui.dp(16), ui.dp(12))
            }
            row.addView(icon(ui, st), LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)).apply { topMargin = ui.dp(1) })
            val faint = st == State.Skipped || st == State.Untested
            val texts = ui.stack(4, ui.text(AICheck.title(step.id, ai.serviceHost), 15f, if (faint) Palette.tertiary else Palette.ink, medium = true))
            if (st is State.Ok && step.id == StepID.Text) texts.addView(ui.text(AiServiceActivity.short(cfg.textModel), 13f, Palette.tertiary, lines = 1))
            if (st is State.Ok && step.id == StepID.Hear) texts.addView(ui.text(AiServiceActivity.short(cfg.hearModel), 13f, Palette.tertiary, lines = 1))
            if (st is State.Fail || st == State.Busy) problem(a, ui, texts, st == State.Busy, recheck, changeKey)
            row.addView(texts, ui.weight().apply { leftMargin = ui.dp(12) })
            if (st is State.Ok && st.seconds != null)
                row.addView(ui.text(LF("%@ s", "%.1f".format(Strings.locale, st.seconds)), 13f, Palette.tertiary, lines = 1).apply { fontFeatureSettings = "tnum" })
            row.contentDescription = AICheck.title(step.id, ai.serviceHost)
            if (i > 0) box.addView(ui.divider())
            box.addView(row)
        }
        return box
    }

    private fun icon(ui: Ui, s: State): View {
        val (glyph, fg, bg) = when (s) {
            is State.Ok -> Triple("✓", ok, okPale)
            is State.Fail -> Triple("✕", Palette.link, Palette.accentPale)
            State.Busy -> Triple("!", warn, warnPale)
            State.Running -> Triple("…", Palette.link, Palette.accentPale)
            else -> Triple("–", Palette.tertiary, Palette.ground)
        }
        return ui.text(glyph, 12f, fg, bold = true).apply { gravity = Gravity.CENTER; background = ui.rounded(bg, 11) }
    }

    /// Why it failed, the proxy hint when it's the network, and the fix: one dark button, at most one other.
    private fun problem(a: Activity, ui: Ui, into: LinearLayout, busy: Boolean, recheck: Boolean, changeKey: () -> Unit) {
        val ai = a.dragonfly.ai
        ai.checkMessage()?.let { into.addView(ui.text(it, 13f, if (busy) warn else Palette.link)) }
        ai.aiCheck.proxyLine(ai.serviceLabel, ai.serviceHost)?.let {
            into.addView(ui.text(it, 13f, Palette.body).apply {
                background = ui.rounded(Palette.ground, 10)
                setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
            }, ui.lp(top = 4))
        }
        val acts = actions(a, recheck, changeKey)
        if (acts.isEmpty()) return
        val buttons = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        acts.forEachIndexed { i, (title, run) ->
            buttons.addView(ui.button(title, if (i == 0) "primary" else "quiet", height = 40) { run() },
                            LinearLayout.LayoutParams(-2, -2).apply { if (i > 0) leftMargin = ui.dp(8) })
        }
        into.addView(buttons, ui.lp(top = 6))
    }

    /// One primary fix and at most one other, by why it failed.
    fun actions(a: Activity, recheck: Boolean, changeKey: () -> Unit): List<Pair<String, () -> Unit>> {
        val app = a.dragonfly
        val ai = app.ai
        val f = ai.aiCheck.failure ?: return emptyList()
        val p = ai.provider
        val again = if (recheck) listOf(L("Check again") to { app.recheck() }) else emptyList()
        return when (f.reason) {
            // A server on the local network: the proxy help has nothing to say.
            Reason.Unreachable -> if (ai.unreachableNearby()) again else listOf<Pair<String, () -> Unit>>(L("How to set up a proxy") to { open(a, helpUrl()) }) + again
            Reason.Blocked -> if (ai.unreachableNearby()) again else buildList {
                if (p.id != "parspack") add(L("Switch to ParsPack") to { app.setAiProvider("parspack") })
                add(L("How to set up a proxy") to { open(a, helpUrl()) })
                if (size < 2) addAll(again)
            }
            Reason.InvalidKey, Reason.MgmtKey ->
                listOf<Pair<String, () -> Unit>>(L("Change Key") to changeKey) + (p.site?.let { listOf<Pair<String, () -> Unit>>(LF("Open %@", p.name) to { open(a, it) }) } ?: emptyList())
            Reason.ApiDisabled -> listOf(
                L("Open Google Cloud Console") to { open(a, "https://console.cloud.google.com/apis/library/aiplatform.googleapis.com") },
                L("Change Key") to changeKey,
            )
            Reason.NoCredit -> listOf<Pair<String, () -> Unit>>(L("Add credits") to { open(a, topUp(p)) }) + again
            Reason.NoModel -> ai.recommended(StepID.Text)?.let { listOf<Pair<String, () -> Unit>>(LF("Use recommended %@", AiServiceActivity.short(it)) to { app.useRecommended("text") }) } ?: again
            Reason.Deaf -> ai.recommended(StepID.Hear)?.let { listOf<Pair<String, () -> Unit>>(LF("Use recommended %@", AiServiceActivity.short(it)) to { app.useRecommended("hear") }) } ?: again
            Reason.ServerError -> again
            Reason.BadAddress, Reason.NoJSON, Reason.Busy -> emptyList()
        }
    }

    /// Where to add money or manage keys for the current provider.
    fun topUp(p: Provider) = when (p.id) {
        "openrouter" -> "https://openrouter.ai/settings/credits"
        "gemini" -> "https://aistudio.google.com/apikey"
        "parspack" -> "https://docs.parspack.com/ai-studio/api-keys/"
        else -> p.site ?: "https://silversky.ir/dragonfly"
    }

    /// The website's help page.
    fun helpUrl(): String = "https://silversky.ir/dragonfly"

    fun open(a: Context, url: String) {
        try { a.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: Exception) {}
    }

    /// All passed, in one line: "Connected · text 1.8 s · hearing 0.9 s", or when the newest
    /// evidence came from a meeting, "Working · used in a meeting 12 min ago". Null otherwise.
    fun summary(c: AICheck): String? {
        if (!c.passed || c.busy) return null
        val at = c.at
        if (c.passive && at != null) return L("Working") + " · " +
            (if (System.currentTimeMillis() - at < 60_000) L("used in a meeting just now") else LF("used in a meeting %@", relative(at)))
        val text = (c[StepID.Text] as? State.Ok)?.seconds
        val hear = (c[StepID.Hear] as? State.Ok)?.seconds
        val parts = listOfNotNull(text?.let { LF("text %@ s", "%.1f".format(Strings.locale, it)) }, hear?.let { LF("hearing %@ s", "%.1f".format(Strings.locale, it)) })
        return (listOf(L("Connected")) + parts).joinToString(" · ")
    }

    /// Relative timestamp in the app's language (not the phone's, which may differ).
    fun relative(at: Long): String {
        val f = android.icu.text.RelativeDateTimeFormatter.getInstance(android.icu.util.ULocale.forLocale(Strings.locale), null,
            android.icu.text.RelativeDateTimeFormatter.Style.SHORT, android.icu.text.DisplayContext.CAPITALIZATION_NONE)
        val minutes = (System.currentTimeMillis() - at) / 60_000
        return when {
            minutes < 1 -> f.format(android.icu.text.RelativeDateTimeFormatter.Direction.PLAIN, android.icu.text.RelativeDateTimeFormatter.AbsoluteUnit.NOW)
            minutes < 60 -> f.format(minutes.toDouble(), android.icu.text.RelativeDateTimeFormatter.Direction.LAST, android.icu.text.RelativeDateTimeFormatter.RelativeUnit.MINUTES)
            minutes < 60 * 24 -> f.format((minutes / 60).toDouble(), android.icu.text.RelativeDateTimeFormatter.Direction.LAST, android.icu.text.RelativeDateTimeFormatter.RelativeUnit.HOURS)
            else -> f.format((minutes / 1440).toDouble(), android.icu.text.RelativeDateTimeFormatter.Direction.LAST, android.icu.text.RelativeDateTimeFormatter.RelativeUnit.DAYS)
        }
    }

    // MARK: Home card (there is no tray: the card sits where the update card does)

    /// Title and detail when the user must fix something; null otherwise. On a phone the service
    /// hears too, so most failures stop listening, not just the notes.
    fun cardWords(app: DragonflyApp): Pair<String, String>? {
        val ai = app.ai
        val c = ai.aiCheck
        if (!ai.hasKey || !c.needsUser || c.running) return null
        val name = ai.serviceLabel
        val cfg = ai.config()
        val f = c.failure ?: return c.balanceLine(name)?.let { it to L("Listening stops when it runs out") }
        if (f.reason == Reason.Unreachable) return LF("Can't connect to %@", name) to L("Listening needs this fixed first")
        if (f.reason == Reason.Blocked) return LF("%@ blocked access from this network", name) to L("Listening needs this fixed first")
        return c.blocking(name, cfg.textModel, cfg.hearModel)
    }

    fun card(a: Activity, ui: Ui): View? {
        val (title, detail) = cardWords(a.dragonfly) ?: return null
        return LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = ui.rounded(Palette.card, 22)
            setPadding(ui.dp(16), ui.dp(12), ui.dp(8), ui.dp(12))
            addView(ui.tile(R.drawable.i_info, 40, Palette.accentPale, Palette.link).apply { background = ui.rounded(Palette.accentPale, 20) })
            addView(ui.stack(2, ui.text(title, 15f, Palette.ink, medium = true), ui.helper(detail)), ui.weight().apply { leftMargin = ui.dp(12) })
            addView(ui.textButton(L("Settings")) { a.startActivity(Intent(a, AiServiceActivity::class.java)) })
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
    }

    // MARK: Start listening

    /// Start listening stops only on a failure already known: a hear model that takes no audio, or
    /// a service that still can't be reached after one more look. Anything else just starts.
    fun start(a: Activity, kind: String) {
        val app = a.dragonfly
        val ai = app.ai
        // Already looking (the re-check below takes up to 20 s offline): one sheet, not two.
        if (ai.aiCheck.running) return
        when (ai.aiCheck.failure?.reason) {
            Reason.Deaf -> deafSheet(a, kind)
            Reason.Unreachable, Reason.Blocked -> {
                app.startProblem = L("Checking…"); app.changed()
                app.background.execute {
                    ai.check()
                    app.main.post {
                        app.startProblem = null; app.changed()
                        if (a.isFinishing || a.isDestroyed) return@post
                        when (ai.aiCheck.failure?.reason) {
                            Reason.Unreachable, Reason.Blocked -> unreachableSheet(a, kind)
                            Reason.Deaf -> deafSheet(a, kind)
                            else -> app.startListening(a, kind, gate = false)
                        }
                    }
                }
            }
            else -> app.startListening(a, kind, gate = false)
        }
    }

    /// Whether Start Listening must stop and say why first (the tile hands it to the home screen).
    fun blocks(app: DragonflyApp) = app.ai.aiCheck.failure?.reason.let { it == Reason.Deaf || it == Reason.Unreachable || it == Reason.Blocked }

    private fun deafSheet(a: Activity, kind: String) {
        val app = a.dragonfly
        val ui = Ui(a)
        val cfg = app.ai.config()
        val model = AiServiceActivity.short(cfg.hearModel)
        val rec = app.ai.recommended(StepID.Hear)
        lateinit var d: android.app.Dialog
        val body = ui.stack(0, ui.text(LF("%@ takes text only. Switch to the recommended model to start listening.", model), 15f, Palette.secondary).apply { gravity = Gravity.CENTER; setPadding(ui.dp(12), 0, ui.dp(12), 0) })
        body.addView(buttons(ui, L("Settings") to { d.dismiss(); a.startActivity(Intent(a, AiServiceActivity::class.java)) },
            rec?.let { L("Switch and Start") to { d.dismiss(); app.useRecommended("hear"); app.startListening(a, kind, gate = false) } }), ui.lp(top = 18))
        d = ui.sheet(a, LF("%@ can't hear audio right now", model), body)
        d.show()
    }

    private fun unreachableSheet(a: Activity, kind: String) {
        val app = a.dragonfly
        val ai = app.ai
        val ui = Ui(a)
        val blocked = ai.aiCheck.failure?.reason == Reason.Blocked
        lateinit var d: android.app.Dialog
        val body = ui.stack(10)
        ai.checkMessage()?.let { body.addView(ui.text(it, 15f, Palette.secondary).apply { gravity = Gravity.CENTER }) }
        ai.aiCheck.proxyLine(ai.serviceLabel, ai.serviceHost)?.let {
            body.addView(ui.text(it, 14f, Palette.body).apply { background = ui.rounded(Palette.ground, 12); setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10)) })
        }
        body.addView(ui.textButton(L("How to set up a proxy")) { open(a, helpUrl()) }.apply {
            layoutParams = LinearLayout.LayoutParams(-2, -2).apply { gravity = Gravity.CENTER_HORIZONTAL }
        })
        body.addView(buttons(ui, L("Settings") to { d.dismiss(); a.startActivity(Intent(a, AiServiceActivity::class.java)) },
            L("Check Again and Start") to { d.dismiss(); start(a, kind) }), ui.lp(top = 8))
        val title = if (blocked) LF("%@ blocked access from this network", ai.serviceName) else LF("Can't connect to %@", ai.serviceName)
        d = ui.sheet(a, title, body)
        d.show()
    }

    /// The fix on top, full width: side by side, English cuts "Check Again and Start" short.
    private fun buttons(ui: Ui, quiet: Pair<String, () -> Unit>, primary: Pair<String, () -> Unit>?) = ui.stack(10).apply {
        if (primary != null) addView(ui.button(primary.first, "primary") { primary.second() })
        addView(ui.button(quiet.first, "quiet") { quiet.second() })
    }

    // MARK: Proxy (read only, to word the hint; the app never sets or uses a proxy of its own)

    /// A proxy set on the network in use (Wi-Fi proxy, or a VPN app's), or for the whole phone.
    fun proxyHint(context: Context): AICheck.ProxyHint {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val link = try { cm?.getLinkProperties(cm.activeNetwork)?.httpProxy } catch (_: Exception) { null }
        val global = try { cm?.defaultProxy } catch (_: Exception) { null }
        val prop = System.getProperty("https.proxyHost") ?: System.getProperty("http.proxyHost")
        val on = link?.host?.isNotEmpty() == true || link?.pacFileUrl?.let { it != Uri.EMPTY } == true ||
            global?.host?.isNotEmpty() == true || !prop.isNullOrEmpty()
        dragonfly.Log.d("ai: proxy link=${link != null} global=${global != null} property=${!prop.isNullOrEmpty()} -> ${if (on) "on" else "none"}")
        return if (on) AICheck.ProxyHint.SystemOn else AICheck.ProxyHint.None
    }
}
