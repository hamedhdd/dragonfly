import SwiftUI

// The design's scheme 3 (Dragonfly ): the logo, the date and make the home's title, is
// one glass bar under it, and while listening the same two places turn into · 12:48 and the
// wave, who is talking and . iPhone and the iPad's sidebar share them.

/// 11 4 / , or ● · 12:48 / In person · → while listening.
struct HomeTitle: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen
    var logo: CGFloat = 52
    var titleSize: CGFloat = 28
    var trailing: AnyView? = nil
    /// What stands at the right while listening (the iPhone's ).
    var liveTrailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 12) {
            Logo(size: logo)
            VStack(alignment: .leading, spacing: 1) {
                if room.isRunning {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        HStack(spacing: 6) {
                            if room.paused { Circle().fill(Ink.secondary).frame(width: 8, height: 8) } else { LiveDot() }
                            Text(room.paused ? L("Paused") : L("Listening · \(TranscriptExport.clock(room.elapsed))"))
                        }
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(room.paused ? Ink.secondary : Ink.accentText)
                    }
                    let pair = Pref.pairText(room.languagePair.source, room.languagePair.target)
                    // Same language both sides (Chinese heard, Chinese shown): no pair to name.
                    Text(pair.isEmpty ? (room.speakerMode ? L("Speaker") : L("Room"))
                         : (room.speakerMode ? L("Speaker · \(pair)") : L("Room · \(pair)")))
                        .font(.system(size: titleSize - 4, weight: .bold)).foregroundStyle(Ink.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Text(dateText(Date(), "MMMdEEEE")).font(.footnote).foregroundStyle(Ink.secondary)
                    // iPad's narrow sidebar: "Meetings" shrinks rather than breaking in two.
                    Text("Meetings").font(.system(size: titleSize, weight: .bold)).foregroundStyle(Ink.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
            if let trailing, !room.isRunning { trailing }
            if let liveTrailing, room.isRunning { liveTrailing }
        }
        .padding(.horizontal, 4)
    }
}

/// The orange dot that breathes while listening.
struct LiveDot: View {
    @State private var on = false

    var body: some View {
        Circle().fill(Ink.accent).frame(width: 8, height: 8)
            .shadow(color: Ink.accent.opacity(on ? 0 : 0.45), radius: on ? 6 : 0)
            .onAppear { withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false)) { on = true } }
            .accessibilityHidden(true)
    }
}

/// · → · the orange round button; while listening: the wave, who is talking, .
struct ListenBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen
    @AppStorage(Pref.source) private var source = "auto"
    @AppStorage(Pref.target) private var target = "system"
    @AppStorage(Pref.hear) private var hear = "room"
    /// Glass on the ground (iPhone); white on the iPad's glass sidebar.
    var onGlass = false

    var body: some View {
        HStack(spacing: 10) {
            if room.isRunning { live } else { idle }
        }
        .frame(height: 58)
        .background {
            if onGlass {
                Capsule().fill(Color.white).shadow(color: Ink.ink.opacity(0.08), radius: 2, y: 1)
            }
        }
        .modifier(GlassCapsule(on: !onGlass))
        .animation(.snappy(duration: 0.25), value: room.isRunning)
    }

    private var idle: some View {
        Group {
            Text("Start listening").font(.headline).foregroundStyle(Ink.ink).lineLimit(1).fixedSize().padding(.leading, 18)
            Rectangle().fill(Ink.line).frame(width: 1, height: 20)
            Menu {
                Section {
                    Picker(selection: $hear) {
                        Text("Room").tag("room")
                        Text("Phone speaker").tag("speaker")
                    } label: { Text("Audio source") }
                    .pickerStyle(.inline)
                    // The one grey line: what needs, else what iPhone can't hear at all.
                    Text(hear == "speaker" ? L("No headphones; subtitles float in a small window") : L("Can't hear other apps; use a computer for online meetings"))
                }
                Picker(selection: $source) {
                    Text("Auto-detect").tag("auto")
                    ForEach(sourceLanguages, id: \.locale) { Text(Pref.name(of: $0)).tag($0.locale) }
                } label: { Text("They say") }
                Picker(selection: $target) {
                    Text("Follow system").tag("system")
                    ForEach(targetLanguages, id: \.code) { Text($0.name).tag($0.code) }
                } label: { Text("Translate to") }
            } label: {
                Text(verbatim: (hear == "speaker" ? L("Speaker") + " · " : "") + "\(Pref.sourceName) → \(targetName(Pref.target(for: Pref.sourceCode)))")
                    .font(.subheadline).foregroundStyle(Ink.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("They speak, and translate into"))
            Button { model.startListening() } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Ink.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel(Text("Start listening"))
        }
    }

    private var live: some View {
        Group {
            // left the meetings on screen: the wave and who is talking bring back.
            Button { model.liveHidden = false } label: {
                HStack(spacing: 10) {
                    Wave(level: room.level)
                    let people = room.speakerCount
                    Text(people >= 2 ? L("\(people) people talking") : (room.status.isEmpty ? L("Listening") : room.status))
                        .font(.subheadline).foregroundStyle(Ink.secondary).lineLimit(1)
                    if model.liveHidden {
                        Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(Ink.secondary)
                    }
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.liveHidden)
            Button { room.setPaused(!room.paused) } label: {
                Image(systemName: room.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Ink.ink)
                    .frame(width: 46, height: 46)
                    .background(Ink.ground, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(room.paused ? Text("Continue") : Text("Pause"))
            Button { model.stopListening() } label: {
                Text("End").font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 20).frame(height: 46)
                    .background(Ink.ink, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .keyboardShortcut("r", modifiers: .command)
        }
    }
}

private struct GlassCapsule: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.glassEffect(.regular, in: Capsule()) } else { content }
    }
}

/// Five bars that follow the microphone's level.
struct Wave: View {
    let level: Float

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08)) { t in
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let phase = sin(t.date.timeIntervalSinceReferenceDate * 7 + Double(i) * 1.3)
                    let h = 5 + CGFloat(level) * 16 * CGFloat(0.55 + 0.45 * phase)
                    Capsule().fill(Ink.accent).frame(width: 3, height: max(5, h))
                }
            }
            .frame(height: 22)
        }
        .accessibilityHidden(true)
    }
}

/// on the iPhone: the title and bar as on the home, / , and the lines as cards.
struct LivePhone: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen
    @EnvironmentObject var notes: NotesEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HomeTitle(liveTrailing: AnyView(
                    Button { model.liveHidden = true } label: { GlassIcon(systemName: "chevron.down") }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Hide"))))
                ListenBar()
                PillSwitch(selection: $model.livePage, options: [(.notes, notesTitle), (.subtitles, "Subtitles")])
                EndingStrip()
                ModelWaitCard()
                TranslateDownCard()
                NotesStatusLine()
                if let id = room.sessionID { FixAskCard(fixes: model.fixes, session: id) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            switch model.livePage {
            case .subtitles: LiveLines().padding(.top, 12)
            case .notes:
                ScrollView { NotesPage(notes: notes.notes).padding(20) }
                    .safeAreaInset(edge: .bottom) { SayingNow().padding(.horizontal, 16).padding(.bottom, 8) }
            }
        }
        .background(alignment: .topLeading) { PiPHost(pip: model.pip).frame(width: 4, height: 4) }
        .background(Ink.ground)
        .overlay(alignment: .bottom) { FixToast(fixes: model.fixes).padding(.horizontal, 16).padding(.bottom, 8) }
        .animation(.snappy(duration: 0.2), value: model.fixes.toast)
        .animation(.snappy(duration: 0.2), value: model.translationDown)
        .animation(.snappy(duration: 0.2), value: model.ending)
    }

    private var notesTitle: LocalizedStringKey {
        notes.fresh.isEmpty ? "Notes" : "Notes · \(notes.fresh.count) new"
    }
}

enum LivePage: String { case subtitles, notes }

/// Under : what is being said now (else the newest line), so the notes page still shows the
/// room live; a tap goes to .
struct SayingNow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen

    var body: some View {
        let live = !room.draft.isEmpty
        let last = room.lines.last
        if live || last != nil {
            Button { withAnimation(.snappy(duration: 0.2)) { model.livePage = .subtitles } } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(live ? L("Speaking") : L("Just now")).font(.caption.weight(.semibold)).foregroundStyle(live ? Ink.accentText : Ink.secondary)
                        Spacer()
                        Text("Tap for subtitles").font(.caption).foregroundStyle(Ink.secondary)
                    }
                    Text(verbatim: live ? room.draft : last?.src ?? "").font(.footnote).foregroundStyle(Ink.secondary).lineLimit(1)
                    let dst = live ? room.draftTranslation : last?.dst ?? ""
                    if !dst.isEmpty { Text(verbatim: dst).font(.callout).foregroundStyle(Ink.ink).lineLimit(2) }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.accent.opacity(live ? 0.35 : 0), lineWidth: 1.5) }
            }
            .buttonStyle(.plain)
        }
    }
}

/// : why the subtitles are only the original. Without a key, the key is the fix (AI
/// needs no proxy in mainland China), so the card opens ; with one, it comes back by itself.
struct TranslateDownCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // Send audio and text only to your service, and the service doesn't translate: it picks up by itself, and no
        // other service is offered, which would send the meeting elsewhere (as the Mac's notes window).
        if model.translationHealth.googleOff, model.translationHealth.sentencesUntranslated {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hourglass").foregroundStyle(Ink.secondary).padding(.top, 2)
                Text(L("Translation waits for \(model.ai.serviceLabel) · subtitles show the original for now"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else if model.translationDown {
            Button { if !model.ai.hasKey { model.tab = .settings; model.showSettings = true } } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.accent).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Translation unavailable; subtitles show original text for now")).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                        Text(model.ai.hasKey ? L("No internet. It carries on once you're back online")
                             : L("Add your \(model.ai.provider.name) key to translate and generate meeting notes."))
                            .font(.footnote).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if !model.ai.hasKey { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Ink.tertiary).padding(.top, 3) }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// The lines so far as white cards, the one being said outlined in the accent; follows the newest.
struct LiveLines: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen
    @ScaledMetric(relativeTo: .subheadline) private var srcSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var dstSize: CGFloat = 17

    var body: some View {
        let session = model.store.session(room.sessionID)
        let numbers = session.map(TranscriptExport.speakerNumbers) ?? [:]
        let names = session.map(SpeakerLabels.names) ?? [:]
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if room.lines.isEmpty && room.draft.isEmpty {
                        Text(room.status.isEmpty ? L("Subtitles show up here once people start talking") : room.status)
                            .font(.subheadline).foregroundStyle(Ink.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    }
                    ForEach(room.lines) { l in
                        // The record's line, so its fixed words show (Fix misheard words); `room.lines` keeps what was heard.
                        let rec = session?.lines.first { $0.id == l.id }
                        card(who: numbers[l.id].map { SpeakerLabels.label($0, names) }, time: l.t,
                             src: rec.map(FixedText.attributed) ?? AttributedString(l.src), dst: l.dst, live: false)
                            .id(l.id)
                    }
                    if !room.draft.isEmpty {
                        card(who: nil, time: nil, src: AttributedString(room.draft), dst: room.draftTranslation.isEmpty ? nil : room.draftTranslation, live: true)
                            .id("draft")
                    }
                    Color.clear.frame(height: 40).id("end")
                }
                .padding(.horizontal, 16)
            }
            .onChange(of: room.lines.count) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: room.draft) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func card(who: String?, time: Double?, src: AttributedString, dst: String?, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(live ? L("Speaking") : [who, time.map(TranscriptExport.clock)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption.weight(.semibold)).foregroundStyle(live ? Ink.accentText : Ink.ink)
            Text(src).font(.system(size: srcSize)).foregroundStyle(Ink.secondary).lineSpacing(2)
            if let dst { Text(dst).font(.system(size: dstSize)).foregroundStyle(live ? Ink.secondary : Ink.ink).lineSpacing(4) }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            if live { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.accent.opacity(0.35), lineWidth: 1.5) }
        }
    }
}

/// on the iPad, beside the sidebar: and side by side when wide, switched when not.
struct LivePad: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen
    @EnvironmentObject var notes: NotesEngine

    var body: some View {
        VStack(spacing: 0) {
            EndingStrip().frame(maxWidth: 560).padding(.horizontal, 20).padding(.top, 18)
            ModelWaitCard().frame(maxWidth: 560).padding(.horizontal, 20).padding(.top, 18)
            TranslateDownCard().frame(maxWidth: 560).padding(.horizontal, 20).padding(.top, 18)
            NotesStatusLine().frame(maxWidth: 560).padding(.horizontal, 20).padding(.top, 18)
            if let id = room.sessionID {
                FixAskCard(fixes: model.fixes, session: id).frame(maxWidth: 560).padding(.horizontal, 20).padding(.top, 18)
            }
        GeometryReader { g in
            if g.size.width >= 820 {
                // on the left and wider, beside it, as the Mac's notes window reads.
                HStack(alignment: .top, spacing: 22) {
                    column(notesTitle) {
                        ScrollView {
                            NotesPage(notes: notes.notes).padding(20)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                    }
                    column("Subtitles") { LiveLines().padding(.horizontal, -16) }
                        .frame(width: g.size.width * 0.42)
                }
                .padding(.horizontal, 20).padding(.top, 18)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    PillSwitch(selection: $model.livePage, options: [(.notes, notesTitle), (.subtitles, "Subtitles")]).frame(maxWidth: 320)
                    if model.livePage == .subtitles { LiveLines().padding(.horizontal, -16) } else {
                        ScrollView { NotesPage(notes: notes.notes).padding(20).background(Color.white, in: RoundedRectangle(cornerRadius: 22)) }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 18)
            }
        }
        }
        .background(alignment: .topLeading) { PiPHost(pip: model.pip).frame(width: 4, height: 4) }
        .background(Ink.ground)
        .overlay(alignment: .bottom) { FixToast(fixes: model.fixes).frame(maxWidth: 560).padding(.horizontal, 20).padding(.bottom, 12) }
        .animation(.snappy(duration: 0.2), value: model.fixes.toast)
        .animation(.snappy(duration: 0.2), value: model.fixes.asking(in: room.sessionID ?? "")?.fix)
    }

    private var notesTitle: LocalizedStringKey {
        notes.fresh.isEmpty ? "Notes" : "Notes · \(notes.fresh.count) new"
    }

    private func column<C: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Ink.secondary).padding(.leading, 4)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A speech model on its way: the system says only "not yet" or "done", so a moving bar and the time
/// waited show it is still coming (the Mac's download card).
struct ModelWaitCard: View {
    @EnvironmentObject var room: RoomListen

    var body: some View {
        if let d = room.downloading {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ProgressView().tint(Ink.tertiary)
                    Text(L("Downloading the \(d.name) speech model")).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let s = max(0, Int(context.date.timeIntervalSince(d.since)))
                    Text(L("About 140 MB · waited \(String(format: "%d:%02d", s / 60, s % 60))"))
                        .font(.footnote).foregroundStyle(Ink.secondary).monospacedDigit()
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

/// Under when it didn't start: why, and the one thing that helps (the Mac's card for a
/// speech model; the microphone permission; anything else, ).
struct StartProblemCard: View {
    @EnvironmentObject var room: RoomListen

    var body: some View {
        if !room.isRunning, let p = room.problem {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.accent).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title(p)).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                        if let r = reason(p) {
                            Text(r).font(.footnote).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { room.dismissProblem() } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Ink.tertiary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text("Close"))
                }
                if let (label, act) = action(p) {
                    Button(action: act) {
                        Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).frame(minHeight: 36)
                            .background(Ink.ink, in: Capsule())
                    }
                    .buttonStyle(.plain).padding(.leading, 28)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func title(_ p: RoomListen.StartProblem) -> String {
        switch p {
        case .microphone: L("Allow Dragonfly to use the microphone in Settings")
        case .model(let m): L("Couldn't download the \(m.lang.name) speech model")
        case .other(let message): message
        }
    }

    private func reason(_ p: RoomListen.StartProblem) -> String? {
        guard case .model(let m) = p else { return nil }
        switch m.cause {
        case .offline: return L("No internet. It carries on once you're back online")
        case .disk: return L("This phone is low on storage")
        case .limit: return L("This phone already holds the most speech models it allows (5)")
        case .dictation(let message), .other(let message?): return message
        case .other(nil): return nil
        }
    }

    private func action(_ p: RoomListen.StartProblem) -> (String, () -> Void)? {
        let settings = { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
        switch p {
        case .microphone: return (L("Open iPhone Settings"), settings)
        case .model(let m) where m.cause == .disk: return (L("Open iPhone Settings"), settings)
        case .model(let m) where m.cause == .offline: return nil
        default: return (L("Try Again"), { room.retry() })
        }
    }
}

/// The notes' trouble while listening, in one line, as the Mac's notes window: a dead key stops
/// them ( key), a busy or unreachable service only delays them (Switch AI service when there is its key),
/// and the subtitles carry on either way.
struct NotesStatusLine: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var room: RoomListen
    @EnvironmentObject var notes: NotesEngine
    @EnvironmentObject var ai: AIClient

    var body: some View {
        if room.isRunning, let (text, needsYou, action) = line {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: needsYou ? "exclamationmark.triangle.fill" : "hourglass")
                    .foregroundStyle(needsYou ? Ink.accent : Ink.secondary).padding(.top, 2)
                Text(text).font(.subheadline).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let (label, act) = action {
                    Button(action: act) {
                        Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink)
                            .padding(.horizontal, 12).frame(minHeight: 32)
                            .background(Ink.ground, in: Capsule())
                    }
                    .buttonStyle(.plain).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    /// Where the notes stopped, in meeting time; 0 before they covered anything.
    private var lastCovered: Double {
        guard let s = model.store.session(room.sessionID), notes.notes.covered > 0, notes.notes.covered <= s.lines.count else { return 0 }
        return s.lines[notes.notes.covered - 1].t
    }

    private var line: (String, Bool, (String, () -> Void)?)? {
        let service = ai.serviceLabel
        let unreachable = ai.aiCheck.failure?.reason == .unreachable
        switch notes.state {
        case .invalidKey:
            return (lastCovered > 0 ? L("Key no longer works · notes stopped at \(NotesEngine.clock(lastCovered))") : L("Key no longer works · notes wait for a new key"), true,
                    (L("Change Key"), { model.tab = .settings; model.showSettings = true }))
        case .rateLimited:
            return (L("\(service) is busy · notes catch up later, subtitles carry on"), false, nil)
        case .unreachable where unreachable, .updating where unreachable:
            // Send audio and text only to your service: TranslateDownCard says it, and Switch AI service would send the meeting elsewhere.
            if model.translationHealth.googleOff, model.translationHealth.sentencesUntranslated { return nil }
            return (lastCovered > 0 ? L("Notes wait for \(service) · stopped at \(NotesEngine.clock(lastCovered)), subtitles carry on") : L("Notes wait for \(service) · subtitles carry on"),
                    false, model.canSwitchToLing ? (L("Use AI"), { model.switchToLing() }) : nil)
        case .failed:
            return (L("This round of notes didn't work · the next one catches up"), false, nil)
        default:
            return nil
        }
    }
}
