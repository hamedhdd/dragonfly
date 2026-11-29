import AppKit
import SwiftUI

/// Share…: a meeting as a link on silversky.ir/dragonfly. Settings, then the server's review, then the
/// link (and its password) or what the review stopped. A meeting already shared opens on its link.
struct ShareSheet: View {
    let session: Session
    let onClose: () -> Void

    private enum Step: Equatable {
        case settings, working, blocked([ShareHit], kept: [Int]), done(ShareRecord), failed(String)
    }

    @State private var step: Step = .settings
    @State private var scope: ShareScope = .notes
    @State private var days = 7
    @State private var names = false
    @State private var usePassword = false
    @State private var password = SharePassword.make()
    @State private var summaryInPreview = false
    @State private var removed: Set<Int> = []
    @State private var dropNotes = false
    @State private var views: Int?
    @State private var confirmRevoke = false
    @State private var copied: String?
    @State private var showOptions = false

    private var hasNotes: Bool { !(session.notes?.isEmpty ?? true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .settings: settings
            case .working: working
            case .blocked(let hits, let kept): blocked(hits, kept: kept)
            case .done(let r): done(r)
            case .failed(let message): failed(message)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear {
            if !hasNotes { scope = .full }
            if let r = ShareStore.read(session.id), r.expiresAt > Date() { step = .done(r); loadViews(r) }
        }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(L("Share this meeting"), session.displayTitle)
            VStack(alignment: .leading, spacing: 8) {
                Text("Include").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
                Picker("", selection: $scope) {
                    Text("Notes only").tag(ShareScope.notes).disabled(!hasNotes)
                    Text("Notes & transcript").tag(ShareScope.full)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            if showOptions { options } else {
                // The choices already made, in one line; opens them.
                HStack(spacing: 8) {
                    Text(summary).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1)
                    Spacer()
                    Button("Change") { showOptions = true }.controlSize(.small)
                }
            }
            if !usePassword {
                Text(L("It will be uploaded to Dragonfly. Anyone with the link can read it."))
                    .font(.system(size: 12)).foregroundStyle(Palette.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
                Button("Create & Copy") { go() }.keyboardShortcut(.defaultAction)
                    .disabled(usePassword && password.count < 6)
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(L("Protect with a password")) { Toggle("", isOn: $usePassword).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            if usePassword {
                HStack(spacing: 8) {
                    TextField("", text: $password).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced))
                    Button("New one") { password = SharePassword.make() }.controlSize(.small)
                }
            }
            row(L("Expires after")) {
                Picker("", selection: $days) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("1 year").tag(365)
                }
                .labelsHidden().fixedSize()
            }
            row(L("Show speaker names")) { Toggle("", isOn: $names).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            if !usePassword, hasNotes {
                row(L("Show the summary in link previews")) { Toggle("", isOn: $summaryInPreview).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            }
        }
    }

    private var summary: String {
        [usePassword ? L("Password") : L("No password"),
         days == 365 ? L("Open 1 year") : L("Open \(days) days"),
         names ? L("Names shown") : L("No names")].joined(separator: " · ")
    }

    private func go() {
        step = .working
        var o = ShareClient.Options()
        o.scope = scope
        o.days = days
        o.names = names
        o.password = usePassword ? password : nil
        o.summaryInPreview = !usePassword && summaryInPreview
        o.removed = removed
        o.dropNotes = dropNotes
        Task {
            switch await ShareClient.shared.share(session, o) {
            case .shared(let r):
                copy(Self.clipboardText(r, title: session.displayTitle), as: "all")
                step = .done(r)
                views = 0
            case .blocked(let hits, let kept): step = .blocked(hits, kept: kept)
            case .failed(let code, let retry): step = .failed(Self.message(code, retry))
            }
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(L("Share this meeting"), session.displayTitle)
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Checking for sensitive content…").font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    // MARK: Blocked

    private func blocked(_ hits: [ShareHit], kept: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.accentInk)
                Text("Possibly sensitive content found").font(.system(size: 15, weight: .semibold))
            }
            Text("No link yet. Check these first:").font(.system(size: 12)).foregroundStyle(Palette.secondary)
            // A plain stack, not a ScrollView: in a sheet that sizes itself, a ScrollView gets no height.
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(hits.prefix(5).enumerated()), id: \.offset) { _, h in hitRow(h, kept: kept) }
                if hits.count > 5 {
                    Text("And \(hits.count - 5) more").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
            }
            let leftover = leftAfterRemoving(hits, kept: kept)
            Text(leftover ? L("They'll be left out and checked again. Your record stays as it is.") : L("Nothing would be left to share without these."))
                .font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            HStack {
                Spacer()
                Button("Go back") { step = .settings }.keyboardShortcut(.cancelAction)
                if leftover {
                    Button("Leave these out and share") {
                        removed.formUnion(ShareHit.recordLines(hits, kept: kept))
                        if hits.contains(where: { $0.part == "notes" }) { dropNotes = true }
                        go()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    /// Would anything be left to share once the flagged parts are out? (A notes-only share whose
    /// notes were flagged has nothing; the server would refuse an empty document.)
    private func leftAfterRemoving(_ hits: [ShareHit], kept: [Int]) -> Bool {
        let notesLeft = hasNotes && !dropNotes && !hits.contains { $0.part == "notes" }
        guard scope == .full else { return notesLeft }
        let out = removed.union(ShareHit.recordLines(hits, kept: kept))
        let linesLeft = session.lines.indices.contains { !out.contains($0) && !session.lines[$0].src.isEmpty }
        return notesLeft || linesLeft
    }

    private func hitRow(_ h: ShareHit, kept: [Int]) -> some View {
        // A list in the reader's language: 、 in Chinese, ", " in English.
        let what = ListFormatter.localizedString(byJoining: h.questions.map(Self.category))
        let quote: String
        let place: String
        if h.part == "notes" {
            place = L("Notes")
            quote = session.notes?.summary ?? ""
        } else {
            let lines = ShareHit.recordLines([h], kept: kept).sorted()
            let a = lines.first.map { TranscriptExport.clock(session.lines[$0].t) } ?? ""
            let b = lines.last.map { TranscriptExport.clock(session.lines[$0].t) } ?? ""
            place = a == b ? a : "\(a)–\(b)"
            quote = lines.first.map { session.lines[$0].src } ?? ""
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(what) · \(place)").font(.system(size: 12, weight: .semibold))
            Text(quote).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accentPale))
    }

    static func category(_ q: String) -> String {
        switch q {
        case "credential": return L("Password or key")
        case "confidential": return L("Unpublished company information")
        case "crossborder": return L("Information not to send across borders")
        case "personal": return L("Personal identity data")
        case "harmful": return L("Illegal or dangerous content")
        default: return q
        }
    }

    // MARK: Done

    private func done(_ r: ShareRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header(copied == "all" ? (r.password == nil ? L("Link copied") : L("Link and password copied")) : L("Shared"),
                   session.displayTitle)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.url).lineLimit(1).truncationMode(.middle)
                    if let pw = r.password { Text(L("Password: \(pw)")).foregroundStyle(Palette.secondary) }
                }
                .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.fill))
                copyButton(r).fixedSize()
            }
            Text(status(r)).font(.system(size: 12)).foregroundStyle(Palette.secondary)
            Divider()
            if confirmRevoke {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The link stops working right away").font(.system(size: 13, weight: .semibold))
                    Text("People who already opened it may have kept a copy.").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                    HStack {
                        Spacer()
                        Button("Keep it") { confirmRevoke = false }
                        Button("Stop sharing") {
                            Task {
                                if await ShareClient.shared.revoke(r, sessionID: session.id) { onClose() }
                                else { step = .failed(Self.message("network", nil)) }
                            }
                        }
                    }
                }
            } else {
                HStack {
                    Button("Stop sharing") { confirmRevoke = true }
                    Spacer()
                    Button("Open in browser") { if let u = URL(string: r.url) { NSWorkspace.shared.open(u) } }
                    Button("Done", action: onClose).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    /// puts the link and the password on the clipboard as one message; its arrow copies either alone,
    /// for whoever sends them apart.
    @ViewBuilder private func copyButton(_ r: ShareRecord) -> some View {
        let title = copied == nil ? L("Copy") : L("Copied")
        if let pw = r.password {
            Menu(title) {
                Button("Copy link only") { copy(r.url, as: "link") }
                Button("Copy password only") { copy(pw, as: "password") }
            } primaryAction: { copy(Self.clipboardText(r, title: session.displayTitle), as: "all") }
        } else {
            Button(title) { copy(Self.clipboardText(r, title: session.displayTitle), as: "all") }
        }
    }

    /// Days until the link closes. The server sets the expiry by its own clock, so a Mac a second
    /// behind it would round a fresh 7-day link up to 8: an hour's slack.
    static func daysLeft(_ r: ShareRecord) -> Int {
        max(1, Int(ceil((r.expiresAt.timeIntervalSinceNow - 3600) / 86400)))
    }

    /// What puts on the clipboard, in the UI's language: the title, the link on a line
    /// of its own (chat apps then make it a link), the password and how long it stays open.
    static func clipboardText(_ r: ShareRecord, title: String) -> String {
        let left = Self.daysLeft(r)
        let valid = left >= 365 ? L("valid for 1 year") : L("valid for \(left) days")
        let last = r.password.map { L("Password: \($0) (\(valid))") } ?? valid
        return [L("Meeting record: \(title)"), r.url, last].joined(separator: "\n")
    }

    private func status(_ r: ShareRecord) -> String {
        let left = Self.daysLeft(r)
        let expiry = L("Expires in \(left) days")
        guard let views else { return expiry }
        return expiry + " · " + L("Opened \(views) times")
    }

    private func loadViews(_ r: ShareRecord) {
        Task {
            let s = await ShareClient.shared.stats([r.id])[r.id]
            if let s {
                if s.state != "live" { ShareStore.remove(session.id); step = .settings } else { views = s.views }
            }
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header(L("Not shared"), session.displayTitle)
            Text(message).font(.system(size: 13)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Close", action: onClose).keyboardShortcut(.cancelAction)
                Button("Retry") { go() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    static func message(_ code: String, _ retry: Int?) -> String {
        switch code {
        case "rate_limited", "too_many_shares": return L("Too many shares just now. Try again later.")
        case "review_unavailable": return L("The check for sensitive content is unavailable right now, and nothing is shared unchecked. Try again later.")
        case "sharing_off": return L("Sharing is turned off for now.")
        case "update_required": return L("Update Dragonfly first.")
        case "too_large": return L("This meeting is too long. You can share just the notes.")
        case "bad_document": return L("This meeting has nothing to share.")
        case "network": return L("Can't reach silversky.ir/dragonfly. Check your connection.")
        default: return L("Something went wrong on the server. Try again later.")
        }
    }

    // MARK: Parts

    private func header(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(sub).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1)
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer()
            control()
        }
    }

    private func copy(_ text: String, as what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
    }
}
