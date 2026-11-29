package ir.silversky.dragonfly

import android.app.Activity
import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.text.Editable
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import dragonfly.Languages
import dragonfly.Session
import dragonfly.SessionStore
import dragonfly.ShareClient
import dragonfly.ShareHit
import dragonfly.SharePassword
import dragonfly.ShareRecord
import dragonfly.ShareScope
import dragonfly.ShareStore
import dragonfly.Strings.L
import dragonfly.Strings.LF
import java.time.Instant

/// Share…: a meeting as a link on silversky.ir/dragonfly (ShareViews.swift). Settings, then the server's
/// review, then the link (and its password) or what the review stopped. A meeting already shared
/// opens on its link. A bottom sheet whose content follows the step.
class ShareSheet(private val activity: Activity, private val ui: Ui, private val sessionId: String) {
    private val app = activity.dragonfly
    private sealed class Step {
        object Settings : Step()
        object Working : Step()
        class Blocked(val hits: List<ShareHit>, val kept: List<Int>) : Step()
        class Done(val record: ShareRecord) : Step()
        class Failed(val message: String) : Step()
    }

    // A copy: the record is read while the request runs.
    private val session: Session = Session.from(app.store.get(sessionId)!!.toJson())
    private val hasNotes = session.notes?.isEmpty == false
    private var step: Step = Step.Settings
    private var scope = if (hasNotes) ShareScope.Notes else ShareScope.Full
    private var days = 7
    private var names = false
    private var usePassword = false
    private var password = SharePassword.make()
    private var summaryInPreview = false
    private val removed = HashSet<Int>()
    private var dropNotes = false
    private var views: Int? = null
    private var confirmRevoke = false
    private var copied: String? = null
    private var showOptions = false
    private val box = ui.stack(0).apply { setPadding(ui.dp(8), 0, ui.dp(8), 0) }
    private lateinit var dialog: android.app.Dialog

    fun dismiss() { if (::dialog.isInitialized) dialog.dismiss() }

    fun show() {
        ShareStore.read(sessionId)?.takeIf { it.expiresAt.isAfter(Instant.now()) }?.let { step = Step.Done(it); loadViews(it) }
        dialog = ui.sheet(activity, null, ScrollView(activity).apply { addView(box); isVerticalScrollBarEnabled = false })
        render()
        dialog.setOnDismissListener { if (open === this) open = null }
        dialog.show()
        open = this
    }

    private fun set(s: Step) { step = s; confirmRevoke = false; render() }

    private fun render() {
        box.removeAllViews()
        when (val s = step) {
            Step.Settings -> settings()
            Step.Working -> working()
            is Step.Blocked -> blocked(s.hits, s.kept)
            is Step.Done -> done(s.record)
            is Step.Failed -> failed(s.message)
        }
    }

    private fun header(title: String) {
        box.addView(ui.heading(title))
        box.addView(ui.text(SessionStore.displayTitle(session), 13f, Palette.secondary, lines = 1), ui.lp(top = 2))
    }

    private fun label(text: String) = ui.text(text, 13f, Palette.secondary, medium = true)

    private fun buttons(vararg b: View) = LinearLayout(activity).apply {
        orientation = LinearLayout.HORIZONTAL
        b.forEachIndexed { i, v -> addView(v, ui.weight().apply { if (i > 0) leftMargin = ui.dp(10) }) }
    }

    // MARK: Settings

    private fun settings() {
        header(L("Share this meeting"))
        box.addView(label(L("Content")), ui.lp(top = 18))
        for ((value, text) in listOf(ShareScope.Notes to L("Notes only"), ShareScope.Full to L("Notes and full bilingual transcript"))) {
            val on = scope == value
            val enabled = value == ShareScope.Full || hasNotes
            box.addView(LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = ui.dp(48)
                setPadding(ui.dp(12), 0, ui.dp(12), 0)
                addView(ui.text(text, 16f, Palette.ink, bold = on, lines = 2), ui.weight())
                if (on) addView(ui.icon(R.drawable.i_check, 20, Palette.ink), LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)))
                contentDescription = text
                isSelected = on
                accessibilityDelegate = object : View.AccessibilityDelegate() {
                    override fun onInitializeAccessibilityNodeInfo(host: View, info: android.view.accessibility.AccessibilityNodeInfo) {
                        super.onInitializeAccessibilityNodeInfo(host, info)
                        info.className = "android.widget.RadioButton"; info.isCheckable = true; info.isChecked = on
                    }
                }
                if (enabled) ui.tappable(this, 14, if (on) ui.rounded(Palette.ground, 14) else null) { scope = value; render() }
                else { alpha = 0.4f; isEnabled = false }
            }, ui.lp(top = 4))
        }
        lateinit var go: View
        if (!showOptions) {
            // The choices already made, in one line;  opens them.
            box.addView(LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(ui.dp(12), 0, 0, 0)
                addView(ui.text(summary(), 14f, Palette.secondary, lines = 1).apply { ellipsize = android.text.TextUtils.TruncateAt.END }, ui.weight())
                addView(ui.textButton(L("Change")) { showOptions = true; render() })
            }, ui.lp(top = 10))
        } else {
            options { go }
        }
        if (!usePassword) box.addView(ui.text(L("It will be uploaded to silversky.ir/dragonfly. Anyone with the link can read it."), 13f, Palette.tertiary), ui.lp(top = 10))
        go = ui.button(L("Create & Copy"), "primary") { if (!usePassword || password.length >= 6) go() }
        if (usePassword && password.length < 6) { go.alpha = 0.4f; go.isEnabled = false }
        box.addView(buttons(ui.button(L("Cancel"), "quiet") { dialog.dismiss() }, go), ui.lp(top = 18))
    }

    private fun summary() = listOf(
        if (usePassword) L("Password") else L("No password"),
        if (days == 365) L("Open 1 year") else LF("Open %lld days", days),
        if (names) L("Names shown") else L("No names"),
    ).joinToString(" · ")

    /// Password, expiry, names and the preview, opened by  (in the Mac's order). `go` is the
    /// primary button, made after these rows: the password field turns it off under six characters.
    private fun options(go: () -> View) {
        val toggles = ui.stack(0).apply { setPadding(0, ui.dp(8), 0, 0) }
        toggles.addView(ui.switchRow(L("Protect with a password"), null, usePassword, titleLines = 2) { usePassword = it; render() }.apply { setPadding(ui.dp(4), paddingTop, ui.dp(4), paddingBottom) })
        box.addView(toggles)
        if (usePassword) {
            val field = EditText(activity).apply {
                setText(password)
                setSingleLine()
                typeface = Typeface.MONOSPACE
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                background = ui.rounded(Palette.ground, 14)
                setPadding(ui.dp(14), 0, ui.dp(14), 0)
                minHeight = ui.dp(48)
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                    override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                    override fun afterTextChanged(s: Editable?) {
                        password = s.toString()
                        go().alpha = if (password.length < 6) 0.4f else 1f
                        go().isEnabled = password.length >= 6
                    }
                })
            }
            box.addView(LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(field, ui.weight())
                addView(ui.textButton(L("New one")) { password = SharePassword.make(); field.setText(password) })
            }, ui.lp(top = 4))
        }
        box.addView(label(L("Expires after")), ui.lp(top = 16))
        box.addView(ui.segmented(listOf("7" to L("7 days"), "30" to L("30 days"), "365" to L("1 year")), days.toString()) { days = it.toInt(); render() }, ui.lp(top = 8))
        val more = ui.stack(0).apply { setPadding(0, ui.dp(8), 0, 0) }
        more.addView(ui.switchRow(L("Show speaker names"), null, names, titleLines = 2) { names = it }.apply { setPadding(ui.dp(4), paddingTop, ui.dp(4), paddingBottom) })
        if (!usePassword && hasNotes)
            more.addView(ui.switchRow(L("Show the summary in link previews"), null, summaryInPreview, titleLines = 2) { summaryInPreview = it }.apply { setPadding(ui.dp(4), paddingTop, ui.dp(4), paddingBottom) })
        box.addView(more)
    }

    private fun options() = ShareClient.Options(
        scope = scope, days = days, names = names, password = if (usePassword) password.trim() else null,
        summaryInPreview = !usePassword && summaryInPreview, removed = removed.toSet(), dropNotes = dropNotes)

    private fun go() {
        set(Step.Working)
        val o = options()
        app.background.execute {
            val out = app.share.share(session, o)
            app.main.post {
                when (out) {
                    is ShareClient.Outcome.Shared -> { copy(clipboardText(out.record), "all"); views = 0; set(Step.Done(out.record)) }
                    is ShareClient.Outcome.Blocked -> set(Step.Blocked(out.hits, out.kept))
                    is ShareClient.Outcome.Failed -> set(Step.Failed(message(out.code)))
                }
            }
        }
    }

    private fun working() {
        header(L("Share this meeting"))
        box.addView(LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = ui.dp(120)
            addView(ProgressBar(activity).apply { isIndeterminate = true; indeterminateTintList = android.content.res.ColorStateList.valueOf(Palette.secondary) }, LinearLayout.LayoutParams(ui.dp(24), ui.dp(24)))
            addView(ui.text(L("Checking for sensitive content…"), 15f, Palette.secondary), LinearLayout.LayoutParams(-2, -2).apply { leftMargin = ui.dp(12) })
        })
    }

    // MARK: Blocked

    private fun blocked(hits: List<ShareHit>, kept: List<Int>) {
        box.addView(LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.icon(R.drawable.i_info, 20, Palette.link), LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)).apply { rightMargin = ui.dp(8) })
            addView(ui.heading(L("Possibly sensitive content found")), ui.weight())
        })
        box.addView(ui.text(L("No link yet. Check these first:"), 13f, Palette.secondary), ui.lp(top = 6))
        for (h in hits.take(5)) box.addView(hitRow(h, kept), ui.lp(top = 8))
        if (hits.size > 5) box.addView(ui.text(LF("And %lld more", hits.size - 5), 13f, Palette.secondary), ui.lp(top = 8))
        val leftover = leftAfterRemoving(hits, kept)
        box.addView(ui.text(if (leftover) L("They'll be left out and checked again. Your record stays as it is.") else L("Nothing would be left to share without these."), 13f, Palette.tertiary), ui.lp(top = 12))
        val back = ui.button(L("Go back"), "quiet") { set(Step.Settings) }
        box.addView(if (leftover) buttons(back, ui.button(L("Leave these out and share"), "primary") {
            removed.addAll(ShareHit.recordLines(hits, kept))
            if (hits.any { it.part == "notes" }) dropNotes = true
            go()
        }) else buttons(back), ui.lp(top = 18))
    }

    /// Would anything be left to share once the flagged parts are out? (A notes-only share whose
    /// notes were flagged has nothing; the server would refuse an empty document.)
    private fun leftAfterRemoving(hits: List<ShareHit>, kept: List<Int>): Boolean {
        val notesLeft = hasNotes && !dropNotes && hits.none { it.part == "notes" }
        if (scope != ShareScope.Full) return notesLeft
        val out = removed + ShareHit.recordLines(hits, kept)
        return notesLeft || session.lines.indices.any { it !in out && session.lines[it].src.isNotEmpty() }
    }

    private fun hitRow(h: ShareHit, kept: List<Int>): View {
        val what = h.questions.joinToString("") { category(it) }
        val place: String
        val quote: String
        if (h.part == "notes") {
            place = L("Notes")
            quote = session.notes?.summary ?: ""
        } else {
            val lines = ShareHit.recordLines(listOf(h), kept).sorted()
            val a = lines.firstOrNull()?.let { Languages.clock(session.lines[it].t) } ?: ""
            val b = lines.lastOrNull()?.let { Languages.clock(session.lines[it].t) } ?: ""
            place = if (a == b) a else "$a–$b"
            quote = lines.firstOrNull()?.let { session.lines[it].src } ?: ""
        }
        return ui.stack(3, ui.text("$what · $place", 13f, Palette.ink, bold = true), ui.text(quote, 13f, Palette.secondary, lines = 2)).apply {
            background = ui.rounded(Palette.accentPale, 12)
            setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
        }
    }

    // MARK: Done

    private fun done(r: ShareRecord) {
        header(if (copied == "all") (if (r.password == null) L("Link copied") else L("Link and password copied")) else L("Shared"))
        // One grey box: the link, and the password under it.
        box.addView(ui.stack(4, field(r.url)).apply {
            r.password?.let { addView(field(LF("Password: %@", it), Palette.secondary)) }
            background = ui.rounded(Palette.ground, 12)
            setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
        }, ui.lp(top = 16))
        box.addView(buttons(
            copyButton(r),
            ui.button(L("Share"), "primary", height = 48) {
                // The same message  copies: title, link, password and how long it stays open.
                activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_SUBJECT, SessionStore.displayTitle(session)).putExtra(Intent.EXTRA_TEXT, clipboardText(r)), L("Share")))
            }), ui.lp(top = 10))
        box.addView(ui.text(status(r), 13f, Palette.secondary), ui.lp(top = 12))
        box.addView(View(activity).apply { setBackgroundColor(Palette.divider) }, LinearLayout.LayoutParams(-1, 1).apply { topMargin = ui.dp(14) })
        if (confirmRevoke) {
            box.addView(ui.text(L("The link stops working right away"), 15f, Palette.ink, bold = true), ui.lp(top = 14))
            box.addView(ui.text(L("People who already opened it may have kept a copy."), 13f, Palette.tertiary), ui.lp(top = 2))
            val stop = ui.button(L("Stop sharing"), "primary") {
                app.background.execute {
                    val ok = app.share.revoke(r, sessionId)
                    app.main.post { if (ok) dialog.dismiss() else set(Step.Failed(message("network"))) }
                }
            }
            stop.background = ui.ripple(ui.rounded(android.graphics.Color.parseColor("#B3261E"), 28), 28, dark = true)
            box.addView(buttons(ui.button(L("Keep it"), "quiet") { confirmRevoke = false; render() }, stop), ui.lp(top = 14))
        } else {
            box.addView(LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                addView(ui.textButton(L("Stop sharing"), android.graphics.Color.parseColor("#B3261E")) { confirmRevoke = true; render() })
                addView(ui.spacer())
                addView(ui.textButton(L("Open in browser")) {
                    try { activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(r.url))) } catch (_: Exception) {}
                })
            }, ui.lp(top = 6))
        }
    }

    // One line, the middle left out when long (selectable text would wrap instead);  copies it whole.
    private fun field(text: String, color: Int = Palette.ink) = ui.text(text, 14f, color).apply {
        typeface = Typeface.MONOSPACE
        isSingleLine = true
        ellipsize = android.text.TextUtils.TruncateAt.MIDDLE
    }

    private fun clipboardText(r: ShareRecord) = r.message(SessionStore.displayTitle(session))

    ///  copies the whole message. With a password its arrow (or a long press) offers the link or
    /// the password alone, for whoever sends them apart (the Mac's Menu with a primary action).
    private fun copyButton(r: ShareRecord): View {
        val all = { copy(clipboardText(r), "all"); render() }
        val pw = r.password
        val title = if (copied == null) L("Copy") else L("Copied")
        if (pw == null) return ui.button(title, "quiet", height = 48) { all() }
        lateinit var pill: LinearLayout
        fun alone(anchor: View) = android.widget.PopupMenu(activity, anchor).apply {
            menu.add(L("Copy link only")).setOnMenuItemClickListener { copy(r.url, "link"); render(); true }
            menu.add(L("Copy password only")).setOnMenuItemClickListener { copy(pw, "password"); render(); true }
            show()
        }
        pill = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = ui.dp(48)
            background = ui.rounded(Palette.ground, 24)
            addView(ui.text(title, 15f, Palette.ink, bold = true, lines = 1).apply {
                gravity = Gravity.CENTER
                minHeight = ui.dp(48)
                contentDescription = title
                ui.tappable(this, 24, onClick = all)
                setOnLongClickListener { alone(pill); true }
            }, ui.weight())
            addView(View(activity).apply { setBackgroundColor(Palette.divider) }, LinearLayout.LayoutParams(1, ui.dp(20)))
            addView(ui.iconButton(R.drawable.i_chevron_down, L("Copy link only") + "" + L("Copy password only"), size = 18) { alone(pill) },
                    LinearLayout.LayoutParams(ui.dp(44), ui.dp(48)))
        }
        return pill
    }

    private fun status(r: ShareRecord): String {
        val expiry = LF("Expires in %lld days", r.daysLeft())
        return views?.let { expiry + " · " + LF("Opened %lld times", it) } ?: expiry
    }

    private fun loadViews(r: ShareRecord) {
        app.background.execute {
            val s = app.share.stats(listOf(r.id))[r.id] ?: return@execute
            app.main.post {
                if (s.state != "live") { ShareStore.remove(sessionId); set(Step.Settings) }
                else { views = s.views; if (step is Step.Done) render() }
            }
        }
    }

    private fun failed(message: String) {
        header(L("Not shared"))
        box.addView(ui.text(message, 15f, Palette.ink), ui.lp(top = 14))
        box.addView(buttons(ui.button(L("Close"), "quiet") { dialog.dismiss() }, ui.button(L("Retry"), "primary") { go() }), ui.lp(top = 18))
    }

    private fun copy(text: String, what: String) {
        activity.getSystemService(android.content.ClipboardManager::class.java)
            .setPrimaryClip(android.content.ClipData.newPlainText(what, text))
        copied = what
    }

    companion object {
        /// The sheet on screen, for the debug commands.
        var open: ShareSheet? = null

        /// Not while the meeting is still going, nor before an import has its text.
        fun canShare(app: DragonflyApp, s: Session) =
            !(s.lines.isEmpty() && (s.notes?.isEmpty ?: true)) && app.store.liveId != s.id && s.importing != true

        fun category(q: String) = when (q) {
            "credential" -> L("Password or key")
            "confidential" -> L("Unpublished company information")
            "crossborder" -> L("Information not to send across borders")
            "personal" -> L("Personal identity data")
            "harmful" -> L("Illegal or dangerous content")
            else -> q
        }

        fun message(code: String) = when (code) {
            "rate_limited", "too_many_shares" -> L("Too many shares just now. Try again later.")
            "review_unavailable" -> L("The check for sensitive content is unavailable right now, and nothing is shared unchecked. Try again later.")
            "sharing_off" -> L("Sharing is turned off for now.")
            "update_required" -> L("Update Dragonfly first.")
            "too_large" -> L("This meeting is too long. You can share just the notes.")
            "bad_document" -> L("This meeting has nothing to share.")
            "network" -> L("Can't reach silversky.ir/dragonfly. Check your connection.")
            else -> L("Something went wrong on the server. Try again later.")
        }
    }
}
