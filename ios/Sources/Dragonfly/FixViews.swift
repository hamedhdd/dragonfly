import SwiftUI

// Fix misheard words on iPhone and iPad: the Mac's FixViews and WordListSettings in iOS idiom. The engine
// is the Mac's own (`LiveFixes`, `Vocabulary`); these only show it and pass taps back.

/// A line as shown, its fixed words with the Mac's dotted underline.
enum FixedText {
    /// The line with its applied fixes; each fixed word dotted, a word still waiting ( ？)
    /// on a pale wash as heard. The Mac's `TranscriptParagraphs.joinFixed` for one line.
    static func attributed(_ l: TranscriptLine) -> AttributedString {
        let (text, marks) = Correction.apply(l.fixes ?? [], to: l.src)
        var a = AttributedString(text)
        for m in marks {
            guard let lo = AttributedString.Index(m.lowerBound, within: a), let hi = AttributedString.Index(m.upperBound, within: a) else { continue }
            a[lo..<hi].underlineStyle = Text.LineStyle(pattern: .dot, color: Ink.tertiary)
        }
        for f in l.fixes ?? [] where f.ask == true {
            if let r = a.range(of: f.from) { a[r].backgroundColor = Ink.accentWash }
        }
        return a
    }

    /// The line's applied fixes, as the user sees them ( → Morpho ).
    static func applied(_ l: TranscriptLine) -> [LineFix] { (l.fixes ?? []).filter(\.applied) }
}

/// … open: the meeting, the line, and what the editor starts with.
struct LineEdit: Identifiable, Equatable {
    var id: String { session + "/" + line }
    let session: String
    let line: String
    let start: String
}

/// A small button on a card or banner: ink for the answer that changes something, grey for the other.
struct FixButton: View {
    let title: LocalizedStringKey
    var dark = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(dark ? .semibold : .regular))
                .foregroundStyle(dark ? .white : Ink.ink)
                .padding(.horizontal, 16).frame(minHeight: 36)
                .background(dark ? Ink.ink : Color.white, in: Capsule())
                .overlay { if !dark { Capsule().strokeBorder(Ink.line, lineWidth: 1) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
    }
}

/// ？ while listening: a name the app couldn't check by sound, asked about once. fixes
/// every line waiting on it and adds it to the word list; asks again after the meeting.
struct FixAskCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var fixes: LiveFixes
    let session: String

    var body: some View {
        if let a = fixes.asking(in: session) {
            let c = Correction.core(a.fix.from, a.fix.to)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Is this fix right?").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                    Spacer(minLength: 4)
                    if a.of > 1 { Text(verbatim: "1 / \(a.of)").font(.footnote.monospacedDigit()).foregroundStyle(Ink.tertiary) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    (Text(c.from) + Text(verbatim: " → ").foregroundStyle(Ink.tertiary) + Text(c.to).bold())
                        .font(.body).foregroundStyle(Ink.ink)
                    Text(verbatim: "\(TranscriptExport.clock(a.line.t)) · \(a.line.src)")
                        .font(.footnote).foregroundStyle(Ink.tertiary).lineLimit(1)
                    Text("Applies to this meeting and future ones").font(.footnote).foregroundStyle(Ink.secondary)
                }
                HStack(spacing: 8) {
                    FixButton(title: "Yes", dark: true) { fixes.answer(a.fix, yes: true, in: session) }
                    FixButton(title: "No") { fixes.answer(a.fix, yes: false, in: session) }
                    Spacer(minLength: 0)
                    Button { fixes.later(a.fix, in: session) } label: {
                        Text("Decide later").font(.subheadline).foregroundStyle(Ink.secondary).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.accent.opacity(0.35), lineWidth: 1.5))
            .shadow(color: Ink.ink.opacity(0.08), radius: 10, y: 4)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

/// Above a finished meeting's transcript: how many words were fixed, and the ones waiting for the
/// user, one at a time ( / / …). Nothing when there was nothing to fix.
struct FixReviewBanner: View {
    @ObservedObject var fixes: LiveFixes
    let session: Session
    let onShow: (String) -> Void
    let onEdit: (TranscriptLine, String) -> Void

    var body: some View {
        let waiting = fixes.pending(in: session.id)
        let fixedCount = session.lines.reduce(0) { $0 + FixedText.applied($1).count }
        if let first = waiting.first {
            let c = Correction.core(first.fix.from, first.fix.to)
            VStack(alignment: .leading, spacing: 8) {
                Button { onShow(first.line.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Misheard words fixed: \(fixedCount) · \(waiting.count) to confirm")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                        (Text(verbatim: "\(c.from) → \(c.to)？") + Text(verbatim: " · \(TranscriptExport.clock(first.line.t))").foregroundStyle(Ink.tertiary))
                            .font(.footnote).foregroundStyle(Ink.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HStack(spacing: 8) {
                    FixButton(title: "Yes", dark: true) { fixes.answer(first.fix, yes: true, in: session.id) }
                    FixButton(title: "No") { fixes.answer(first.fix, yes: false, in: session.id) }
                    FixButton(title: "Change to…") { onEdit(first.line, first.line.shown) }
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.accent.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.accentWash, lineWidth: 1))
            // Not scrolled to on opening, as the Mac does: on a phone the banner would leave the
            // screen with it. A tap on the question goes there.
        } else if fixedCount > 0 {
            Text("Misheard words fixed: \(fixedCount)").font(.footnote).foregroundStyle(Ink.tertiary)
        }
    }
}

/// Under a line tapped open in the record: each fixed word, what it was heard as, ; and ….
/// The Mac shows the same while the line is pointed at.
struct FixedWords: View {
    let line: TranscriptLine
    let onRevert: (LineFix) -> Void
    let onEdit: () -> Void

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(FixedText.applied(line).enumerated()), id: \.offset) { _, f in
                let c = Correction.core(f.from, f.to)
                HStack(spacing: 6) {
                    (Text("Heard as").foregroundStyle(Ink.tertiary) + Text(verbatim: " \(c.from)") + Text(verbatim: " → ").foregroundStyle(Ink.tertiary) + Text(c.to))
                        .font(.footnote)
                    Button("Revert") { onRevert(f) }
                        .buttonStyle(.plain).font(.footnote.weight(.semibold)).foregroundStyle(Ink.link)
                }
                .padding(.horizontal, 10).frame(minHeight: 34)
                .background(Ink.ground, in: Capsule())
            }
            Button(action: onEdit) {
                Text("Edit line…").font(.footnote.weight(.semibold)).foregroundStyle(Ink.link)
                    .padding(.horizontal, 10).frame(minHeight: 34)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }
}

/// …: the line as shown, to rewrite. What changed becomes the user's own fix
/// (`LiveFixes.edit`), on every line heard the same way or only this one.
struct LineEditorSheet: View {
    let edit: LineEdit
    @ObservedObject var fixes: LiveFixes
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var everywhere = true
    @State private var keep = true
    @FocusState private var focused: Bool

    var body: some View {
        let same = fixes.sameHeard(lineID: edit.line, in: edit.session, edited: text)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Card(radius: 16) {
                        TextField(text: $text, axis: .vertical) { Text("Edit line") }
                            .font(.body).lineSpacing(3)
                            .focused($focused)
                            .padding(14)
                    }
                    if let same {
                        (Text("Heard as").foregroundStyle(Ink.tertiary) + Text(verbatim: " \(same.heard)"))
                            .font(.subheadline).foregroundStyle(Ink.ink)
                            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 8)
                        Card(radius: 16) {
                            if same.count > 1 {
                                choice(Text("All \(same.count) places heard as \(same.heard) in this meeting"), on: everywhere) { everywhere = true }
                                Hairline()
                                choice(Text("Just this one"), on: !everywhere) { everywhere = false }
                                Hairline()
                            }
                            Toggle(isOn: $keep) { Text("Save to Word list for next time").foregroundStyle(Ink.ink) }
                                .tint(Ink.ok)
                                .disabled(same.count > 1 && !everywhere)
                                .padding(.horizontal, 16).frame(minHeight: 50)
                        }
                    }
                }
                .padding(16)
            }
            .background(Ink.ground)
            .navigationTitle(Text("Edit line"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: apply).fontWeight(.semibold).disabled(same == nil)
                }
            }
        }
        .tint(Ink.ink)
        .presentationDetents([.medium, .large])
        .onAppear { text = edit.start; focused = true }
    }

    private func choice(_ title: Text, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack {
                title.foregroundStyle(Ink.ink).multilineTextAlignment(.leading)
                Spacer()
                if on { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Ink.accent) }
            }
            .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func apply() {
        guard let same = fixes.sameHeard(lineID: edit.line, in: edit.session, edited: text) else { dismiss(); return }
        let all = same.count > 1 ? everywhere : true
        fixes.edit(lineID: edit.line, in: edit.session, to: text, everywhere: all, remember: keep && all)
        dismiss()
    }
}

/// The last fix decision said back for a few seconds, with Undo: the speaker toast's look.
struct FixToast: View {
    @ObservedObject var fixes: LiveFixes

    var body: some View {
        if let t = fixes.toast {
            SpeakerUndoBar(text: t.text) { fixes.undo() }.id(t.id)
        }
    }
}

// MARK: - Settings > Word list

/// The switches for Fix misheard words and the word list itself: each word, what it has been heard as,
/// where it came from and how often it fixed a line. Swipe to delete (Undo in its place for a few
/// seconds), tap to change the spelling or the heard forms, for many at once.
struct WordListPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIClient
    @ObservedObject var vocabulary: Vocabulary
    @AppStorage(Pref.fixMisheard) private var fixMisheard = true
    @AppStorage(Pref.askNames) private var askNames = true
    @State private var query = ""

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Fix misheard words live").foregroundStyle(Ink.ink)
                        Spacer()
                        if ai.usable {
                            Toggle(isOn: $fixMisheard) { Text("Fix misheard words live") }.labelsHidden().tint(Ink.ok)
                        } else {
                            NavigationLink { KeyPage() } label: { Text("Open Settings").foregroundStyle(Ink.link) }.fixedSize()
                        }
                    }
                    Text(ai.usable ? L("Text only, via \("AI")") : L("Needs an AI service"))
                        .font(.footnote).foregroundStyle(Ink.secondary)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(isOn: $askNames) { Text("Ask before fixing unfamiliar names").foregroundStyle(Ink.ink) }
                        .tint(Ink.ok).disabled(!fixMisheard || !ai.usable)
                    Text("When off, only fixes listed words and sound-alike typos").font(.footnote).foregroundStyle(Ink.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                if let d = model.deletedWord {
                    HStack {
                        (Text("Deleted") + Text(verbatim: " ") + Text(d.term.word).bold()).foregroundStyle(Ink.secondary)
                        Spacer()
                        Button("Undo") { vocabulary.insert(d.term, at: d.index); model.deletedWord = nil }
                            .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Ink.link)
                    }
                }
                if vocabulary.terms.isEmpty && model.deletedWord == nil {
                    Text("No words yet. Paste in the names and products you often say, and meetings will use these spellings.")
                        .font(.subheadline).foregroundStyle(Ink.secondary).padding(.vertical, 6)
                }
                ForEach(shown, id: \.word) { t in
                    WordRow(term: t, vocabulary: vocabulary)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { model.deleteWord(t) } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            } header: {
                HStack(spacing: 8) {
                    Text("Words")
                    if !vocabulary.terms.isEmpty { Text(verbatim: "\(vocabulary.terms.count)").monospacedDigit() }
                }
            } footer: {
                Text("Up to \(Vocabulary.limit), recent ones first. Stored only on this device")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Ink.ground)
        .contentMargins(.bottom, 100, for: .scrollContent)
        .navigationTitle(Text("Word list"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(WordSearch(on: vocabulary.terms.count > 12, query: $query))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Paste to import…") { model.wordImport = UIPasteboard.general.hasStrings ? (UIPasteboard.general.string ?? "") : "" }
            }
        }
        .sheet(isPresented: Binding(get: { model.wordImport != nil }, set: { if !$0 { model.wordImport = nil } })) {
            WordImportSheet(vocabulary: vocabulary, text: model.wordImport ?? "")
        }
        .tint(Ink.ink)
        .animation(.snappy(duration: 0.2), value: model.deletedWord?.term.word)
    }

    /// Most recently useful first, then the rest newest first.
    private var shown: [Vocabulary.Term] {
        let q = Vocabulary.key(query)
        let all = vocabulary.terms.reversed().sorted { ($0.used ?? .distantPast) > ($1.used ?? .distantPast) }
        guard !q.isEmpty else { return all }
        return all.filter { Vocabulary.key($0.word).contains(q) || $0.heard.contains { Vocabulary.key($0).contains(q) } }
    }
}

/// once the list is long enough to need it, as on the Mac (more than 12).
private struct WordSearch: ViewModifier {
    let on: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if on { content.searchable(text: $query, prompt: Text("Search word list")) } else { content }
    }
}

/// A heard form typed for a word that another word already has: whose it should be.
struct WordConflict: Equatable {
    let word: String
    let heard: String
    let owner: String
}

/// A deleted word, shown in its place with Undo for a few seconds.
struct DeletedWord: Equatable {
    let term: Vocabulary.Term
    let index: Int
}

/// One word: its spelling, what it was heard as, where it came from and how often it fixed a line.
/// Tapped, it opens in place: the spelling to change, heard forms to take off or add.
private struct WordRow: View {
    @EnvironmentObject var model: AppModel
    let term: Vocabulary.Term
    @ObservedObject var vocabulary: Vocabulary
    @State private var word = ""
    @State private var newHeard = ""
    @FocusState private var wordFocused: Bool

    private var editing: Bool { model.editingWord == term.word }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editing {
                HStack {
                    TextField(text: $word) { Text(verbatim: term.word) }
                        .font(.body.weight(.semibold))
                        .focused($wordFocused)
                        .submitLabel(.done)
                        .onSubmit(commit)
                    Button("Done", action: commit).fontWeight(.semibold).buttonStyle(.plain).foregroundStyle(Ink.link)
                }
            } else {
                Button { word = term.word; model.editingWord = term.word } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(term.word).font(.body.weight(.semibold)).foregroundStyle(Ink.ink)
                        Spacer(minLength: 8)
                        Text(term.source == "live" ? L("Confirmed") : L("Added by you"))
                            .font(.footnote).foregroundStyle(term.source == "live" ? Ink.accentText : Ink.tertiary)
                        Text(verbatim: "·").font(.footnote).foregroundStyle(Ink.tertiary)
                        Text(term.fixes > 0 ? L("Fixed ×\(term.fixes)") : L("Not used yet"))
                            .font(.footnote.monospacedDigit()).foregroundStyle(Ink.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !term.heard.isEmpty || editing {
                FlowLayout(spacing: 6) {
                    ForEach(term.heard, id: \.self) { h in
                        HStack(spacing: 4) {
                            Text(h).font(.footnote).foregroundStyle(Ink.secondary)
                            if editing {
                                Button { vocabulary.forget(heard: h, word: term.word) } label: {
                                    Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Ink.tertiary)
                                        .frame(width: 24, height: 28).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityLabel(Text("Remove this misheard form"))
                            }
                        }
                        .padding(.leading, 10).padding(.trailing, editing ? 2 : 10).frame(minHeight: 28)
                        .background(Ink.ground, in: Capsule())
                    }
                    if editing {
                        TextField(text: $newHeard) { Text("Add misheard form") }
                            .font(.footnote).frame(width: 150)
                            .submitLabel(.done)
                            .onSubmit(addHeard)
                            .padding(.horizontal, 10).frame(minHeight: 28)
                            .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])).foregroundStyle(Ink.line))
                    }
                }
            }
            if let c = model.wordConflict, c.word == term.word {
                VStack(alignment: .leading, spacing: 6) {
                    Text("“\(c.heard)” already belongs to \(c.owner)").font(.subheadline).foregroundStyle(Ink.ink)
                    HStack(spacing: 8) {
                        FixButton(title: "Move to \(term.word)", dark: true) {
                            vocabulary.forget(heard: c.heard, word: c.owner)
                            vocabulary.confirm(heard: c.heard, word: term.word, source: term.source)
                            model.wordConflict = nil
                        }
                        FixButton(title: "Keep both") {
                            vocabulary.confirm(heard: c.heard, word: term.word, source: term.source)
                            model.wordConflict = nil
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: editing) { if editing { word = term.word; wordFocused = true } }
        .onAppear { if editing { word = term.word } }
    }

    private func commit() {
        if !newHeard.trimmingCharacters(in: .whitespaces).isEmpty { addHeard() }
        if model.wordConflict?.word == term.word { return }
        model.editingWord = nil
        vocabulary.rename(term.word, to: word)
    }

    private func addHeard() {
        model.addHeard(newHeard, to: term)
        newHeard = ""
    }
}

/// : many words at once, each line one word, heard forms after = . The counts follow what
/// is pasted, and the button says how many go in.
struct WordImportSheet: View {
    @ObservedObject var vocabulary: Vocabulary
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    @State private var result: Vocabulary.ImportResult?

    var body: some View {
        let preview = vocabulary.preview(text)
        let n = preview.added + preview.updated
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("One per line. Put common mishearings after =").font(.subheadline).foregroundStyle(Ink.secondary)
                        .padding(.horizontal, 4)
                    TextEditor(text: $text)
                        .font(.body).frame(minHeight: 200)
                        .scrollContentBackground(.hidden)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(verbatim: "Uniswap V3\nMorpho = More foe, Morfo\nKubernetes")
                                    .font(.body).foregroundStyle(Ink.tertiary.opacity(0.7))
                                    .padding(.leading, 5).padding(.top, 8).allowsHitTesting(false)
                            }
                        }
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    if let r = result {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(r.added) new · \(r.updated) updated · \(r.skipped.count) skipped")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                            if !r.skipped.isEmpty {
                                Text("Line \(r.skipped.map(String.init).joined(separator: "、")) not added: over 40 characters")
                                    .font(.footnote).foregroundStyle(Ink.accentText)
                            }
                        }
                        .padding(.horizontal, 4)
                    } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("\(preview.added) new · \(preview.updated) updated · \(preview.skipped.count) skipped")
                            .font(.subheadline).foregroundStyle(Ink.secondary).padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .background(Ink.ground)
            .navigationTitle(Text("Paste to import"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Cancel" : "Done") { dismiss() }
                }
                if result == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import \(n)") { result = vocabulary.importText(text); text = "" }
                            .fontWeight(.semibold).disabled(n == 0)
                    }
                }
            }
        }
        .tint(Ink.ink)
        .presentationDetents([.medium, .large])
    }
}
