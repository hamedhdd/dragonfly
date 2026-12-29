import SwiftUI

/// … in the meeting record: the line as shown, to rewrite. What changed becomes the user's
/// own fix (`LiveFixes.edit`), on every line heard the same way or only this one.
struct LineEditor: View {
    let line: TranscriptLine
    let session: String
    @ObservedObject var fixes: LiveFixes
    let start: String
    let onDone: () -> Void
    @State private var text = ""
    @State private var everywhere = true
    @State private var keep = true
    @FocusState private var focused: Bool

    var body: some View {
        let same = fixes.sameHeard(lineID: line.id, in: session, edited: text)
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("Edit line"), text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15)).lineSpacing(2)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.ink, lineWidth: 1))
                .focused($focused)
                .onSubmit(apply)
                .onExitCommand(perform: onDone)
            if let same {
                HStack(spacing: 6) {
                    Text("Heard as").foregroundStyle(Palette.tertiary)
                    Text(same.heard)
                }
                .font(.system(size: 12))
                if same.count > 1 {
                    Picker("", selection: $everywhere) {
                        Text("All \(same.count) places heard as \(same.heard) in this meeting").tag(true)
                        Text("Just this one").tag(false)
                    }
                    .pickerStyle(.radioGroup).labelsHidden().font(.system(size: 12))
                }
                // Only a word for a word can teach the list: an added or dropped word can't.
                if same.swap {
                    Toggle("Save to Word list for next time", isOn: $keep)
                        .toggleStyle(.checkbox).font(.system(size: 12))
                        .disabled(same.count > 1 && !everywhere)
                }
            }
            HStack(spacing: 8) {
                Text("Return to apply · Esc to cancel").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                Spacer()
                SoftButton(L("Cancel"), action: onDone)
                SoftButton(L("Apply"), dark: true, action: apply)
            }
        }
        .padding(.vertical, 2)
        .onAppear { text = start; focused = true }
    }

    private func apply() {
        guard let same = fixes.sameHeard(lineID: line.id, in: session, edited: text) else { onDone(); return }
        let all = same.count > 1 ? everywhere : true
        fixes.edit(lineID: line.id, in: session, to: text, everywhere: all, remember: keep && all)
        onDone()
    }
}

/// Above a finished meeting's transcript: how many words were fixed, and the ones waiting for the
/// user, one at a time ( / / …). Nothing once there was nothing to fix.
struct FixReviewBanner: View {
    @ObservedObject var fixes: LiveFixes
    let session: Session
    let onShow: (String) -> Void
    let onEdit: (TranscriptLine, String) -> Void

    var body: some View {
        let waiting = fixes.pending(in: session.id)
        let fixedCount = session.lines.reduce(0) { $0 + Correction.apply($1.fixes ?? [], to: $1.src).marks.count }
        if let first = waiting.first {
            let c = Correction.label(first.fix)
            HStack(spacing: 10) {
                Button { onShow(first.line.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Misheard words fixed: \(fixedCount) · \(waiting.count) to confirm").font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.ink)
                        (Text("\(c.from) → \(c.to)？") + Text(" · \(TranscriptExport.clock(first.line.t))").foregroundStyle(Palette.tertiary))
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                SoftButton(L("Yes"), dark: true) { fixes.answer(first.fix, yes: true, in: session.id) }
                SoftButton(L("No"), onGrey: true) { fixes.answer(first.fix, yes: false, in: session.id) }
                SoftButton(L("Change to…"), onGrey: true) {
                    onEdit(first.line, Correction.apply((first.line.fixes ?? []).filter { $0.applied }, to: first.line.src).text)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.accentWash))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.accentPale, lineWidth: 1))
            .onAppear { onShow(first.line.id) }
        } else if fixedCount > 0 {
            Text("Misheard words fixed: \(fixedCount)").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
        }
    }
}

/// The last fix decision said back for a few seconds, with Undo.
struct FixToast: View {
    @ObservedObject var fixes: LiveFixes

    var body: some View {
        if let t = fixes.toast {
            HStack(spacing: 14) {
                Text(t.text).font(.system(size: 13)).foregroundStyle(.white).lineLimit(1)
                if fixes.canUndo {
                    Button(L("Undo")) { fixes.undo() }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.71, blue: 0.61))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.ink))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .transition(.opacity)
            .id(t.id)
        }
    }
}
