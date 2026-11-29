import SwiftUI
import UIKit

/// Share link at the top of : the Mac's share (ShareClient, silversky.ir/dragonfly) in one card.
/// or , valid 7 days, no password (the Mac's defaults); the server checks
/// for sensitive content first, and flagged parts can be left out and checked again.
struct ShareCard: View {
    let session: Session
    private enum Step: Equatable {
        case idle, working
        case shared(ShareRecord)
        case blocked([ShareHit], kept: [Int])
        case failed(String)
    }
    @State private var step: Step = .idle
    @State private var scope: ShareScope = .notes
    @State private var removed: Set<Int> = []
    @State private var dropNotes = false
    @State private var copied = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "link").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.accentText)
                        .frame(width: 40, height: 40).background(Ink.accentWash, in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Share link").font(.headline).foregroundStyle(Ink.ink)
                        Text(subtitle).font(.footnote).foregroundStyle(Ink.secondary).lineLimit(2)
                    }
                }
                content
            }
            .padding(16)
        }
        .onAppear {
            if let r = ShareStore.read(session.id), r.expiresAt > Date() { step = .shared(r) }
            if session.notes == nil { scope = .full }
        }
    }

    private var subtitle: String {
        if case .shared(let r) = step { return validity(r) }
        return L("It will be uploaded to silversky.ir/dragonfly. Anyone with the link can read it.")
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .idle:
            PillSwitch(selection: $scope, options: session.notes == nil
                       ? [(.full, "Notes & transcript")] : [(.notes, "Notes only"), (.full, "Notes & transcript")])
            primary(L("Create link")) { go() }
        case .working:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking for sensitive content…").font(.subheadline).foregroundStyle(Ink.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
        case .shared(let r):
            Text(verbatim: r.url).font(.subheadline.monospaced()).foregroundStyle(Ink.ink).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(Ink.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = clipboard(r)
                    copied = true
                    debugLog("share: copied")
                } label: {
                    Label(copied ? L("Copied") : L("Copy link"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 46).background(Ink.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                if let url = URL(string: r.url) {
                    ShareLink(item: url, message: Text(verbatim: L("Meeting record: \(session.displayTitle)"))) {
                        Image(systemName: "square.and.arrow.up").font(.headline).foregroundStyle(Ink.ink)
                            .frame(width: 46, height: 46).background(Ink.ground, in: Circle())
                    }
                    .accessibilityLabel(Text("Share"))
                }
            }
        case .blocked(let hits, let kept):
            Text("Possibly sensitive content found").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accentText)
            Text("No link yet. Check these first:").font(.footnote).foregroundStyle(Ink.secondary)
            ForEach(Array(hits.prefix(5).enumerated()), id: \.offset) { _, h in hitRow(h, kept: kept) }
            if hits.count > 5 { Text(L("And \(hits.count - 5) more")).font(.footnote).foregroundStyle(Ink.secondary) }
            if leftAfterRemoving(hits, kept: kept) {
                Text("They'll be left out and checked again. Your record stays as it is.").font(.footnote).foregroundStyle(Ink.secondary)
                primary(L("Leave these out and share")) {
                    removed.formUnion(ShareHit.recordLines(hits, kept: kept))
                    if hits.contains(where: { $0.part == "notes" }) { dropNotes = true }
                    go()
                }
            } else {
                Text("Nothing would be left to share without these.").font(.footnote).foregroundStyle(Ink.secondary)
            }
        case .failed(let message):
            Text(verbatim: message).font(.footnote).foregroundStyle(Ink.accentText)
            primary(L("Retry")) { go() }
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 46).background(Ink.ink, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func go() {
        step = .working
        copied = false
        let o = ShareClient.Options(scope: scope, days: 7, removed: removed, dropNotes: dropNotes)
        Task {
            switch await ShareClient.shared.share(session, o) {
            case .shared(let r): step = .shared(r)
            case .blocked(let hits, let kept): step = .blocked(hits, kept: kept)
            case .failed(let code, _): step = .failed(Self.message(code))
            }
        }
    }

    private func leftAfterRemoving(_ hits: [ShareHit], kept: [Int]) -> Bool {
        let notesLeft = session.notes != nil && !dropNotes && !hits.contains { $0.part == "notes" }
        guard scope == .full else { return notesLeft }
        let out = removed.union(ShareHit.recordLines(hits, kept: kept))
        return notesLeft || session.lines.indices.contains { !out.contains($0) && !session.lines[$0].src.isEmpty }
    }

    private func hitRow(_ h: ShareHit, kept: [Int]) -> some View {
        let what = ListFormatter.localizedString(byJoining: h.questions.map(Self.category))
        var place = L("Notes"), quote = session.notes?.summary ?? ""
        if h.part != "notes" {
            let lines = ShareHit.recordLines([h], kept: kept).sorted()
            let a = lines.first.map { TranscriptExport.clock(session.lines[$0].t) } ?? ""
            let b = lines.last.map { TranscriptExport.clock(session.lines[$0].t) } ?? ""
            place = a == b ? a : "\(a)–\(b)"
            quote = lines.first.map { session.lines[$0].src } ?? ""
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "\(what) · \(place)").font(.footnote.weight(.semibold)).foregroundStyle(Ink.ink)
            Text(verbatim: quote).font(.footnote).foregroundStyle(Ink.secondary).lineLimit(2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.accentWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// As the Mac's: an hour's slack, so a fresh 7-day link reads 7, not 8.
    private static func daysLeft(_ r: ShareRecord) -> Int { max(1, Int(ceil((r.expiresAt.timeIntervalSinceNow - 3600) / 86400))) }

    private func validity(_ r: ShareRecord) -> String {
        let left = Self.daysLeft(r)
        return left >= 365 ? L("valid for 1 year") : L("valid for \(left) days")
    }

    /// What puts on the clipboard, as the Mac's: the title, the link, how long it lasts.
    private func clipboard(_ r: ShareRecord) -> String {
        [L("Meeting record: \(session.displayTitle)"), r.url, validity(r)].joined(separator: "\n")
    }

    /// The Mac's wording for the server's codes (ShareViews.swift).
    static func message(_ code: String) -> String {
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
}
