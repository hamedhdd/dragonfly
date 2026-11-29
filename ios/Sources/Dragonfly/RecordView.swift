import AVFoundation
import SwiftUI

enum RecordPage: String { case transcript, notes }

/// One meeting, as the design's screen: one white sheet with the title, the voices as
/// chips, the / switch, and the recording on a glass bar at the bottom.
struct RecordView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIClient
    @EnvironmentObject var notes: NotesEngine
    let session: Session
    /// Opened from (or the iPad's sidebar search): the transcript opens at the first line found,
    /// every match marked, as the Mac's records (#33).
    var searching = false
    @StateObject private var player = RecordPlayer()
    @State private var needsKey = false
    /// What's typed into the title; nil until it is touched, so opening it changes nothing.
    @State private var titleDraft: String?
    @FocusState private var titleFocused: Bool
    /// The speaker picked on a chip (scheme A: only they are drawn in ink); nil follows the recording.
    private var picked: Int? { model.focusSpeaker }
    @AppStorage(Pref.voices) private var voicesOn = true

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // The design's 28 pt title; the day is in the line below, so a notes title's
                // leading 11 3 goes.
                // Editable in place, as on the Mac: an unchanged title isn't a rename, an emptied
                // one goes back to the automatic title.
                TextField(text: Binding(get: { titleDraft ?? shownTitle }, set: setTitle), axis: .vertical) {
                    Text("Untitled meeting")
                }
                .font(.title.bold())
                .foregroundStyle(Ink.ink)
                .focused($titleFocused)
                .submitLabel(.done)
                .onChange(of: titleFocused) { if !titleFocused { commitTitle() } }
                .accessibilityLabel(Text("Title"))
                Text(Self.meta(session))
                    .font(.footnote).foregroundStyle(Ink.secondary)
                    .padding(.top, 4)
                ImportStatusStrip(importer: model.importer, session: session).padding(.top, 12)
                let numbers = voicesOn ? TranscriptExport.speakerNumbers(session) : [:]
                let runs = SpeakerRail.runs(session, numbers: numbers)
                let focus = picked ?? playingNumber(numbers)
                if !runs.isEmpty {
                    MeetingRail(runs: runs, focus: focus,
                                playhead: player.available && (player.playing || player.now > 0) && player.duration > 0 ? player.now / player.duration : nil)
                        .padding(.top, 16)
                }
                SpeakerChips(session: session, shares: SpeakerRail.shares(runs), focus: focus, picked: $model.focusSpeaker).padding(.top, 12)
                if let n = picked {
                    Text(L("Only \(SpeakerLabels.label(n, SpeakerLabels.names(session))) · \(runs.filter { $0.number == n }.count) turns · tap again to clear"))
                        .font(.footnote).foregroundStyle(Ink.secondary).padding(.top, 6)
                }
                PillSwitch(selection: $model.recordPage,
                           options: [(.notes, "Notes"), (.transcript, "Transcript")])
                    .padding(.top, 16)

                switch model.recordPage {
                case .transcript:
                    // Fix misheard words after the meeting: the waiting fixes, one at a time.
                    if session.id != model.store.liveID {
                        FixReviewBanner(fixes: model.fixes, session: session,
                                        onShow: { id in withAnimation { proxy.scrollTo(id, anchor: .center) } },
                                        onEdit: { l, start in model.editingLine = LineEdit(session: session.id, line: l.id, start: start) })
                            .padding(.top, 14)
                    }
                    TranscriptList(session: session, playing: player.lineID(in: session), focus: picked ?? playingNumber(voicesOn ? TranscriptExport.speakerNumbers(session) : [:]), dimOthers: picked != nil,
                                   playable: player.available, terms: searchTerms, found: currentMatch) { player.play(from: $0) }
                case .notes:
                    if notes.generatingID == session.id {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Writing notes…").foregroundStyle(Ink.secondary)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        // AI wrote "Speaker 6" before anyone was named; show the names since given.
                        NotesPage(notes: session.notes.map { SpeakerLabels.named($0, SpeakerLabels.names(session)) },
                                  edit: model.editHooks(session))
                            .padding(.top, 18)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, player.available ? 110 : 40)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: .debugScroll)) { n in
            if let id = n.object as? String { proxy.scrollTo(id, anchor: .center) }
        }
        .onAppear {
            showMatches()
            // The lazy list needs a moment to lay out (and the page to switch) before it can go to the line found.
            if let id = currentMatch { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(id, anchor: .center) } }
        }
        .onChange(of: model.query) { showMatches() }
        .onChange(of: currentMatch) { _, id in
            if let id, model.recordPage == .transcript { withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        // The transcript follows the recording while it plays, until scrolled by hand (as on the Mac).
        .onScrollPhaseChange { _, phase in if phase == .interacting { player.userScrolled() } }
        .onChange(of: player.lineID(in: session)) { _, id in
            if player.playing, player.following, model.recordPage == .transcript, let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .onChange(of: player.following) { _, on in
            if on, model.recordPage == .transcript, let id = player.lineID(in: session) { withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        }
        .background(Color.white)
        .navigationBarTitleDisplayMode(.inline)
        // The design's trailing glass pair: and , in ink like the back button.
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    if ai.hasKey { model.generateNotes(session.id) } else { needsKey = true }
                } label: {
                    if notes.generatingID == session.id { ProgressView() } else { Image(systemName: "arrow.triangle.2.circlepath") }
                }
                .disabled(notes.generatingID != nil || session.lines.isEmpty)
                .accessibilityLabel(Text("Generate Notes"))
                if session.notes.map({ !$0.isEmpty }) == true {
                    Button { model.copyNotes(session) } label: {
                        Image(systemName: model.copiedNotes == session.id ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel(Text("Copy Notes"))
                }
                Button { model.exporting = session.id } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(session.lines.isEmpty)
                    .accessibilityLabel(Text("Export"))
            }
        }
        .tint(Ink.ink)
        .sheet(isPresented: Binding(get: { model.exporting == session.id }, set: { if !$0 { model.exporting = nil } })) {
            ExportSheet(session: session)
        }
        .alert(Text("Generate Notes"), isPresented: $needsKey) {
            Button("Add Key") { model.selection = nil; model.searchPath = []; model.tab = .settings; model.showSettings = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Add an AI API key in Settings › AI Service to generate them.")
        }
        .safeAreaInset(edge: .bottom) {
            if let u = model.speakerUndo, u.session == session.id, !u.text.isEmpty, !player.available {
                SpeakerUndoBar(text: u.text) { model.undoSpeakerEdit() }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            if model.copiedNotes == session.id { CopiedToast().padding(.horizontal, 16).padding(.bottom, player.available ? 0 : 8) }
            if !player.available, let bar = matchBar { bar.padding(.bottom, 8) }
            if !player.available { FixToast(fixes: model.fixes).padding(.horizontal, 16).padding(.bottom, 8) }
            if !player.available, player.missing {
                Text(player.own ? L("Can't find the recording to play") : L("Can't find the original file to play"))
                    .font(.footnote).foregroundStyle(Ink.secondary)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.bottom, 8)
            }
            if player.available {
                VStack(spacing: 8) {
                    if let u = model.speakerUndo, u.session == session.id, !u.text.isEmpty {
                        SpeakerUndoBar(text: u.text) { model.undoSpeakerEdit() }
                    }
                    FixToast(fixes: model.fixes)
                    if let bar = matchBar { bar }
                    FollowPill(player: player)
                    PlayerBar(player: player)
                }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    // The page fades out under the bar, as in the design, so text doesn't show through the glass.
                    .background(alignment: .bottom) {
                        LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .center)
                            .padding(.top, -24)
                            .ignoresSafeArea(edges: .bottom)
                    }
            }
        }
        .animation(.snappy(duration: 0.2), value: model.speakerUndo?.id)
        .animation(.snappy(duration: 0.2), value: model.copiedNotes)
        .animation(.snappy(duration: 0.2), value: model.fixes.toast)
        .sheet(item: Binding(get: { model.editingLine.flatMap { $0.session == session.id ? $0 : nil } },
                             set: { model.editingLine = $0 })) { e in
            LineEditorSheet(edit: e, fixes: model.fixes)
        }
        .onAppear { player.load(store: model.store, session: session) }
        .onChange(of: session.id) { titleDraft = nil; model.focusSpeaker = nil; model.openLine = nil; player.load(store: model.store, session: session) }
        .onDisappear { player.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .debugPlay)) { n in
            if let t = n.object as? Double { player.play(from: t) }
        }
    }

    /// The search in this meeting: its terms (misheard names too), and the line being looked at.
    private var searchTerms: [String] { searching ? model.searchTerms(session) : [] }
    private var matches: [String] { TranscriptSearch.matches(session.lines, searchTerms) }
    private var currentMatch: String? {
        let ms = matches
        return ms.isEmpty ? nil : ms[min(model.searchMatch, ms.count - 1)]
    }

    /// A search that finds lines here opens the transcript at the first one.
    private func showMatches() {
        guard searching else { return }
        model.searchMatch = 0
        if !matches.isEmpty { model.recordPage = .transcript }
    }

    private var matchBar: SearchMatchBar? {
        let n = matches.count
        guard n > 0, model.recordPage == .transcript else { return nil }
        return SearchMatchBar(index: min(model.searchMatch, n - 1), count: n) { model.stepSearch($0, in: session) }
    }

    /// The speaker the recording is at, while it plays.
    private func playingNumber(_ numbers: [String: Int]) -> Int? {
        guard player.playing, let id = player.lineID(in: session) else { return nil }
        return numbers[id]
    }

    private var shownTitle: String { RecordList.untitled(session) ? "" : RecordList.listTitle(session) }

    /// Return ends the edit (the field wraps long titles, so it would otherwise add a line).
    private func setTitle(_ v: String) {
        if v.contains("\n") {
            titleDraft = v.replacingOccurrences(of: "\n", with: "")
            titleFocused = false
        } else {
            titleDraft = v
        }
    }

    private func commitTitle() {
        defer { titleDraft = nil }
        guard let draft = titleDraft?.trimmingCharacters(in: .whitespacesAndNewlines), draft != shownTitle else { return }
        model.rename(session.id, to: draft)
    }

    /// 10:02 · 48 · → .
    static func meta(_ s: Session) -> String {
        var parts = [dateText(s.startedAt, "MMMdHHmm"), RecordList.length(s)]
        if let pair = RecordList.pair(s, short: true) { parts.append(pair) }
        return parts.joined(separator: " · ")
    }
}

/// The voices told apart in this meeting, as chips in their colours ("Sarah", "Speaker 3"); only
/// with Speaker on, as the transcript. A chip renames the voice or merges it into another.
struct SpeakerChips: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    /// Each speaker number's share of the meeting, shown on the chip ("Sarah · 58%").
    var shares: [Int: Double] = [:]
    /// Drawn in ink: the picked speaker, or the one playing.
    var focus: Int? = nil
    @Binding var picked: Int?
    @AppStorage(Pref.voices) private var voicesOn = true
    @State private var draft = ""
    /// : the voice and the name, waiting for the user to confirm.
    @State private var remembering: (voice: Int, name: String)?
    /// The speaker number being named; on the model so a debug command can open it too.
    private var naming: Int? { model.namingSpeaker }

    var body: some View {
        let names = SpeakerLabels.names(session)
        let voices = voicesOn ? SpeakerLabels.voiceNumbers(session) : [:]
        // Voice id by its speaker number.
        let byNumber = Dictionary(uniqueKeysWithValues: voices.map { ($1, $0) })
        let numbers = byNumber.keys.sorted()
        if !numbers.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(numbers, id: \.self) { n in
                    // Tap picks the speaker (only they stay in ink); a long press renames or merges.
                    Menu {
                        Button { draft = names[n] ?? ""; model.namingSpeaker = n } label: { Label("Rename", systemImage: "pencil") }
                        if let v = byNumber[n] {
                            Button { remembering = (v, names[n] ?? "") } label: { Label("Remember this voice", systemImage: "person.wave.2") }
                        }
                        Section("Actually the same person") {
                            ForEach(numbers.filter { $0 != n }, id: \.self) { other in
                                Button(L("Merge into \(SpeakerLabels.label(other, names))")) {
                                    if let a = byNumber[n], let b = byNumber[other] { model.mergeSpeaker(session: session.id, a, into: b) }
                                }
                            }
                        }
                    } label: {
                        let on = focus == n
                        Text(shares[n].map { "\(SpeakerLabels.label(n, names)) · \(Int(($0 * 100).rounded()))%" } ?? SpeakerLabels.label(n, names))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(on ? .white : Ink.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 30)
                            .background(on ? Ink.ink : .white, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? Ink.ink : Ink.line, lineWidth: 1))
                            .contentShape(Capsule())
                    } primaryAction: {
                        picked = picked == n ? nil : n
                    }
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(picked == n ? .isSelected : [])
                    .accessibilityHint(Text("Shows only this person; press and hold to rename or merge"))
                }
            }
            .onChange(of: model.namingSpeaker) { if let n = model.namingSpeaker, draft.isEmpty { draft = names[n] ?? "" } }
            .alert(Text(L("Remember the voice of “\(remembering?.name ?? "")”?")), isPresented: Binding(get: { remembering != nil }, set: { if !$0 { remembering = nil } })) {
                Button("Remember") { if let r = remembering { model.rememberSpeaker(session: session.id, voice: r.voice, name: r.name) }; remembering = nil }
                Button("Not now", role: .cancel) { remembering = nil }
            } message: {
                Text("Make sure they know first. The voiceprint stays only on this phone, is used to recognize this person in later meetings, and can be deleted from People anytime.")
            }
            .alert(Text(verbatim: model.speakerProblem?.0 ?? ""), isPresented: Binding(get: { model.speakerProblem != nil }, set: { if !$0 { model.speakerProblem = nil } })) {
                Button("OK") { model.speakerProblem = nil }
            } message: {
                Text(verbatim: model.speakerProblem?.1 ?? "")
            }
            .alert(Text("Who"), isPresented: Binding(get: { naming != nil }, set: { if !$0 { model.namingSpeaker = nil } })) {
                TextField(L("Type a name"), text: $draft)
                Button("Save") { save(byNumber) }
                Button("Cancel", role: .cancel) { model.namingSpeaker = nil }
            }
        }
    }

    /// The Mac's rule: keeping AI's guess stores nothing, so a later, better guess can still replace it.
    private func save(_ byNumber: [Int: Int]) {
        guard let n = naming, let voice = byNumber[n] else { return }
        model.namingSpeaker = nil
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let guess = session.voiceGuesses?[String(voice)]
        if let guess, name == guess.name { model.renameSpeaker(session: session.id, voice: voice, nil) }
        else if session.voiceNames?[String(voice)] != nil || !name.isEmpty { model.renameSpeaker(session: session.id, voice: voice, name) }
    }
}

/// Speaker 6 David · Undo , dark above the player, the Mac toast's pale accent on Undo, for a few seconds.
struct SpeakerUndoBar: View {
    let text: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(text).font(.subheadline).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 0)
            Button("Undo", action: undo).font(.subheadline.weight(.semibold)).foregroundStyle(Color(red: 0.99, green: 0.93, blue: 0.906))
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 52)
        .background(Ink.ink, in: Capsule())
        .shadow(color: Ink.ink.opacity(0.18), radius: 10, y: 4)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct TranscriptList: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    /// The line the recording is at, highlighted like the design's.
    let playing: String?
    /// Scheme A: this speaker's lines carry an ink bar, the rest a light grey one.
    var focus: Int? = nil
    /// A speaker was picked on purpose: the others' lines step back.
    var dimOthers = false
    /// With a recording, a tap on a line plays from it (and opens what was fixed in it, if anything).
    var playable = false
    /// A search's terms, marked in place; the line it is on stands out.
    var terms: [String] = []
    var found: String? = nil
    let seek: (Double) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The design's 14 pt grey original over a 16 pt translation, scaling with the text size.
    @ScaledMetric(relativeTo: .subheadline) private var srcSize: CGFloat = 14
    @ScaledMetric(relativeTo: .callout) private var dstSize: CGFloat = 16

    var body: some View {
        let numbers = TranscriptExport.speakerNumbers(session), names = SpeakerLabels.names(session)
        // At the largest text sizes the time column would squeeze the text: the time goes on the
        // speaker's line instead.
        let inline = typeSize.isAccessibilitySize
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(session.lines.enumerated()), id: \.element.id) { i, l in
                let on = l.id == playing
                let mine = focus != nil && numbers[l.id] == focus
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if !inline { time(l, on).frame(width: 40, alignment: .leading) }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            if inline { time(l, on) }
                            // An imported file names a line once its voice is told apart (the Mac's saysWho).
                            if session.sourceFile == nil || numbers[l.id] != nil {
                                Text(TranscriptExport.speakerName(l, numbers, names))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(l.speaker == "me" ? Ink.accentText : (focus == nil || mine ? Ink.ink : Ink.tertiary))
                            }
                        }
                        Text(TranscriptSearch.highlighted(FixedText.attributed(l), terms, current: l.id == found)).font(.system(size: srcSize)).foregroundStyle(Ink.secondary).lineSpacing(2)
                        if let d = l.dst, d != l.src, d != l.shown {
                            Text(TranscriptSearch.highlighted(AttributedString(d), terms, current: l.id == found)).font(.system(size: dstSize)).foregroundStyle(Ink.ink).lineSpacing(4)
                        }
                        // Tapped open: what its fixed words were heard as, , and ….
                        if model.openLine == l.id {
                            FixedWords(line: l, onRevert: { f in model.fixes.revert(f, lineID: l.id, in: session.id) },
                                       onEdit: { edit(l) })
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if playable { seek(l.t) }
                    if !playable || !FixedText.applied(l).isEmpty {
                        withAnimation(.snappy(duration: 0.2)) { model.openLine = model.openLine == l.id ? nil : l.id }
                    }
                }
                // Held: the same, and (a long press here can't also select text).
                .contextMenu {
                    Button { edit(l) } label: { Label("Edit line…", systemImage: "pencil") }
                    ForEach(Array(FixedText.applied(l).enumerated()), id: \.offset) { _, f in
                        let c = Correction.core(f.from, f.to)
                        Section {
                            Button { model.fixes.revert(f, lineID: l.id, in: session.id) } label: { Label("Revert", systemImage: "arrow.uturn.backward") }
                        } header: {
                            Text("Heard as") + Text(verbatim: " \(c.from) → \(c.to)")
                        }
                    }
                    Button {
                        UIPasteboard.general.string = [l.shown, l.dst].compactMap { $0 }.joined(separator: "\n")
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
                .id(l.id)
                .opacity(dimOthers && !mine ? 0.4 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .padding(.horizontal, 20)
                .background(on ? Ink.accent.opacity(0.06) : .clear)
                // The upright strip beside the text: each line in its speaker's run.
                .overlay(alignment: .leading) {
                    if !numbers.isEmpty {
                        RoundedRectangle(cornerRadius: 2).fill(mine ? SpeakerRail.focus : SpeakerRail.rest)
                            .frame(width: 4).padding(.vertical, 1).padding(.leading, 8)
                    }
                }
                .padding(.horizontal, -20)
                .overlay(alignment: .bottom) { if i < session.lines.count - 1 { Rectangle().fill(Ink.line).frame(height: 0.5) } }
            }
        }
        .padding(.top, 6)
        .overlay {
            if session.lines.isEmpty { Text("No sentences yet").foregroundStyle(Ink.secondary).padding(.top, 40) }
        }
    }

    private func edit(_ l: TranscriptLine) {
        model.editingLine = LineEdit(session: session.id, line: l.id, start: l.shown)
    }

    /// The time; with a recording it plays from that line.
    private func time(_ l: TranscriptLine, _ on: Bool) -> some View {
        Button { seek(l.t) } label: {
            Text(TranscriptExport.clock(l.t))
                .font(.caption.monospacedDigit().weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Ink.accentText : Ink.tertiary)
        }
        .buttonStyle(.plain)
    }
}

struct NotesPage: View {
    let notes: MeetingNotes?
    /// A finished meeting's: the summary, conclusions and to-dos open in place on a tap.
    var edit: NotesEditHooks? = nil
    /// The design's 16 pt notes text, as the transcript's translation.
    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 16

    var body: some View {
        if let n = notes, !n.summary.isEmpty || !n.topics.isEmpty {
            VStack(alignment: .leading, spacing: 22) {
                if !n.summary.isEmpty {
                    block("Summary") {
                        EditableNote(target: .summary, text: n.summary, hooks: edit) {
                            Text(n.summary).font(.system(size: size)).lineSpacing(5)
                        }
                    }
                }
                if !n.topics.isEmpty {
                    block("Topics") {
                        ForEach(n.topics) { t in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(TranscriptExport.clock(t.start)).font(.caption.monospacedDigit()).foregroundStyle(Ink.link)
                                    Text(t.title).font(.system(size: size, weight: .semibold))
                                }
                                if !t.summary.isEmpty {
                                    Text(t.summary).font(.subheadline).foregroundStyle(Ink.secondary).lineSpacing(3)
                                }
                                ForEach(t.points, id: \.self) { p in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Circle().fill(Ink.tertiary).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 5 }
                                        Text(p).font(.subheadline).foregroundStyle(Ink.ink).lineSpacing(3)
                                    }
                                }
                                if let f = t.fishbone, !f.branches.isEmpty { FishboneList(fishbone: f) }
                            }
                            .padding(.bottom, 6)
                        }
                    }
                }
                if !n.conclusions.isEmpty {
                    block("Conclusions") {
                        ForEach(Array(n.conclusions.enumerated()), id: \.element.id) { i, c in
                            EditableNote(target: .item(i), text: c.text, hooks: edit) {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text("\(i + 1)").font(.system(size: size, weight: .bold)).foregroundStyle(Ink.link)
                                    Text(c.text).font(.system(size: size)).lineSpacing(3)
                                }
                            }
                        }
                    }
                }
                if !n.todos.isEmpty {
                    block("To-dos") {
                        ForEach(Array(n.todos.enumerated()), id: \.element.id) { i, t in
                            EditableNote(target: .item(n.conclusions.count + i), text: t.text, hooks: edit) {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Image(systemName: "square").font(.system(size: size)).foregroundStyle(Ink.tertiary)
                                    Text((t.owner.map { "\($0)：" } ?? "") + t.text).font(.system(size: size)).lineSpacing(3)
                                }
                            }
                        }
                    }
                }
                if !n.terms.isEmpty {
                    block("Names and terms") {
                        ForEach(n.terms) { t in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).font(.subheadline.weight(.semibold))
                                if !t.note.isEmpty { Text(t.note).font(.footnote).foregroundStyle(Ink.secondary) }
                            }
                        }
                    }
                }
            }
            .foregroundStyle(Ink.ink)
            .textSelection(.enabled)
        } else {
            Text("No notes for this meeting yet").foregroundStyle(Ink.secondary).frame(maxWidth: .infinity).padding(.top, 40)
        }
    }

    private func block<C: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Ink.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A topic's fishbone as the narrow Mac window draws it upright: the question, then each cause.
struct FishboneList: View {
    let fishbone: Fishbone

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(fishbone.question.isEmpty ? L("Why") : fishbone.question).font(.subheadline.weight(.semibold))
            ForEach(fishbone.branches) { b in
                (Text(b.label).fontWeight(.semibold) + Text(verbatim: "：") + Text(b.detail))
                    .font(.subheadline).foregroundStyle(b.support == 0 ? Ink.secondary : Ink.ink).lineSpacing(3)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.top, 4)
    }
}

// MARK: - The recording

/// Plays what the record was heard from, as the Mac's RecordingPlayer: the meeting's own recording,
/// or an imported file (audio or video) where it was copied in. The transcript follows it while it
/// plays, until scrolled by hand; a line, or the bar, seeks.
@MainActor
final class RecordPlayer: ObservableObject {
    @Published private(set) var now: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var rate: Float = 1
    @Published private(set) var following = true
    /// The record says there is audio, but the file isn't there (`own`: the meeting's recording,
    /// else the imported file).
    @Published private(set) var missing = false
    @Published private(set) var own = true
    @Published private(set) var duration: Double = 0
    private var player: AVPlayer?
    private var observer: Any?
    private var ended: NSObjectProtocol?
    private var loaded: String?

    var available: Bool { player != nil }

    /// Another meeting's replaces it (the page is reused when one is picked).
    func load(store: SessionStore, session: Session) {
        guard loaded != session.id else { return }
        unload()
        loaded = session.id
        let fm = FileManager.default
        var url: URL?
        if session.sourceFile != nil, let path = session.sourcePath {
            own = false
            let u = AppModel.inThisContainer(path)
            if fm.fileExists(atPath: u.path) { url = u } else { missing = true }
        } else if session.hasAudio {
            let system = store.systemAudioURL(session.id), partial = AudioFileWriter.partial(system)
            url = [system, partial].first { fm.fileExists(atPath: $0.path) }
            missing = url == nil
        }
        guard let url else { return }
        let p = AVPlayer(url: url)
        player = p
        observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.now = t.seconds.isFinite ? t.seconds : 0
                if self.duration == 0, let d = p.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            }
        }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: p.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playing = false }
        }
        // Recordings made before RoomAudio leveled them are too quiet to hear: leveled as they play.
        if own, let item = p.currentItem { Task { await GainTap.attach(to: item) } }
        Task {
            if let d = try? await p.currentItem?.asset.load(.duration).seconds, d.isFinite { duration = d }
        }
        debugLog("player: \(own ? "recording" : "imported file") \(url.lastPathComponent)")
    }

    private func unload() {
        if let observer { player?.removeTimeObserver(observer) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
        player?.pause()
        player = nil
        observer = nil
        ended = nil
        playing = false
        missing = false
        own = true
        following = true
        now = 0
        duration = 0
    }

    func toggle() {
        guard let player else { return }
        if playing {
            player.pause()
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            if duration > 0, now >= duration - 0.3 { player.seek(to: .zero) }
            player.playImmediately(atRate: rate)
            following = true
        }
        playing.toggle()
    }

    /// Plays from `t` (a line, the bar): the transcript follows again from there.
    func play(from t: Double) {
        guard player != nil else { return }
        seek(t)
        following = true
        if !playing { toggle() }
    }

    func seek(_ t: Double) {
        guard let player else { return }
        let to = min(max(0, t), max(duration, t))
        player.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        now = to
    }

    func nextRate() {
        rate = rate >= 2 ? 1 : rate + 0.5
        if playing { player?.rate = rate }
    }

    /// The transcript was scrolled by hand while it plays: it stops following until .
    func userScrolled() { if following, playing { following = false } }
    func follow() { following = true }

    func stop() { player?.pause(); playing = false }

    /// The last line that started at or before the playhead, once playing has begun.
    func lineID(in s: Session) -> String? {
        guard playing || now > 0 else { return nil }
        return s.lines.last(where: { $0.t <= now + 0.2 })?.id
    }
}

/// The design's glass bar: play / pause, the time, a bar to drag, the length and the speed; when the
/// file is gone, why it can't play.
struct PlayerBar: View {
    @ObservedObject var player: RecordPlayer

    var body: some View {
        HStack(spacing: 10) {
            Button(action: player.toggle) {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Ink.ink, in: Circle())
            }
            .accessibilityLabel(player.playing ? Text("Pause") : Text("Play"))
            VStack(spacing: 0) {
                Slider(value: Binding(get: { min(player.now, max(player.duration, 1)) }, set: { player.seek($0) }),
                       in: 0...max(player.duration, 1))
                    .tint(Ink.accent)
                    .controlSize(.mini)
                    .accessibilityLabel(Text("Playback position"))
                HStack {
                    Text(TranscriptExport.clock(player.now))
                    Spacer()
                    Text(TranscriptExport.clock(player.duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Ink.secondary)
            }
            Button { player.nextRate() } label: {
                Text(verbatim: player.rate == 1 ? "1×" : player.rate == 1.5 ? "1.5×" : "2×")
                    .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Ink.ink)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Playback speed"))
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(height: 62)
        .glassEffect(.regular, in: Capsule())
    }
}

/// : the transcript was scrolled away while it plays.
struct FollowPill: View {
    @ObservedObject var player: RecordPlayer
    var body: some View {
        if player.playing && !player.following {
            Button { player.follow() } label: {
                Label("Back to playing", systemImage: "arrow.down.to.line")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 14).frame(minHeight: 36)
                    .glassEffect(.regular, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

extension TranscriptSearch {
    /// The Mac's marks in iOS's colours: every term on the pale accent, the line being looked at solid.
    static func highlighted(_ base: AttributedString, _ terms: [String], current: Bool) -> AttributedString {
        var a = base
        for term in terms where !term.isEmpty {
            var from = a.startIndex
            while from < a.endIndex, let r = a[from...].range(of: term, options: .caseInsensitive) {
                a[r].backgroundColor = current ? Ink.accent : Ink.accentWash
                a[r].foregroundColor = current ? .white : Ink.accentText
                from = r.upperBound
            }
        }
        return a
    }
}

extension Notification.Name {
    /// Debug `play:<seconds>`: the open record plays from there.
    static let debugPlay = Notification.Name("dragonfly.debugPlay")
    /// Debug `scrollTo:<line id>`: the open record scrolls there.
    static let debugScroll = Notification.Name("dragonfly.debugScroll")
}
