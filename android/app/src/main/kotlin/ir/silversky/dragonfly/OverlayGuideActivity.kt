package ir.silversky.dragonfly

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import dragonfly.Log
import dragonfly.Strings.L

/// Display over other apps: asked for, and when Android holds it back, unlocked step by step.
///
/// Android 15+ holds this switch back from apps installed from a file (downloaded by a browser or
/// chat app, or opened in a file manager): it shows  and refuses once with …, and
/// only after that refusal does app info's ⋮ menu offer Settings. Checked in the emulator:
/// Android 15 and 16 hold it back; 14 (where 13's restriction covers accessibility and
/// notification access only) and 10 don't. Store and USB installs aren't held back. Android
/// doesn't tell an app whether it is held back, so the guide judges by the version, how it was
/// installed and the switch still being off when the person comes back.
class OverlayGuideActivity : Activity() {
    private enum class Stage { Ask, Retry, Unlock, LastStep, Xiaomi, Done }

    private lateinit var ui: Ui
    private var tried = false        // the overlay switch's page has been opened
    private var unlockOpened = false // app info (for ⋮ › Settings) has been opened
    private var shown: Stage? = null
    private val watch get() = intent.getBooleanExtra("watch", false)
    private val direct get() = intent.getBooleanExtra("direct", false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ui = Ui(this)
        tried = savedInstanceState?.getBoolean("tried") ?: false
        unlockOpened = savedInstanceState?.getBoolean("unlockOpened") ?: false
        // From a row that already says what it's for (onboarding, settings): straight to the switch.
        if (savedInstanceState == null && direct && !dragonfly.canOverlay) openSwitch()
    }

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putBoolean("tried", tried); out.putBoolean("unlockOpened", unlockOpened)
    }

    override fun onResume() {
        super.onResume()
        val stage = when {
            dragonfly.canOverlay -> if (direct && !watch) { finish(); return } else Stage.Done
            !tried -> if (direct) return else Stage.Ask
            xiaomi -> Stage.Xiaomi
            restrictedLikely(this) -> if (unlockOpened) Stage.LastStep else Stage.Unlock
            else -> Stage.Retry
        }
        if (stage == shown) return
        shown = stage
        Log.d("overlay guide: $stage (sdk=${Build.VERSION.SDK_INT} source=${installSource(this)} maker=${Build.MANUFACTURER})")
        show(stage)
    }

    private fun openSwitch() {
        tried = true
        unlockOpened = false
        start(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
    }

    private fun openAppInfo() {
        unlockOpened = true
        start(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
    }

    /// Xiaomi's own permission page (Other), else app info.
    private fun openXiaomi() {
        tried = true
        val miui = Intent("miui.intent.action.APP_PERM_EDITOR").putExtra("extra_pkgname", packageName)
        if (!start(miui)) start(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
    }

    private fun start(i: Intent): Boolean = try { startActivity(i); true } catch (_: Exception) { false }

    private fun done() {
        val app = dragonfly
        if (watch && app.listen.listening) {
            app.overlayThisMeeting = true
            app.overlayClosed = false
            moveTaskToBack(true)
        }
        finish()
    }

    // MARK: Screens

    private fun show(stage: Stage) {
        val body = ui.stack(0)
        val bottom: View
        when (stage) {
            Stage.Ask -> {
                body.addView(preview(), ui.lp(top = 8, height = ui.dp(168)))
                body.addView(ui.title(L("Subtitles on top of the video"), 26f), ui.lp(top = 24))
                body.addView(ui.text(L("Turn on “Display over other apps”. It's only used for the subtitle card."), 15f, Palette.secondary), ui.lp(top = 8))
                bottom = ui.stack(4, ui.button(L("Open Settings"), "primary") { openSwitch() },
                                     ui.textButton(L("Not now, watch in Dragonfly")) { finish() }).apply {
                    setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(20)); background = ui.rounded(Palette.card, 0)
                }
            }
            Stage.Retry -> {
                body.addView(ui.title(L("Not on yet"), 26f), ui.lp(top = 4))
                body.addView(ui.text(L("Find Dragonfly in the list and turn it on."), 15f, Palette.secondary), ui.lp(top = 8))
                bottom = ui.bottomBar(ui.button(L("Watch in Dragonfly"), "quiet") { finish() }, ui.button(L("Try again"), "primary") { openSwitch() })
            }
            Stage.Unlock, Stage.LastStep -> {
                val last = stage == Stage.LastStep
                body.addView(ui.title(L("Android is holding this switch back"), 26f), ui.lp(top = 4))
                body.addView(ui.text(L("For apps installed from a browser or chat app, Android asks you to unlock it once."), 15f, Palette.secondary), ui.lp(top = 8))
                body.addView(steps(
                    step(1, L("Tap the switch once; Android says access was denied"), done = true),
                    step(2, L("Open App info, tap ⋮ at the top right › “Allow restricted settings”, then confirm with your screen lock"), done = last, extra = if (last) null else menuSketch()),
                    step(3, L("Back in “Display over other apps”, turn Dragonfly on"), current = last),
                ), ui.lp(top = 20))
                if (!last) body.addView(ui.helper(L("No ⋮? Tap the switch once first: the menu only appears after Android refuses it.")), ui.lp(top = 14))
                bottom = ui.bottomBar(ui.button(L("Watch in Dragonfly"), "quiet") { finish() },
                    if (last) ui.button(L("Open the switch"), "primary") { openSwitch() } else ui.button(L("Open App info"), "primary") { openAppInfo() })
            }
            Stage.Xiaomi -> {
                body.addView(ui.badge(L("Xiaomi HyperOS"), Palette.secondary, Palette.card), ui.lp(top = 4, width = -2))
                body.addView(ui.title(L("Two more switches"), 26f), ui.lp(top = 10))
                body.addView(ui.text(L("Xiaomi keeps it under “Other permissions” and also needs pop-ups from the background."), 15f, Palette.secondary), ui.lp(top = 8))
                body.addView(steps(
                    step(1, L("Tap “Open permissions” below"), current = true),
                    step(2, L("Under “Other permissions”, allow “Display pop-up windows” and “Display pop-up windows while running in the background”")),
                    step(3, L("If it says “Restricted setting”, unlock it first from ⋮ at the top right of App info")),
                ), ui.lp(top = 20))
                body.addView(ui.helper(L("Names vary a little by version: look for the one about pop-up windows.")), ui.lp(top = 14))
                bottom = ui.bottomBar(ui.button(L("Watch in Dragonfly"), "quiet") { finish() }, ui.button(L("Open permissions"), "primary") { openXiaomi() })
            }
            Stage.Done -> {
                body.gravity = Gravity.CENTER_HORIZONTAL
                body.addView(FrameLayout(this).apply {
                    background = ui.rounded(Palette.accentPale, 36)
                    addView(ui.icon(R.drawable.i_check, 34, Palette.accent), FrameLayout.LayoutParams(ui.dp(34), ui.dp(34), Gravity.CENTER))
                }, LinearLayout.LayoutParams(ui.dp(72), ui.dp(72)).apply { topMargin = ui.dp(48) })
                body.addView(ui.title(L("Done. Subtitles will float over the video"), 24f).apply { gravity = Gravity.CENTER }, ui.lp(top = 20))
                body.addView(ui.text(L("Go back to the video to see the subtitle card; drag it to a corner to tuck it away."), 15f, Palette.secondary).apply { gravity = Gravity.CENTER }, ui.lp(top = 8))
                val back = watch && dragonfly.listen.listening
                bottom = ui.bottomBar(ui.button(if (back) L("Back to the video") else L("Done"), "primary") { done() })
            }
        }
        body.setPadding(ui.dp(24), 0, ui.dp(24), ui.dp(24))
        setContentView(ui.screen(this, null, back = true, ground = Palette.ground, bottom = bottom, body = body))
    }

    /// A video with the subtitle card over it: what the switch is for.
    private fun preview() = FrameLayout(this).apply {
        background = ui.rounded(Palette.ink, 20)
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        addView(ui.icon(R.drawable.i_play, 40, Palette.outline), FrameLayout.LayoutParams(ui.dp(40), ui.dp(40), Gravity.CENTER_HORIZONTAL).apply { topMargin = ui.dp(34) })
        addView(ui.stack(2, ui.text("Let's move the launch to next Thursday.", 11f, Palette.secondary, lines = 1),
                            ui.text(L("Let's move the launch to next Thursday."), 15f, Palette.ink, bold = true, lines = 1)).apply {
            background = ui.rounded(Palette.card, 14); setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
        }, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM).apply { setMargins(ui.dp(16), 0, ui.dp(16), ui.dp(16)) })
    }

    private fun steps(vararg rows: View) = ui.stack(0).apply {
        background = ui.rounded(Palette.card, 20)
        setPadding(ui.dp(18), ui.dp(4), ui.dp(18), ui.dp(4))
        rows.forEachIndexed { i, r ->
            if (i > 0) addView(ui.divider(), LinearLayout.LayoutParams(-1, 1))
            addView(r)
        }
    }

    /// One numbered step: a ✓ once done, filled while it's the one to do now.
    private fun step(n: Int, text: String, done: Boolean = false, current: Boolean = false, extra: View? = null) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        setPadding(0, ui.dp(14), 0, ui.dp(14))
        val mark = FrameLayout(context).apply {
            background = ui.rounded(if (done) Palette.accentPale else if (current || extra != null) Palette.ink else Palette.ground, 14)
            if (done) addView(ui.icon(R.drawable.i_check, 16, Palette.link), FrameLayout.LayoutParams(ui.dp(16), ui.dp(16), Gravity.CENTER))
            else addView(ui.text("$n", 14f, if (current || extra != null) android.graphics.Color.WHITE else Palette.ink, bold = true).apply { gravity = Gravity.CENTER },
                         FrameLayout.LayoutParams(-1, -1))
        }
        addView(mark, LinearLayout.LayoutParams(ui.dp(28), ui.dp(28)))
        val col = ui.stack(10, ui.text(text, 16f, if (done) Palette.secondary else Palette.ink))
        if (extra != null) col.addView(extra)
        addView(col, ui.weight().apply { leftMargin = ui.dp(14); topMargin = ui.dp(2) })
        contentDescription = (if (done) L("Done") + "" else "") + text
    }

    /// App info's top bar with ⋮ ringed and the item it opens.
    private fun menuSketch() = ui.stack(8).apply {
        background = ui.rounded(Palette.ground, 14)
        setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.text(L("App info"), 12f, Palette.secondary), ui.weight())
            addView(ui.text("⋮", 16f, Palette.ink, bold = true).apply { gravity = Gravity.CENTER; background = ui.rounded(Palette.card, 14, Palette.accent, 2) },
                    LinearLayout.LayoutParams(ui.dp(28), ui.dp(28)))
        })
        addView(ui.text(L("Allow restricted settings"), 13f, Palette.link, bold = true).apply {
            background = ui.rounded(Palette.card, 10); setPadding(ui.dp(12), ui.dp(8), ui.dp(12), ui.dp(8))
        }, LinearLayout.LayoutParams(-2, -2).apply { gravity = Gravity.END })
    }

    companion object {
        fun open(context: Context, watch: Boolean = false, direct: Boolean = false) {
            context.startActivity(Intent(context, OverlayGuideActivity::class.java).putExtra("watch", watch).putExtra("direct", direct)
                .apply { if (context !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
        }

        private val xiaomi get() = Build.MANUFACTURER.lowercase() in setOf("xiaomi", "redmi", "poco")

        /// How this copy was installed (Android 13+): 3 a local file, 4 a downloaded file, 2 a store, 0 USB / unknown.
        fun installSource(context: Context): Int = if (Build.VERSION.SDK_INT < 33) -1 else try {
            context.packageManager.getInstallSourceInfo(context.packageName).packageSource
        } catch (_: Exception) { -1 }

        /// Android 15+ holds the switch back from a copy installed from a file.
        fun restrictedLikely(context: Context) = Build.VERSION.SDK_INT >= 35 &&
            installSource(context).let { it == PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE || it == PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE }
    }
}
